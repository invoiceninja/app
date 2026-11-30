import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/core/utils/undo_chord.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

/// ⌘Z / Ctrl+Z runs the newest toast's Undo — the keyboard's way to an
/// archive's only guard — but never from inside a text field, where it is the
/// field's own undo (docs/keyboard.md).
void main() {
  late ToastController toasts;
  late List<String> ran;
  late FocusNode plain;
  late FocusNode field;
  late TextEditingController text;

  Future<void> pump(WidgetTester tester) async {
    toasts = ToastController();
    ran = [];
    plain = FocusNode();
    field = FocusNode();
    text = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Shortcuts(
          shortcuts: undoChordShortcuts(),
          child: Actions(
            actions: {UndoToastIntent: UndoToastAction(toasts)},
            child: Scaffold(
              body: Column(
                children: [
                  Focus(focusNode: plain, child: const SizedBox(height: 20)),
                  TextField(focusNode: field, controller: text),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void archiveToast() => toasts.show(
    variant: NotifyVariant.success,
    message: 'Archived client',
    action: NotifyAction('Undo', () => ran.add('undo'), undo: true),
  );

  Future<void> pressChord(WidgetTester tester) async {
    final primary = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(primary);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(primary);
    await tester.pump();
  }

  void dispose() {
    toasts.dispose();
    plain.dispose();
    field.dispose();
    text.dispose();
  }

  testWidgets('outside a text field it runs the Undo and closes the toast', (
    tester,
  ) async {
    await pump(tester);
    archiveToast();
    plain.requestFocus();
    await tester.pump();

    await pressChord(tester);

    expect(ran, ['undo']);
    expect(toasts.toasts, isEmpty);
    dispose();
  });

  testWidgets('inside a text field it leaves the Undo alone', (tester) async {
    await pump(tester);
    archiveToast();
    field.requestFocus();
    await tester.pump();

    await pressChord(tester);

    expect(ran, isEmpty);
    expect(toasts.toasts, hasLength(1));
    toasts.clearAll();
    dispose();
  });

  testWidgets('with no Undo showing it does nothing', (tester) async {
    await pump(tester);
    toasts.show(
      variant: NotifyVariant.error,
      message: 'Could not save',
      action: NotifyAction('View', () => ran.add('view')),
    );
    plain.requestFocus();
    await tester.pump();

    await pressChord(tester);

    expect(ran, isEmpty);
    toasts.clearAll();
    dispose();
  });
}
