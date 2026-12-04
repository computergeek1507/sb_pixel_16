import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/build_info.dart';
import '../core/effects.dart';
import '../core/render.dart';
import '../core/setup_sheet.dart';
import '../core/show.dart';
import '../io/platform.dart' as io;
import '../services/xmodel_importer.dart';
import 'controllers_dialog.dart';
import 'model_actions.dart';
import 'upload_dialog.dart';
import 'layout_canvas.dart';
import 'model_panel.dart';
import 'schedule_dialog.dart';
import 'shapes_dialog.dart';
import 'vendor_browser.dart';

const _projectType = XTypeGroup(
  label: 'SB Show project',
  extensions: ['sbshow', 'json'],
);
const _xmodelType = XTypeGroup(
  label: 'xLights model',
  extensions: ['xmodel', 'xml'],
);
const _zipType = XTypeGroup(label: 'ZIP archive', extensions: ['zip']);

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});
  final ShowState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  ShowState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_rebuild);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    state.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  /// Delete, copy/cut/paste and duplicate for the selected model, from
  /// anywhere in the window (see handleLayoutKey).
  bool _onKey(KeyEvent e) => mounted && handleLayoutKey(context, state, e);

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _alert(String title, String body) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Text(body)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  Future<bool> _confirmDiscard() async {
    if (!state.dirty || state.show.models.isEmpty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard changes?'),
        content: Text('"${state.projectName}" has unsaved changes.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  // ── models ─────────────────────────────────────────────────────────────────

  Future<void> _addFromVendor() async {
    final m = await Navigator.of(context).push<LayoutModel>(
      MaterialPageRoute(builder: (_) => const VendorBrowserPage()),
    );
    if (m != null) state.add(m);
  }

  Future<void> _importXmodel() async {
    final files = await openFiles(acceptedTypeGroups: [_xmodelType]);
    for (final f in files) {
      try {
        final wired = importXModel(await f.readAsString());
        state.add(LayoutModel.fromWired(wired, source: 'File: ${f.name}'));
      } catch (e) {
        if (mounted) await _alert('Could not import ${f.name}', '$e');
      }
    }
  }

  Future<void> _addShape() async {
    final m = await addShapeDialog(context);
    if (m != null) state.add(m);
  }

  // ── project ────────────────────────────────────────────────────────────────

  Future<void> _newProject() async {
    if (!await _confirmDiscard()) return;
    state.load(Show(), 'Untitled');
  }

  Future<void> _openProject() async {
    if (!await _confirmDiscard()) return;
    final f = await openFile(acceptedTypeGroups: [_projectType]);
    if (f == null) return;
    try {
      final show = Show.fromProjectJson(await f.readAsString());
      state.load(show, f.name.replaceAll(RegExp(r'\.(sbshow|json)$'), ''));
    } catch (e) {
      if (mounted) await _alert('Could not open ${f.name}', '$e');
    }
  }

  Future<void> _saveProject() async {
    final name = state.projectName == 'Untitled'
        ? state.show.settings.fileName
        : state.projectName;
    final bytes = Uint8List.fromList(utf8.encode(state.show.toProjectJson()));
    final path = await io.saveBytes('$name.sbshow', bytes, _projectType);
    if (path == null) return;
    final base = path
        .split(RegExp(r'[\\/]'))
        .last
        .replaceAll(RegExp(r'\.sbshow$'), '');
    state.markSaved(base);
    _snack('Project saved: $path');
  }

  // ── export ─────────────────────────────────────────────────────────────────

  bool _checkPlan(PortPlan plan) {
    if (plan.ok) return true;
    _alert(
      'Fix these before exporting',
      plan.errors.map((e) => '• $e').join('\n'),
    );
    return false;
  }

  /// Renders the sequence with a progress dialog. Null if cancelled.
  Future<Map<String, Uint8List>?> _renderCard(PortPlan plan) async {
    final progress = ValueNotifier<double>(0);
    var cancelled = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Rendering sequence'),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, v, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: v),
              const SizedBox(height: 8),
              Text('${(v * 100).round()}%'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => cancelled = true,
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    try {
      final fseq = await renderFseq(
        state.show,
        plan,
        onProgress: (d, t) => progress.value = d / t,
        cancelled: () => cancelled,
      );
      final st = state.show.settings;
      final name = st.fileName;
      Uint8List text(String s) => Uint8List.fromList(utf8.encode(s));
      return {
        if (st.target == ExportTarget.pixel16)
          'config.json': text(buildConfigJson(plan, st.schedule))
        else ...{
          'outputs.json': text(buildPlayerOutputsJson(plan)),
          'playlists/$name.json': text(buildPlayerPlaylistJson(name)),
          'schedule.json': text(buildPlayerScheduleJson(name, st.schedule)),
          for (final MapEntry(key: cp, value: path) in controllerConfigPaths(
            plan,
          ).entries)
            path: text(buildControllerNetConfigJson(cp)),
          for (final MapEntry(key: cp, value: path) in setupSheetPaths(
            plan,
          ).entries)
            path: text(buildSetupSheet(cp, sequence: name)),
        },
        'sequences/$name.fseq': fseq,
        '$name.sbshow': text(state.show.toProjectJson()),
      };
    } on ExportCancelled {
      return null;
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      progress.dispose();
    }
  }

  String _warningsText(PortPlan plan) => plan.warnings.isEmpty
      ? ''
      : '\n\nWarnings:\n${plan.warnings.map((w) => '• $w').join('\n')}';

  String _doneText(PortPlan plan, String where) {
    final st = state.show.settings;
    final mb = (plan.channels * st.frames / (1 << 20)).toStringAsFixed(1);
    if (st.target == ExportTarget.player) {
      final paths = controllerConfigPaths(plan);
      final sheets = setupSheetPaths(plan);
      String unis(ControllerPlan cp) => cp.universeCount > 1
          ? 'universes ${cp.universeStart}-${cp.universeEnd}'
          : 'universe ${cp.universeStart}';
      return '$where\n\n'
          '  outputs.json  (one unicast E1.31 or DDP output per controller)\n'
          '  playlists/${st.fileName}.json  (repeats forever)\n'
          '  schedule.json  (${st.schedule.enabled ? 'plays it ${st.schedule.summary}' : 'starts that playlist at power-on'})\n'
          '  sequences/${st.fileName}.fseq  (${st.frames} frames, ${plan.channels} channels, $mb MB)\n'
          '${paths.values.map((p) => '  $p\n').join()}'
          '${sheets.values.map((p) => '  $p  (settings to enter by hand)\n').join()}'
          '  ${st.fileName}.sbshow  (this project, so you can reopen it later)\n\n'
          '1. Set up each controller. "Upload to devices…" does this for SB Pixel 16, '
          'Falcon V4/V5 and Genius. You can also copy an SB Pixel 16\'s config.json to '
          'the root of its own SD card and power it up. For any other controller, '
          'enter the settings from its setup sheet in its web page:\n'
          '${plan.used.map((cp) => '     ${cp.controller.name} (${cp.controller.model.label}, ${cp.multicast ? 'multicast' : cp.controller.ip}):${cp.ddp ? 'DDP from channel ${cp.channelStart + 1}' : 'E1.31 ${unis(cp)}'}\n').join()}'
          '2. Put this card in the SB Player and power it up. It imports outputs.json, '
          'then plays ${st.fileName}.fseq ${st.schedule.enabled ? '(${st.schedule.summary})' : 'in a loop'}, '
          'sending each controller its channels.\n\n'
          'schedule.json replaces any schedule already on the card.'
          '${st.schedule.enabled ? ' Set the player\'s time zone on its Config page ("Upload to devices" does it for you).' : ''}'
          '${_warningsText(plan)}';
    }
    return '$where\n\n'
        '  config.json\n'
        '  sequences/${st.fileName}.fseq  (${st.frames} frames, ${plan.channels} channels, $mb MB)\n'
        '  ${st.fileName}.sbshow  (this project, so you can reopen it later)\n\n'
        'Put the card in the SB Pixel 16 and power it up. It reads config.json, switches '
        'its input to FSEQ, reboots once if the port pixel counts changed, then plays '
        '${st.fileName}.fseq ${st.schedule.enabled ? 'on its schedule (${st.schedule.summary})' : 'in a loop forever'}.\n\n'
        'config.json is read on every boot, so remove it from the card to go back to '
        'E1.31/DDP. The network settings are not touched.'
        '${_warningsText(plan)}';
  }

  Future<void> _exportToCard() async {
    final plan = state.plan;
    if (!_checkPlan(plan)) return;
    final card = await io.pickCardFolder();
    if (card == null) return;

    final keep = '${state.show.settings.fileName}.fseq';
    var delete = <String>[];
    // The SB Player plays only its playlist, so other sequences don't matter.
    final others = state.show.settings.target == ExportTarget.player
        ? const <String>[]
        : await card.otherSequences(keep);
    if (others.isNotEmpty && mounted) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Other sequences on this card'),
          content: Text(
            'The controller plays every .fseq in /sequences in turn, so these would play too:\n\n'
            '${others.map((o) => '• $o').join('\n')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'keep'),
              child: const Text('Keep them'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'delete'),
              child: const Text('Delete them'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      if (choice == 'delete') delete = others;
    }
    if (!mounted) return;
    final files = await _renderCard(plan);
    if (files == null) return;
    try {
      await card.write(files, delete: delete);
    } catch (e) {
      if (mounted) await _alert('Writing the card failed', '$e');
      return;
    }
    if (mounted) {
      await _alert(
        'SD card ready',
        _doneText(plan, 'Written to ${card.label}:'),
      );
    }
  }

  Future<void> _uploadToDevices() async {
    final plan = state.plan;
    if (!_checkPlan(plan)) return;
    final problem = uploadProblem(state.show, plan);
    if (problem != null) {
      await _alert("Can't upload yet", problem);
      return;
    }
    final files = await _renderCard(plan);
    if (files == null || !mounted) return;
    await showUploadDialog(context, show: state.show, plan: plan, files: files);
  }

  Future<void> _exportZip() async {
    final plan = state.plan;
    if (!_checkPlan(plan)) return;
    final files = await _renderCard(plan);
    if (files == null) return;
    final archive = Archive();
    for (final MapEntry(:key, :value) in files.entries) {
      archive.addFile(ArchiveFile.bytes(key, value));
    }
    final zip = ZipEncoder().encodeBytes(archive);
    final path = await io.saveBytes(
      '${state.show.settings.fileName}_'
      '${state.show.settings.target == ExportTarget.player ? 'sbplayer' : 'sdcard'}.zip',
      zip,
      _zipType,
    );
    if (path != null && mounted) {
      await _alert(
        'ZIP saved',
        _doneText(plan, 'Saved $path. Unzip it to the root of the SD card:'),
      );
    }
  }

  void _about() => showAboutDialog(
    context: context,
    applicationName: appName,
    applicationVersion: buildLabel,
    applicationIcon: Image.asset('assets/icon/icon.png', width: 56, height: 56),
    children: [
      SelectableText(
        [
          'Branch/tag: ${buildRef.isEmpty ? 'local build' : buildRef}',
          'Commit: ${gitSha.isEmpty ? 'not recorded (local build)' : gitSha}',
          if (buildDate.isNotEmpty) 'Built: $buildDate (UTC)',
          ?commitUrl,
          '',
          'Builds looping SD-card shows for the SB Pixel 16.',
          repoUrl,
        ].join('\n'),
      ),
    ],
  );

  // ── build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final sel = state.selected;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'SB Show Builder · ${state.projectName}${state.dirty ? ' *' : ''}',
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.info_outline, size: 18),
            label: Text(
              buildLabel,
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            style: TextButton.styleFrom(foregroundColor: Colors.white54),
            onPressed: _about,
          ),
          IconButton(
            tooltip: 'New project',
            icon: const Icon(Icons.note_add_outlined),
            onPressed: _newProject,
          ),
          IconButton(
            tooltip: 'Open project…',
            icon: const Icon(Icons.folder_open),
            onPressed: _openProject,
          ),
          IconButton(
            tooltip: 'Save project…',
            icon: const Icon(Icons.save_outlined),
            onPressed: _saveProject,
          ),
          const VerticalDivider(width: 24, indent: 12, endIndent: 12),
          if (io.canWriteFolder)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                icon: const Icon(Icons.sd_card),
                label: const Text('Write to SD card…'),
                onPressed: _exportToCard,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child:
                (io.canWriteFolder ? OutlinedButton.icon : FilledButton.icon)(
                  icon: const Icon(Icons.archive_outlined),
                  label: const Text('Save as ZIP…'),
                  onPressed: _exportZip,
                ),
          ),
          // Devices send no CORS headers, so a browser can't talk to them.
          if (!kIsWeb)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: OutlinedButton.icon(
                icon: const Icon(Icons.wifi_tethering),
                label: const Text('Upload to devices…'),
                onPressed: _uploadToDevices,
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 260, child: _modelList()),
                const VerticalDivider(width: 1),
                Expanded(child: LayoutCanvas(state: state)),
                const VerticalDivider(width: 1),
                SizedBox(
                  width: 330,
                  child: sel == null
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'Select a model to set its ports and effect.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : ModelPanel(state: state, model: sel),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          _bottomBar(),
        ],
      ),
    );
  }

  Widget _modelList() {
    final models = state.show.models;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.storefront),
                label: const Text('Vendor catalog…'),
                onPressed: _addFromVendor,
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('Import .xmodel file…'),
                onPressed: _importXmodel,
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                icon: const Icon(Icons.linear_scale),
                label: const Text('Strip / matrix…'),
                onPressed: _addShape,
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: models.isEmpty
              ? const Center(
                  child: Text(
                    'No models yet',
                    style: TextStyle(color: Colors.white38),
                  ),
                )
              : ListView(
                  children: [
                    for (final m in models)
                      ListTile(
                        dense: true,
                        selected: m.id == state.selectedId,
                        leading: CircleAvatar(
                          radius: 14,
                          backgroundColor: _modelColor(models.indexOf(m)),
                          child: Text(
                            '${m.startPort}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.black,
                            ),
                          ),
                        ),
                        title: Text(
                          m.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${state.show.controllers.length > 1 ? '${state.show.controllerOf(m).name} · ' : ''}'
                          '${m.portCount == 1 ? 'Port ${m.startPort}' : 'Ports ${m.startPort}-${m.endPort}'}'
                          ' · ${m.nodeCount} px · ${effectById(m.effect.effect).name}',
                        ),
                        onTap: () => state.select(m.id),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _bottomBar() {
    final plan = state.plan;
    final st = state.show.settings;
    final models = state.show.models;
    final controllers = state.show.controllers;
    final viewing = state.viewController;
    final viewPlan = plan.of(viewing);
    final issues = [
      for (final e in plan.errors) (e, Colors.redAccent),
      for (final w in plan.warnings) (w, Colors.orangeAccent),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (controllers.length > 1) ...[
                DropdownButton<Controller>(
                  key: const ValueKey('viewController'),
                  value: viewing,
                  isDense: true,
                  items: [
                    for (final c in controllers)
                      DropdownMenuItem(value: c, child: Text(c.name)),
                  ],
                  onChanged: (c) {
                    if (c != null) state.viewControllerSet(c);
                  },
                ),
                const SizedBox(width: 8),
              ],
              const Text('Ports  '),
              for (final s in viewPlan.slots)
                Expanded(
                  child: Tooltip(
                    message: s.model == null
                        ? 'Port ${s.port}: unused (dark)'
                        : 'Port ${s.port}: ${s.model!.name}\n${s.pixelCount} px · start ch ${viewPlan.controllerChannel(s)}'
                              ' · ${colorOrders[s.colorOrder]} · ${s.brightness}%',
                    child: InkWell(
                      onTap: s.model == null
                          ? null
                          : () => state.select(s.model!.id),
                      child: Container(
                        height: 30,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: s.model == null
                              ? Colors.white10
                              : _modelColor(models.indexOf(s.model!)),
                          borderRadius: BorderRadius.circular(4),
                          border:
                              s.model != null && s.model!.id == state.selectedId
                              ? Border.all(color: Colors.white, width: 2)
                              : null,
                        ),
                        child: Text(
                          viewPlan.slots.length > 32
                              ? ''
                              : s.model == null
                              ? '${s.port}'
                              : '${s.port}\n${s.pixelCount}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            height: 1.1,
                            color: s.model == null
                                ? Colors.white38
                                : Colors.black,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              DropdownButton<ExportTarget>(
                key: const ValueKey('target'),
                value: st.target,
                items: const [
                  DropdownMenuItem(
                    value: ExportTarget.pixel16,
                    child: Text('Card for SB Pixel 16'),
                  ),
                  DropdownMenuItem(
                    value: ExportTarget.player,
                    child: Text('Card for SB Player'),
                  ),
                ],
                onChanged: (v) {
                  st.target = v ?? ExportTarget.pixel16;
                  state.changed();
                },
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                icon: const Icon(Icons.router_outlined, size: 18),
                label: Text(
                  controllers.length == 1
                      ? 'Controllers…'
                      : '${controllers.length} controllers…',
                ),
                onPressed: () => showControllersDialog(context, state),
              ),
              TextButton.icon(
                key: const ValueKey('scheduleBtn'),
                icon: const Icon(Icons.schedule, size: 18),
                label: Text(st.schedule.summary),
                onPressed: () => showScheduleDialog(context, state),
              ),
              const SizedBox(width: 16),
              const Text('Loop length '),
              SizedBox(
                width: 70,
                child: IntField(
                  key: const ValueKey('seconds'),
                  label: 'seconds',
                  value: st.seconds,
                  min: 1,
                  max: 600,
                  onChanged: (v) {
                    st.seconds = v;
                    state.changed();
                  },
                ),
              ),
              const SizedBox(width: 16),
              DropdownButton<int>(
                value: st.stepMs,
                items: const [
                  DropdownMenuItem(value: 25, child: Text('40 fps (25 ms)')),
                  DropdownMenuItem(value: 50, child: Text('20 fps (50 ms)')),
                ],
                onChanged: (v) {
                  st.stepMs = v ?? 25;
                  state.changed();
                },
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 170,
                child: TextFormField(
                  key: ValueKey('fname${state.projectName}'),
                  initialValue: st.fileName,
                  maxLength: maxSequenceName,
                  decoration: const InputDecoration(
                    labelText: 'Sequence name',
                    counterText: '',
                    suffixText: '.fseq',
                    isDense: true,
                  ),
                  onChanged: (v) {
                    st.fileName = safeFileName(v);
                    state.changed();
                  },
                ),
              ),
              const SizedBox(width: 16),
              Text(
                '${plan.channels} ch · ${st.frames} frames · '
                '${(plan.channels * st.frames / (1 << 20)).toStringAsFixed(1)} MB',
                style: const TextStyle(color: Colors.white60),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: issues.isEmpty
                    ? const Text(
                        'Ready to export',
                        style: TextStyle(color: Colors.greenAccent),
                      )
                    : Tooltip(
                        message: issues.map((i) => i.$1).join('\n'),
                        child: Text(
                          issues.length == 1
                              ? issues.first.$1
                              : '${issues.first.$1}  (+${issues.length - 1} more)',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: issues.first.$2),
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Color _modelColor(int i) =>
    HSVColor.fromAHSV(1, (i * 67.0) % 360, 0.55, 0.95).toColor();
