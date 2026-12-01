/// WLED-style effects rendered offline into frames.
///
/// Every effect works on a model's nodes in wiring order. A "mapping" decides
/// what 1D position each node gets (wiring order, left-to-right, bottom-to-top
/// or distance from the center), so the usual strip effects also sweep across a
/// 2D prop. Periodic effects are quantised to a whole number of cycles per
/// loop so the 30 s sequence repeats without a visible jump.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'media.dart';

// ── Settings ─────────────────────────────────────────────────────────────────

class EffectSettings {
  EffectSettings({
    this.effect = 'rainbow',
    this.speed = 128,
    this.intensity = 128,
    List<int>? colors,
    this.palette = 'default',
    this.mapping = 'order',
    this.reverse = false,
    this.mediaId,
    this.fit = 'stretch',
  }) : colors = colors ?? [0xFF0000, 0x000000, 0x0000FF];

  String effect;
  int speed; // 0-255, 0 = frozen
  int intensity; // 0-255, meaning depends on effect (width, density, ...)
  List<int> colors; // 3 x 0xRRGGBB: primary, secondary/background, tertiary
  String palette;
  String mapping; // order | horizontal | vertical | radial
  bool reverse;
  String? mediaId; // MediaClip id for the media effect
  String fit; // how media maps onto the model, see [mediaFits]

  Map<String, dynamic> toJson() => {
    'effect': effect,
    'speed': speed,
    'intensity': intensity,
    'colors': colors,
    'palette': palette,
    'mapping': mapping,
    'reverse': reverse,
    'mediaId': ?mediaId,
    'fit': fit,
  };

  factory EffectSettings.fromJson(Map<String, dynamic> j) => EffectSettings(
    effect: effectById(j['effect'] as String? ?? '').id,
    speed: (j['speed'] as num? ?? 128).toInt().clamp(0, 255),
    intensity: (j['intensity'] as num? ?? 128).toInt().clamp(0, 255),
    colors: [
      for (final c in [
        ...(j['colors'] as List? ?? const [0xFF0000, 0, 0x0000FF]),
        0,
        0,
        0,
      ].take(3))
        (c as num).toInt() & 0xFFFFFF,
    ],
    palette: palettes.containsKey(j['palette'])
        ? j['palette'] as String
        : 'default',
    mapping: mappings.containsKey(j['mapping'])
        ? j['mapping'] as String
        : 'order',
    reverse: j['reverse'] == true,
    mediaId: j['mediaId'] as String?,
    fit: mediaFits.containsKey(j['fit']) ? j['fit'] as String : 'stretch',
  );

  EffectSettings copy() => EffectSettings.fromJson(toJson());
}

const mappings = {
  'order': 'Wiring order',
  'horizontal': 'Left → right',
  'vertical': 'Bottom → top',
  'radial': 'Center → out',
};

const mediaFits = {
  'stretch': 'Stretch to model',
  'fit': 'Fit (keep shape)',
  'fill': 'Fill (crop)',
  'layout': 'Across whole layout',
};

// ── Geometry handed to an effect ─────────────────────────────────────────────

class EffectInput {
  EffectInput._(
    this.n,
    this.p,
    this.k,
    this.len,
    this.x,
    this.y,
    this.sx,
    this.sy,
    this.aspect,
  );

  final int n; // node count
  final Float64List p; // mapped position 0..1 per node
  final Int32List k; // discrete index along the mapping, 0..len-1
  final int len; // distinct positions along the mapping
  final Float64List x, y; // normalised node position (y down)
  final Float64List sx, sy; // node position on the whole stage, 0..1
  final double aspect; // model width / height as placed

