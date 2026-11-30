/// The show: models placed on a layout, how each is wired to the controller's
/// ports, and the rules for turning that into the SB Pixel 16's config.json.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/wired_model.dart';
import 'build_info.dart';
import 'effects.dart';
import 'media.dart';

// Limits from firmware/SBPixel16/SBPixel16.h
const numPorts = 16; // NUM_PORTS
const maxPixelsPerPort = 340; // MAX_PIXELS
const maxNullPixels = 50; // MAX_NULL_PIXELS
const protoFseq = 2; // PROTO_FSEQ

const colorOrders = [
  'GRB',
  'RGB',
  'BGR',
  'RBG',
  'GBR',
  'BRG',
]; // CO_GRB = 0 ...

const stageWidth = 1600.0;
const stageHeight = 900.0;

const projectFormat = 'sb_show_builder';
const projectVersion = 1;

class LayoutModel {
  LayoutModel({
    required this.id,
    required this.name,
    required this.source,
    required this.displayAs,
    required this.xy,
    required this.aspect,
    this.x = stageWidth / 2,
    this.y = stageHeight / 2,
    this.width = 300,
    this.startPort = 1,
    this.portCount = 1,
    int? pixelsPerPort,
    this.colorOrder = 1,
    this.brightness = 30,
    this.nullPixels = 0,
    EffectSettings? effect,
  }) : pixelsPerPort =
           pixelsPerPort ??
           math.min(maxPixelsPerPort, math.max(1, xy.length ~/ 2)),
       effect = effect ?? EffectSettings();

  final String id;
  String name;
  final String source; // where it came from, e.g. "Boscoyo Studio / Mega Tree"
  final String displayAs;

  /// Node positions in wiring order, normalised 0..1, y down: x0,y0,x1,y1...
  final Float64List xy;
  final double aspect; // width / height of the model's bounding box

  // Placement on the stage (stage units, centre point).
  double x, y, width;

  // Wiring
  int startPort; // 1-based
  int portCount;
  int pixelsPerPort;
  int colorOrder; // CO_* index into [colorOrders]
  int brightness; // 0-100
  int nullPixels;

  EffectSettings effect;

  int get nodeCount => xy.length ~/ 2;
  int get capacity => portCount * pixelsPerPort;
  int get endPort => startPort + portCount - 1;
  double get height => width / aspect;

  /// Splits the model's nodes evenly over [portCount] ports.
  void autoPixelsPerPort() {
    pixelsPerPort = math.min(
      maxPixelsPerPort,
      math.max(1, (nodeCount / portCount).ceil()),
    );
  }

  /// Fewest ports that hold every node.
  int get portsNeeded => math.max(1, (nodeCount / maxPixelsPerPort).ceil());

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'source': source,
    'displayAs': displayAs,
    'aspect': aspect,
    'nodes': [for (final v in xy) (v * 10000).round()],
    'x': x,
    'y': y,
    'width': width,
    'startPort': startPort,
    'portCount': portCount,
    'pixelsPerPort': pixelsPerPort,
    'colorOrder': colorOrder,
    'brightness': brightness,
    'nullPixels': nullPixels,
    'effect': effect.toJson(),
  };

  factory LayoutModel.fromJson(Map<String, dynamic> j) {
    int i(String k, int d) => (j[k] as num? ?? d).toInt();
    double d(String k, double v) => (j[k] as num? ?? v).toDouble();
    final nodes = j['nodes'] as List? ?? const [];
    return LayoutModel(
      id: j['id'] as String? ?? newId(),
      name: j['name'] as String? ?? 'Model',
      source: j['source'] as String? ?? '',
      displayAs: j['displayAs'] as String? ?? '',
      xy: Float64List.fromList([for (final v in nodes) (v as num) / 10000]),
      aspect: d('aspect', 1).clamp(0.05, 20.0),
      x: d('x', stageWidth / 2),
      y: d('y', stageHeight / 2),
      width: d('width', 300),
      startPort: i('startPort', 1),
      portCount: i('portCount', 1),
      pixelsPerPort: i('pixelsPerPort', 50),
      colorOrder: i('colorOrder', 1).clamp(0, colorOrders.length - 1),
      brightness: i('brightness', 30).clamp(0, 100),
      nullPixels: i('nullPixels', 0).clamp(0, maxNullPixels),
      effect: j['effect'] is Map
          ? EffectSettings.fromJson(
              (j['effect'] as Map).cast<String, dynamic>(),
            )
          : null,
    );
  }

  /// Builds a layout model from a parsed xmodel. Node numbers become wiring
  /// order (node 1 = first pixel); gaps in the numbering keep their channel,
  /// placed at the model's centre so they don't distort the drawing.
  factory LayoutModel.fromWired(WiredModel m, {required String source}) {
    var maxNode = 0;
    for (final n in m.nodes) {
      maxNode = math.max(maxNode, n.node);
    }
    final xy = Float64List(maxNode * 2)..fillRange(0, maxNode * 2, 0.5);
    final seen = List.filled(maxNode, false);
    for (final n in m.nodes) {
      final i = n.node - 1;
      if (i < 0 || seen[i]) {
        continue; // a node drawn in several cells: use the first
      }
      seen[i] = true;
      xy[i * 2] = (n.x - m.minX) / m.width;
      xy[i * 2 + 1] = (n.y - m.minY) / m.height;
    }
    // A single row/column has a near-zero extent on one axis; centre it.
    final flatX = m.width < 0.001, flatY = m.height < 0.001;
    for (var i = 0; i < maxNode; i++) {
      if (flatX) xy[i * 2] = 0.5;
      if (flatY) xy[i * 2 + 1] = 0.5;
    }
    final aspect = flatY
        ? 20.0
        : flatX
        ? 0.05
        : (m.width / m.height).clamp(0.05, 20.0);
    final lm = LayoutModel(
      id: newId(),
      name: m.name,
      source: source,
      displayAs: m.displayAs,
      xy: xy,
      aspect: aspect,
      width: aspect >= 1 ? 400 : 400 * aspect,
    );
    lm.portCount = math.min(numPorts, lm.portsNeeded);
    lm.autoPixelsPerPort();
    return lm;
  }
}

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 20).toRadixString(36)}';

