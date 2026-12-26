import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/contact_api_model.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

/// invoiceninja/app#270: the project is picked beside the client, not on the
/// Settings tab.
void main() {
  final field = find.byKey(const ValueKey('billing-project'));
  const timeout = Timeout(Duration(seconds: 60));

  Future<({ShellFixture fixture, InvoiceEditViewModel vm})> open(
    WidgetTester tester,
    double width, {
    int modules = 32767,
  }) async {
    setWindow(tester, width);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: [
        FakeCompany(id: kHarnessCompanyId, name: 'Co', enabledModules: modules),
      ],
    );
    addTearDown(fixture.dispose);
    for (final id in ['acme', 'bolt']) {
      await fixture.services.clients.applyUpdateResponse(
        companyId: kHarnessCompanyId,
        serverResponse: ClientApi(
          id: id,
          name: id,
          updatedAt: 1710000000,
          contacts: [
            ContactApi(
              id: '$id-contact',
              email: '$id@example.com',
              sendEmail: true,
            ),
          ],
        ),
      );
      await fixture.services.projects.applyUpdateResponse(
        companyId: kHarnessCompanyId,
        serverResponse: ProjectApi(
          id: '$id-project',
          clientId: id,
          name: '$id support',
          updatedAt: 1710000000,
        ),
      );
    }
    final mounted = buildLayout(
      BillingDoc.invoice,
      fixture.services,
      showPdfTab: true,
    );
    addTearDown(mounted.vm.dispose);
    await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
    await settle(tester);
    return (fixture: fixture, vm: mounted.vm as InvoiceEditViewModel);
  }

  Future<void> openList(WidgetTester tester) async {
    await tester.tap(
      find.descendant(of: field, matching: find.byType(TextField)),
    );
    await settle(tester);
  }

  for (final width in [1440.0, 420.0]) {
    testWidgets('a project picked first brings its client, at $width wide', (
      tester,
    ) async {
      final (:fixture, :vm) = await open(tester, width);
      await openList(tester);
      expect(find.text('acme support'), findsWidgets);
      await tester.tap(find.text('bolt support').last);
      await settle(tester);
      expect(vm.draft.projectId, 'bolt-project');
      expect(vm.draft.clientId, 'bolt');
      // The client's contacts are read from the store.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await settle(tester);
      expect(
        [for (final i in vm.draft.invitations) i.clientContactId],
        ['bolt-contact'],
        reason: 'as when the client is picked itself',
      );

      // The server refuses another client's project.
      vm.selectClient('acme', const []);
      await settle(tester);
      expect(vm.draft.projectId, '');
      await openList(tester);
      expect(find.text('acme support'), findsWidgets);
      expect(find.text('bolt support'), findsNothing);
      await unmount(tester, fixture);
    }, timeout: timeout);
  }

  testWidgets(
    'with Projects off it is drawn only for a document that has one',
    (tester) async {
      final (:fixture, :vm) = await open(tester, 1440, modules: 1);
      expect(field, findsNothing);
      vm.setProjectId('acme-project');
      await settle(tester);
      expect(field, findsOneWidget);
      await unmount(tester, fixture);
    },
    timeout: timeout,
  );

  testWidgets('a project staged before its client is known survives it', (
    tester,
  ) async {
    final (:fixture, :vm) = await open(tester, 1440);
    vm.setProjectId('acme-project');
    vm.selectClient('acme', const []);
    expect(vm.draft.projectId, 'acme-project');
    await unmount(tester, fixture);
  }, timeout: timeout);
}
