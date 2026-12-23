// A billing form on a phone (docs/architecture.md § Why the billing documents
// share one edit layout): one line of totals that opens on a tap, a saved
// document opening on its Items and a new one on its Details.

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/ui/features/billing_shared/totals_widget.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/widgets/edit/invoice_edit_layout.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

void main() {
  const timeout = Timeout(Duration(seconds: 60));

  final invoice = emptyInvoice().copyWith(
    taxName1: 'VAT',
    taxRate1: Decimal.fromInt(10),
    lineItems: [
      emptyLineItem().copyWith(
        productKey: 'Widget',
        cost: Decimal.fromInt(200),
        quantity: Decimal.one,
      ),
    ],
  );

  Future<ShellFixture> fixtureFor(WidgetTester tester, double width) async {
    setWindow(tester, width);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: [const FakeCompany(id: kHarnessCompanyId, name: 'Co')],
    );
    addTearDown(fixture.dispose);
    return fixture;
  }

  Future<InvoiceEditViewModel> show(
    WidgetTester tester,
    ShellFixture fixture, {
    Invoice? saved,
    Map<String, Object?> formUiState = const {},
    bool showPdfTab = false,
  }) async {
    final vm = InvoiceEditViewModel(
      repo: fixture.services.invoices,
      companyId: kHarnessCompanyId,
      clientRequiredMessage: '',
      crossClientLineItemsMessage: '',
      partialInvalidMessage: '',
      existing: saved,
      cloneFrom: saved == null ? invoice : null,
    )..formUiState.addAll(formUiState);
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        InvoiceEditLayout(key: ObjectKey(vm), vm: vm, showPdfTab: showPdfTab),
      ),
    );
    await settle(tester);
    return vm;
  }

  String openTab(WidgetTester tester) => tabBarLabels(
    tester,
  ).first[tester.widget<TabBar>(find.byType(TabBar).first).controller!.index];

  Finder inTotals(String text) => find.descendant(
    of: find.byType(TotalsWidget),
    matching: find.textContaining(text),
  );

  group('the tab a form opens on', () {
    testWidgets('Items for a saved document, Details for a new one', (
      tester,
    ) async {
      final fixture = await fixtureFor(tester, 390);
      await show(tester, fixture, saved: invoice.copyWith(id: 'inv1'));
      expect(openTab(tester), 'Items');
      await show(tester, fixture);
      expect(openTab(tester), 'Details');
      await unmount(tester, fixture);
    }, timeout: timeout);

    testWidgets('a new document saved in place stays on the tab it was on', (
      tester,
    ) async {
      final fixture = await fixtureFor(tester, 390);
      final created = await show(tester, fixture);
      await show(
        tester,
        fixture,
        saved: invoice.copyWith(id: 'inv1'),
        formUiState: created.formUiState,
      );
      expect(openTab(tester), 'Details');
      await unmount(tester, fixture);
    }, timeout: timeout);
  });

  group('the totals', () {
    testWidgets('are one line on a phone; a tap opens them and closes them', (
      tester,
    ) async {
      final fixture = await fixtureFor(tester, 390);
      await show(tester, fixture);
      final bar = find.byType(TotalsWidget);
      // The figure itself needs the seeded currencies, which a harness lacks.
      expect(
        tester.widget<TotalsWidget>(bar).totals.total,
        Decimal.fromInt(220),
      );
      expect(inTotals('Total'), findsOneWidget);
      expect(inTotals('VAT'), findsNothing);
      expect(tester.getSize(bar).height, lessThan(InSizes.touchTarget + 1));

      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(bar),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          hasExpandedState: true,
          isExpanded: false,
        ),
      );
      semantics.dispose();

      await tester.tap(bar, warnIfMissed: false);
      await settle(tester);
      expect(inTotals('VAT'), findsOneWidget);
      expect(inTotals('Total'), findsOneWidget);

      await tester.tap(bar, warnIfMissed: false);
      await settle(tester);
      expect(inTotals('VAT'), findsNothing);
      await unmount(tester, fixture);
    }, timeout: timeout);

    testWidgets('stay open across a save in place', (tester) async {
      final fixture = await fixtureFor(tester, 390);
      final vm = await show(tester, fixture);
      final bar = find.byType(TotalsWidget);
      await tester.tap(bar, warnIfMissed: false);
      await settle(tester);
      await show(
        tester,
        fixture,
        saved: invoice.copyWith(id: 'inv1'),
        formUiState: vm.formUiState,
      );
      expect(inTotals('VAT'), findsOneWidget);
      await unmount(tester, fixture);
    }, timeout: timeout);

    for (final (device, width) in [('phone', 390.0), ('tablet', 900.0)]) {
      testWidgets('sit above the navigation buttons on a $device', (
        tester,
      ) async {
        final fixture = await fixtureFor(tester, width);
        final inset = FakeViewPadding(
          bottom: 48 * tester.view.devicePixelRatio,
        );
        tester.view.padding = inset;
        tester.view.viewPadding = inset;
        await show(tester, fixture, showPdfTab: true);
        final screen =
            tester.view.physicalSize.height / tester.view.devicePixelRatio;
        expect(
          tester.getBottomLeft(find.byType(TotalsWidget)).dy,
          lessThanOrEqualTo(screen - 48),
        );
        await unmount(tester, fixture);
      }, timeout: timeout);
    }

    testWidgets('show every line on a tablet', (tester) async {
      final fixture = await fixtureFor(tester, 900);
      await show(tester, fixture, showPdfTab: true);
      expect(inTotals('VAT'), findsOneWidget);
      await unmount(tester, fixture);
    }, timeout: timeout);
  });
}
