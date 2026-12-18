// The recurring invoice editor's Due Date picker. It offers what React offers
// (Use Payment Terms, Day 1 to 31), and keeps a stored value it does not
// offer at the head so a save never drops it. The server writes one of those
// itself: `on_receipt`, on a recurring invoice made from a payment
// (`UpdateInvoicePayment`), which `RecurringInvoice::calculateDueDate` reads
// as due the day it is sent. It showed as the raw "on_receipt".

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/recurring_invoices/view_models/recurring_invoice_edit_view_model.dart';

import '../shell/_shell_test_helpers.dart';
import '../billing_shared/edit/_billing_edit_harness.dart';

void main() {
  testWidgets('a stored on_receipt reads Due on Receipt', (tester) async {
    setWindow(tester, 1440);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: const [FakeCompany(id: kHarnessCompanyId, name: 'Co')],
    );
    addTearDown(fixture.dispose);
    final mounted = buildLayout(
      BillingDoc.recurringInvoice,
      fixture.services,
      showPdfTab: true,
    );
    addTearDown(mounted.vm.dispose);
    (mounted.vm as RecurringInvoiceEditViewModel).setDueDateDays('on_receipt');
    await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
    await settle(tester);

    expect(find.text('Due on Receipt'), findsOneWidget);
    expect(find.text('on_receipt'), findsNothing);
    await unmount(tester, fixture);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
