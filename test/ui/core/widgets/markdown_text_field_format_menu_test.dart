import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:super_editor/super_editor.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/email_template_variables.dart';
import 'package:admin/ui/core/widgets/markdown_text_field.dart';
import 'package:admin/ui/core/widgets/template_variables/template_variable_chip.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

import '../../../_localization_helper.dart';

/// The toolbar's format menu: the web app's Paragraph, Heading 1-4 and
/// Preformatted (`TipTapEditor.tsx` `formatItems`), as a menu on a pointer
/// device and a bottom sheet on a touch screen.

Future<MarkdownFieldController> _pump(
  WidgetTester tester,
  String value, {
  TemplateVariableScope? scope,
  double width = 480,
  double textScale = 1,
}) async {
  final controller = MarkdownFieldController();
  final toasts = ToastController();
  addTearDown(toasts.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<ToastController>.value(
      value: toasts,
      child: MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: MarkdownTextField(
                    label: 'Terms',
                    showLabel: false,
                    controller: controller,
                    initialValue: value,
                    templateVariables: scope,
                    onChanged: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

/// Promote the reader to the editor with a tap low in the box, which lands
/// the caret in the last block. Pumped frame by frame: a focused editor's
/// caret blinks, so `pumpAndSettle` would never settle.
Future<void> _startEditing(WidgetTester tester) async {
  final host = tester.getRect(
    find.descendant(
      of: find.byType(MarkdownTextField),
      matching: find.byType(CustomScrollView),
    ),
  );
  await tester.tapAt(host.bottomLeft + const Offset(24, -12));
  await tester.pump();
  await tester.pump();
  await tester.pump();
  expect(find.byType(SuperEditor), findsOneWidget);
}

/// The trigger, by the style it shows. The trigger lays every name out (to
/// take the widest), so the visible one is the only one with semantics.
Finder _trigger(String label) => find.ancestor(
  of: find.bySemanticsLabel(label),
  matching: find.byType(TextButton),
);

Future<void> _pick(WidgetTester tester, String from, String style) async {
  await tester.tap(_trigger(from));
  await tester.pump();
  await tester.tap(find.widgetWithText(MenuItemButton, style));
  await tester.pump();
  await tester.pump();
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('each style applies, and a heading picked again is a paragraph', (
    tester,
  ) async {
    final controller = await _pump(tester, '<p>One</p>');
    await _startEditing(tester);

    await _pick(tester, 'Paragraph', 'Heading 2');
    expect(controller.flush(), '<h2>One</h2>');
    // The pick kept the editor: the menu took no focus from it.
    expect(find.byType(SuperEditor), findsOneWidget);

    await _pick(tester, 'Heading 2', 'Heading 2');
    expect(controller.flush(), '<p>One</p>');

    await _pick(tester, 'Paragraph', 'Heading 4');
    expect(controller.flush(), '<h4>One</h4>');

    await _pick(tester, 'Heading 4', 'Preformatted');
    expect(controller.flush(), '<pre><code>One</code></pre>');

    await _pick(tester, 'Preformatted', 'Paragraph');
    expect(controller.flush(), '<p>One</p>');
    expect(tester.takeException(), isNull);
  }, variant: desktop);

  testWidgets('hovering a menu item does not take the focus from the editor', (
    tester,
  ) async {
    // A `MenuItemButton` asks for the focus on hover by default. The editor
    // then blurs, the field drops back to its reader, and the toolbar —
    // menu and all — is gone before the click lands.
    final controller = await _pump(tester, '<p>One</p>');
    await _startEditing(tester);
    await tester.tap(_trigger('Paragraph'));
    await tester.pump();

    final item = find.widgetWithText(MenuItemButton, 'Heading 3');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(
      location: tester.getCenter(item) + const Offset(0, -40),
    );
    await mouse.moveTo(tester.getCenter(item));
    await tester.pump();
    await tester.pump();
    expect(find.byType(SuperEditor), findsOneWidget);
    expect(item, findsOneWidget);

    await tester.tap(item);
    await tester.pump();
    await tester.pump();
    expect(controller.flush(), '<h3>One</h3>');
  }, variant: desktop);

  testWidgets('Esc closes the menu and leaves the editor as it was', (
    tester,
  ) async {
    // The focus stays on the editor while the menu is open, so the anchor's
    // own dismiss shortcut never sees the key.
    final controller = await _pump(tester, '<p>One</p>');
    await _startEditing(tester);
    await tester.tap(_trigger('Paragraph'));
    await tester.pump();
    expect(find.byType(MenuItemButton), findsNWidgets(6));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(find.byType(SuperEditor), findsOneWidget);
    expect(controller.flush(), '<p>One</p>');
  }, variant: desktop);

  testWidgets('Esc closes the menu and nothing behind the field', (
    tester,
  ) async {
    // A HardwareKeyboard handler can't stop a key, so the editor's own
    // keyboard action closes the menu and halts it.
    final controller = MarkdownFieldController();
    final toasts = ToastController();
    addTearDown(toasts.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ToastController>.value(
        value: toasts,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => Dialog(
                      child: SizedBox(
                        width: 480,
                        child: MarkdownTextField(
                          label: 'Terms',
                          showLabel: false,
                          controller: controller,
                          initialValue: '<p>One</p>',
                          onChanged: (_) {},
                        ),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await _startEditing(tester);
    await tester.tap(_trigger('Paragraph'));
    await tester.pump();
    expect(find.byType(MenuItemButton), findsNWidgets(6));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(find.byType(MenuItemButton), findsNothing);
    expect(find.byType(Dialog), findsOneWidget, reason: 'Esc stopped');
  }, variant: desktop);

  testWidgets('⌘⌥2 makes the line a Heading 2, as in the web app', (
    tester,
  ) async {
    final controller = await _pump(tester, '<p>One</p>');
    await _startEditing(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(controller.flush(), '<h2>One</h2>');
  }, variant: desktop);

  testWidgets('Preformatted shows no marks, since it saves none', (
    tester,
  ) async {
    final controller = await _pump(tester, '<p>a <strong>bold</strong> b</p>');
    await _startEditing(tester);
    await _pick(tester, 'Paragraph', 'Preformatted');
    expect(controller.flush(), '<pre><code>a bold b</code></pre>');
    await _pick(tester, 'Preformatted', 'Paragraph');
    // The bold is gone for good, as in the web app's code block.
    expect(controller.flush(), '<p>a bold b</p>');
  }, variant: desktop);

  testWidgets('a list item becomes a plain heading', (tester) async {
    final controller = await _pump(tester, '<ul><li>One</li></ul>');
    await _startEditing(tester);
    // A list item reads as a paragraph: its style is the list.
    await _pick(tester, 'Paragraph', 'Heading 1');
    expect(controller.flush(), '<h1>One</h1>');
  }, variant: desktop);

  testWidgets('Preformatted holds no chips, and leaving it brings them back', (
    tester,
  ) async {
    final controller = await _pump(
      tester,
      r'<p>Pay $amount now</p>',
      scope: TemplateVariableScope.invoice,
    );
    expect(find.byType(TemplateVariableChip), findsOneWidget);
    await _startEditing(tester);

    await _pick(tester, 'Paragraph', 'Preformatted');
    expect(controller.flush(), r'<pre><code>Pay $amount now</code></pre>');
    expect(find.byType(TemplateVariableChip), findsNothing);

    await _pick(tester, 'Preformatted', 'Paragraph');
    expect(controller.flush(), r'<p>Pay $amount now</p>');
    expect(find.byType(TemplateVariableChip), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: desktop);

  testWidgets('on a touch screen the menu is a sheet, and the editor returns', (
    tester,
  ) async {
    // The test platform is Android.
    final controller = await _pump(tester, '<p>One</p>');
    await _startEditing(tester);

    await tester.tap(_trigger('Paragraph'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // The sheet's route took the focus; the field went back to its reader.
    expect(find.byType(SuperEditor), findsNothing);

    await tester.tap(find.widgetWithText(InkWell, 'Heading 1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump();
    expect(controller.flush(), '<h1>One</h1>');
    expect(find.byType(SuperEditor), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow field at large text scrolls its toolbar', (
    tester,
  ) async {
    await _pump(tester, '<p>One</p>', width: 260, textScale: 2);
    await _startEditing(tester);
    expect(tester.takeException(), isNull);
    final scroller = find.ancestor(
      of: _trigger('Paragraph'),
      matching: find.byType(SingleChildScrollView),
    );
    expect(scroller, findsOneWidget);
    // Every toolbar target is a full finger's width on a touch screen.
    for (final button in tester.widgetList<IconButton>(
      find.descendant(of: scroller, matching: find.byType(IconButton)),
    )) {
      expect(button.constraints?.minHeight, InSizes.touchTarget);
    }
  });
}
