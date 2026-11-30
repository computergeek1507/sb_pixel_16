import 'dart:async';

import 'package:flutter/foundation.dart';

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
    notifyListeners();
  }

  /// Adds [m] on the first free ports, staggered so new models don't stack.
  void add(LayoutModel m) {
    final free = show.firstFreePort() ?? 1;
    m.startPort = free;
    if (m.endPort > numPorts) {
      m.portCount = numPorts - free + 1;
      m.autoPixelsPerPort();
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

  void remove(String id) {
    show.models.removeWhere((m) => m.id == id);
    if (selectedId == id) selectedId = null;
    changed();
  }

  void duplicate(LayoutModel m) {
    final copy = LayoutModel.fromJson({
      ...m.toJson(),
      'id': newId(),
      'name': '${m.name} copy',
    });
    add(copy..x = m.x + 40);
  }

  void load(Show s, String name) {
    show = s;
    projectName = name;
    selectedId = null;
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
