import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/controllers.dart';
import '../core/show.dart';
import '../services/discovery.dart';

/// Bumped whenever Discover changes a controller, so the Controllers dialog
/// rebuilds its text fields (they only read their initial value).
final discoverRevision = ValueNotifier<int>(0);

/// The controller in [show] that [d] already is: same MAC, else same IP.
Controller? controllerFor(Show show, FoundDevice d) {
  if (d.mac.isNotEmpty) {
    for (final c in show.controllers) {
      if (normalizeMac(c.mac) == d.mac) return c;
    }
  }
  for (final c in show.controllers) {
    if (c.ip == d.ip && c.mac.isEmpty) return c;
  }
  return null;
}

/// Whether [d] is this show's SB Player: same MAC, else same IP.
bool isShowPlayer(Show show, FoundDevice d) {
  final s = show.settings;
  if (d.mac.isNotEmpty && normalizeMac(s.playerMac) == d.mac) return true;
  return s.playerMac.isEmpty && s.playerIp == d.ip;
}

/// Points [c] at the SB Pixel 16 [d]: its IP and MAC, and the SB Pixel 16 type.
void assignController(Controller c, FoundDevice d) {
  c.ip = d.ip;
  c.mac = d.mac;
  if (d.kind == DeviceKind.sbPixel16) c.modelId = sbPixel16Id;
}

/// Makes [d] the show's SB Player.
void assignPlayer(Show show, FoundDevice d) {
  show.settings.playerIp = d.ip;
  show.settings.playerMac = d.mac;
}

Future<void> showDiscoverDialog(BuildContext context, ShowState state) =>
    showDialog<void>(
      context: context,
      builder: (context) => _DiscoverDialog(state: state),
    );

class _DiscoverDialog extends StatefulWidget {
  const _DiscoverDialog({required this.state});
  final ShowState state;

  @override
  State<_DiscoverDialog> createState() => _DiscoverDialogState();
}

class _DiscoverDialogState extends State<_DiscoverDialog> {
  List<FoundDevice>? _found; // null while scanning
  String? _error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _found = null;
      _error = null;
    });
    try {
      final list = await discoverDevices();
      if (mounted) setState(() => _found = list);
    } catch (e) {
      if (mounted) {
        setState(() {
          _found = const [];
          _error = 'Could not search the network: $e';
        });
      }
    }
  }

  void _apply(VoidCallback f) {
    f();
    discoverRevision.value++;
    widget.state.changed();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: const Text('Discover devices'),
      content: SizedBox(
        width: 640,
        child: found == null
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 16),
                    Text('Searching the network…'),
                  ],
                ),
              )
            : found.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _error ??
                      'No SB Pixel 16 or SB Player answered. Check that it is '
                          'powered and on the same network as this computer '
                          '(discovery does not cross routers), and that its '
                          'firmware has discovery (SB Pixel 16 build 22 or '
                          'later, SB Player build 2 or later).',
                  style: small,
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final d in found) ...[
                      _deviceRow(context, d),
                      const Divider(height: 16),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.refresh),
          label: const Text('Search again'),
          onPressed: found == null ? null : _scan,
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _deviceRow(BuildContext context, FoundDevice d) {
    final show = widget.state.show;
    final small = Theme.of(context).textTheme.bodySmall;
    final details = [
      d.kindLabel,
      d.ip,
      if (d.firmware.isNotEmpty) d.firmware,
      if (d.mac.isNotEmpty) d.mac,
    ].join(' · ');

    String status;
    Widget action;
    if (d.kind == DeviceKind.sbPlayer) {
      final mine = isShowPlayer(show, d);
      final moved = mine && show.settings.playerIp != d.ip;
      status = !mine
          ? ''
          : moved
          ? "This show's SB Player — its IP was ${show.settings.playerIp}"
          : "This show's SB Player";
      action = !mine || moved
          ? OutlinedButton(
              onPressed: () => _apply(() => assignPlayer(show, d)),
              child: Text(moved ? 'Update IP' : 'Use as SB Player'),
            )
          : const Icon(Icons.check_circle, color: Colors.green);
    } else {
      final c = controllerFor(show, d);
      final moved = c != null && c.ip != d.ip;
      status = c == null
          ? ''
          : moved
          ? 'In this show as ${c.name} — its IP was ${c.ip}'
          : 'In this show as ${c.name}';
      action = moved
          ? OutlinedButton(
              onPressed: () => _apply(() => assignController(c, d)),
              child: const Text('Update IP'),
            )
          : c != null
          ? const Icon(Icons.check_circle, color: Colors.green)
          : _useForMenu(d);
    }

    return Row(
      children: [
        Icon(
          d.kind == DeviceKind.sbPlayer
              ? Icons.play_circle_outline
              : Icons.developer_board,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(d.name.isEmpty ? d.ip : d.name),
              Text(details, style: small),
              if (status.isNotEmpty)
                Text(
                  status,
                  style: small?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        action,
      ],
    );
  }

  /// "Use for…": put this SB Pixel 16 on an existing controller or a new one.
  Widget _useForMenu(FoundDevice d) {
    final show = widget.state.show;
    final canAdd = show.controllers.length < maxControllers;
    return PopupMenuButton<Object>(
      tooltip: 'Use this controller in the show',
      onSelected: (v) => _apply(() {
        if (v is Controller) {
          assignController(v, d);
        } else {
          final c = show.addController();
          if (c == null) return;
          if (d.name.isNotEmpty) c.name = d.name;
          assignController(c, d);
          widget.state.viewControllerSet(c);
        }
      }),
      itemBuilder: (_) => [
        for (final c in show.controllers)
          PopupMenuItem(
            value: c,
            child: Text(
              c.ip.isEmpty
                  ? 'Use for ${c.name}'
                  : 'Use for ${c.name} (${c.ip})',
            ),
          ),
        PopupMenuItem(
          value: 'new',
          enabled: canAdd,
          child: Text(
            canAdd
                ? 'Add as a new controller'
                : 'Add as a new controller (the show has $maxControllers)',
          ),
        ),
      ],
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [Text('Use for…'), Icon(Icons.arrow_drop_down)],
        ),
      ),
    );
  }
}
