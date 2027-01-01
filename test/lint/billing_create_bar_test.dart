import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every billing document's editor names what a new record offers beside
/// Save (`offeredOnCreate`). Without it a new invoice's bar drew Enter
/// Payment, Mark Sent, Mark Paid and Run Template before the first save,
/// where React's create page offers Save alone.
void main() {
  const screens = {
    'invoices/views/invoice_edit_screen.dart': 'InvoiceActions',
    'quotes/views/quote_edit_screen.dart': 'QuoteActions',
    'credits/views/credit_edit_screen.dart': 'CreditActions',
    'purchase_orders/views/purchase_order_edit_screen.dart':
        'PurchaseOrderActions',
    'recurring_invoices/views/recurring_invoice_edit_screen.dart':
        'RecurringInvoiceActions',
  };
  for (final e in screens.entries) {
    test('${e.key} passes offeredOnCreate', () {
      final src = File('lib/ui/features/${e.key}').readAsStringSync();
      expect(src, contains('offeredOnCreate: ${e.value}.offeredOnCreate'));
      // Send Email leads it, where the document has one (a recurring invoice
      // is sent by its invoices).
      if (e.value != 'RecurringInvoiceActions') {
        expect(
          src,
          contains(
            'leadsOnCreate: ${e.value.replaceFirst('Actions', 'Action')}.sendEmail',
          ),
        );
      }
    });
  }
}