class ShowSettings {
  ShowSettings({this.seconds = 30, this.stepMs = 25, this.fileName = 'show'});
  int seconds;
  int stepMs; // 25 = 40 fps, the controller's native refresh
  String fileName; // written as /sequences/<fileName>.fseq

  int get frames => (seconds * 1000 / stepMs).round();

  Map<String, dynamic> toJson() => {
    'seconds': seconds,
    'stepMs': stepMs,
    'fileName': fileName,
  };
  factory ShowSettings.fromJson(Map<String, dynamic> j) => ShowSettings(
    seconds: (j['seconds'] as num? ?? 30).toInt().clamp(1, 600),
    stepMs: (j['stepMs'] as num? ?? 25).toInt().clamp(10, 250),
    fileName: safeFileName(j['fileName'] as String? ?? 'show'),
  );
}

/// Longest sequence name whose full path fits the firmware's 32-byte
/// g_fseqName (OLED / web status): "/sequences/" + name + ".fseq" + NUL.
const maxSequenceName = 31 - 11 - 5;

/// FAT-safe and short enough for the controller to show in full.
String safeFileName(String s) {
  final t = s.trim().replaceAll(RegExp(r'[^A-Za-z0-9_\- ]'), '_');
  final cut = t.length > maxSequenceName ? t.substring(0, maxSequenceName) : t;
  return cut.isEmpty ? 'show' : cut;
}

class Show {
  Show({
    List<LayoutModel>? models,
    ShowSettings? settings,
    Map<String, MediaClip>? media,
  }) : models = models ?? [],
       settings = settings ?? ShowSettings(),
       media = media ?? {};

  final List<LayoutModel> models;
  ShowSettings settings;

  /// Images/GIFs/videos loaded for the media effect, by id.
  final Map<String, MediaClip> media;

  /// Clips some model's effect still points at.
  Iterable<MediaClip> get usedMedia {
    final ids = {for (final m in models) ?m.effect.mediaId};
    return media.values.where((c) => ids.contains(c.id));
  }

  String toProjectJson() => const JsonEncoder.withIndent(' ').convert({
    'format': projectFormat,
    'version': projectVersion,
    'generator': generatorTag,
    'settings': settings.toJson(),
    'models': [for (final m in models) m.toJson()],
    'media': [for (final c in usedMedia) c.toJson()],
  });

  factory Show.fromProjectJson(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['format'] != projectFormat) {
      throw const FormatException('Not an SB Show Builder project file.');
    }
    return Show(
      settings: ShowSettings.fromJson(
        (j['settings'] as Map? ?? {}).cast<String, dynamic>(),
      ),
      models: [
        for (final m in (j['models'] as List? ?? const []))
          LayoutModel.fromJson((m as Map).cast<String, dynamic>()),
      ],
      media: {
        for (final clip in [
          for (final c in (j['media'] as List? ?? const [])) ?_clip(c),
        ])
          clip.id: clip,
      },
    );
  }

  static MediaClip? _clip(Object? j) {
    try {
      return MediaClip.fromJson((j as Map).cast<String, dynamic>());
    } catch (_) {
      return null; // a damaged clip shouldn't stop the project opening
    }
  }

  /// First port no model is using, or null if all 16 are taken.
  int? firstFreePort() {
    final used = <int>{
      for (final m in models)
        for (var p = m.startPort; p <= m.endPort; p++) p,
    };
    for (var p = 1; p <= numPorts; p++) {
      if (!used.contains(p)) return p;
    }
    return null;
  }
}

