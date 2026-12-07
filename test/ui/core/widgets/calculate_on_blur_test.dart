import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';

import '../../../_localization_helper.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required bool numeric,
    required ValueChanged<String> onChanged,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: Column(
            children: [
              EntityEditField(
                label: 'Amount',
                initial: '',
                numeric: numeric,
                onChanged: onChanged,
              ),
              const TextField(key: ValueKey('next')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<String> typeAndLeave(WidgetTester tester, String text) async {
    final field = find.byType(TextField).first;
    await tester.tap(field);
    await tester.enterText(field, text);
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, text);
    await tester.tap(find.byKey(const ValueKey('next')));
    await tester.pump();
    return tester.widget<TextField>(field).controller!.text;
  }

  testWidgets('an amount field shows what a sum came to once left', (
    tester,
  ) async {
    final changes = <String>[];
    await pump(tester, numeric: true, onChanged: changes.add);
    expect(await typeAndLeave(tester, '120*1.2'), '144');
    // The form had the value already: nothing is written back.
    expect(changes, ['120*1.2']);
  });

  testWidgets('a plain amount keeps the text it was typed with', (
    tester,
  ) async {
    await pump(tester, numeric: true, onChanged: (_) {});
    expect(await typeAndLeave(tester, '1,200.50'), '1,200.50');
    expect(await typeAndLeave(tester, '-5'), '-5');
  });

  testWidgets('any other field is left alone', (tester) async {
    await pump(tester, numeric: false, onChanged: (_) {});
    expect(await typeAndLeave(tester, '10-20'), '10-20');
  });
}