  /// [xy] is x0,y0,x1,y1,... normalised to 0..1 with y pointing down.
  /// [stage] is the model's box on the stage as fractions of the stage.
  factory EffectInput.build(
    Float64List xy,
    String mapping,
    bool reverse, {
    double aspect = 1,
    (double, double, double, double) stage = (0, 0, 1, 1),
  }) {
    final n = xy.length ~/ 2;
    final x = Float64List(n), y = Float64List(n), p = Float64List(n);
    for (var i = 0; i < n; i++) {
      x[i] = xy[i * 2];
      y[i] = xy[i * 2 + 1];
    }
    for (var i = 0; i < n; i++) {
      p[i] = switch (mapping) {
        'horizontal' => x[i],
        'vertical' => 1 - y[i],
        'radial' => math.min(
          1.0,
          math.sqrt(math.pow(x[i] - .5, 2) + math.pow(y[i] - .5, 2)) / 0.7071,
        ),
        _ => n > 1 ? i / (n - 1) : 0.0,
      };
      if (reverse) p[i] = 1 - p[i];
    }
    // Discrete index: rank of each distinct (rounded) position.
    final keys = [for (var i = 0; i < n; i++) (p[i] * 1000).round()];
    final distinct = keys.toSet().toList()..sort();
    final rank = {for (var i = 0; i < distinct.length; i++) distinct[i]: i};
    final k = Int32List(n);
    for (var i = 0; i < n; i++) {
      k[i] = rank[keys[i]]!;
    }
    final (sl, st, sw, sh) = stage;
    final sx = Float64List(n), sy = Float64List(n);
    for (var i = 0; i < n; i++) {
      sx[i] = sl + x[i] * sw;
      sy[i] = st + y[i] * sh;
    }
    return EffectInput._(
      n,
      p,
      k,
      math.max(1, distinct.length),
      x,
      y,
      sx,
      sy,
      aspect,
    );
  }
}

/// Time of one frame. [t] seconds into a loop of [loop] seconds.
class FrameTime {
  const FrameTime(this.frame, this.t, this.loop, this.dt);
  final int frame;
  final double t, loop, dt;
}

// ── Color helpers ───────────────────────────────────────────────────────────

int _r(int c) => (c >> 16) & 0xFF;
int _g(int c) => (c >> 8) & 0xFF;
int _b(int c) => c & 0xFF;

int mix(int a, int b, double f) {
  f = f.clamp(0.0, 1.0);
  int ch(int x, int y) => (x + (y - x) * f).round();
  return ch(_r(a), _r(b)) << 16 | ch(_g(a), _g(b)) << 8 | ch(_b(a), _b(b));
}

int scale(int c, double f) => mix(0, c, f);

int addSat(int a, int b) =>
    math.min(255, _r(a) + _r(b)) << 16 |
    math.min(255, _g(a) + _g(b)) << 8 |
    math.min(255, _b(a) + _b(b));

int hsv(double h, [double s = 1, double v = 1]) {
  h = (h % 1.0) * 6;
  final i = h.floor(), f = h - i;
  final p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
  final (r, g, b) = switch (i) {
    0 => (v, t, p),
    1 => (q, v, p),
    2 => (p, v, t),
    3 => (p, q, v),
    4 => (t, p, v),
    _ => (v, p, q),
  };
  return (r * 255).round() << 16 | (g * 255).round() << 8 | (b * 255).round();
}

double _fract(double v) => v - v.floorToDouble();

/// Integer hash → 0..1. Stateless randomness keeps preview and export identical.
double hash01(int a, [int b = 0, int c = 0]) {
  var h = (a * 374761393 + b * 668265263 + c * 2147483647) & 0x7FFFFFFF;
  h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF;
  h ^= h >> 16;
  return (h & 0xFFFFFF) / 0x1000000;
}

// ── Palettes ─────────────────────────────────────────────────────────────────

