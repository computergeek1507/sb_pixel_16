/// Turns effects into pixel data, for both the live preview and the FSEQ export.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'build_info.dart';
import 'effects.dart';
import 'media.dart';
import 'show.dart';

/// Renders one model's effect frame after frame. Stateful effects (fire,
/// meteor) need frames in order, so the preview and the export each keep their
/// own renderer per model.
class ModelRenderer {
  ModelRenderer(this.model, {this.mediaOf});
  final LayoutModel model;
  final MediaClip? Function(String id)? mediaOf;

  Effect? _effect;
  String? _effectId;
  EffectInput? _input;
  String? _inputKey;
  late Uint8List out = Uint8List(model.nodeCount * 3);

  void reset() => _effectId = null;

  Uint8List render(FrameTime f) {
    final s = model.effect;
    final info = effectById(s.effect);
    if (_effectId != info.id || _effect == null) {
      _effect = info.make();
      _effectId = info.id;
    }
    final m = model;
    final key =
        '${s.mapping}/${s.reverse}/${m.x}/${m.y}/${m.width}/${m.aspect}';
    if (_inputKey != key || _input == null) {
      _input = EffectInput.build(
        m.xy,
        s.mapping,
        s.reverse,
        aspect: m.aspect,
        stage: (
          (m.x - m.width / 2) / stageWidth,
          (m.y - m.height / 2) / stageHeight,
          m.width / stageWidth,
          m.height / stageHeight,
        ),
      );
      _inputKey = key;
    }
    if (out.length != model.nodeCount * 3) out = Uint8List(model.nodeCount * 3);
    final palId = s.palette == 'default' ? info.defaultPalette : s.palette;
    final media = s.mediaId == null ? null : mediaOf?.call(s.mediaId!);
    _effect!.render(Ctx(_input!, s, f, out, Pal(palId, s.colors), media));
    return out;
  }
}

// ── FSEQ v2 ──────────────────────────────────────────────────────────────────

/// Header for an uncompressed, non-sparse FSEQ v2 file, the format the SB
/// Pixel 16 plays (fseq_player.h). Layout per xLights FSEQFile.cpp.
Uint8List fseqHeader({
  required int channels,
  required int frames,
  required int stepMs,
}) {
  const varOffset = 32;
  final vars = BytesBuilder();
  final body = [...utf8.encode(generatorTag), 0]; // 'sp' = generating software
  final len = body.length + 4;
  vars.add([len & 0xFF, len >> 8, ...'sp'.codeUnits, ...body]);
  vars.add(Uint8List((4 - (varOffset + vars.length) % 4) % 4));
  final dataOffset = varOffset + vars.length;

  final h = Uint8List(dataOffset);
  final bd = ByteData.sublistView(h);
  h.setRange(0, 4, 'PSEQ'.codeUnits);
  bd.setUint16(4, dataOffset, Endian.little);
  h[6] = 0; // minor
  h[7] = 2; // major
  bd.setUint16(8, varOffset, Endian.little);
  bd.setUint32(10, channels, Endian.little);
  bd.setUint32(14, frames, Endian.little);
  h[18] = stepMs;
  h[19] = 0; // flags
  h[20] = 0; // compression none, block-count high nibble 0
  h[21] = 0; // compression blocks
  h[22] = 0; // sparse ranges
  h[23] = 0;
  final uid = DateTime.now()
      .microsecondsSinceEpoch; // unique id (setUint64 fails on web)
  bd.setUint32(24, uid & 0xFFFFFFFF, Endian.little);
  bd.setUint32(28, (uid ~/ 0x100000000) & 0xFFFFFFFF, Endian.little);
  h.setRange(varOffset, dataOffset, vars.toBytes());
  return h;
}

class ExportCancelled implements Exception {}

/// Renders the whole loop into a complete FSEQ file in memory (16 ports x 340
/// pixels x 40 fps x 30 s is about 20 MB). Yields to the event loop now and then
/// so the UI can show progress.
Future<Uint8List> renderFseq(
  Show show,
  PortPlan plan, {
  void Function(int done, int total)? onProgress,
  bool Function()? cancelled,
}) async {
  final st = show.settings;
  final frames = st.frames;
  final channels = plan.channels;
  final header = fseqHeader(
    channels: channels,
    frames: frames,
    stepMs: st.stepMs,
  );
  final file = Uint8List(header.length + channels * frames)
    ..setRange(0, header.length, header);

  final renderers = [
    for (final m in show.models)
      ModelRenderer(m, mediaOf: (id) => show.media[id]),
  ];
  final loop = frames * st.stepMs / 1000;
  final dt = st.stepMs / 1000;

  for (var f = 0; f < frames; f++) {
    final base = header.length + f * channels;
    final time = FrameTime(f, f * dt, loop, dt);
    for (final r in renderers) {
      final px = r.render(time);
      final map = plan.channelOf[r.model.id]!;
      for (var i = 0; i < map.length; i++) {
        final ch = map[i];
        if (ch < 0) continue;
        file[base + ch] = px[i * 3];
        file[base + ch + 1] = px[i * 3 + 1];
        file[base + ch + 2] = px[i * 3 + 2];
      }
    }
    if (f % 40 == 39) {
      onProgress?.call(f + 1, frames);
      await Future<void>.delayed(Duration.zero);
      if (cancelled?.call() ?? false) throw ExportCancelled();
    }
  }
  onProgress?.call(frames, frames);
  return file;
}
