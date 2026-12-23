// "+8916.7%" against $95.00 was the widest thing on the dashboard's cards.
// Past 999% the arrow and "vs $95.00" say it, in both of the chip's forms.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/dashboard/widgets/delta_chip.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required double percent,
    required bool filled,
    String? suffix = r'vs $95.00',
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      home: Center(
        child: DeltaChip(
          percent: percent,
          goodDirection: GoodDirection.up,
          suffix: suffix,
          filled: filled,
        ),
      ),
    ),
  );

  for (final filled in [true, false]) {
    group(filled ? 'filled' : 'plain', () {
      final up = filled ? Icons.arrow_upward : Icons.arrow_drop_up;
      final down = filled ? Icons.arrow_downward : Icons.arrow_drop_down;

      testWidgets('up to 999% the number shows', (tester) async {
        await pump(tester, percent: 999, filled: filled);
        expect(find.text('+999.0%'), findsOneWidget);
        await pump(tester, percent: -40, filled: filled);
        expect(find.text('-40.0%'), findsOneWidget);
        expect(find.byIcon(down), findsOneWidget);
      });

      testWidgets('past it, the arrow and the comparison alone', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pump(tester, percent: 8916.7, filled: filled);
        expect(find.textContaining('%'), findsNothing);
        expect(find.byIcon(up), findsOneWidget);
        expect(find.text(r'vs $95.00'), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp(r'\+8916\.7%')),
          findsOneWidget,
          reason: 'a screen reader still hears it',
        );
        handle.dispose();
      });

      testWidgets('with nothing to read an arrow against, the number stays', (
        tester,
      ) async {
        await pump(tester, percent: 8916.7, filled: filled, suffix: null);
        expect(find.text('+8916.7%'), findsOneWidget);
      });
    });
  }
}
