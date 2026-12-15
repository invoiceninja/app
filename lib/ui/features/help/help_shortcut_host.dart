import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/shortcuts/keyboard_shortcuts_controller.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/ui/features/help/open_help.dart';

/// The Mac's Help menu → "Invoice Ninja Help" (`MainFlutterWindow.swift`).
const MethodChannel kHelpMenuChannel = MethodChannel('invoice_ninja/help');

class OpenHelpIntent extends Intent {
  const OpenHelpIntent();
}

/// F1 (or the user's rebind) and the Mac's Help menu, above the router.
///
/// Mounted around the router's Navigator in `main.dart`, so the key reaches
/// it from inside a dialog on the root navigator too, which the shell's
/// `Shortcuts` never see (dispatch walks up from the focused node). Help then
/// opens for what has the keyboard: the dialog it is in
/// (`HelpDialogScope`), else the screen.
class HelpShortcutHost extends StatefulWidget {
  const HelpShortcutHost({
    super.key,
    required this.shortcuts,
    required this.contextOf,
    required this.child,
  });

  final KeyboardShortcutsController shortcuts;

  /// A context inside the router's Navigator, for when nothing has focus
  /// (the Help menu).
  final BuildContext? Function() contextOf;

  final Widget child;

  @override
  State<HelpShortcutHost> createState() => _HelpShortcutHostState();
}

class _HelpShortcutHostState extends State<HelpShortcutHost> {
  static const _intents = <String, Intent>{
    ShortcutActionIds.openHelp: OpenHelpIntent(),
  };

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      kHelpMenuChannel.setMethodCallHandler((call) async {
        if (call.method == 'open') _open(fromMenu: true);
        return null;
      });
    }
  }

  @override
  void dispose() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      kHelpMenuChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  void _open({bool fromMenu = false}) {
    // What has the keyboard says where the user is: a field in a dialog
    // names the dialog. The menu has no focus of its own to go by.
    final focused = fromMenu
        ? null
        : FocusManager.instance.primaryFocus?.context;
    final context = focused != null && focused.mounted
        ? focused
        : widget.contextOf();
    if (context == null || !context.mounted) return;
    unawaited(openHelp(context));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.shortcuts,
    builder: (context, child) => Shortcuts(
      shortcuts: widget.shortcuts.activatorsFor(ShortcutScope.global, _intents),
      child: child!,
    ),
    child: Actions(
      actions: <Type, Action<Intent>>{
        OpenHelpIntent: CallbackAction<OpenHelpIntent>(
          onInvoke: (_) {
            _open();
            return null;
          },
        ),
      },
      child: widget.child,
    ),
  );
}
