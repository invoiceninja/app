// The totals' Profit row (invoiceninja/invoiceninja#2002): only where the
// company records product costs, only for the user, and not on a credit.

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

void main() {
  Future<void> check(
    WidgetTester tester,
    BillingDoc doc, {
    bool costs = true,
    String cost = '60',
    required bool shown,
  }) async {
    setWindow(tester, 1440);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: const [FakeCompany(id: kHarnessCompanyId, name: 'Co')],
    );
    addTearDown(fixture.dispose);
    await (fixture.db.update(fixture.db.companies)
          ..where((c) => c.id.equals(kHarnessCompanyId)))
        .write(CompaniesCompanion(enableProductCost: Value(costs)));
    final mounted = buildLayout(doc, fixture.services, showPdfTab: true);
    addTearDown(mounted.vm.dispose);
    await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
    await settle(tester);
    expect(find.textContaining('Profit'), findsNothing);
    mounted.vm.addLineItem(
      emptyLineItem().copyWith(
        productKey: 'Widget',
        cost: Decimal.fromInt(100),
        productCost: Decimal.parse(cost),
      ),
    );
    await settle(tester);
    await settle(tester);
    expect(
      find.textContaining('Profit (40'),
      shown ? findsOneWidget : findsNothing,
    );
    await unmount(tester, fixture);
  }

  testWidgets('an invoice', (t) => check(t, BillingDoc.invoice, shown: true));
  testWidgets('a quote', (t) => check(t, BillingDoc.quote, shown: true));
  testWidgets('not a credit', (t) => check(t, BillingDoc.credit, shown: false));
  testWidgets(
    'not a purchase order',
    (t) => check(t, BillingDoc.purchaseOrder, shown: false),
  );
  testWidgets(
    'not where costs are not recorded',
    (t) => check(t, BillingDoc.invoice, costs: false, shown: false),
  );
  testWidgets(
    'not while no line has one',
    (t) => check(t, BillingDoc.invoice, cost: '0', shown: false),
  );
}
