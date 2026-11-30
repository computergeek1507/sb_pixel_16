/// Configures controllers and copies a show to SB devices over the network.
///
/// Desktop only: none of these devices send CORS headers, so a browser can't
/// read their replies.
///
/// - SB Pixel 16 and SB Player: POST /api/files (SD card), POST /api/config,
///   POST /api/reboot.
/// - Falcon V4/V5: PUT /api with {T,M,B,E,I,P} commands, following xLights
///   src-core/controllers/Falcon.cpp (V4_SetInputMode, V4_SendInputs,
///   V4_SendOutputs).
/// - Genius: GET /api/state, GET + PUT /api/config, following xLights
///   src-core/controllers/Experience.cpp (SetInputUniverses, SetOutputs).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/controllers.dart';
import '../core/show.dart';

class UploadException implements Exception {
  UploadException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Most bytes per second sent to an SB device. Their web server (AsyncTCP) has
/// no backpressure, so an unpaced upload can exhaust the heap and reset them.
const sbUploadBytesPerSecond = 256 * 1024;

class HttpDevice {
  HttpDevice(
    this.ip, {
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : client = client ?? http.Client();
  final String ip;
  final http.Client client;
  final Duration timeout;

  Uri url(String path, [Map<String, String>? query]) =>
      Uri.http(ip, path, query);

  Never _fail(String what, Object e) =>
      throw UploadException('$ip: $what failed ($e).');

  dynamic _decode(String what, http.Response r) {
    if (r.statusCode != 200) {
      _fail(what, 'HTTP ${r.statusCode}${r.body.isEmpty ? '' : ': ${r.body}'}');
    }
    if (r.body.trim().isEmpty) return null;
    try {
      return jsonDecode(r.body);
    } catch (_) {
      return r.body;
    }
  }

  Future<dynamic> getJson(String path) async {
    try {
      return _decode('GET $path', await client.get(url(path)).timeout(timeout));
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('GET $path', e);
    }
  }

  Future<dynamic> sendJson(String method, String path, Object body) async {
    try {
      final req = http.Request(method, url(path))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
      final r = await http.Response.fromStream(
        await client.send(req).timeout(timeout),
      );
      return _decode('$method $path', r);
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('$method $path', e);
    }
  }

  /// POSTs a body-less request; a dropped connection counts as success
  /// (devices reboot straight after replying).
  Future<void> postNoBody(String path) async {
    try {
      await client.post(url(path)).timeout(timeout);
    } catch (_) {}
  }

  /// Uploads [bytes] as one multipart file to [path] (with [query]), at most
  /// [bytesPerSecond]. [onProgress] gets 0..1.
  Future<void> postFile(
    String path,
    Map<String, String> query,
    String fileName,
    Uint8List bytes, {
    int bytesPerSecond = sbUploadBytesPerSecond,
    void Function(double)? onProgress,
  }) async {
    final boundary = '----sbshow${math.Random().nextInt(1 << 32)}';
    final head = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="$fileName"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final req = http.StreamedRequest('POST', url(path, query))
      ..headers['Content-Type'] = 'multipart/form-data; boundary=$boundary'
      ..contentLength = head.length + bytes.length + tail.length;
    final sent = client.send(req);
    final clock = Stopwatch()..start();
    req.sink.add(head);
    const chunk = 8192;
    for (var o = 0; o < bytes.length; o += chunk) {
      final end = math.min(o + chunk, bytes.length);
      req.sink.add(bytes.sublist(o, end));
      onProgress?.call(end / bytes.length);
      final due = Duration(microseconds: end * 1000000 ~/ bytesPerSecond);
      if (due > clock.elapsed) await Future<void>.delayed(due - clock.elapsed);
    }
    req.sink.add(tail);
    unawaited(req.sink.close());
    try {
      final r = await http.Response.fromStream(
        await sent.timeout(timeout + Duration(seconds: bytes.length ~/ 8192)),
      );
      _decode('upload of $fileName', r);
    } on UploadException {
      rethrow;
    } catch (e) {
      _fail('upload of $fileName', e);
    }
  }
}

// ── SB Pixel 16 / SB Player ─────────────────────────────────────────────────

class SbDevice extends HttpDevice {
  SbDevice(super.ip, {super.client});

  /// Checks the device answers /api/status.
  Future<void> ping() => getJson('/api/status');

  /// Writes [bytes] to [cardPath] on the device's SD card (POST /api/files).
  Future<void> writeFile(
    String cardPath,
    Uint8List bytes, {
    void Function(double)? onProgress,
  }) => postFile(
    '/api/files',
    {'path': cardPath.startsWith('/') ? cardPath : '/$cardPath'},
    cardPath.split('/').last,
    bytes,
    onProgress: onProgress,
  );

  /// SB Pixel 16: merges [configJson] into its saved config (POST /api/config).
  Future<void> postConfig(String configJson) async {
    await sendJson('POST', '/api/config', jsonDecode(configJson) as Object);
  }

  Future<void> reboot() => postNoBody('/api/reboot');
}

// ── Falcon V4 / V5 ──────────────────────────────────────────────────────────

/// Builds the strings ("SP") a Falcon V4 needs for [cp], one per port.
///
/// [addressing] is the controller's "A" status value: 0 = absolute channels,
/// 1 = universe + channel. [existing] are the strings the controller reported,
/// used to keep each bank's pixel protocol and each port's gamma.
List<Map<String, dynamic>> falconV4Strings(
  ControllerPlan cp,
  int addressing,
  List<Map<String, dynamic>> existing,
) {
  int protocolOf(int bank) =>
      existing
          .where((s) => _int(s['p']) ~/ 16 == bank && s['l'] != null)
          .map((s) => _int(s['l']))
          .firstOrNull ??
      14; // V4_PIXEL_PROTOCOL_WS2811
  int gammaOf(int port) =>
      existing
          .where((s) => _int(s['p']) == port && s['g'] != null)
          .map((s) => _int(s['g']))
          .firstOrNull ??
      10;
  (int, int) address(int channel) {
    // channel: 1-based, as the controller numbers its input.
    if (addressing == 1 && !cp.ddp) {
      final (u, c) = cp.universeOf(channel);
      return (u, c - 1);
    }
    return (0, channel - 1);
  }

  return [
    for (final s in cp.slots)
      () {
        final p = s.port - 1;
        final m = s.model;
        final (u, sc) = address(
          m == null ? cp.inputBase + 1 : cp.controllerChannel(s),
        );
        return <String, dynamic>{
          'l': protocolOf(p ~/ 16),
          'p': p,
          'r': 0,
          's': 0,
          'v': 0,
          'u': u,
          'sc': sc,
          'n': m == null ? 0 : s.pixelCount,
          'z': 0,
          'ns': m == null ? 0 : s.nullPixels,
          'ne': 0,
          'g': gammaOf(p),
          'o': m == null ? 0 : falconColorOrder(colorOrders[s.colorOrder]),
          'b': falconBrightness(m == null ? 100 : s.brightness),
          'gp': 1,
          'nm': m == null ? 'Port ${s.port}' : _ascii(m.name),
          'bl': 0,
        };
      }(),
  ];
}

/// V4_EncodeColourOrder.
int falconColorOrder(String order) => math.max(
  0,
  const ['RGB', 'RBG', 'GRB', 'GBR', 'BRG', 'BGR'].indexOf(order),
);

/// V4_ValidBrightness: the steps the Falcon accepts.
int falconBrightness(int b) {
  for (final (above, v) in const [
    (95, 100),
    (85, 90),
    (75, 80),
    (65, 70),
    (55, 60),
    (45, 50),
    (35, 40),
    (25, 30),
    (18, 20),
    (12, 15),
    (7, 10),
  ]) {
    if (b > above) return v;
  }
  return 5;
}

class FalconV4Device extends HttpDevice {
  FalconV4Device(super.ip, {super.client});

  /// One /api call. Returns the reply ("R" 200) or throws.
  Future<Map<String, dynamic>> call(
    String type,
    String method, {
    int batch = 0,
    int expected = 0,
    int index = 0,
    Map<String, dynamic> params = const {},
  }) async {
    final r = await sendJson('PUT', '/api', {
      'T': type,
      'M': method,
      'B': batch,
      'E': expected,
      'I': index,
      'P': params,
    });
    if (r is! Map || _int(r['R']) != 200) {
      throw UploadException('$ip: Falcon refused $type/$method ($r).');
    }
    return r.cast<String, dynamic>();
  }

  /// Merged "ST" status over all batches (B, O, ps, A, ...).
  Future<Map<String, dynamic>> status() async {
    final st = <String, dynamic>{};
    for (var b = 0; b < 8; b++) {
      final r = await call('Q', 'ST', batch: b);
      if (r['P'] is Map) st.addAll((r['P'] as Map).cast<String, dynamic>());
      if (_int(r['F']) == 1) break;
    }
    return st;
  }

  Future<List<Map<String, dynamic>>> strings() async {
    final out = <Map<String, dynamic>>[];
    for (var b = 0; b < 64; b++) {
      final r = await call('Q', 'SP', batch: b);
      final a = r['P'] is Map ? (r['P'] as Map)['A'] : null;
      if (a is List) {
        out.addAll(a.whereType<Map>().map((s) => s.cast<String, dynamic>()));
      }
      if (_int(r['F']) == 1 || a is! List || a.isEmpty) break;
    }
    return out;
  }

  Future<void> configure(
    ControllerPlan cp,
    void Function(String) log, {
    Duration rebootWait = const Duration(seconds: 20),
  }) async {
    final model = cp.controller.model;
    var st = await status();
    final board = model.falconBoardMode ?? _int(st['B']);
    final mode = cp.ddp ? 2 : 0; // V4_CONTROLLERMODE_DDP / _E131_ARTNET
    final ps = cp.inputBase; // start channel - 1
    if (_int(st['B']) != board ||
        _int(st['O']) != mode ||
        _int(st['ps']) != ps) {
      log('Setting ${cp.ddp ? 'DDP' : 'E1.31'} input, ${model.ports} ports…');
      final r = await call(
        'S',
        'BM',
        params: {'B': board, 'O': mode, 'ps': ps},
      );
      if (_int(r['RB']) == 1) {
        log('Controller is rebooting…');
        await Future<void>.delayed(rebootWait);
        st = await _waitForStatus();
      } else {
        st = await status();
      }
    }
    if (!cp.ddp) {
      log('Setting universes ${cp.universeStart}-${cp.universeEnd}…');
      await call(
        'S',
        'IN',
        expected: 1,
        params: {
          'A': [
            {
              'u': cp.universeStart,
              'c': e131UniverseSize,
              'uc': cp.universeCount,
              'p': 0,
            },
          ],
        },
      );
    }
    final existing = await strings();
    final addressing = _int(st['A']);
    final strs = falconV4Strings(cp, addressing, existing);
    log('Sending ${strs.length} ports…');
    for (final (i, s) in strs.indexed) {
      await call(
        'S',
        'SP',
        batch: i,
        expected: strs.length,
        index: i,
        params: {
          'AD': addressing,
          'B': 255, // board mode 255 = leave unchanged
          'ps': -10,
          'A': [s],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<Map<String, dynamic>> _waitForStatus() async {
    for (var i = 0; i < 20; i++) {
      try {
        return await status();
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    throw UploadException('$ip: Falcon did not come back after rebooting.');
  }
}

// ── Genius ──────────────────────────────────────────────────────────────────

/// Experience::EncodeBrightness.
int geniusBrightness(int b) {
  if (b < 30) {
    final i = b + 2;
    return i - i % 5;
  }
  final i = b + 5;
  return i - i % 10;
}

/// Applies [cp] to a Genius /api/config document ([localOutputs] ports).
/// Long-range outputs (after the local ones) are left as they are.
Map<String, dynamic> geniusConfig(
  Map<String, dynamic> config,
  ControllerPlan cp,
  int localOutputs, {
  bool hasEfuses = false,
}) {
  final cfg = jsonDecode(jsonEncode(config)) as Map<String, dynamic>;
  final sys = (cfg['system'] as Map? ?? {}).cast<String, dynamic>();
  sys['friendly_name'] = cp.controller.name;
  sys['auto_chain_all_outputs'] = false;
  if (cp.ddp) {
    sys['operating_mode'] = 'ddp';
    sys['start_channel'] = cp.channelStart + 1;
  } else {
    sys['operating_mode'] = 'e1.31';
    cfg['inputs'] = [
      {
        'start_universe': cp.universeStart,
        'number_of_universes': cp.universeCount,
        'channels_per_universe': e131UniverseSize,
        'start_channel': 1,
      },
    ];
  }
  cfg['system'] = sys;

  final outputs = [...(cfg['outputs'] as List? ?? const [])];
  while (outputs.length < localOutputs) {
    outputs.add(<String, dynamic>{});
  }
  for (var p = 0; p < localOutputs; p++) {
    final s = p < cp.slots.length ? cp.slots[p] : null;
    final m = s?.model;
    outputs[p] = <String, dynamic>{
      'long_range_port_index': null,
      if (hasEfuses) 'power_enabled': true,
      'virtual_strings': [
        if (s != null && m != null)
          {
            'n': m.name,
            'sc': cp.controllerChannel(s),
            'ec': s.pixelCount,
            'b': geniusBrightness(s.brightness),
            'st': colorOrders[s.colorOrder].toLowerCase(),
            if (s.nullPixels > 0) 'sn': s.nullPixels,
          }
        else
          {'sc': 0, 'ec': 0},
      ],
      if (m != null) 'disabled': false,
    };
  }
  cfg['outputs'] = outputs;
  return cfg;
}

class GeniusDevice extends HttpDevice {
  GeniusDevice(super.ip, {super.client});

  Future<void> configure(ControllerPlan cp, void Function(String) log) async {
    final state = await getJson('/api/state');
    final sys = state is Map && state['system'] is Map
        ? (state['system'] as Map).cast<String, dynamic>()
        : throw UploadException(
            '$ip: not a Genius controller (no /api/state).',
          );
    final local = _int(sys['number_of_local_outputs']);
    final usedPorts = cp.slots.where((s) => s.model != null).map((s) => s.port);
    if (usedPorts.any((p) => p > local)) {
      throw UploadException(
        '$ip: this ${sys['controller_model_name'] ?? 'Genius'} has $local '
        'local outputs, but the show uses port ${usedPorts.reduce(math.max)}.',
      );
    }
    final config = await getJson('/api/config');
    if (config is! Map) {
      throw UploadException('$ip: could not read /api/config.');
    }
    log('Sending ${cp.ddp ? 'DDP' : 'E1.31'} input and $local outputs…');
    await sendJson(
      'PUT',
      '/api/config',
      geniusConfig(
        config.cast<String, dynamic>(),
        cp,
        local,
        hasEfuses: sys['has_efuses'] == true,
      ),
    );
  }
}

int _int(Object? v) => switch (v) {
  int i => i,
  num n => n.toInt(),
  String s => int.tryParse(s) ?? 0,
  _ => 0,
};

String _ascii(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E]'), '');

/// Configures [cp]'s controller over the network. Returns false for
/// controllers that can't be configured this way (use the setup sheet).
Future<bool> configureController(
  ControllerPlan cp,
  void Function(String) log, {
  http.Client? client,
}) async {
  final c = cp.controller;
  switch (c.model.autoConfig) {
    case AutoConfig.sbPixel16:
      final d = SbDevice(c.ip, client: client);
      final json = buildControllerNetConfigJson(cp);
      log('Sending port setup…');
      await d.postConfig(json);
      // A config.json on its SD card overrides the saved config at boot, so
      // replace it too. No card is fine.
      try {
        await d.writeFile(
          '/config.json',
          Uint8List.fromList(utf8.encode(json)),
        );
      } on UploadException catch (e) {
        if (!e.message.contains('no SD card')) rethrow;
      }
      log('Rebooting…');
      await d.reboot();
      return true;
    case AutoConfig.falconV4:
      await FalconV4Device(c.ip, client: client).configure(cp, log);
      return true;
    case AutoConfig.genius:
      await GeniusDevice(c.ip, client: client).configure(cp, log);
      return true;
    case AutoConfig.none:
      return false;
  }
}
