import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/controllers.dart';
import '../core/show.dart';
import '../services/discovery.dart';
import 'discover_dialog.dart';
import 'online_badge.dart';
import 'setup_sheet_dialog.dart';

/// Add, rename and remove controllers; set each one's type, IP and how the
/// SB Player feeds it (E1.31 or DDP); and the SB Player's own IP.
Future<void> showControllersDialog(BuildContext context, ShowState state) =>
    showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => _ControllersDialog(state: state),
      ),
    );

class _ControllersDialog extends StatelessWidget {
  const _ControllersDialog({required this.state});
  final ShowState state;

  @override
  Widget build(BuildContext context) {
    final show = state.show;
    final plan = state.plan;
    final player = show.settings.target == ExportTarget.player;
    final small = Theme.of(context).textTheme.bodySmall;

    void edit(VoidCallback f) {
      f();
      // Keep every model inside its controller's limits.
      for (final m in show.models) {
        final c = show.controllerOf(m);
        if (m.startPort > c.portCount) m.startPort = 1;
        if (m.endPort > c.portCount || m.pixelsPerPort > c.maxPixelsPerPort) {
          m.fitTo(c);
        }
      }
      state.changed();
    }

    String summary(Controller c) {
      final cp = plan.of(c);
      if (!cp.used) return 'No models';
      final models = show.modelsOn(c).length;
      final ports = cp.slots.where((s) => s.model != null).length;
      final input = !player
          ? ''
          : cp.ddp
          ? ' · DDP from ch ${cp.channelStart + 1}'
          : ' · universe ${cp.universeStart}'
                '${cp.universeCount > 1 ? '-${cp.universeEnd}' : ''}';
      return '$models model(s) · $ports port(s) · ${cp.channels} ch$input';
    }

    return AlertDialog(
      title: const Text('Controllers'),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                player
                    ? 'The SB Player sends each controller its own channels over '
                          'unicast E1.31 or DDP (up to $maxPlayerOutputsPerProtocol '
                          'of each).'
                    : 'An SB Pixel 16 card holds one SB Pixel 16. Choose "Card for '
                          'SB Player" to drive several controllers, or other brands.',
                style: small,
              ),
              if (player) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 220,
                      child: TextFormField(
                        key: ValueKey('playerIp${discoverRevision.value}'),
                        initialValue: show.settings.playerIp,
                        decoration: const InputDecoration(
                          labelText: 'SB Player IP (for Upload to devices)',
                          hintText: '192.168.1.150',
                          isDense: true,
                        ),
                        onChanged: (v) {
                          show.settings.playerIp = v.trim();
                          show.settings.playerMac =
                              ''; // typed: not the found board
                          state.changed();
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    OnlineBadge(ip: show.settings.playerIp, sbPixel16: true),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              for (final c in show.controllers) ...[
                _ControllerRow(
                  controller: c,
                  player: player,
                  summary: summary(c),
                  universeStart: plan.of(c).universeStart,
                  onSheet: player && plan.of(c).used
                      ? () => showSetupSheetDialog(
                          context,
                          cp: plan.of(c),
                          fileName: controllerFileNames(plan)[plan.of(c)]!,
                          sequence: show.settings.fileName,
                        )
                      : null,
                  sheetTip: !player
                      ? 'Setup sheets are for Card for SB Player'
                      : plan.of(c).used
                      ? 'Setup sheet'
                      : 'No models on this controller',
                  needsIp:
                      player &&
                      plan.of(c).used &&
                      !plan.of(c).multicast &&
                      !isValidIpv4(c.ip),
                  edit: edit,
                  onRemove: show.controllers.length > 1
                      ? () => edit(() => show.removeController(c))
                      : null,
                  removeTip: show.controllers.length > 1
                      ? 'Remove (its models move to '
                            '${show.controllers.firstWhere((o) => o != c).name})'
                      : 'A show needs one controller',
                ),
                const Divider(height: 20),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (discoverySupported)
          TextButton.icon(
            icon: const Icon(Icons.wifi_find),
            label: const Text('Discover'),
            onPressed: () => showDiscoverDialog(context, state),
          ),
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Add controller'),
          onPressed: show.controllers.length < maxControllers
              ? () {
                  final c = show.addController();
                  if (c != null) {
                    state.changed();
                    state.viewControllerSet(c);
                  }
                }
              : null,
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _ControllerRow extends StatelessWidget {
  const _ControllerRow({
    required this.controller,
    required this.player,
    required this.summary,
    required this.universeStart,
    required this.onSheet,
    required this.sheetTip,
    required this.needsIp,
    required this.edit,
    required this.onRemove,
    required this.removeTip,
  });
  final Controller controller;
  final bool player, needsIp;
  final String summary, removeTip, sheetTip;
  final VoidCallback? onSheet;

  /// Start universe in the plan: the automatic one when none is set.
  final int universeStart;
  final void Function(VoidCallback) edit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final model = c.model;
    final small = Theme.of(context).textTheme.bodySmall;
    final how = switch (model.autoConfig) {
      AutoConfig.sbPixel16 ||
      AutoConfig.falconV4 ||
      AutoConfig.genius => 'Set up by Upload to devices',
      AutoConfig.none => 'Set up by hand from its setup sheet',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: TextFormField(
                key: ValueKey('name${c.id}#${discoverRevision.value}'),
                initialValue: c.name,
                decoration: InputDecoration(
                  labelText: 'Name',
                  isDense: true,
                  helperText: summary,
                ),
                onChanged: (v) => edit(
                  () => c.name = v.trim().isEmpty ? 'Controller' : v.trim(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 4,
              child: DropdownButtonFormField<String>(
                key: ValueKey('model${c.id}#${discoverRevision.value}'),
                initialValue: model.id,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Type',
                  isDense: true,
                  helperText:
                      '${c.portCount} ports · ${c.maxPixelsPerPort} px/port · $how',
                ),
                items: [
                  for (final m in controllerModels)
                    DropdownMenuItem(value: m.id, child: Text(m.label)),
                ],
                onChanged: (id) => edit(() => c.modelId = id ?? sbPixel16Id),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: TextFormField(
                key: ValueKey('ip${c.id}#${discoverRevision.value}'),
                initialValue: c.ip,
                decoration: InputDecoration(
                  labelText: 'IP address',
                  hintText: '192.168.1.200',
                  isDense: true,
                  helperText: player && c.ipOptional && c.ip.isEmpty
                      ? 'Blank: multicast'
                      : null,
                  errorText: needsIp ? 'Needed' : null,
                  suffixIcon: c.mac.isEmpty
                      ? null
                      : Tooltip(
                          message: 'Found by Discover (MAC ${c.mac})',
                          child: const Icon(Icons.link, size: 16),
                        ),
                ),
                onChanged: (v) {
                  c.ip = v.trim();
                  c.mac =
                      ''; // typed by hand: no longer the board Discover found
                  edit(() {});
                },
              ),
            ),
            SizedBox(
              width: 104,
              child: Padding(
                padding: const EdgeInsets.only(left: 8, top: 14),
                child: OnlineBadge(
                  ip: c.ip,
                  sbPixel16: model.autoConfig == AutoConfig.sbPixel16,
                ),
              ),
            ),
            IconButton(
              tooltip: sheetTip,
              icon: const Icon(Icons.description_outlined),
              onPressed: onSheet,
            ),
            IconButton(
              tooltip: removeTip,
              icon: const Icon(Icons.delete_outline),
              onPressed: onRemove,
            ),
          ],
        ),
        if (player || model.custom) ...[
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              if (player) ...[
                Text('Input  ', style: small),
                SegmentedButton<InputProtocol>(
                  segments: const [
                    ButtonSegment(
                      value: InputProtocol.e131,
                      label: Text('E1.31'),
                    ),
                    ButtonSegment(value: InputProtocol.ddp, label: Text('DDP')),
                  ],
                  selected: {c.protocol},
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                  onSelectionChanged: (v) => edit(() => c.protocol = v.first),
                ),
                const SizedBox(width: 16),
                if (c.protocol == InputProtocol.e131) ...[
                  SizedBox(
                    width: 120,
                    child: TextFormField(
                      key: ValueKey('uni${c.id}'),
                      initialValue: c.universeStart?.toString() ?? '',
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Start universe',
                        hintText: '$universeStart',
                        helperText: c.universeStart == null ? 'Auto' : null,
                        isDense: true,
                      ),
                      onChanged: (v) {
                        final t = v.trim();
                        final n = int.tryParse(t);
                        if (t.isEmpty) {
                          edit(() => c.universeStart = null);
                        } else if (n != null &&
                            n >= 1 &&
                            n <= maxE131Universe) {
                          edit(() => c.universeStart = n);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 110,
                    child: TextFormField(
                      key: ValueKey('unisize${c.id}'),
                      initialValue: '${c.universeSize}',
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Universe size',
                        helperText: '1-512',
                        isDense: true,
                      ),
                      onChanged: (v) {
                        final n = int.tryParse(v.trim());
                        if (n != null && n >= 1 && n <= maxE131UniverseSize) {
                          edit(() => c.universeSize = n);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  Tooltip(
                    message:
                        'Start every port on its own universe, at channel 1. '
                        "The setup sheet lists each port's universes.",
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: c.universePerPort,
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              edit(() => c.universePerPort = v ?? false),
                        ),
                        Text('Universe per port', style: small),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                ],
              ],
              if (model.custom) ...[
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    key: ValueKey('ports${c.id}'),
                    initialValue: '${c.customPorts}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Ports',
                      isDense: true,
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v);
                      if (n != null && n >= 1 && n <= maxCustomPorts) {
                        edit(() => c.customPorts = n);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 120,
                  child: TextFormField(
                    key: ValueKey('px${c.id}'),
                    initialValue: '${c.customMaxPixels}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Max px / port',
                      isDense: true,
                    ),
                    onChanged: (v) {
                      final n = int.tryParse(v);
                      if (n != null && n >= 1 && n <= maxCustomPixels) {
                        edit(() => c.customMaxPixels = n);
                      }
                    },
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}
