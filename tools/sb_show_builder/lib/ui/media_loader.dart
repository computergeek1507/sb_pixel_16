import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/media.dart';
import '../core/show.dart';
import '../io/platform.dart' as io;

/// Picks an image, GIF or video, shrinks it, adds it to [show]'s media and
/// returns it. Null if cancelled or it failed (the error is shown).
Future<MediaClip?> loadMediaFile(BuildContext context, Show show) async {
  final f = await openFile(
    acceptedTypeGroups: [
      const XTypeGroup(label: 'Images and GIFs', extensions: imageExtensions),
      if (io.canDecodeVideo)
        const XTypeGroup(
          label: 'Video (needs ffmpeg)',
          extensions: videoExtensions,
        ),
    ],
  );
  if (f == null || !context.mounted) return null;

  final ext = f.name.split('.').last.toLowerCase();
  final id = newId();
  final busy = _showBusy(context, 'Loading ${f.name}…');
  try {
    final MediaClip clip;
    if (videoExtensions.contains(ext)) {
      final seconds = math.min(
        show.settings.seconds.toDouble(),
        mediaMaxFrames / videoFps,
      );
      final stream = await io.videoToPngStream(
        f.path,
        seconds: seconds,
        fps: videoFps,
        maxDim: mediaMaxDim,
      );
      clip = await compute(_fromPngStream, (stream, id, f.name));
    } else {
      clip = await compute(_fromImage, (await f.readAsBytes(), id, f.name));
    }
    show.media[clip.id] = clip;
    return clip;
  } catch (e) {
    busy.close();
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Could not load ${f.name}'),
          content: Text('$e'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
    return null;
  } finally {
    busy.close();
  }
}

MediaClip _fromImage((Uint8List, String, String) a) =>
    decodeImageClip(a.$1, id: a.$2, name: a.$3);

MediaClip _fromPngStream((Uint8List, String, String) a) =>
    clipFromPngFrames(splitPngStream(a.$1), id: a.$2, name: a.$3);

class _Busy {
  _Busy(this._nav);
  final NavigatorState _nav;
  bool _open = true;
  void close() {
    if (_open) _nav.pop();
    _open = false;
  }
}

_Busy _showBusy(BuildContext context, String text) {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      content: Row(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 20),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
  return _Busy(nav);
}
