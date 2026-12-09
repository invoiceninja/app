import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/ui/core/utils/text_input_focus.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

/// ⌘Z / Ctrl+Z outside a text field: run the newest showing toast's Undo
/// (docs/keyboard.md § ⌘Z runs the newest toast's Undo outside a text field).
class UndoToastIntent extends Intent {
  const UndoToastIntent();
}

/// ⌘Z on Apple platforms, Ctrl+Z elsewhere — one modifier each, as the find
/// chord. Build once per surface (a `late final` field), never in `build`: a
/// new `SingleActivator` has no `==`.
Map<ShortcutActivator, Intent> undoChordShortcuts() {
  final apple =
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;
  return <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.keyZ, meta: apple, control: !apple):
        const UndoToastIntent(),
  };
}

/// Runs [ToastController.runNewestUndo]. Enabled — and so consuming the key —
/// only while there is an Undo ([ToastController.availableUndo]), no text field has focus (there ⌘Z is the
/// field's own undo) and the `G` leader is not armed. Otherwise the chord
/// passes on: to a text field, to a surface below that binds its own undo
/// (the invoice designer), or to the platform menu.
class UndoToastAction extends Action<UndoToastIntent> {
  UndoToastAction(this.toasts);

  final ToastController toasts;

  bool get _active =>
      !leaderModeArmed && !isTextInputFocused() && toasts.availableUndo != null;

  @override
  bool isEnabled(UndoToastIntent intent) => _active;

  @override
  bool consumesKey(UndoToastIntent intent) => _active;

  @override
  Object? invoke(UndoToastIntent intent) => toasts.runNewestUndo();
}
