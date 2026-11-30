import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/payments/payment_projection.dart';

/// The server's `ApplyPayment` / `MarkSent` rules, case by case
/// (docs/entering-a-payment.md § A payment shows its effect at once).
void main() {
  Decimal d(String v) => Decimal.parse(v);

  InvoicePaymentState state({
    String status = '2',
    String amount = '100',
    String balance = '100',
    String paid = '0',
    String partial = '0',
    String partialDue = '',
  }) => InvoicePaymentState(
    statusId: status,
    amount: d(amount),
    balance: d(balance),
    paidToDate: d(paid),
    partial: d(partial),
    partialDueDate: partialDue,
  );

  test('the whole balance: paid, nothing owed, client down by it', () {
    final p = projectInvoicePayment(state(), d('100'))!;
    expect(p.invoice, state(status: '4', balance: '0', paid: '100'));
    expect(p.clientBalanceDelta, d('-100'));
  });

  test('part of the balance: partial', () {
    final p = projectInvoicePayment(state(), d('40.25'))!;
    expect(p.invoice, state(status: '3', balance: '59.75', paid: '40.25'));
    expect(p.clientBalanceDelta, d('-40.25'));
  });

  test('a second payment on a partial invoice finishes it', () {
    final p = projectInvoicePayment(
      state(status: '3', balance: '59.75', paid: '40.25'),
      d('59.75'),
    )!;
    expect(p.invoice, state(status: '4', balance: '0', paid: '100'));
  });

  test('more than the balance is capped at it', () {
    final p = projectInvoicePayment(state(balance: '30', paid: '70'), d('50'))!;
    expect(p.invoice, state(status: '4', balance: '0', paid: '100'));
    expect(p.clientBalanceDelta, d('-30'));
  });

  test('sent by a queued Mark Sent: the client gains the amount too', () {
    final p = projectInvoicePayment(
      state(),
      d('40'),
      sentByQueuedMarkSent: true,
    )!;
    expect(p.invoice, state(status: '3', balance: '60', paid: '40'));
    // +100 for the server's Mark Sent, -40 for the payment.
    expect(p.clientBalanceDelta, d('60'));
    expect(
      projectInvoicePayment(
        state(),
        d('40'),
        sentByQueuedMarkSent: true,
        localDraftEdit: true,
      ),
      isNull,
    );
  });

  test('a draft is marked sent first: its amount joins both balances', () {
    final full = projectInvoicePayment(
      state(status: '1', balance: '0'),
      d('100'),
    )!;
    expect(full.invoice, state(status: '4', balance: '0', paid: '100'));
    // +100 for markSent, -100 for the payment.
    expect(full.clientBalanceDelta, Decimal.zero);

    final part = projectInvoicePayment(
      state(status: '1', balance: '0'),
      d('25'),
    )!;
    expect(part.invoice, state(status: '3', balance: '75', paid: '25'));
    expect(part.clientBalanceDelta, d('75'));
  });

  test('a draft with a local edit is left to the server', () {
    expect(
      projectInvoicePayment(
        state(status: '1', balance: '0'),
        d('25'),
        localDraftEdit: true,
      ),
      isNull,
    );
  });

  test('less than the deposit: the partial shrinks, the status stays', () {
    final p = projectInvoicePayment(
      state(partial: '50', partialDue: '2026-12-01'),
      d('20'),
    )!;
    expect(
      p.invoice,
      state(balance: '80', paid: '20', partial: '30', partialDue: '2026-12-01'),
    );
    expect(p.clientBalanceDelta, d('-20'));
  });

  test('the deposit, or more: the partial and its due date clear', () {
    final exact = projectInvoicePayment(
      state(partial: '50', partialDue: '2026-12-01'),
      d('50'),
    )!;
    expect(exact.invoice, state(status: '3', balance: '50', paid: '50'));

    final past = projectInvoicePayment(
      state(partial: '50', partialDue: '2026-12-01'),
      d('70'),
    )!;
    expect(past.invoice, state(status: '3', balance: '30', paid: '70'));
  });

  test('a balance that rounds to zero at two decimals is paid', () {
    final p = projectInvoicePayment(state(balance: '100.004'), d('100'))!;
    expect(p.invoice.statusId, '4');
    expect(p.invoice.balance, d('0.004'));
  });

  test('cancelled, reversed, or a non-positive payment: not projected', () {
    expect(projectInvoicePayment(state(status: '5'), d('10')), isNull);
    expect(projectInvoicePayment(state(status: '6'), d('10')), isNull);
    expect(projectInvoicePayment(state(), Decimal.zero), isNull);
    expect(projectInvoicePayment(state(), d('-5')), isNull);
  });

  test('a new payment moves paid-to-date by its amount, or its allocations '
      'when sent as zero', () {
    expect(
      clientPaidToDateDelta(amount: d('120'), invoicesTotal: d('100')),
      d('120'),
    );
    expect(
      clientPaidToDateDelta(amount: Decimal.zero, invoicesTotal: d('100')),
      d('100'),
    );
  });
}
