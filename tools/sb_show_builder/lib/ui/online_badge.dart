import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/show.dart';
import '../services/device_status.dart';

/// A dot + "Online 12 ms" / "Offline" for the device at [ip], re-checked every
/// [interval] while shown. Nothing for a blank or invalid IP, or in a browser
/// (devices send no CORS headers, so every probe would look offline).
class OnlineBadge extends StatefulWidget {
  const OnlineBadge({
    super.key,
    required this.ip,
    this.sbPixel16 = false,
    this.interval = const Duration(seconds: 5),
  });

  final String ip;
  final bool sbPixel16;
  final Duration interval;

  @override
  State<OnlineBadge> createState() => _OnlineBadgeState();
}

class _OnlineBadgeState extends State<OnlineBadge> {
  DeviceStatus _status = const DeviceStatus.checking();
  Timer? _timer;
  Timer? _debounce;
  int _gen = 0; // drops answers for an IP that has since changed

  bool get _active => !kIsWeb && isValidIpv4(widget.ip);

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(OnlineBadge old) {
    super.didUpdateWidget(old);
    if (old.ip != widget.ip || old.sbPixel16 != widget.sbPixel16) {
      // Wait for typing to settle before probing a new address.
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 600), _restart);
    }
  }

  void _restart() {
    _timer?.cancel();
    _gen++;
    if (!_active) return;
    setState(() => _status = const DeviceStatus.checking());
    _probe();
    _timer = Timer.periodic(widget.interval, (_) => _probe());
  }

  Future<void> _probe() async {
    final gen = _gen;
    final s = await probeDevice(widget.ip, sbPixel16: widget.sbPixel16);
    if (mounted && gen == _gen) setState(() => _status = s);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_active) return const SizedBox.shrink();
    final small = Theme.of(context).textTheme.bodySmall;
    final (color, label) = switch (_status.reach) {
      Reach.checking => (Colors.grey, 'Checking…'),
      Reach.online => (Colors.green, 'Online ${_status.ms} ms'),
      Reach.offline => (Colors.red, 'Offline'),
    };
    return Tooltip(
      message: _status.detail ?? label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 10, color: color),
          const SizedBox(width: 4),
          Text(label, style: small),
        ],
      ),
    );
  }
}
