// A saved payment's editor lists what the payment was applied to, each the
// way into that record: on a desktop Save keeps the editor open, so the
// invoice a payment just paid was otherwise a search away (beta feedback,
// 2026-12-05). The harness is `test/_support/record_screen_harness.dart`.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/ui/features/payments/views/payment_detail_screen.dart';
import 'package:admin/ui/features/payments/views/payment_edit_screen.dart';
import 'package:admin/ui/features/payments/widgets/payment_applied_to.dart';

import '../../../_support/record_screen_harness.dart';

Map<String, dynamic> _payment({List<Map<String, dynamic>>? invoices}) => {
  'id': 'p1',
  'number': '0042',
  'status_id': '4',
  'client_id': 'c1',
  'currency_id': '1',
  'date': '2001-03-14',
  'amount': '1000.00',
  'applied': '1000.00',
  'updated_at': 1710000000,
  'created_at': 1700000000,
  'paymentables': [
    {'id': 'pa1', 'invoice_id': 'i1', 'amount': '600.00'},
    {'id': 'pa2', 'invoice_id': 'i2', 'amount': '400.00'},
  ],
  'invoices': ?invoices,
};

Future<void> _seed(
  Services services,
  Map<String, dynamic> payment, {
  bool withInvoices = false,
}) async {
  await services.clients.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: const ClientApi(
      id: 'c1',
      name: 'Acme Corporation',
      displayName: 'Acme Corporation',
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  );
  if (withInvoices) {
    for (final (id, number) in [('i1', '0031'), ('i2', '0032')]) {
      await services.invoices.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: InvoiceApi(
          id: id,
          number: number,
          clientId: 'c1',
          date: '2001-03-01',
          updatedAt: 1710000000,
          createdAt: 1700000000,
        ),
      );
    }
  }
  await services.payments.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: PaymentApi.fromJson(payment),
  );
}

void main() {
  recordScreenTest(
    'a saved payment lists each invoice it paid, with the amount, as a link',
    seed: (services) => _seed(
      services,
      _payment(
        invoices: [
          {'id': 'i1', 'number': '0031', 'amount': '600.00'},
          {'id': 'i2', 'number': '0032', 'amount': '900.00'},
        ],
      ),
    ),
    screen: () => const PaymentEditScreen(existingId: 'p1'),
    ready: () => find.text('Received from'),
    body: (tester, screen) async {
      await screen.untilFound(find.text('Invoice #0031'), 'the first row');
      expect(find.text('Invoice #0032'), findsOneWidget);
      expect(find.text(r'$600.00'), findsOneWidget);
      expect(find.text(r'$400.00'), findsOneWidget);
      expect(find.byType(PaymentAppliedToRow), findsNWidgets(2));
    },
  );

  recordScreenTest(
    "a number the payment's payload leaves out comes from the invoice on the "
    'device, with its date',
    seed: (services) => _seed(services, _payment(), withInvoices: true),
    screen: () => const PaymentEditScreen(existingId: 'p1'),
    ready: () => find.text('Received from'),
    body: (tester, screen) async {
      await screen.untilFound(find.text('Invoice #0031'), 'the number');
      expect(find.text('Invoice #0032'), findsOneWidget);
      // In the company's date format, whatever it is.
      expect(
        find.descendant(
          of: find.byType(PaymentAppliedToRow),
          matching: find.textContaining('2001'),
        ),
        findsNWidgets(2),
      );
    },
  );

  // Every row of the record's Invoices tab read "Invoice" on a payment whose
  // payload names none of its invoices: one just entered (beta feedback,
  // 2026-12-07).
  recordScreenTest(
    "the record's Invoices tab takes a number the payment leaves out from the "
    'invoice, with its date',
    seed: (services) => _seed(services, _payment(), withInvoices: true),
    screen: () => const PaymentDetailScreen(id: 'p1'),
    ready: () => find.text('Invoices'),
    body: (tester, screen) async {
      await screen.untilFound(find.text('Invoice #0031'), 'the number');
      expect(find.text('Invoice #0032'), findsOneWidget);
      expect(find.text('Invoice'), findsNWidgets(2), reason: 'Details labels');
      expect(
        find.descendant(
          of: find.byType(PaymentAppliedToRow),
          matching: find.textContaining('2001'),
        ),
        findsNWidgets(2),
      );
    },
  );

  recordScreenTest(
    'a long press on a row copies the bare invoice number',
    seed: (services) => _seed(services, _payment(), withInvoices: true),
    screen: () => const PaymentDetailScreen(id: 'p1'),
    ready: () => find.text('Invoices'),
    body: (tester, screen) async {
      await screen.untilFound(find.text('Invoice #0031'), 'the number');
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final row = find.text('Invoice #0031');
      await tester.ensureVisible(row);
      await tester.longPress(row);
      await tester.pump();
      expect(copied, '0031');
      // Let the toast's timers run out.
      await tester.pump(const Duration(seconds: 10));
    },
  );
}
