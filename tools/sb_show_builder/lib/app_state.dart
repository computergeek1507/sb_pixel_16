import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core/media.dart';
import 'core/show.dart';
import 'io/platform.dart' as io;

class ShowState extends ChangeNotifier {
  static const _autosaveKey = 'autosave.project';

  Show show = Show();
  String? selectedId;
  String projectName = 'Untitled';
  bool dirty = false;

  PortPlan? _plan;
  Timer? _saveTimer;
  String? _viewControllerId;

  /// Controller whose ports the port bar shows, and that new models go on:
  /// the selected model's, otherwise the last one picked.
  Controller get viewController {
    final m = selected;
    if (m != null) return show.controllerOf(m);
    return show.controllers.firstWhere(
      (c) => c.id == _viewControllerId,
      orElse: () => show.controllers.first,
    );
  }

  void viewControllerSet(Controller c) {
    _viewControllerId = c.id;
    final m = selected;
    if (m != null && show.controllerOf(m) != c) selectedId = null;
    notifyListeners();
  }

  PortPlan get plan => _plan ??= planPorts(show);

  LayoutModel? get selected {
    for (final m in show.models) {
      if (m.id == selectedId) return m;
    }
    return null;
  }

  /// Call after any edit to the show.
  void changed() {
    _plan = null;
    dirty = true;
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _autosave);
  }

  void select(String? id) {
    if (selectedId == id) return;
    selectedId = id;
    final m = selected;
    if (m != null) _viewControllerId = show.controllerOf(m).id;
    notifyListeners();
  }

  /// Adds [m] on the first free ports, staggered so new models don't stack.
  /// A new model gets [defaultPixelsPerPort] per port on as many ports as
  /// hold it; with [keepWiring] (a duplicate) its port count and pixels per
  /// port stay as they are, unless they don't fit the controller.
  void add(LayoutModel m, {bool keepWiring = false}) {
    final c = viewController;
    m.controllerId = c.id;
    m.startPort = show.firstFreePort(c) ?? 1;
    if (!keepWiring) {
      m.useDefaultWiring(c);
    } else if (m.endPort > c.portCount ||
        m.pixelsPerPort > c.maxPixelsPerPort) {
      m.portCount = m.portCount.clamp(1, c.portCount - m.startPort + 1);
      m.autoPixelsPerPort(c.maxPixelsPerPort);
    }
    final k = show.models.length % 6;
    m.x = (stageWidth * (0.2 + 0.12 * k)).clamp(
      m.width / 2,
      stageWidth - m.width / 2,
    );
    m.y = stageHeight / 2;
    show.models.add(m);
    selectedId = m.id;
    changed();
  }

  /// Removes model [id]. Returns a function that puts it back where it was
  /// (for an Undo button), or null if there was no such model.
  VoidCallback? remove(String id) {
    final i = show.models.indexWhere((m) => m.id == id);
    if (i < 0) return null;
    final m = show.models.removeAt(i);
    if (selectedId == id) selectedId = null;
    changed();
    final before = show;
    return () {
      if (show != before || show.models.any((e) => e.id == m.id)) return;
      if (!show.controllers.any((c) => c.id == m.controllerId)) {
        m.controllerId = show.controllers.first.id;
      }
      show.models.insert(i.clamp(0, show.models.length), m);
      selectedId = m.id;
      changed();
    };
  }

  // ── copy / paste ───────────────────────────────────────────────────────────

  /// The copied model (as JSON) and its media clip, if it uses one. Kept
  /// across projects, so a model can be copied from one show to another.
  Map<String, dynamic>? _clipModel;
  MediaClip? _clipMedia;
  int _pasteCount = 0;

  bool get canPaste => _clipModel != null;

  void copy(LayoutModel m) {
    _clipModel = m.toJson();
    final id = m.effect.mediaId;
    _clipMedia = id == null ? null : show.media[id];
    _pasteCount = 0;
    notifyListeners();
  }

  /// Copies [m], then removes it. Returns the Undo function from [remove].
  VoidCallback? cut(LayoutModel m) {
    copy(m);
    return remove(m.id);
  }

  /// Adds a copy of the copied model on the controller in view, on free ports,
  /// offset a little more each paste so copies don't stack. Null if nothing
  /// was copied.
  LayoutModel? paste() {
    final j = _clipModel;
    if (j == null) return null;
    final clip = _clipMedia;
    if (clip != null) show.media.putIfAbsent(clip.id, () => clip);
    final name = j['name'] as String? ?? 'Model';
    final taken = show.models.any((e) => e.name == name);
    final copy = LayoutModel.fromJson({
      ...j,
      'id': newId(),
      'name': taken ? '$name copy' : name,
    });
    _pasteCount++;
    final x = (j['x'] as num?)?.toDouble() ?? stageWidth / 2;
    final y = (j['y'] as num?)?.toDouble() ?? stageHeight / 2;
    add(copy, keepWiring: true);
    copy
      ..x = (x + 40.0 * _pasteCount).clamp(
        copy.width / 2,
        stageWidth - copy.width / 2,
      )
      ..y = y.clamp(copy.height / 2, stageHeight - copy.height / 2);
    changed();
    return copy;
  }

  /// Rebuilds the built-in strip or matrix [m] at size [s], in place. It
  /// keeps its port count, and its pixels are spread evenly over those ports;
  /// more ports are added only if they would go over the controller's limit.
  void reshape(LayoutModel m, ShapeSpec s) {
    final i = show.models.indexWhere((e) => e.id == m.id);
    if (i < 0 || m.shape == s) return;
    final r = m.withShape(s)..spreadOverPorts(show.controllerOf(m));
    show.models[i] = r;
    changed();
  }

  void duplicate(LayoutModel m) {
    final copy = LayoutModel.fromJson({
      ...m.toJson(),
      'id': newId(),
      'name': '${m.name} copy',
    });
    add(copy..x = m.x + 40, keepWiring: true);
  }

  void load(Show s, String name) {
    show = s;
    projectName = name;
    selectedId = null;
    _viewControllerId = null;
    _plan = null;
    dirty = false;
    notifyListeners();
    _autosave();
  }

  void markSaved(String name) {
    projectName = name;
    dirty = false;
    notifyListeners();
  }

  Future<void> _autosave() async {
    await io.storeSet(_autosaveKey, show.toProjectJson());
    await io.storeSet('$_autosaveKey.name', projectName);
  }

  /// Reopens the last session's project, if there is one.
  Future<void> restore() async {
    final text = await io.storeGet(_autosaveKey);
    if (text == null) return;
    try {
      show = Show.fromProjectJson(text);
      projectName = await io.storeGet('$_autosaveKey.name') ?? 'Untitled';
      _plan = null;
      notifyListeners();
    } catch (_) {
      // A corrupt autosave just means starting fresh.
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
