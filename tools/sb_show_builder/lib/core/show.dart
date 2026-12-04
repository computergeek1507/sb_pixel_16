/// The show: models placed on a layout, how each is wired to the controller's
/// ports, and the rules for turning that into the SB Pixel 16's config.json.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/wired_model.dart';
import 'build_info.dart';
import 'controllers.dart';
import 'effects.dart';
import 'media.dart';
import 'schedule.dart';
import 'shapes.dart';

export 'shapes.dart';

// SB Pixel 16 limits (firmware/SBPixel16/SBPixel16.h); other controllers'
// limits are in controllers.dart.
const numPorts = 16; // NUM_PORTS
const maxPixelsPerPort = 340; // MAX_PIXELS

/// Pixels per port a newly added model gets (the SB Pixel 16 firmware's own
/// default port length).
const defaultPixelsPerPort = 100;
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
    this.controllerId = '',
    this.shape,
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

  // Placement on the stage (stage units, center point).
  double x, y, width;

  // Wiring
  int startPort; // 1-based
  int portCount;
  int pixelsPerPort;
  int colorOrder; // CO_* index into [colorOrders]
  int brightness; // 0-100
  int nullPixels;

  /// [Controller.id] of the controller it is wired to; '' or an unknown id
  /// means the show's first controller.
  String controllerId;

  /// Size and wiring of a built-in strip or matrix; null for imported props.
  final ShapeSpec? shape;

  EffectSettings effect;

  int get nodeCount => xy.length ~/ 2;
  int get capacity => portCount * pixelsPerPort;
  int get endPort => startPort + portCount - 1;
  double get height => width / aspect;

  /// Splits the model's nodes evenly over [portCount] ports, at most [max]
  /// pixels each.
  void autoPixelsPerPort([int max = maxPixelsPerPort]) {
    pixelsPerPort = math.min(max, math.max(1, (nodeCount / portCount).ceil()));
  }

  /// Fewest ports of [max] pixels that hold every node.
  int portsNeededFor(int max) => math.max(1, (nodeCount / max).ceil());
  int get portsNeeded => portsNeededFor(maxPixelsPerPort);

  /// Spreads the model over as few of [c]'s ports as hold it.
  void fitTo(Controller c) {
    portCount = math
        .min(c.portCount - startPort + 1, portsNeededFor(c.maxPixelsPerPort))
        .clamp(1, c.portCount);
    autoPixelsPerPort(c.maxPixelsPerPort);
  }

  /// Keeps [portCount] (fewer if there are fewer nodes than ports, more if
  /// the nodes don't fit [c]'s pixels per port) and spreads the nodes evenly
  /// over those ports.
  void spreadOverPorts(Controller c) {
    final left = math.max(1, c.portCount - startPort + 1);
    portCount = math
        .max(portCount, portsNeededFor(c.maxPixelsPerPort))
        .clamp(1, math.min(left, math.max(1, nodeCount)));
    autoPixelsPerPort(c.maxPixelsPerPort);
  }

  /// Wiring for a newly added model: [defaultPixelsPerPort] per port (or its
  /// node count, if smaller), on as many of [c]'s ports (from [startPort]) as
  /// hold every node.
  void useDefaultWiring(Controller c) {
    pixelsPerPort = math.max(
      1,
      math.min(nodeCount, math.min(defaultPixelsPerPort, c.maxPixelsPerPort)),
    );
    portCount = portsNeededFor(pixelsPerPort)
        .clamp(1, math.max(1, c.portCount - startPort + 1));
  }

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
    'controller': controllerId,
    if (shape != null) 'shape': shape!.toJson(),
    'effect': effect.toJson(),
  };

  factory LayoutModel.fromJson(Map<String, dynamic> j) {
    int i(String k, int d) => (j[k] as num? ?? d).toInt();
    double d(String k, double v) => (j[k] as num? ?? v).toDouble();
    final nodes = j['nodes'] as List? ?? const [];
    final xy = Float64List.fromList([
      for (final v in nodes) (v as num) / 10000,
    ]);
    final source = j['source'] as String? ?? '';
    return LayoutModel(
      id: j['id'] as String? ?? newId(),
      name: j['name'] as String? ?? 'Model',
      source: source,
      displayAs: j['displayAs'] as String? ?? '',
      xy: xy,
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
      controllerId: j['controller'] as String? ?? '',
      shape:
          ShapeSpec.fromJson(j['shape']) ??
          ShapeSpec.infer(source, xy.length ~/ 2, xy),
      effect: j['effect'] is Map
          ? EffectSettings.fromJson(
              (j['effect'] as Map).cast<String, dynamic>(),
            )
          : null,
    );
  }

  /// A new built-in strip or matrix.
  factory LayoutModel.fromShape(ShapeSpec s) =>
      LayoutModel.fromWired(s.toWired(), source: s.source, shape: s);

  /// This built-in shape rebuilt at size [s]: same id, name, place, width,
  /// effect and wiring settings. A name still matching the old size follows
  /// the new one. Port count and pixels per port are left for the caller.
  LayoutModel withShape(ShapeSpec s) {
    final fresh = LayoutModel.fromShape(s);
    return LayoutModel(
      id: id,
      name: shape != null && name == shape!.defaultName ? s.defaultName : name,
      source: fresh.source,
      displayAs: fresh.displayAs,
      xy: fresh.xy,
      aspect: fresh.aspect,
      x: x,
      y: y,
      width: width,
      startPort: startPort,
      portCount: portCount,
      pixelsPerPort: pixelsPerPort,
      colorOrder: colorOrder,
      brightness: brightness,
      nullPixels: nullPixels,
      controllerId: controllerId,
      shape: s,
      effect: effect,
    );
  }

  /// Builds a layout model from a parsed xmodel. Node numbers become wiring
  /// order (node 1 = first pixel); gaps in the numbering keep their channel,
  /// placed at the model's center so they don't distort the drawing.
  factory LayoutModel.fromWired(
    WiredModel m, {
    required String source,
    ShapeSpec? shape,
  }) {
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
    // A single row/column has a near-zero extent on one axis; center it.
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
      shape: shape,
    );
    lm.portCount = math.min(numPorts, lm.portsNeeded);
    lm.autoPixelsPerPort();
    return lm;
  }
}

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 20).toRadixString(36)}';