/// Gradient stops as (position 0..1, color). Color stop values below 0 are
/// placeholders for the effect's color slots: -1 = color 1, -2 = 2, -3 = 3.
const Map<String, (String, List<(double, int)>)> palettes = {
  'default': ('Default', []),
  'color1': ('Color 1', [(0, -1), (1, -1)]),
  'colors12': ('Colors 1 & 2', [(0, -1), (.5, -2), (1, -1)]),
  'colors123': ('Colors 1, 2 & 3', [(0, -1), (.33, -2), (.67, -3), (1, -1)]),
  'rainbow': ('Rainbow', []),
  'party': (
    'Party',
    [
      (0, 0x5500AB),
      (.2, 0x84007C),
      (.4, 0xB5004B),
      (.55, 0xE50019),
      (.7, 0xE81700),
      (.85, 0xAB7700),
      (1, 0x5500AB),
    ],
  ),
  'ocean': (
    'Ocean',
    [
      (0, 0x000040),
      (.3, 0x0040A0),
      (.55, 0x00A0C0),
      (.75, 0x40E0D0),
      (1, 0x000040),
    ],
  ),
  'forest': (
    'Forest',
    [
      (0, 0x006400),
      (.3, 0x228B22),
      (.6, 0x9ACD32),
      (.8, 0x6B8E23),
      (1, 0x006400),
    ],
  ),
  'lava': (
    'Lava',
    [
      (0, 0x000000),
      (.3, 0x800000),
      (.55, 0xFF0000),
      (.75, 0xFFA500),
      (.9, 0xFFFFFF),
      (1, 0x000000),
    ],
  ),
  'heat': (
    'Heat',
    [(0, 0x000000), (.35, 0xFF0000), (.7, 0xFFC800), (1, 0xFFFFFF)],
  ),
  'sunset': (
    'Sunset',
    [
      (0, 0x780000),
      (.25, 0xB31600),
      (.5, 0xFF6800),
      (.7, 0xA7166F),
      (.85, 0x64009A),
      (1, 0x780000),
    ],
  ),
  'ice': (
    'Ice',
    [
      (0, 0x000020),
      (.4, 0x0040FF),
      (.7, 0x80C0FF),
      (.9, 0xFFFFFF),
      (1, 0x000020),
    ],
  ),
  'candy': (
    'Candy cane',
    [
      (0, 0xFF0000),
      (.25, 0xFF0000),
      (.26, 0xFFFFFF),
      (.5, 0xFFFFFF),
      (.51, 0xFF0000),
      (.75, 0xFF0000),
      (.76, 0xFFFFFF),
      (1, 0xFFFFFF),
    ],
  ),
};

class Pal {
  Pal(String id, List<int> colors) {
    if (id == 'rainbow') {
      _rainbow = true;
      return;
    }
    final stops = palettes[id]?.$2 ?? const [];
    _stops = [for (final (p, c) in stops) (p, c < 0 ? colors[-c - 1] : c)];
    if (_stops.isEmpty) _rainbow = true;
  }

  bool _rainbow = false;
  List<(double, int)> _stops = const [];

  /// Color at [pos], wrapping.
  int at(double pos) {
    pos = _fract(pos);
    if (_rainbow) return hsv(pos);
    for (var i = 1; i < _stops.length; i++) {
      final (p1, c1) = _stops[i];
      if (pos <= p1) {
        final (p0, c0) = _stops[i - 1];
        return mix(c0, c1, p1 == p0 ? 0 : (pos - p0) / (p1 - p0));
      }
    }
    return _stops.last.$2;
  }
}

// ── Effect plumbing ──────────────────────────────────────────────────────────

class Ctx {
  Ctx(this.g, this.s, this.f, this.out, this.pal, [this.media]);
  final EffectInput g;
  final EffectSettings s;
  final FrameTime f;
  final Uint8List out;
  final Pal pal;
  final MediaClip? media;

  int get c1 => s.colors[0];
  int get c2 => s.colors[1];
  int get c3 => s.colors[2];
  double get speed01 => s.speed / 255;
  double get int01 => s.intensity / 255;

  /// Cycles elapsed at a rate of [hz] at full speed setting. The rate is
  /// rounded so a whole number of cycles fits in one loop.
  double cycles([double mult = 1]) {
    if (s.speed == 0) return 0;
    final hz = 0.03 * math.pow(100, speed01) * mult; // 0.03 .. 3 Hz
    final n = math.max(1, (hz * f.loop).round());
    return f.t * n / f.loop;
  }

  double phase([double mult = 1]) => _fract(cycles(mult));

  /// Whole cycles elapsed, wrapped so the count restarts with the loop. Use it
  /// to seed per-cycle randomness.
  int cycleIndex([double mult = 1]) {
    if (s.speed == 0) return 0;
    final hz = 0.03 * math.pow(100, speed01) * mult;
    final n = math.max(1, (hz * f.loop).round());
    return cycles(mult).floor() % n;
  }

  void set(int i, int c) {
    out[i * 3] = _r(c);
    out[i * 3 + 1] = _g(c);
    out[i * 3 + 2] = _b(c);
  }

  int get(int i) => out[i * 3] << 16 | out[i * 3 + 1] << 8 | out[i * 3 + 2];

  void fill(int c) {
    for (var i = 0; i < g.n; i++) {
      set(i, c);
    }
  }
}

