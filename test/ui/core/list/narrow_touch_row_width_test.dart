import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/widgets/leading_select_slot.dart';
import 'package:admin/ui/features/credits/view_models/credit_edit_view_model.dart';
import 'package:admin/ui/features/credits/widgets/credit_list_tile.dart';

import '../../../_localization_helper.dart';

/// A narrow row on a touch device spends its width on its content: it sits in
/// a panel already inset 16 from the screen, so it does not pay a second 16
/// gutter, and a row with no avatar does not lay out the 32 px select slot
/// that only a hover or multi-select ever fills (docs/entity-lists.md § A
/// narrow touch row sits in a panel already inset 16).
void main() {
  Future<void> pumpCredit(WidgetTester tester, {bool selecting = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: CreditListTile(
            credit: emptyCredit().copyWith(amount: Decimal.parse('12.00')),
            columns: const [],
            onTap: () {},
            wide: false,
            selecting: selecting,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  EdgeInsetsDirectional rowPadding(WidgetTester tester) =>
      tester
              .widget<Padding>(
                find
                    .descendant(
                      of: find.byType(CreditListTile),
                      matching: find.byType(Padding),
                    )
                    .first,
              )
              .padding
          as EdgeInsetsDirectional;

  testWidgets('touch: no empty select slot, and a 12 px gutter', (
    tester,
  ) async {
    await pumpCredit(tester);
    expect(find.byType(LeadingSelectSlot), findsNothing);
    final padding = rowPadding(tester);
    expect(padding.start, 12);
    // No ⋮ on this row, so the amount keeps a gutter of its own.
    expect(padding.end, 12);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('touch, selecting: the slot comes back as the checkbox', (
    tester,
  ) async {
    await pumpCredit(tester, selecting: true);
    expect(find.byType(LeadingSelectSlot), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('pointer: the slot stays, for hover-to-select, and 16 px', (
    tester,
  ) async {
    await pumpCredit(tester);
    expect(find.byType(LeadingSelectSlot), findsOneWidget);
    expect(rowPadding(tester).start, 16);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('listRowPadding: 4 at the end only before a 44 px target', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    final narrow = listRowPadding(context, narrow: true, endsInTarget: true);
    expect((narrow.start, narrow.end), (12, 4));
    final wide = listRowPadding(context, endsInTarget: true);
    expect((wide.start, wide.end), (16, 16));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