/// Which device plays the card.
enum ExportTarget {
  /// The card goes in the SB Pixel 16, which loops the FSEQ itself.
  pixel16,

  /// The card goes in an SB Player
  /// (https://github.com/computergeek1507/sb_player_esp), which streams the
  /// FSEQ to the SB Pixel 16 over E1.31.
  player,
}

/// The SB Player has 8 E1.31 and 8 DDP outputs (MAX_E131_OUTPUTS and
/// MAX_DDP_OUTPUTS in sb_player_esp config.h), one per controller.
const maxPlayerOutputsPerProtocol = 8;
const maxControllers = 2 * maxPlayerOutputsPerProtocol;

/// One pixel controller in the show.
class Controller {
  Controller({
    String? id,
    this.name = 'Controller 1',
    this.ip = '',
    this.mac = '',
    this.modelId = sbPixel16Id,
    this.protocol = InputProtocol.e131,
    this.customPorts = 16,
    this.customMaxPixels = 680,
    this.universeStart,
    this.universeSize = e131UniverseSize,
    this.universePerPort = false,
  }) : id = id ?? newId();
  final String id;
  String name;

  /// Address the SB Player sends this controller's data to, and uploads go to.
  String ip;

  /// MAC of the board found by Discover ("AA:BB:..."), '' if never found.
  /// Lets Discover spot the board again after DHCP gives it a new IP.
  String mac;

  /// [ControllerModel.id] from [controllerModels].
  String modelId;
  InputProtocol protocol;

  /// Used when the model is [ControllerModel.custom].
  int customPorts, customMaxPixels;

  /// First E1.31 universe; null numbers it on from the previous E1.31
  /// controller (the first one starts at 1).
  int? universeStart;

  /// Channels per E1.31 universe, 1-512.
  int universeSize;

  /// E1.31: every used port starts on its own universe, at channel 1. The
  /// channels between ports are left unused in the sequence.
  bool universePerPort;

  ControllerModel get model => controllerModelById(modelId);
  bool get isSbPixel16 => model.id == sbPixel16Id;

  /// Joins E1.31 multicast groups, so it works without an IP on E1.31. The
  /// SB Pixel 16 only takes unicast.
  bool get canMulticast => !isSbPixel16;