abstract class Effect {
  void render(Ctx c);
}

class _Fn extends Effect {
  _Fn(this.fn);
  final void Function(Ctx) fn;
  @override
  void render(Ctx c) => fn(c);
}

class EffectInfo {
  const EffectInfo(
    this.id,
    this.name,
    this.make, {
    this.defaultPalette = 'color1',
    this.intensityLabel = 'Intensity',
    this.colorSlots = const [0, 1],
    this.usesPalette = true,
  });
  final String id, name;
  final Effect Function() make;
  final String defaultPalette;
  final String intensityLabel;

  /// Color slots (0 = Color 1, 1 = Color 2, 2 = Color 3) the effect reads
  /// itself. Its palette may pull in more; see [usedColorSlots].
  final List<int> colorSlots;

  /// Whether the effect draws from its palette at all.
  final bool usesPalette;
}

/// Color slots [e] actually shows: the effect's own, plus any its palette
/// refers to (e.g. "Colors 1, 2 & 3" pulls in Color 3).
Set<int> usedColorSlots(EffectSettings e) {
  final info = effectById(e.effect);
  final used = {...info.colorSlots};
  if (info.usesPalette) {
    final id = e.palette == 'default' ? info.defaultPalette : e.palette;
    for (final (_, c) in palettes[id]?.$2 ?? const <(double, int)>[]) {
      if (c < 0) used.add(-c - 1);
    }
  }
  return used;
}

EffectInfo effectById(String id) =>
    effects.firstWhere((e) => e.id == id, orElse: () => effects.first);

// ── Effects ──────────────────────────────────────────────────────────────────

