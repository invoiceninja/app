// The payment form's Details card keeps a payment's type and its transaction
// reference together, and shows Number only on a saved payment, as React and
// v1 do (invoiceninja/app#248). Number used to sit between Type and
// Transaction reference, which on a phone split the two.
//
// Against a real `Services` graph and local database; the harness is
// `test/_support/record_screen_harness.dart`.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';
import 'package:admin/ui/features/payments/views/payment_edit_screen.dart';

import '../../../_support/record_screen_harness.dart';

Future<void> _seedClient(Services services) =>
    services.clients.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const ClientApi(
        id: 'c1',
        name: 'Acme Corporation',
        displayName: 'Acme Corporation',
        updatedAt: 1710000000,
        createdAt: 1700000000,
      ),
    );

Future<void> _seedNew(Services services) async {
  await _seedClient(services);
  services.stageCreateDraft(
    '/payments',
    emptyPayment().copyWith(clientId: 'c1'),
  );
}

Future<void> _seedSaved(Services services) async {
  await _seedClient(services);
  await services.payments.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: PaymentApi.fromJson(const {
      'id': 'p1',
      'number': '0042',
      'status_id': '4',
      'client_id': 'c1',
      'currency_id': '1',
      'date': '2001-03-14',
      'amount': '1000.00',
      'applied': '0.00',
      'transaction_reference': 'TX-99',
      'updated_at': 1710000000,
      'created_at': 1700000000,
    }),
  );
}

/// The top of the first widget showing [label]: the field's own label.
double _top(WidgetTester tester, String label) =>
    tester.getTopLeft(find.text(label).first).dy;

double _left(WidgetTester tester, String label) =>
    tester.getTopLeft(find.text(label).first).dx;

void main() {
  recordScreenTest(
    'a new payment has no Number field: the server numbers it',
    seed: _seedNew,
    screen: () => const PaymentEditScreen(),
    ready: () => find.text('Transaction Reference'),
    body: (tester, screen) async {
      expect(find.text('Number'), findsNothing);
      expect(find.text('Type'), findsWidgets);
      expect(find.text('Transaction Reference'), findsWidgets);
    },
  );

  recordScreenTest(
    'on a wide form a saved payment shows its Number beside its Date, and '
    'its Type beside its Transaction Reference',
    seed: _seedSaved,
    screen: () => const PaymentEditScreen(existingId: 'p1'),
    ready: () => find.text('Transaction Reference'),
    size: const Size(1400, 2000),
    body: (tester, screen) async {
      await screen.untilFound(find.text('0042'), 'the payment number');
      // One row each: Date | Number, then Type | Transaction Reference.
      expect(_top(tester, 'Number'), _top(tester, 'Date'));
      expect(_top(tester, 'Transaction Reference'), _top(tester, 'Type'));
      expect(
        _left(tester, 'Transaction Reference'),
        greaterThan(_left(tester, 'Type')),
      );
    },
  );

  recordScreenTest(
    'on a phone the Transaction Reference comes straight after the Type, '
    'with Number above them',
    seed: _seedSaved,
    screen: () => const PaymentEditScreen(existingId: 'p1'),
    ready: () => find.text('Transaction Reference'),
    body: (tester, screen) async {
      await screen.untilFound(find.text('0042'), 'the payment number');
      final date = _top(tester, 'Date');
      final number = _top(tester, 'Number');
      final type = _top(tester, 'Type');
      final reference = _top(tester, 'Transaction Reference');
      expect(date, lessThan(number));
      expect(number, lessThan(type));
      expect(type, lessThan(reference));
    },
  );
}
