import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/render.dart';
import 'package:sb_show_builder/core/show.dart';

LayoutModel strip(EffectSettings e) => LayoutModel(
  id: 'x',
  name: 'm',
  source: '',
  displayAs: '',
  xy: Float64List.fromList([0, 0.5, 0.5, 0.5, 1, 0.5]),
  aspect: 3,
)..effect = e;

/// Which of red/green/blue the first pixel is, per frame (-1 = something else).
List<int> channelPerFrame(EffectSettings e, int frames) {
  final r = ModelRenderer(strip(e));
  return [
    for (var f = 0; f < frames; f++)
      () {
        final px = r.render(FrameTime(f, f * 0.025, 30, 0.025));
        final rgb = [px[0], px[1], px[2]];
        final lit = [
          for (var i = 0; i < 3; i++)
            if (rgb[i] > 0) i,
        ];
        return lit.length == 1 ? lit.single : -1;
      }(),
  ];
}

void main() {
  test('Blink steps through colors 1, 2 and 3', () {
    final seen = channelPerFrame(
      EffectSettings(
        effect: 'blink',
        speed: 128,
        colors: [0xFF0000, 0x00FF00, 0x0000FF],
      ),
      1200,
    );
    expect(seen, isNot(contains(-1)), reason: 'every frame is one color');
    // Collapse runs of the same color into the order the blinks come in.
    final order = <int>[];
    for (final c in seen) {
      if (order.isEmpty || order.last != c) order.add(c);
    }
    expect(order.length, greaterThan(6));
    for (var i = 0; i < order.length; i++) {
      expect(order[i], i % 3, reason: 'blink $i');
    }
  });

  group('used color slots', () {
    Set<int> used(String effect, [String palette = 'default']) =>
        usedColorSlots(EffectSettings(effect: effect, palette: palette));

    test('Blink uses all three colors', () {
      expect(used('blink'), {0, 1, 2});
    });
    test('Strobe uses two and ignores its palette', () {
      expect(used('strobe'), {0, 1});
      expect(used('strobe', 'colors123'), {0, 1});
    });
    test('a palette that uses Color 3 brings it in', () {
      expect(used('theater'), {0, 1});
      expect(used('theater', 'colors123'), {0, 1, 2});
    });
    test('palette-only effects use no colors with a fixed palette', () {
      expect(used('rainbow'), isEmpty);
      expect(used('rainbow', 'colors12'), {0, 1});
    });
    test('Juggle draws its dots on Color 2', () {
      expect(used('juggle'), {1});
    });
  });
}