// ── Port plan ────────────────────────────────────────────────────────────────

class PortSlot {
  PortSlot(this.port);
  final int port; // 1-based
  LayoutModel? model;
  int pixelCount = 1;
  int startChannel = 1;
  int colorOrder = 1;
  int brightness = 0;
  int nullPixels = 0;

  Map<String, dynamic> toConfigJson() => {
    'pixelCount': pixelCount,
    'startChannel': startChannel,
    'colorOrder': colorOrder,
    'nullPixels': nullPixels,
    'grouping': 1,
    'brightness': brightness,
  };
}

class PortPlan {
  PortPlan(
    this.slots,
    this.channels,
    this.errors,
    this.warnings,
    this.channelOf,
  );
  final List<PortSlot> slots;
  final int channels; // channels per FSEQ frame
  final List<String> errors, warnings;

  /// For each model id: the 0-based FSEQ channel of each node's red byte, or -1
  /// when the node doesn't fit on the model's ports.
  final Map<String, Int32List> channelOf;

  bool get ok => errors.isEmpty;
}

/// Lays the used ports end to end in the FSEQ frame, in port order. Unused
/// ports get one pixel, brightness 0, and a start channel past the end of the
/// frame, so the controller keeps them dark.
PortPlan planPorts(Show show) {
  final errors = <String>[], warnings = <String>[];
  final slots = [for (var p = 1; p <= numPorts; p++) PortSlot(p)];

  for (final m in show.models) {
    if (m.portCount < 1 || m.startPort < 1 || m.endPort > numPorts) {
      errors.add(
        '${m.name}: ports ${m.startPort}-${m.endPort} are outside 1-$numPorts.',
      );
      continue;
    }
    if (m.pixelsPerPort < 1 || m.pixelsPerPort > maxPixelsPerPort) {
      errors.add(
        '${m.name}: pixels per port must be 1-$maxPixelsPerPort (the controller\'s limit).',
      );
    }
    for (var p = m.startPort; p <= m.endPort; p++) {
      final other = slots[p - 1].model;
      if (other != null) {
        errors.add('Port $p is used by both ${other.name} and ${m.name}.');
      } else {
        slots[p - 1].model = m;
      }
    }
    if (m.nodeCount > m.capacity) {
      warnings.add(
        '${m.name}: ${m.nodeCount} nodes but ${m.portCount} x ${m.pixelsPerPort} = ${m.capacity} '
        'pixels on its ports; the last ${m.nodeCount - m.capacity} nodes stay dark.',
      );
    }
  }
  if (show.models.isEmpty) errors.add('Add at least one model to the layout.');

  var ch = 0;
  for (final s in slots) {
    final m = s.model;
    if (m == null) continue;
    s
      ..pixelCount = m.pixelsPerPort.clamp(1, maxPixelsPerPort)
      ..startChannel = ch + 1
      ..colorOrder = m.colorOrder
      ..brightness = m.brightness
      ..nullPixels = m.nullPixels;
    ch += s.pixelCount * 3;
  }
  for (final s in slots) {
    if (s.model == null) s.startChannel = ch + 1;
  }

  final channelOf = <String, Int32List>{};
  for (final m in show.models) {
    final map = Int32List(m.nodeCount)..fillRange(0, m.nodeCount, -1);
    if (m.startPort >= 1 && m.endPort <= numPorts) {
      for (var i = 0; i < m.nodeCount && i < m.capacity; i++) {
        final slot = slots[m.startPort - 1 + i ~/ m.pixelsPerPort];
        if (slot.model != m) continue; // port clash, already an error
        map[i] = slot.startChannel - 1 + (i % m.pixelsPerPort) * 3;
      }
    }
    channelOf[m.id] = map;
  }
  return PortPlan(slots, ch, errors, warnings, channelOf);
}

/// The SD card's /config.json. Only the fields the firmware merges are written;
/// "network" is left out on purpose so the controller keeps its IP settings.
String buildConfigJson(PortPlan plan) =>
    const JsonEncoder.withIndent('  ').convert({
      'protocol': protoFseq,
      'ports': [for (final s in plan.slots) s.toConfigJson()],
    });
