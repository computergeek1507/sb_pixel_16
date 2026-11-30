import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/media.dart';
import 'package:sb_show_builder/core/render.dart';
import 'package:sb_show_builder/core/show.dart';

/// A 2x1 image: left red, right blue.
Uint8List redBluePng() {
  final im = img.Image(width: 2, height: 1);
  im.setPixelRgb(0, 0, 255, 0, 0);
  im.setPixelRgb(1, 0, 0, 0, 255);
  return img.encodePng(im);
}

/// Two-frame GIF: all red for 100 ms, then all green for 300 ms.
Uint8List twoFrameGif() {
  final a = img.Image(width: 4, height: 4)..clear(img.ColorRgb8(255, 0, 0));
  final b = img.Image(width: 4, height: 4)..clear(img.ColorRgb8(0, 255, 0));
  a.frameDuration = 100;
  b.frameDuration = 300;
  a.addFrame(b);
  return img.encodeGif(a);
}

LayoutModel twoPixelModel() => LayoutModel(
  id: 'm',
  name: 'm',
  source: '',
  displayAs: '',
  xy: Float64List.fromList([0.1, 0.5, 0.9, 0.5]),
  aspect: 2,
);

void main() {
  test('still image maps left/right onto the model', () {
    final clip = decodeImageClip(redBluePng(), id: 'c', name: 'rb.png');
    expect(clip.animated, isFalse);
    final m = twoPixelModel()
      ..effect = EffectSettings(effect: 'media', mediaId: 'c');
    final r = ModelRenderer(m, mediaOf: (id) => id == 'c' ? clip : null);
    final px = r.render(const FrameTime(0, 0, 30, 0.025));
    expect(px.sublist(0, 3), [255, 0, 0]);
    expect(px.sublist(3, 6), [0, 0, 255]);
  });

  test('GIF frame timing and seamless loop', () {
    final clip = decodeImageClip(twoFrameGif(), id: 'g', name: 'a.gif');
    expect(clip.frames, hasLength(2));
    expect(clip.durationMs, 400);
    expect(clip.frameAt(50)[1], 0); // red
    expect(clip.frameAt(150)[1], 255); // green
    expect(clip.frameAt(450)[0], 255); // wrapped to red

    final m = twoPixelModel()
      ..effect = EffectSettings(effect: 'media', mediaId: 'g', speed: 128);
    final r = ModelRenderer(m, mediaOf: (_) => clip);
    final first = Uint8List.fromList(
      r.render(const FrameTime(0, 0, 30, 0.025)),
    );
    final wrap = r.render(const FrameTime(1200, 30, 30, 0.025));
    expect(wrap, first);
  });

  test('missing clip renders dark, not a crash', () {
    final m = twoPixelModel()
      ..effect = EffectSettings(effect: 'media', mediaId: 'gone');
    final r = ModelRenderer(m, mediaOf: (_) => null);
    expect(r.render(const FrameTime(0, 0, 30, 0.025)), everyElement(0));
  });

  test('large images are shrunk', () {
    final big = img.Image(width: 640, height: 480);
    final clip = decodeImageClip(img.encodePng(big), id: 'b', name: 'big.png');
    expect(clip.width, mediaMaxDim);
    expect(clip.height, 72);
  });

  test('project keeps used clips and drops unused ones', () {
    final used = decodeImageClip(redBluePng(), id: 'u', name: 'u.png');
    final unused = decodeImageClip(redBluePng(), id: 'x', name: 'x.png');
    final m = twoPixelModel()
      ..effect = EffectSettings(effect: 'media', mediaId: 'u', fit: 'layout');
    final show = Show(models: [m], media: {'u': used, 'x': unused});
    final back = Show.fromProjectJson(show.toProjectJson());
    expect(back.media.keys, ['u']);
    expect(back.media['u']!.frames.single, used.frames.single);
    expect(back.models.single.effect.fit, 'layout');
  });

  test('PNG stream splitting', () {
    final a = redBluePng(), b = img.encodePng(img.Image(width: 3, height: 3));
    final parts = splitPngStream(Uint8List.fromList([...a, ...b]));
    expect(parts, hasLength(2));
    expect(parts[0], a);
    expect(parts[1], b);
  });

  test(
    'video through ffmpeg',
    () async {
      final dir = await Directory.systemTemp.createTemp('sbvid');
      final path = '${dir.path}${Platform.pathSeparator}t.mp4';
      final mk = await Process.run('ffmpeg', [
        '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', //
        '-i', 'testsrc=size=320x240:rate=25', '-t', '2', path,
      ]);
      expect(mk.exitCode, 0, reason: '${mk.stderr}');
      final res = await Process.run('ffmpeg', [
        '-hide_banner', '-loglevel', 'error', '-i', path, '-t', '2', //
        '-vf',
        'fps=$videoFps,scale=w=$mediaMaxDim:h=$mediaMaxDim:force_original_aspect_ratio=decrease',
        '-f', 'image2pipe', '-vcodec', 'png', '-',
      ], stdoutEncoding: null);
      final clip = clipFromPngFrames(
        splitPngStream(Uint8List.fromList(res.stdout as List<int>)),
        id: 'v',
        name: 't.mp4',
      );
      expect(clip.frames.length, inInclusiveRange(39, 41));
      expect((clip.width, clip.height), (96, 72));
      await dir.delete(recursive: true);
    },
    skip:
        Process.runSync(Platform.isWindows ? 'where' : 'which', [
              'ffmpeg',
            ], runInShell: true).exitCode ==
            0
        ? false
        : 'ffmpeg not installed',
  );
}