final List<EffectInfo> effects = [
  EffectInfo(
    'solid',
    'Solid',
    () => _Fn((c) {
      for (var i = 0; i < c.g.n; i++) {
        c.set(i, c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i]));
      }
    }),
    colorSlots: const [0],
  ),

  EffectInfo(
    'blink',
    'Blink',
    () => _Fn((c) {
      // Each blink shows the next color: 1, 2, 3, 1, ... One cycle at a third
      // of the rate is three blinks, so the loop always ends on a whole set.
      final step = (c.phase(2 / 3) * 3).floor().clamp(0, 2);
      c.fill(c.s.colors[step]);
    }),
    intensityLabel: '—',
    colorSlots: const [0, 1, 2],
    usesPalette: false,
  ),

  EffectInfo(
    'strobe',
    'Strobe',
    () => _Fn((c) {
      final on = c.phase(8) < 0.04 + 0.2 * c.int01;
      c.fill(on ? c.c1 : c.c2);
    }),
    intensityLabel: 'Flash length',
    usesPalette: false,
  ),

  EffectInfo(
    'breathe',
    'Breathe',
    () => _Fn((c) {
      final v = 0.5 - 0.5 * math.cos(2 * math.pi * c.phase());
      c.fill(mix(c.c2, c.c1, 0.05 + 0.95 * v));
    }),
    intensityLabel: '—',
    usesPalette: false,
  ),

  EffectInfo(
    'fade',
    'Fade',
    () => _Fn((c) {
      final ph = c.phase();
      final tri = ph < .5 ? ph * 2 : 2 - ph * 2;
      c.fill(mix(c.c1, c.c2, tri));
    }),
    intensityLabel: '—',
    usesPalette: false,
  ),

  EffectInfo(
    'wipe',
    'Color Wipe',
    () => _Fn((c) {
      final ph = c.phase();
      for (var i = 0; i < c.g.n; i++) {
        final p = c.g.p[i];
        final first = ph < .5;
        final edge = first ? ph * 2 : ph * 2 - 1;
        final lit = p <= edge;
        c.set(i, first ? (lit ? c.c1 : c.c2) : (lit ? c.c2 : c.c1));
      }
    }),
    intensityLabel: '—',
    usesPalette: false,
  ),

  EffectInfo(
    'scan',
    'Scanner',
    () => _Fn((c) {
      final ph = c.phase();
      final eye = ph < .5 ? ph * 2 : 2 - ph * 2;
      final w = 0.02 + 0.25 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final d = (c.g.p[i] - eye).abs();
        c.set(
          i,
          mix(
            c.c2,
            c.s.palette == 'default' ? c.c1 : c.pal.at(eye),
            math.max(0, 1 - d / w),
          ),
        );
      }
    }),
    intensityLabel: 'Eye width',
  ),

  EffectInfo(
    'colorloop',
    'Colorloop',
    () => _Fn((c) {
      final col = c.pal.at(c.phase(0.5));
      c.fill(scale(col, 0.4 + 0.6 * c.int01));
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Saturation',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'rainbow',
    'Rainbow',
    () => _Fn((c) {
      final ph = c.phase();
      final reps = 0.5 + 4 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        c.set(i, c.pal.at(c.g.p[i] * reps - ph));
      }
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Size',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'palette',
    'Palette',
    () => _Fn((c) {
      final ph = c.phase(0.5);
      final reps = 0.25 + 2 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        c.set(i, c.pal.at(c.g.p[i] * reps - ph));
      }
    }),
    defaultPalette: 'party',
    intensityLabel: 'Size',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'theater',
    'Theater Chase',
    () => _Fn((c) {
      final gap = 2 + (c.int01 * 6).round();
      final step = (c.cycles(4) * gap).floor();
      for (var i = 0; i < c.g.n; i++) {
        final on = (c.g.k[i] + step) % gap == 0;
        c.set(
          i,
          on ? (c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i])) : c.c2,
        );
      }
    }),
    intensityLabel: 'Gap',
  ),

  EffectInfo(
    'running',
    'Running Lights',
    () => _Fn((c) {
      final ph = c.phase();
      final waves = 1 + 15 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final v = 0.5 + 0.5 * math.sin(2 * math.pi * (c.g.p[i] * waves - ph));
        c.set(
          i,
          mix(c.c2, c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i]), v),
        );
      }
    }),
    intensityLabel: 'Wave count',
  ),

  EffectInfo(
    'twinkle',
    'Twinkle',
    () => _Fn((c) {
      final base = c.cycles(0.5);
      final density = 0.1 + 0.9 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        if (hash01(i, 7) > density) {
          c.set(i, c.c2);
          continue;
        }
        final mult = 1 + (hash01(i, 3) * 3).floor(); // integer → still loops
        final v = math.max(
          0.0,
          math.sin(2 * math.pi * (base * mult + hash01(i, 5))),
        );
        final col = c.s.palette == 'default' ? c.c1 : c.pal.at(hash01(i, 11));
        c.set(i, mix(c.c2, col, v * v));
      }
    }),
    intensityLabel: 'Density',
  ),

  EffectInfo(
    'sparkle',
    'Sparkle',
    () => _Fn((c) {
      final step = c.cycleIndex(10);
      final chance = 0.005 + 0.15 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final bg = c.s.palette == 'default' ? c.c2 : c.pal.at(c.g.p[i]);
        c.set(i, hash01(i, step, 1) < chance ? c.c1 : bg);
      }
    }),
    intensityLabel: 'Density',
  ),

  EffectInfo(
    'dissolve',
    'Dissolve',
    () => _Fn((c) {
      // Each node switches to color 1 at a random time in the first half of the
      // cycle and back in the second half.
      final ph = c.phase(0.5);
      final spread = 0.1 + 0.4 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final on = 0.5 - spread + hash01(i, 21) * spread;
        final off = 1 - spread + hash01(i, 22) * spread;
        c.set(i, ph >= on && ph < off ? c.c1 : c.c2);
      }
    }),
    intensityLabel: 'Spread',
    usesPalette: false,
  ),

  EffectInfo(
    'fire',
    'Fire 2012',
    _Fire.new,
    defaultPalette: 'heat',
    intensityLabel: 'Sparking',
    colorSlots: const <int>[],
  ),

  EffectInfo('meteor', 'Meteor', _Meteor.new, intensityLabel: 'Trail length'),

  EffectInfo(
    'sinelon',
    'Sinelon',
    () => _Fn((c) {
      final head = 0.5 + 0.5 * math.sin(2 * math.pi * c.phase());
      final w = 0.01 + 0.15 * c.int01;
      final col = c.s.palette == 'default' ? c.c1 : c.pal.at(c.phase(0.25));
      for (var i = 0; i < c.g.n; i++) {
        final d = (c.g.p[i] - head).abs();
        c.set(i, mix(c.c2, col, math.exp(-d / w)));
      }
    }),
    intensityLabel: 'Glow width',
  ),

  EffectInfo(
    'juggle',
    'Juggle',
    () => _Fn((c) {
      final base = c.cycles(0.5);
      final dots = 2 + (c.int01 * 8).round();
      final w = 0.015 + 0.03 / dots;
      for (var i = 0; i < c.g.n; i++) {
        var col = c.c2;
        for (var d = 0; d < dots; d++) {
          final pos = 0.5 + 0.5 * math.sin(2 * math.pi * base * (d + 1) + d);
          final v = math.exp(-(c.g.p[i] - pos).abs() / w);
          if (v > 0.02) col = addSat(col, scale(c.pal.at(d / dots), v));
        }
        c.set(i, col);
      }
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Dots',
    colorSlots: const [1],
  ),

  EffectInfo(
    'lightning',
    'Lightning',
    () => _Fn((c) {
      final n = c.cycleIndex(0.5);
      final ph = c.phase(0.5);
      final start = hash01(n, 31) * 0.5;
      final flashes = 1 + (hash01(n, 32) * 3).floor();
      var v = 0.0;
      for (var k = 0; k < flashes; k++) {
        final at = start + k * 0.04;
        if (ph >= at && ph < at + 0.02 + 0.03 * c.int01) v = k == 0 ? 0.4 : 1.0;
      }
      final a = hash01(n, 33), b = a + 0.2 + hash01(n, 34) * 0.8;
      for (var i = 0; i < c.g.n; i++) {
        final p = c.g.p[i];
        c.set(i, v > 0 && p >= a && p <= b ? scale(c.c1, v) : c.c2);
      }
    }),
    intensityLabel: 'Flash length',
    usesPalette: false,
  ),

  EffectInfo(
    'candle',
    'Candle',
    () => _Fn((c) {
      // Periodic value noise: lattice of m points per loop, so it repeats.
      final m = math.max(1, (c.f.loop * (0.5 + 10 * c.speed01)).round());
      final x = c.s.speed == 0 ? 0.0 : c.f.t / c.f.loop * m;
      final x0 = x.floor(), fr = x - x0;
      final sm = fr * fr * (3 - 2 * fr);
      final depth = 0.15 + 0.7 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final seed = c.s.mapping == 'order'
            ? 0
            : i; // whole-prop flicker in wiring order
        final a = hash01(x0 % m, seed, 41), b = hash01((x0 + 1) % m, seed, 41);
        final v = 1 - depth * (a + (b - a) * sm);
        c.set(
          i,
          scale(c.s.palette == 'default' ? c.c1 : c.pal.at(c.g.p[i]), v),
        );
      }
    }),
    intensityLabel: 'Flicker depth',
    colorSlots: const [0],
  ),

  EffectInfo(
    'plasma',
    'Plasma',
    () => _Fn((c) {
      final a = 2 * math.pi * c.cycles(0.5);
      final sc = 2 + 10 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final x = c.g.x[i] * sc, y = c.g.y[i] * sc;
        final v =
            math.sin(x + a) +
            math.sin(y * 1.3 - a) +
            math.sin((x + y) * 0.7 + 2 * a);
        c.set(i, c.pal.at(v / 6 + 0.5));
      }
    }),
    defaultPalette: 'rainbow',
    intensityLabel: 'Scale',
    colorSlots: const <int>[],
  ),

  EffectInfo(
    'media',
    'Image / GIF / Video',
    () => _Fn(_renderMedia),
    intensityLabel: '—',
    colorSlots: const <int>[],
    usesPalette: false,
  ),

  EffectInfo(
    'wave',
    'Color Waves',
    () => _Fn((c) {
      final ph = c.phase(0.5);
      final reps = 0.5 + 3 * c.int01;
      for (var i = 0; i < c.g.n; i++) {
        final p = c.g.p[i];
        final v = 0.5 + 0.5 * math.sin(2 * math.pi * (p * reps * 2 - ph * 2));
        c.set(i, scale(c.pal.at(p * reps - ph), 0.15 + 0.85 * v));
      }
    }),
    defaultPalette: 'ocean',
    intensityLabel: 'Size',
    colorSlots: const <int>[],
  ),
];

