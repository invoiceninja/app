// `SearchableDropdownField.quietAutofocus`: a create form's first picker takes
// the caret on its own (invoiceninja/app#250) but leaves its list closed until
// the user types or clicks, and never takes the caret from a field that
// already has it. `docs/create-form-focus.md`.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';

import '../../../_localization_helper.dart';

const _items = ['Apple', 'Apricot', 'Banana', 'Cherry'];

Future<void> _pump(WidgetTester tester, {bool otherFocused = false}) async {
  if (otherFocused) {
    // The other field has the caret before the picker mounts — a dialog's
    // field, the command palette, the assistant's composer.
    await tester.pumpWidget(_host(otherFocused: true, picker: false));
    await tester.pumpAndSettle();
  }
  await tester.pumpWidget(_host(otherFocused: otherFocused, picker: true));
  await tester.pumpAndSettle();
}

Widget _host({required bool otherFocused, required bool picker}) => MaterialApp(
  theme: buildInTheme(InTheme.light),
  localizationsDelegates: kTestLocalizationsDelegates,
  supportedLocales: kTestSupportedLocales,
  home: Scaffold(
    body: Column(
      children: [
        if (otherFocused)
          const TextField(key: ValueKey('other'), autofocus: true),
        if (picker)
          SizedBox(
            width: 360,
            child: SearchableDropdownField<String>(
              label: 'Fruit',
              items: _items,
              initialValue: null,
              displayString: (s) => s,
              idOf: (s) => s,
              quietAutofocus: true,
              onChanged: (_) {},
            ),
          ),
      ],
    ),
  ),
);

EditableText _field(WidgetTester tester) => tester.widget<EditableText>(
  find.descendant(
    of: find.byType(SearchableDropdownField<String>),
    matching: find.byType(EditableText),
  ),
);

void main() {
  testWidgets('takes the caret with its list closed; typing searches', (
    tester,
  ) async {
    await _pump(tester);
    expect(_field(tester).focusNode.hasFocus, isTrue);
    expect(find.text('Banana'), findsNothing);

    await tester.enterText(find.byType(EditableText), 'ban');
    await tester.pumpAndSettle();
    expect(find.text('Banana'), findsOneWidget);

    // Esc closes the list and keeps the caret, as for any picker.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Banana'), findsNothing);
    expect(_field(tester).focusNode.hasFocus, isTrue);
  });

  testWidgets('a click opens the whole list', (tester) async {
    await _pump(tester);
    await tester.tap(find.byType(EditableText));
    await tester.pumpAndSettle();
    expect(find.text('Banana'), findsOneWidget);
  });

  testWidgets('the next focus the user gives it opens the list as usual', (
    tester,
  ) async {
    await _pump(tester);
    _field(tester).focusNode.unfocus();
    await tester.pumpAndSettle();
    _field(tester).focusNode.requestFocus();
    await tester.pumpAndSettle();
    expect(find.text('Banana'), findsOneWidget);
  });

  testWidgets('never takes the caret from a field that has it', (tester) async {
    await _pump(tester, otherFocused: true);
    expect(_field(tester).focusNode.hasFocus, isFalse);
    final other = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('other')),
        matching: find.byType(EditableText),
      ),
    );
    expect(other.focusNode.hasFocus, isTrue);
  });
}
