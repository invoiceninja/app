// docs/expense-value-sources.md: a name inside a From history / From rule
// label is isolated in a right-to-left layout, for display only.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_value_source_label.dart';

import '../../../_localization_helper.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    SourcedValue value,
    TextDirection direction,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Directionality(
          textDirection: direction,
          child: Scaffold(body: ExpenseValueSourceLabel(value: value)),
        ),
      ),
    );
    await tester.pump();
  }

  const history = SourcedValue(
    ExpenseValueSource.history,
    history: HistoryEvidence(
      kind: HistoryEvidenceKind.billed,
      name: 'Acme, Inc.',
      count: 12,
      outOf: 14,
    ),
  );
  const rule = SourcedValue(ExpenseValueSource.rule, ruleName: 'Ride share');

  String shown(WidgetTester tester) =>
      tester.widget<Text>(find.byType(Text)).data!;

  testWidgets('right to left, the name sits in a first-strong isolate; left '
      'to right, the line carries no marks', (tester) async {
    await pump(tester, history, TextDirection.rtl);
    expect(shown(tester), contains('\u2068Acme, Inc.\u2069'));
    await pump(tester, rule, TextDirection.rtl);
    expect(shown(tester), contains('\u2068Ride share\u2069'));

    await pump(tester, history, TextDirection.ltr);
    expect(
      shown(tester),
      'From history · 12 of 14 Acme, Inc. expenses to be invoiced',
    );
    await pump(tester, rule, TextDirection.ltr);
    expect(shown(tester), 'From rule · Ride share');
  });

  testWidgets('right to left, the screen reader hears the plain words', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, history, TextDirection.rtl);
    final label = tester.getSemantics(find.byType(Text)).label;
    expect(label, 'From history · 12 of 14 Acme, Inc. expenses to be invoiced');
    semantics.dispose();
  });
}
