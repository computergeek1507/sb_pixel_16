import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'discovery.dart';

/// UDP discovery works on desktop and mobile.
const discoverySupported = true;

/// Where to send the request: the limited broadcast, plus the /24 broadcast of
/// each local IPv4 address (Windows sends 255.255.255.255 out of one adapter
/// only).
Future<List<InternetAddress>> broadcastTargets() async {
  final out = <String>{'255.255.255.255'};
  try {
    final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final i in ifaces) {
      for (final a in i.addresses) {
        final b = a.rawAddress;
        if (a.isLoopback || (b[0] == 169 && b[1] == 254)) continue;
        out.add('${b[0]}.${b[1]}.${b[2]}.255');
      }
    }
  } catch (_) {
    // No interface list: the limited broadcast alone.
  }
  return [for (final s in out) InternetAddress(s)];
}

/// Broadcasts a discovery request and collects the answers for [timeout].
/// Asks three times in case a packet is lost. One entry per device (by MAC,
/// or by IP for a device without one), sorted by kind then name.
Future<List<FoundDevice>> discoverDevices({
  Duration timeout = const Duration(seconds: 2),
  List<InternetAddress>? targets,
  int port = sbDiscoveryPort,
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket.broadcastEnabled = true;
  final found = <String, FoundDevice>{};
  final sub = socket.listen((e) {
    if (e != RawSocketEvent.read) return;
    for (var d = socket.receive(); d != null; d = socket.receive()) {
      final dev = parseDiscoveryReply(d.data, d.address.address);
      if (dev != null) found[dev.mac.isEmpty ? dev.ip : dev.mac] = dev;
    }
  });
  final to = targets ?? await broadcastTargets();
  final msg = ascii.encode(sbDiscoveryMagic);
  void ask() {
    for (final t in to) {
      try {
        socket.send(msg, t, port);
      } catch (_) {
        // Unreachable network on one adapter: the others still go out.
      }
    }
  }

  ask();
  final timers = [
    Timer(Duration(milliseconds: timeout.inMilliseconds ~/ 6), ask),
    Timer(Duration(milliseconds: timeout.inMilliseconds ~/ 2), ask),
  ];
  await Future<void>.delayed(timeout);
  for (final t in timers) {
    t.cancel();
  }
  await sub.cancel();
  socket.close();
  return found.values.toList()..sort((a, b) {
    final k = a.kind.index.compareTo(b.kind.index);
    return k != 0 ? k : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}
