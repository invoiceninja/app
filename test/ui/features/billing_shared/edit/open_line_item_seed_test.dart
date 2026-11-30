import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/core/edit/entity_edit_scaffold.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/features/billing_shared/edit/open_line_item_request.dart';
import 'package:admin/ui/features/credits/view_models/credit_edit_view_model.dart';
import 'package:admin/ui/features/credits/views/credit_edit_screen.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/views/invoice_edit_screen.dart';
import 'package:admin/ui/features/purchase_orders/view_models/purchase_order_edit_view_model.dart';
import 'package:admin/ui/features/purchase_orders/views/purchase_order_edit_screen.dart';
import 'package:admin/ui/features/quotes/view_models/quote_edit_view_model.dart';
import 'package:admin/ui/features/quotes/views/quote_edit_screen.dart';
import 'package:admin/ui/features/recurring_invoices/view_models/recurring_invoice_edit_view_model.dart';
import 'package:admin/ui/features/recurring_invoices/views/recurring_invoice_edit_screen.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

/// A line tapped on the record screen opens the editor with that line's
/// dialog up — served once, as the form mounts. An editor seeded from the
/// list's row (docs/edit-screen-first-frame.md) is built again when the
/// stored row differs, and a phone's list sits paused under the record, so
/// its row is often older: the request was served twice, two dialogs, and
/// what was typed in the first went to a form already gone. With a line to
/// open, the editor waits for the stored row.
void main() {
  final screens =
      <String, (Object seed, Widget Function(OpenLineItemRequest?))>{
        'invoice': (
          emptyInvoice().copyWith(id: 'd1'),
          (r) => InvoiceEditScreen(existingId: 'd1', openLineItem: r),
        ),
        'quote': (
          emptyQuote().copyWith(id: 'd1'),
          (r) => QuoteEditScreen(existingId: 'd1', openLineItem: r),
        ),
        'credit': (
          emptyCredit().copyWith(id: 'd1'),
          (r) => CreditEditScreen(existingId: 'd1', openLineItem: r),
        ),
        'purchase order': (
          emptyPurchaseOrder().copyWith(id: 'd1'),
          (r) => PurchaseOrderEditScreen(existingId: 'd1', openLineItem: r),
        ),
        'recurring invoice': (
          emptyRecurringInvoice().copyWith(id: 'd1'),
          (r) => RecurringInvoiceEditScreen(existingId: 'd1', openLineItem: r),
        ),
      };

  for (final MapEntry(key: name, value: (seed, screen)) in screens.entries) {
    for (final request in [null, const OpenLineItemRequest(0)]) {
      final opensLine = request != null;
      testWidgets(
        '$name: ${opensLine ? 'a line to open waits for the stored '
                  'row' : 'no line to open: the list\'s row on the first frame'}',
        (tester) async {
          setWindow(tester, 1440);
          final fixture = await buildFixture(
            closeStreamsSynchronously: true,
            companies: const [FakeCompany(id: kHarnessCompanyId, name: 'Co')],
          );
          addTearDown(fixture.dispose);
          final nav = MasterDetailNavController()
            ..update(selectedId: 'd1', itemIds: const ['d1'], items: [seed]);
          await tester.pumpWidget(
            wrapWithShell(
              fixture.services,
              MasterDetailNavScope(controller: nav, child: screen(request)),
            ),
          );

          final seeded = find.byWidgetPredicate((w) => w is EntityEditScaffold);
          expect(seeded, opensLine ? findsNothing : findsOneWidget);
          await unmount(tester, fixture);
        },
        timeout: const Timeout(Duration(seconds: 60)),
      );
    }
  }
}