/// Samples the clip at each node. Speed 128 plays at the clip's own rate
/// (0.25x .. 4x either side); the rate is nudged so a whole number of plays
/// fits the loop, which keeps the sequence seamless.
void _renderMedia(Ctx c) {
  final m = c.media;
  if (m == null) {
    c.fill(0);
    return;
  }
  var ms = 0;
  if (m.animated && c.s.speed > 0) {
    final rate = math.pow(2, (c.s.speed - 128) / 64);
    final plays = math.max(1, (c.f.loop * 1000 * rate / m.durationMs).round());
    ms = (c.f.t / c.f.loop * plays * m.durationMs).floor();
  }
  final frame = m.frameAt(ms);
  final w = m.width, h = m.height;
  final a = c.g.aspect, ma = m.aspect;
  for (var i = 0; i < c.g.n; i++) {
    var u = c.g.x[i], v = c.g.y[i];
    switch (c.s.fit) {
      case 'layout':
        u = c.g.sx[i];
        v = c.g.sy[i];
      case 'fit':
        if (ma > a) {
          v = (v - (1 - a / ma) / 2) / (a / ma);
        } else {
          u = (u - (1 - ma / a) / 2) / (ma / a);
        }
      case 'fill':
        if (ma > a) {
          u = (1 - a / ma) / 2 + u * (a / ma);
        } else {
          v = (1 - ma / a) / 2 + v * (ma / a);
        }
    }
    if (u < 0 || u > 1 || v < 0 || v > 1) {
      c.set(i, 0);
      continue;
    }
    final px = math.min(w - 1, (u * w).floor()),
        py = math.min(h - 1, (v * h).floor());
    final o = (py * w + px) * 3;
    c.set(i, frame[o] << 16 | frame[o + 1] << 8 | frame[o + 2]);
  }
}

