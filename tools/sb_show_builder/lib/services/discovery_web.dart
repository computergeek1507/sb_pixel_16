import 'discovery.dart';

/// Browsers can't send UDP: discovery finds nothing on the web.
const discoverySupported = false;

Future<List<FoundDevice>> discoverDevices({
  Duration timeout = const Duration(seconds: 2),
  List<Object>? targets,
  int port = sbDiscoveryPort,
}) async => const [];
