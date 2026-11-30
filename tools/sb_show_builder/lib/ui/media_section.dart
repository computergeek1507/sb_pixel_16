import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/effects.dart';
import '../core/media.dart';
import 'media_loader.dart';

/// Effect-panel controls for the "Image / GIF / Video" effect.
class MediaSection extends StatelessWidget {
  const MediaSection({
    super.key,
    required this.state,
    required this.effect,
    required this.onChanged,
  });
  final ShowState state;
  final EffectSettings effect;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final clips = state.show.media.values.toList();
    final clip = state.show.media[effect.mediaId];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        if (clip != null)
          Row(
            children: [
              SizedBox(width: 96, height: 64, child: _Thumb(clip: clip)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${clip.name}\n${clip.describe}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          )
        else
          const Text(
            'No image loaded yet. The model stays dark.',
            style: TextStyle(color: Colors.orangeAccent),
          ),
        const SizedBox(height: 8),
        if (clips.length > 1)
          DropdownButtonFormField<String>(
            key: ValueKey('clip/${effect.mediaId}/${clips.length}'),
            initialValue: clip?.id,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Loaded media',
              isDense: true,
            ),
            items: [
              for (final c in clips)
                DropdownMenuItem(
                  value: c.id,
                  child: Text(c.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              effect.mediaId = v;
              onChanged();
            },
          ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          icon: const Icon(Icons.image_outlined),
          label: const Text('Load image / GIF / video…'),
          onPressed: () async {
            final c = await loadMediaFile(context, state.show);
            if (c != null) {
              effect.mediaId = c.id;
              onChanged();
            }
          },
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey('fit/${effect.fit}'),
          initialValue: effect.fit,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Fit', isDense: true),
          items: [
            for (final MapEntry(:key, :value) in mediaFits.entries)
              DropdownMenuItem(value: key, child: Text(value)),
          ],
          onChanged: (v) {
            effect.fit = v ?? 'stretch';
            onChanged();
          },
        ),
        const SizedBox(height: 6),
        Text(
          'Play speed 128 = normal. Animations are sped up or slowed slightly so they '
          'loop cleanly. "Across whole layout" spreads one picture over every model using '
          'this clip. Use "Apply this effect to all models" to share it.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({required this.clip});
  final MediaClip clip;
  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  ui.Image? _img;
  MediaClip? _for;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _decode();
  }

  @override
  void didUpdateWidget(_Thumb old) {
    super.didUpdateWidget(old);
    if (old.clip != widget.clip) _decode();
  }

  void _decode() {
    final c = widget.clip;
    if (_for == c) return;
    _for = c;
    final rgba = Uint8List(c.width * c.height * 4);
    final f = c.frames.first;
    for (var i = 0, j = 0; i < f.length; i += 3, j += 4) {
      rgba[j] = f[i];
      rgba[j + 1] = f[i + 1];
      rgba[j + 2] = f[i + 2];
      rgba[j + 3] = 255;
    }
    ui.decodeImageFromPixels(rgba, c.width, c.height, ui.PixelFormat.rgba8888, (
      img,
    ) {
      if (mounted && _for == c) setState(() => _img = img);
    });
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border.all(color: Colors.white24),
      color: Colors.black,
    ),
    child: _img == null
        ? const SizedBox()
        : RawImage(
            image: _img,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.none,
          ),
  );
}
