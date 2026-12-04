import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/show.dart';

/// Removes [m] (or cuts it to the clipboard, with [cut]) and shows a snackbar
/// with Undo.
void removeModelWithUndo(
  BuildContext context,
  ShowState state,
  LayoutModel m, {
  bool cut = false,
}) {
  final name = m.name;
  final undo = cut ? state.cut(m) : state.remove(m.id);
  if (undo == null) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(cut ? 'Cut $name' : 'Removed $name'),
      action: SnackBarAction(label: 'Undo', onPressed: undo),
    ),
  );
}

/// Layout keyboard shortcuts:
/// - Delete / Backspace: remove the selected model (with Undo)
/// - Ctrl+C / Ctrl+X / Ctrl+V (Cmd on macOS): copy, cut, paste a model
/// - Ctrl+D: duplicate the selected model
/// - Escape: clear the selection
///
/// Ignored while typing in a text field or when a dialog is open.
/// Returns true if the key was handled.
bool handleLayoutKey(BuildContext context, ShowState state, KeyEvent e) {
  if (e is! KeyDownEvent && e is! KeyRepeatEvent) return false;
  if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false; // dialog open
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus != null &&
      (focus.widget is EditableText ||
          focus.findAncestorStateOfType<EditableTextState>() != null)) {
    return false; // typing: Delete and Ctrl+C/V belong to the text field
  }

  final keys = HardwareKeyboard.instance;
  final mod = keys.isControlPressed || keys.isMetaPressed;
  final k = e.logicalKey;
  final sel = state.selected;

  if (!mod) {
    if ((k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) &&
        sel != null) {
      removeModelWithUndo(context, state, sel);
      return true;
    }
    if (k == LogicalKeyboardKey.escape && sel != null) {
      state.select(null);
      return true;
    }
    return false;
  }
  if (e is KeyRepeatEvent) return false; // one copy/paste per press
  if (k == LogicalKeyboardKey.keyC && sel != null) {
    state.copy(sel);
    _toast(context, 'Copied ${sel.name}');
    return true;
  }
  if (k == LogicalKeyboardKey.keyX && sel != null) {
    removeModelWithUndo(context, state, sel, cut: true);
    return true;
  }
  if (k == LogicalKeyboardKey.keyV && state.canPaste) {
    state.paste();
    return true;
  }
  if (k == LogicalKeyboardKey.keyD && sel != null) {
    state.duplicate(sel);
    return true;
  }
  return false;
}

void _toast(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(content: Text(text), duration: const Duration(seconds: 1)),
  );
}
