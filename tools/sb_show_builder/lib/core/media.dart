/// Images, GIFs and video frames used by the "Image / GIF / Video" effect.
///
/// Media is shrunk to a small RGB grid when it's loaded (pixel props are low
/// resolution anyway) and stored inside the project, so a .sbshow file is
/// self-contained.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const mediaMaxDim = 96; // longest side after shrinking
const mediaMaxFrames = 600; // 30 s at 20 fps
const videoFps = 20;

class MediaClip {
  MediaClip({
    required this.id,
    required this.name,
    required this.width,
    required this.height,
    required this.frames,
    required this.delaysMs,
  }) : assert(frames.length == delaysMs.length && frames.isNotEmpty) {
    var t = 0;
    _starts = [for (final d in delaysMs) (t += d) - d];
    durationMs = t;
  }

  final String id;
  String name;
  final int width, height;
  final List<Uint8List> frames; // RGB, width * height * 3 each
  final List<int> delaysMs;
  late final List<int> _starts;
  late final int durationMs;

  bool get animated => frames.length > 1;
  double get aspect => width / height;

  /// Frame shown [ms] into the clip (wraps).
  Uint8List frameAt(int ms) {
    if (!animated || durationMs <= 0) return frames.first;
    final t = ms % durationMs;
    var lo = 0, hi = _starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_starts[mid] <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return frames[lo];
  }

  String get describe => animated
      ? '$width x $height · ${frames.length} frames · ${(durationMs / 1000).toStringAsFixed(1)} s'
      : '$width x $height · still image';

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'width': width,
    'height': height,
    'delays': delaysMs,
    'frames': [for (final f in frames) base64Encode(f)],
  };

  factory MediaClip.fromJson(Map<String, dynamic> j) {
    final w = (j['width'] as num).toInt(), h = (j['height'] as num).toInt();
    final frames = [
      for (final f in j['frames'] as List) base64Decode(f as String),
    ];
    if (w <= 0 ||
        h <= 0 ||
        frames.isEmpty ||
        frames.any((f) => f.length != w * h * 3)) {
      throw const FormatException('corrupt media clip');
    }
    final delays = [for (final d in j['delays'] as List) (d as num).toInt()];
    return MediaClip(
      id: j['id'] as String,
      name: j['name'] as String? ?? 'media',
      width: w,
      height: h,
      frames: frames,
      delaysMs: delays.length == frames.length
          ? delays
          : List.filled(frames.length, 50),
    );
  }
}

class MediaException implements Exception {
  MediaException(this.message);
  final String message;
  @override
  String toString() => message;
}

(int, int) _fitSize(int w, int h) {
  final s = math.min(1.0, mediaMaxDim / math.max(w, h));
  return (math.max(1, (w * s).round()), math.max(1, (h * s).round()));
}

Uint8List _rgb(img.Image frame, int w, int h) {
  final small = frame.width == w && frame.height == h
      ? frame
      : img.copyResize(
          frame,
          width: w,
          height: h,
          interpolation: img.Interpolation.average,
        );
  final out = Uint8List(w * h * 3);
  var o = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = small.getPixel(x, y);
      // Transparent pixels go black (an unlit pixel).
      final a = p.aNormalized;
      out[o++] = (p.r * a).round();
      out[o++] = (p.g * a).round();
      out[o++] = (p.b * a).round();
    }
  }
  return out;
}

/// Decodes a still image or animated GIF/PNG/WebP.
MediaClip decodeImageClip(
  Uint8List bytes, {
  required String id,
  required String name,
}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw MediaException('$name is not an image format this app can read.');
  }
  final (w, h) = _fitSize(decoded.width, decoded.height);
  final src = decoded.frames.take(mediaMaxFrames).toList();
  return MediaClip(
    id: id,
    name: name,
    width: w,
    height: h,
    frames: [for (final f in src) _rgb(f, w, h)],
    delaysMs: [
      for (final f in src) f.frameDuration > 10 ? f.frameDuration : 100,
    ],
  );
}

/// Builds a clip from video frames that ffmpeg delivered as PNGs.
MediaClip clipFromPngFrames(
  List<Uint8List> pngs, {
  required String id,
  required String name,
}) {
  if (pngs.isEmpty) throw MediaException('No frames could be read from $name.');
  final first = img.decodePng(pngs.first)!;
  final (w, h) = _fitSize(first.width, first.height);
  final frames = <Uint8List>[];
  for (final png in pngs.take(mediaMaxFrames)) {
    final f = img.decodePng(png);
    if (f != null) frames.add(_rgb(f, w, h));
  }
  return MediaClip(
    id: id,
    name: name,
    width: w,
    height: h,
    frames: frames,
    delaysMs: List.filled(frames.length, 1000 ~/ videoFps),
  );
}

/// Splits a stream of concatenated PNG files (ffmpeg image2pipe output).
List<Uint8List> splitPngStream(Uint8List data) {
  const iend = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82];
  final out = <Uint8List>[];
  var start = 0;
  for (var i = 0; i + iend.length <= data.length; i++) {
    var hit = true;
    for (var k = 0; k < iend.length; k++) {
      if (data[i + k] != iend[k]) {
        hit = false;
        break;
      }
    }
    if (hit) {
      final end = i + iend.length;
      out.add(Uint8List.sublistView(data, start, end));
      start = end;
      i = end - 1;
    }
  }
  return out;
}

const imageExtensions = ['png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp'];
const videoExtensions = ['mp4', 'mov', 'avi', 'mkv', 'webm', 'm4v', 'wmv'];
