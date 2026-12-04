import 'dart:convert';

export 'discovery_web.dart' if (dart.library.io) 'discovery_io.dart';

/// Finds SB Pixel 16 controllers and SB Players on the local network.
///
/// Sends the 10 bytes "SBDISCOVER" as a UDP broadcast to [sbDiscoveryPort];
/// every device answers with one JSON datagram (see sb_discovery.h in the
/// firmware). The device's IP is the reply's source address. Not available on
/// the web (browsers can't send UDP).
const sbDiscoveryPort = 48950;
const sbDiscoveryMagic = 'SBDISCOVER';

enum DeviceKind { sbPixel16, sbPlayer, other }

class FoundDevice {
  const FoundDevice({
    required this.ip,
    required this.kind,
    required this.name,
    required this.mac,
    this.version = '',
    this.build = 0,
  });

  final String ip;
  final DeviceKind kind;

  /// Hostname, e.g. "SBPixel16-A1B2"; also `<name>.local` over mDNS.
  final String name;

  /// "AA:BB:CC:DD:EE:FF", upper case: identifies the board when its IP changes.
  final String mac;
  final String version;
  final int build;

  String get kindLabel => switch (kind) {
    DeviceKind.sbPixel16 => 'SB Pixel 16',
    DeviceKind.sbPlayer => 'SB Player',
    DeviceKind.other => 'SB device',
  };

  String get firmware =>
      version.isEmpty ? '' : 'v$version${build > 0 ? ' build $build' : ''}';
}

/// Normalizes a MAC to "AA:BB:CC:DD:EE:FF"; '' if it isn't one.
String normalizeMac(String? mac) {
  final hex = (mac ?? '').replaceAll(RegExp('[^0-9A-Fa-f]'), '').toUpperCase();
  if (hex.length != 12) return '';
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

/// Parses one discovery reply; null if it isn't one.
FoundDevice? parseDiscoveryReply(List<int> data, String fromIp) {
  try {
    final j = jsonDecode(utf8.decode(data));
    if (j is! Map || j['sb'] != 1) return null;
    final type = j['type'];
    return FoundDevice(
      ip: fromIp,
      kind: type == 'sbpixel16'
          ? DeviceKind.sbPixel16
          : type == 'sbplayer'
          ? DeviceKind.sbPlayer
          : DeviceKind.other,
      name: (j['name'] as String? ?? '').trim(),
      mac: normalizeMac(j['mac'] as String?),
      version: (j['version'] as String? ?? '').trim(),
      build: (j['build'] as num? ?? 0).toInt(),
    );
  } catch (_) {
    return null;
  }
}