// ── Stateful effects ─────────────────────────────────────────────────────────

/// Classic Fire2012 (Mark Kriegsman) along the mapping. The fire rises from
/// position 0, so in "Bottom → top" mapping it burns upwards.
class _Fire extends Effect {
  Float64List _heat = Float64List(0);
  final _rnd = math.Random(2012);
  double _acc = 0;

  @override
  void render(Ctx c) {
    final len = c.g.len;
    if (_heat.length != len) _heat = Float64List(len);
    // Simulation steps per second scale with speed (~15..90).
    _acc += c.f.dt * (15 + 75 * c.speed01);
    while (_acc >= 1) {
      _acc -= 1;
      final cooling = 55 * 10 / math.max(len, 10) + 2;
      for (var i = 0; i < len; i++) {
        _heat[i] = math.max(0, _heat[i] - _rnd.nextDouble() * cooling);
      }
      for (var i = len - 1; i >= 2; i--) {
        _heat[i] = (_heat[i - 1] + _heat[i - 2] * 2) / 3;
      }
      if (_rnd.nextDouble() < 0.2 + 0.7 * c.int01) {
        final y = _rnd.nextInt(math.max(1, math.min(7, len)));
        _heat[y] = math.min(255, _heat[y] + 160 + _rnd.nextInt(95));
      }
    }
    for (var i = 0; i < c.g.n; i++) {
      final h = _heat[c.g.k[i]] / 255;
      c.set(i, c.pal.at(math.min(h, 0.999) * 0.999));
    }
  }
}

class _Meteor extends Effect {
  Float64List _trail = Float64List(0);
  final _rnd = math.Random(7);

  @override
  void render(Ctx c) {
    final len = c.g.len;
    if (_trail.length != len) _trail = Float64List(len);
    final decay = 0.25 - 0.22 * c.int01; // longer trail = slower decay
    for (var i = 0; i < len; i++) {
      if (_rnd.nextDouble() < 0.6) {
        _trail[i] = math.max(0, _trail[i] - decay * _trail[i] - 0.004);
      }
    }
    final size = math.max(1, (len * 0.03).round());
    final head = (c.phase() * (len * 1.4)).floor();
    for (var j = 0; j < size; j++) {
      final k = head - j;
      if (k >= 0 && k < len) _trail[k] = 1;
    }
    for (var i = 0; i < c.g.n; i++) {
      final k = c.g.k[i];
      final col = c.s.palette == 'default' ? c.c1 : c.pal.at(k / len);
      c.set(i, mix(c.c2, col, _trail[k]));
    }
  }
}