  /// The SB Player can reach it without an IP (E1.31 multicast).
  bool get ipOptional => canMulticast && protocol == InputProtocol.e131;
  int get portCount => model.custom ? customPorts : model.ports;
  int get maxPixelsPerPort => model.custom ? customMaxPixels : model.maxPixels;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'ip': ip,
    if (mac.isNotEmpty) 'mac': mac,
    'model': modelId,
    'protocol': protocol.name,
    if (model.custom) 'ports': customPorts,
    if (model.custom) 'maxPixels': customMaxPixels,
    if (universeStart != null) 'universeStart': universeStart,
    if (universeSize != e131UniverseSize) 'universeSize': universeSize,
    if (universePerPort) 'universePerPort': true,
  };
  factory Controller.fromJson(Map<String, dynamic> j) => Controller(
    id: j['id'] as String?,
    name: j['name'] as String? ?? 'Controller',
    ip: (j['ip'] as String? ?? '').trim(),
    mac: (j['mac'] as String? ?? '').trim(),
    modelId: controllerModelById(j['model'] as String? ?? sbPixel16Id).id,
    protocol: InputProtocol.values.firstWhere(
      (p) => p.name == j['protocol'],
      orElse: () => InputProtocol.e131,
    ),
    customPorts: (j['ports'] as num? ?? 16).toInt().clamp(1, maxCustomPorts),
    customMaxPixels: (j['maxPixels'] as num? ?? 680).toInt().clamp(
      1,
      maxCustomPixels,
    ),
    universeStart: (j['universeStart'] as num?)?.toInt().clamp(
      1,
      maxE131Universe,
    ),
    universeSize: (j['universeSize'] as num? ?? e131UniverseSize).toInt().clamp(
      1,
      maxE131UniverseSize,
    ),
    universePerPort: j['universePerPort'] as bool? ?? false,
  );
}

class ShowSettings {
  ShowSettings({
    this.seconds = 30,
    this.stepMs = 25,
    this.fileName = 'show',
    this.target = ExportTarget.pixel16,
    this.playerIp = '',
    this.playerMac = '',
    ShowSchedule? schedule,
  }) : schedule = schedule ?? ShowSchedule();
  int seconds;
  int stepMs; // 25 = 40 fps, the controller's native refresh
  String fileName; // written as /sequences/<fileName>.fseq
  ExportTarget target;

  /// SB Player address for "Upload to devices" (SB Player target).
  String playerIp;

  /// MAC of the SB Player found by Discover, '' if never found.
  String playerMac;

  /// When the show plays (written into config.json / schedule.json).
  ShowSchedule schedule;

  int get frames => (seconds * 1000 / stepMs).round();

  Map<String, dynamic> toJson() => {
    'seconds': seconds,
    'stepMs': stepMs,
    'fileName': fileName,
    'target': target.name,
    'playerIp': playerIp,
    if (playerMac.isNotEmpty) 'playerMac': playerMac,
    'schedule': schedule.toJson(),
  };
  factory ShowSettings.fromJson(Map<String, dynamic> j) => ShowSettings(
    seconds: (j['seconds'] as num? ?? 30).toInt().clamp(1, 600),
    stepMs: (j['stepMs'] as num? ?? 25).toInt().clamp(10, 250),
    fileName: safeFileName(j['fileName'] as String? ?? 'show'),
    target: ExportTarget.values.firstWhere(
      (t) => t.name == j['target'],
      orElse: () => ExportTarget.pixel16,
    ),
    playerIp: (j['playerIp'] as String? ?? '').trim(),
    playerMac: (j['playerMac'] as String? ?? '').trim(),
    schedule: ShowSchedule.fromJson(j['schedule']),
  );
}

