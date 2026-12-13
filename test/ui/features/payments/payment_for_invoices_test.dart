// Enter Payment over several invoices (beta feedback, 5.1.44): one payment
// for their client, applying each invoice's balance, as React's bulk Enter
// Payment (`useEnterPayment`) and v1's (`EntityAction.newPayment`) open it.

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';

void main() {
  Invoice inv(
    String id, {
    String clientId = 'c1',
    String status = '2',
    String amount = '100',
    String balance = '100',
  }) => Invoice.fromApi(
    InvoiceApi(id: id, clientId: clientId, statusId: status),
  ).copyWith(amount: Decimal.parse(amount), balance: Decimal.parse(balance));

  test('one payment for the client, applying what each invoice owes', () {
    final p = paymentForInvoices([
      inv('i1', balance: '40'),
      inv('i2', status: '3', amount: '90', balance: '25'),
      // A draft's balance is still zero on the server: what is owed is its
      // amount.
      inv('i3', status: '1', amount: '70', balance: '0'),
    ])!;

    expect(p.id, isEmpty);
    expect(p.clientId, 'c1');
    expect(
      [for (final a in p.paymentables) (a.invoiceId, a.amount.toString())],
      [('i1', '40'), ('i2', '25'), ('i3', '70')],
    );
  });

  test('none when the invoices belong to more than one client', () {
    expect(paymentForInvoices([inv('i1'), inv('i2', clientId: 'c2')]), isNull);
  });

  test('none for an empty selection', () {
    expect(paymentForInvoices(const []), isNull);
  });
}
