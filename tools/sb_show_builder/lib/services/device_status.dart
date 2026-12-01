import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Whether a controller answers on the network.
enum Reach { checking, online, offline }

class DeviceStatus {
  const DeviceStatus(this.reach, {this.ms, this.detail});
  const DeviceStatus.checking() : this(Reach.checking);

  final Reach reach;

  /// Round-trip time of the probe, when online.
  final int? ms;

  /// Extra info for a tooltip, e.g. "Firmware v1.0.0 build 18".
  final String? detail;
}

/// Probes the device at [ip] over HTTP; there's no ICMP ping from Dart (and
/// none at all in a browser). [sbPixel16] (SB Pixel 16 / SB Player) asks
/// /api/status so the result can
/// include the firmware build; any other device counts as online when its web
/// server answers at all, whatever the HTTP status.
Future<DeviceStatus> probeDevice(
  String ip, {
  bool sbPixel16 = false,
  http.Client? client,
  Duration timeout = const Duration(seconds: 2),
}) async {
  final c = client ?? http.Client();
  final clock = Stopwatch()..start();
  try {
    final r = await c
        .get(Uri.http(ip, sbPixel16 ? '/api/status' : '/'))
        .timeout(timeout);
    final ms = clock.elapsedMilliseconds;
    String? detail;
    if (sbPixel16 && r.statusCode == 200) {
      try {
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        if (j['version'] != null) {
          detail = 'Firmware v${j['version']} build ${j['build']}';
        }
      } catch (_) {
        // Online, just no build info.
      }
    }
    return DeviceStatus(Reach.online, ms: ms, detail: detail);
  } catch (_) {
    return DeviceStatus(Reach.offline, detail: 'No answer from $ip');
  } finally {
    if (client == null) c.close();
  }
}
