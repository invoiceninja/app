import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_overview.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/totals_widget.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

/// `enable_rappen_rounding`: the server saves a total to the nearest 0.05, so
/// the editor and the record show it so.
void main() {
  Future<ShellFixture> fixtureWith(
    WidgetTester tester, {
    bool on = true,
  }) async {
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: [
        FakeCompany(
          id: kHarnessCompanyId,
          name: 'Co',
          settings: {'enable_rappen_rounding': on},
        ),
      ],
    );
    addTearDown(fixture.dispose);
    Future<void> seed(String id, Map<String, dynamic> settings) =>
        fixture.services.clients.applyUpdateResponse(
          companyId: kHarnessCompanyId,
          serverResponse: ClientApi(
            id: id,
            name: id,
            updatedAt: 1710000000,
            settings: settings,
          ),
        );
    await seed('usual', const {});
    await seed('exact', const {'enable_rappen_rounding': false});
    await seed('rounded', const {'enable_rappen_rounding': true});
    return fixture;
  }

  /// A `.first` of a Drift stream, which the settings cascade reads a client by,
  /// lands only on the real event loop.
  Future<void> land(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await settle(tester);
    }
  }

  final line = emptyLineItem().copyWith(
    cost: Decimal.parse('10.03'),
    quantity: Decimal.one,
  );

  testWidgets('the editor follows the client picked', (tester) async {
    setWindow(tester, 1440);
    final fixture = await fixtureWith(tester);
    final mounted = buildLayout(
      BillingDoc.invoice,
      fixture.services,
      showPdfTab: true,
    );
    addTearDown(mounted.vm.dispose);
    final vm = mounted.vm as InvoiceEditViewModel;
    await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
    await land(tester);
    expect(vm.rappenRounding, isTrue, reason: "no client yet: the company's");

    for (final (client, rounds) in [
      ('usual', true),
      ('exact', false),
      ('rounded', true),
    ]) {
      vm.selectClient(client, const []);
      await land(tester);
      expect(vm.rappenRounding, rounds, reason: client);
    }
    await unmount(tester, fixture);
  });

  testWidgets('off, nothing changes', (tester) async {
    setWindow(tester, 1440);
    final fixture = await fixtureWith(tester, on: false);
    final mounted = buildLayout(
      BillingDoc.invoice,
      fixture.services,
      showPdfTab: true,
    );
    addTearDown(mounted.vm.dispose);
    final vm = mounted.vm as InvoiceEditViewModel;
    await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
    await land(tester);
    vm.selectClient('usual', const []);
    await land(tester);
    expect(vm.rappenRounding, isFalse);
    await unmount(tester, fixture);
  });

  for (final (client, shown) in [('usual', '10.05'), ('exact', '10.03')]) {
    testWidgets("the record's total, for a client that is $client", (
      tester,
    ) async {
      setWindow(tester, 1440);
      final fixture = await fixtureWith(tester);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          BillingDocOverviewOf(
            type: BillingDocType.invoice,
            doc: emptyInvoice().copyWith(
              id: 'i1',
              clientId: client,
              lineItems: [line],
            ),
          ),
        ),
      );
      await land(tester);
      expect(
        tester.widget<TotalsWidget>(find.byType(TotalsWidget)).totals.total,
        Decimal.parse(shown),
      );
      await unmount(tester, fixture);
    });
  }
}
