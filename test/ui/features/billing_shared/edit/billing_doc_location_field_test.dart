import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/location_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

/// invoiceninja/flutter#227: a client's location could be added but not
/// chosen on an invoice.
void main() {
  final field = find.byKey(const ValueKey('billing-location'));

  for (final width in [1440.0, 420.0]) {
    testWidgets('the client with locations offers them, at $width wide', (
      tester,
    ) async {
      setWindow(tester, width);
      final fixture = await buildFixture(
        closeStreamsSynchronously: true,
        companies: [const FakeCompany(id: kHarnessCompanyId, name: 'Co')],
      );
      addTearDown(fixture.dispose);
      Future<void> seed(String id, List<LocationApi> locations) =>
          fixture.services.clients.applyUpdateResponse(
            companyId: kHarnessCompanyId,
            serverResponse: ClientApi(
              id: id,
              name: id,
              updatedAt: 1710000000,
              locations: locations,
            ),
          );
      await seed('plain', const []);
      await seed('branches', const [
        LocationApi(id: 'l1', clientId: 'branches', name: 'Head office'),
        LocationApi(id: 'l2', clientId: 'branches', address1: '1 Dock Rd'),
        LocationApi(id: 'l3', name: 'Closed', isDeleted: true),
      ]);

      final mounted = buildLayout(
        BillingDoc.invoice,
        fixture.services,
        showPdfTab: true,
      );
      addTearDown(mounted.vm.dispose);
      final vm = mounted.vm as InvoiceEditViewModel;
      await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
      await settle(tester);
      expect(field, findsNothing, reason: 'no client yet');

      vm.selectClient('plain', const []);
      await settle(tester);
      expect(field, findsNothing, reason: 'a client with none');

      vm.selectClient('branches', const []);
      await settle(tester);
      expect(field, findsOneWidget);

      await tester.tap(
        find.descendant(of: field, matching: find.byType(TextField)),
      );
      await settle(tester);
      expect(find.text('Head office'), findsWidgets);
      // Saved without a name: its address says which it is.
      expect(find.text('1 Dock Rd'), findsWidgets);
      expect(find.text('Closed'), findsNothing);
      await tester.tap(find.text('1 Dock Rd').last);
      await settle(tester);
      expect(vm.draft.locationId, 'l2');
      expect(vm.draft.toApiJson()['location_id'], 'l2');

      // Another client's location is refused by the server.
      vm.selectClient('plain', const []);
      await settle(tester);
      expect(vm.draft.locationId, '');
      expect(field, findsNothing);
      await unmount(tester, fixture);
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}