/// Dotted-quad IPv4 address, e.g. 192.168.1.200.
bool isValidIpv4(String s) {
  final parts = s.trim().split('.');
  if (parts.length != 4) return false;
  for (final p in parts) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(p) || int.parse(p) > 255) return false;
  }
  return true;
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
    List<Controller>? controllers,
  }) : models = models ?? [],
       settings = settings ?? ShowSettings(),
       media = media ?? {},
       controllers = [
         ...?controllers?.take(maxControllers),
         if (controllers == null || controllers.isEmpty) Controller(),
       ];

  final List<LayoutModel> models;
  ShowSettings settings;

  /// Never empty. Models whose controller id is unknown go on the first.
  final List<Controller> controllers;

  Controller controllerOf(LayoutModel m) => controllers.firstWhere(
    (c) => c.id == m.controllerId,
    orElse: () => controllers.first,
  );

  List<LayoutModel> modelsOn(Controller c) => [
    for (final m in models)
      if (controllerOf(m) == c) m,
  ];

  /// Adds a controller with the next free name. Null at [maxControllers].
  Controller? addController() {
    if (controllers.length >= maxControllers) return null;
    var n = controllers.length + 1;
    while (controllers.any((c) => c.name == 'Controller $n')) {
      n++;
    }
    final c = Controller(name: 'Controller $n');
    controllers.add(c);
    return c;
  }

  /// Removes [c]; its models move to the first remaining controller.
  void removeController(Controller c) {
    if (controllers.length <= 1) return;
    controllers.remove(c);
    for (final m in models) {
      if (m.controllerId == c.id) m.controllerId = controllers.first.id;
    }
  }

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
    'controllers': [for (final c in controllers) c.toJson()],
    'models': [for (final m in models) m.toJson()],
    'media': [for (final c in usedMedia) c.toJson()],
  });

  factory Show.fromProjectJson(String text) {
    final j = jsonDecode(text);
    if (j is! Map || j['format'] != projectFormat) {
      throw const FormatException('Not an SB Show Builder project file.');
    }
    final settings = (j['settings'] as Map? ?? {}).cast<String, dynamic>();
    return Show(
      settings: ShowSettings.fromJson(settings),
      controllers: [
        for (final c in (j['controllers'] as List? ?? const []))
          if (c is Map) Controller.fromJson(c.cast<String, dynamic>()),
        // Older files had one controller, with its IP in the settings.
        if (j['controllers'] is! List)
          Controller(ip: (settings['controllerIp'] as String? ?? '').trim()),
      ],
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

  /// First port of [c] (default: the first controller) no model is using, or
  /// null if all its ports are taken.
  int? firstFreePort([Controller? c]) {
    c ??= controllers.first;
    final used = <int>{
      for (final m in modelsOn(c))
        for (var p = m.startPort; p <= m.endPort; p++) p,
    };
    for (var p = 1; p <= c.portCount; p++) {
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

  /// 1-based, counted from the controller's first channel.
  int startChannel = 1;
  int colorOrder = 1;
  int brightness = 0;
  int nullPixels = 0;

  Map<String, dynamic> toConfigJson([int base = 0]) => {
    'pixelCount': pixelCount,
    'startChannel': startChannel + base,
    'colorOrder': colorOrder,
    'nullPixels': nullPixels,
    'grouping': 1,
    'brightness': brightness,
  };
}

/// One controller's share of the FSEQ frame.
class ControllerPlan {
  ControllerPlan(this.controller, this.slots);
  final Controller controller;
  final List<PortSlot> slots; // one per port of the controller

  /// 0-based FSEQ channel of this controller's first channel.
  int channelStart = 0;

  /// Channels it uses; 0 when no model is on it.
  int channels = 0;

  /// First E1.31 universe (SB Player target, E1.31 controllers).
  int universeStart = e131UniverseStart;

  bool get ddp => controller.protocol == InputProtocol.ddp;

  /// The player multicasts this controller's universes: E1.31 to a controller
  /// that joins multicast groups (not an SB Pixel 16) with no IP set.
  bool get multicast =>
      !ddp && controller.canMulticast && controller.ip.trim().isEmpty;
  int get universeSize => controller.universeSize;

  /// Each used port starts a new universe (E1.31 on an SB Player card).
  bool universePerPort = false;
  int get universeCount => ddp ? 0 : (channels / universeSize).ceil();
  int get universeEnd => universeStart + universeCount - 1;
  bool get used => channels > 0;

  /// Added to [PortSlot.startChannel] to get the channel number the controller
  /// sees. The SB Player sends DDP offsets counted from the start of the FSEQ
  /// frame (like xLights' "keep channel numbers"), so a DDP controller's
  /// channels start at [channelStart]; E1.31 controllers count from their
  /// first universe.
  int get inputBase => ddp ? channelStart : 0;

  /// 1-based channel of a port's first pixel, as the controller numbers it.
  int controllerChannel(PortSlot s) => inputBase + s.startChannel;

  /// Universe and 1-based channel in it of a controller channel (E1.31).
  (int, int) universeOf(int channel) => (
    universeStart + (channel - 1) ~/ universeSize,
    (channel - 1) % universeSize + 1,
  );
}

class PortPlan {
  PortPlan(
    this.controllers,
    this.channels,
    this.errors,
    this.warnings,
    this.channelOf,
  );
  final List<ControllerPlan> controllers; // same order as Show.controllers
  final int channels; // channels per FSEQ frame
  final List<String> errors, warnings;

  /// For each model id: the 0-based FSEQ channel of each node's red byte, or -1
  /// when the node doesn't fit on the model's ports.
  final Map<String, Int32List> channelOf;

  bool get ok => errors.isEmpty;

  Iterable<ControllerPlan> get used => controllers.where((c) => c.used);

  ControllerPlan of(Controller c) =>
      controllers.firstWhere((p) => p.controller == c);

  /// The first controller's ports: the only ones on an SB Pixel 16 card.
  List<PortSlot> get slots => controllers.first.slots;
}

/// Lays the controllers end to end in the FSEQ frame, and inside each one its
/// used ports end to end, in port order. Unused ports get one pixel,
/// brightness 0, and a start channel past the end of that controller's
/// channels, so it keeps them dark.
PortPlan planPorts(Show show) {
  final errors = <String>[], warnings = <String>[];
  final multi = show.controllers.length > 1;
  final player = show.settings.target == ExportTarget.player;
  final plans = [
    for (final c in show.controllers)
      ControllerPlan(c, [for (var p = 1; p <= c.portCount; p++) PortSlot(p)]),
  ];

  for (final m in show.models) {
    final cp = plans[show.controllers.indexOf(show.controllerOf(m))];
    final c = cp.controller;
    final slots = cp.slots;
    final on = multi ? ' on ${c.name}' : '';
    if (m.portCount < 1 || m.startPort < 1 || m.endPort > c.portCount) {
      errors.add(
        '${m.name}: ports ${m.startPort}-${m.endPort} are outside '
        '1-${c.portCount}$on.',
      );
      continue;
    }
    if (m.pixelsPerPort < 1 || m.pixelsPerPort > c.maxPixelsPerPort) {
      errors.add(
        '${m.name}: pixels per port must be 1-${c.maxPixelsPerPort} '
        '(the ${c.model.label}\'s limit).',
      );
    }
    for (var p = m.startPort; p <= m.endPort; p++) {
      final other = slots[p - 1].model;
      if (other != null) {
        errors.add('Port $p$on is used by both ${other.name} and ${m.name}.');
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

  var ch = 0, universe = e131UniverseStart;
  for (final cp in plans) {
    var local = 0;
    final max = cp.controller.maxPixelsPerPort;
    cp.universePerPort = player && !cp.ddp && cp.controller.universePerPort;
    final size = cp.universeSize;
    for (final s in cp.slots) {
      final m = s.model;
      if (m == null) continue;
      if (cp.universePerPort) local = (local + size - 1) ~/ size * size;
      s
        ..pixelCount = m.pixelsPerPort.clamp(1, max)
        ..startChannel = local + 1
        ..colorOrder = m.colorOrder
        ..brightness = m.brightness
        ..nullPixels = m.nullPixels;
      local += s.pixelCount * 3;
    }
    for (final s in cp.slots) {
      if (s.model == null) s.startChannel = local + 1;
    }
    cp
      ..channelStart = ch
      ..channels = local;
    ch += local;
    if (!cp.ddp) {
      cp.universeStart = cp.controller.universeStart ?? universe;
      universe = cp.universeStart + cp.universeCount;
    }
  }

  final used = plans.where((p) => p.used).toList();
  if (!player) {
    if (used.length > 1) {
      errors.add(
        'An SB Pixel 16 card holds one controller, but models are on '
        '${used.map((p) => p.controller.name).join(', ')}. Choose "Card for '
        'SB Player", or put every model on one controller.',
      );
    } else if (used.isNotEmpty && !used.single.controller.isSbPixel16) {
      errors.add(
        '${used.single.controller.name} is a ${used.single.controller.model.label}; '
        'only an SB Pixel 16 plays a card itself. Choose "Card for SB Player".',
      );
    }
  } else {
    final seen = <String, String>{};
    for (final cp in used) {
      final c = cp.controller;
      final who = multi ? c.name : 'the controller';
      if (cp.multicast) continue;
      if (!isValidIpv4(c.ip)) {
        errors.add(
          c.ip.trim().isEmpty
              ? "Enter $who's IP address in Controllers…; the SB Player sends "
                    '${cp.ddp ? 'DDP to it (DDP is unicast only)' : 'E1.31 to it, and an SB Pixel 16 does not listen to multicast'}.'
              : '${c.ip} is not a valid IP address for ${c.name}.',
        );
      } else if (seen.containsKey(c.ip)) {
        errors.add('${seen[c.ip]} and ${c.name} have the same IP, ${c.ip}.');
      } else {
        seen[c.ip] = c.name;
      }
    }
    final e131 = used.where((p) => !p.ddp).toList();
    for (final cp in e131) {
      if (cp.universeEnd > maxE131Universe) {
        errors.add(
          '${cp.controller.name} would need universes up to '
          '${cp.universeEnd}; E1.31 stops at $maxE131Universe.',
        );
      }
    }
    for (var i = 0; i < e131.length; i++) {
      for (var j = i + 1; j < e131.length; j++) {
        final a = e131[i], b = e131[j];
        if (a.universeStart > b.universeEnd ||
            b.universeStart > a.universeEnd) {
          continue;
        }
        final names =
            '${a.controller.name} '
            '(${a.universeStart}-${a.universeEnd}) and ${b.controller.name} '
            '(${b.universeStart}-${b.universeEnd})';
        if (a.multicast || b.multicast) {
          errors.add(
            '$names share universes, and multicast sends them to everyone. '
            'Change a start universe in Controllers…, or set their IPs.',
          );
        } else {
          warnings.add(
            '$names share universes. That works because each is sent to its '
            'own IP, but other E1.31 senders on the network would mix them.',
          );
        }
      }
    }
    for (final ddp in [false, true]) {
      final n = used.where((p) => p.ddp == ddp).length;
      if (n > maxPlayerOutputsPerProtocol) {
        errors.add(
          'The SB Player has $maxPlayerOutputsPerProtocol '
          '${ddp ? 'DDP' : 'E1.31'} outputs, but $n controllers use '
          '${ddp ? 'DDP' : 'E1.31'}. Switch some to '
          '${ddp ? 'E1.31' : 'DDP'}.',
        );
      }
    }
    if (used.any((p) => p.ddp)) {
      warnings.add(
        'DDP needs SB Player firmware with the standard DDP header '
        '(sb_player_esp after the DDP fix); older players send it wrongly.',
      );
    }
    for (final cp in plans) {
      if (!cp.used && multi && show.models.isNotEmpty) {
        warnings.add('${cp.controller.name} has no models; it is left out.');
      }
    }
  }

  final channelOf = <String, Int32List>{};
  for (final m in show.models) {
    final cp = plans[show.controllers.indexOf(show.controllerOf(m))];
    final map = Int32List(m.nodeCount)..fillRange(0, m.nodeCount, -1);
    if (m.startPort >= 1 && m.endPort <= cp.slots.length) {
      for (var i = 0; i < m.nodeCount && i < m.capacity; i++) {
        final slot = cp.slots[m.startPort - 1 + i ~/ m.pixelsPerPort];
        if (slot.model != m) continue; // port clash, already an error
        map[i] =
            cp.channelStart + slot.startChannel - 1 + (i % m.pixelsPerPort) * 3;
      }
    }
    channelOf[m.id] = map;
  }
  return PortPlan(plans, ch, errors, warnings, channelOf);
}

/// The SD card's /config.json, for the one controller with models (or the
/// first). Only the fields the firmware merges are written; "network" is left
/// out on purpose so the controller keeps its IP settings.
String buildConfigJson(PortPlan plan, [ShowSchedule? schedule]) {
  final cp = plan.used.firstOrNull ?? plan.controllers.first;
  return const JsonEncoder.withIndent('  ').convert({
    'protocol': protoFseq,
    'ports': [for (final s in cp.slots) s.toConfigJson()],
    ...?schedule?.pixel16Json(),
  });
}

// ── SB Player card ───────────────────────────────────────────────────────────
// File formats from sb_player_esp firmware/SBPlayer/config.h and scheduler.h.

const protoE131 = 0; // PROTO_E131 (SBPixel16.h)
const protoDdp = 1; // PROTO_DDP

/// Folder on the SB Player card holding each SB Pixel 16's config.json.
const controllerFolder = 'sb_pixel_16';

/// Folder on the SB Player card holding a setup sheet per controller.
const setupFolder = 'setup';

const e131UniverseStart = 1;

/// 170 RGB pixels per universe, the SB Pixel 16's default universe size, so
/// no pixel is split across two universes.
const e131UniverseSize = 510;
const maxE131UniverseSize = 512;
const maxE131Universe = 63999;

/// FAT-safe, unique (ignoring case) file name for each used controller.
Map<ControllerPlan, String> controllerFileNames(PortPlan plan) {
  final taken = <String>{};
  return {
    for (final cp in plan.used)
      cp: () {
        final base = safeFileName(cp.controller.name);
        var name = base;
        for (var n = 2; !taken.add(name.toLowerCase()); n++) {
          name = '${base}_$n';
        }
        return name;
      }(),
  };
}

/// Card path of each used SB Pixel 16's config.json:
/// `sb_pixel_16/<controller name>/config.json`.
Map<ControllerPlan, String> controllerConfigPaths(PortPlan plan) => {
  for (final MapEntry(key: cp, value: name) in controllerFileNames(
    plan,
  ).entries)
    if (cp.controller.isSbPixel16) cp: '$controllerFolder/$name/config.json',
};

/// Card path of each used controller's setup sheet: `setup/<name>.txt`.
Map<ControllerPlan, String> setupSheetPaths(PortPlan plan) => {
  for (final MapEntry(key: cp, value: name) in controllerFileNames(
    plan,
  ).entries)
    cp: '$setupFolder/$name.txt',
};

/// An SB Pixel 16's /config.json when it is fed by an SB Player: E1.31 from its
/// own universes, or DDP with channels numbered from the frame's start.
String buildControllerNetConfigJson(ControllerPlan cp) =>
    const JsonEncoder.withIndent('  ').convert({
      'protocol': cp.ddp ? protoDdp : protoE131,
      if (!cp.ddp) 'universeStart': cp.universeStart,
      if (!cp.ddp) 'universeSize': cp.universeSize,
      'ports': [for (final s in cp.slots) s.toConfigJson(cp.inputBase)],
    });

/// The SB Player's /outputs.json: one unicast output per controller, each
/// carrying that controller's slice of the frame. The player imports it at the
/// next boot (and renames it to outputs.imported.json).
String buildPlayerOutputsJson(PortPlan plan) =>
    const JsonEncoder.withIndent('  ').convert({
      'e131': [
        for (final cp in plan.used.where((p) => !p.ddp))
          {
            'enabled': true,
            'universe_start': cp.universeStart,
            'universe_size': cp.universeSize,
            'channel_start': cp.channelStart,
            'channel_count': cp.channels,
            'multicast': cp.multicast,
            'unicast_ip': cp.multicast ? '' : cp.controller.ip.trim(),
          },
      ],
      'ddp': [
        for (final cp in plan.used.where((p) => p.ddp))
          {
            'enabled': true,
            'ip': cp.controller.ip.trim(),
            'channel_start': cp.channelStart,
            'channel_count': cp.channels,
          },
      ],
    });

/// `/playlists/<name>.json`: the one sequence, repeated forever.
String buildPlayerPlaylistJson(String name) =>
    const JsonEncoder.withIndent('  ').convert({
      'repeat': true,
      'shuffle': false,
      'entries': ['$name.fseq'],
    });

/// /schedule.json: with no schedule, start the playlist at power-on (no clock
/// needed) and keep playing it; otherwise one time window (see ShowSchedule).
String buildPlayerScheduleJson(String name, [ShowSchedule? schedule]) =>
    const JsonEncoder.withIndent('  ')
        .convert((schedule ?? ShowSchedule()).playerJson('$name.json'));
