import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/review_amounts.dart';

import '../../app/_review_inbox_fixtures.dart';

/// What the review inbox writes onto an expense around a link
/// (docs/expense-review-inbox.md § Confirm, use bank amount, § Undo after the
/// link landed).
void main() {
  Expense e({
    String amount = '42.00',
    String currencyId = '',
    String invoiceId = '',
    String taxRate1 = '0',
    String taxAmount1 = '0',
    bool byAmount = false,
    bool inclusive = false,
    String invoiceCurrencyId = '',
    String exchangeRate = '1',
    String paymentDate = '',
    String reference = '',
  }) => Expense.fromApi(
    ExpenseApi(
      id: 'e1',
      amount: amount,
      currencyId: currencyId,
      invoiceId: invoiceId,
      taxRate1: taxRate1,
      taxAmount1: taxAmount1,
      taxName1: taxRate1 == '0' && taxAmount1 == '0' ? '' : 'GST',
      calculateTaxByAmount: byAmount,
      usesInclusiveTaxes: inclusive,
      invoiceCurrencyId: invoiceCurrencyId,
      exchangeRate: exchangeRate,
      paymentDate: paymentDate,
      transactionReference: reference,
    ),
  );
  final bank = line('t1', amount: '50.40', date: '2026-12-11');
  Decimal d(String s) => Decimal.parse(s);

  group('offered', () {
    test('with no tax, not invoiced, in the same currency', () {
      expect(bankAmountOffered(e(), bank, companyCurrencyId: '1'), isTrue);
      expect(
        bankAmountOffered(e(currencyId: '1'), bank, companyCurrencyId: '1'),
        isTrue,
        reason: 'an empty currency is the company\'s',
      );
    });

    test('with tax by amount', () {
      expect(
        bankAmountOffered(
          e(taxAmount1: '4.00', byAmount: true),
          bank,
          companyCurrencyId: '1',
        ),
        isTrue,
      );
    });

    test('never with tax by rate, invoiced, or in another currency', () {
      expect(
        bankAmountOffered(e(taxRate1: '10'), bank, companyCurrencyId: '1'),
        isFalse,
      );
      expect(
        bankAmountOffered(e(invoiceId: 'i1'), bank, companyCurrencyId: '1'),
        isFalse,
      );
      expect(
        bankAmountOffered(e(currencyId: '3'), bank, companyCurrencyId: '1'),
        isFalse,
      );
    });
  });

  group('the amount', () {
    test('no tax: the bank amount', () {
      expect(expenseAtBankAmount(e(), d('50.40')).amount, d('50.40'));
    });

    test('inclusive tax by amount: the bank amount, the tax kept', () {
      final out = expenseAtBankAmount(
        e(taxAmount1: '4.00', byAmount: true, inclusive: true),
        d('50.40'),
      );
      expect(out.amount, d('50.40'));
      expect(out.taxAmount1, d('4.00'));
      expect(out.grossAmount, d('50.40'));
    });

    test('exclusive tax by amount: the bank amount less the tax', () {
      final out = expenseAtBankAmount(
        e(taxAmount1: '4.00', byAmount: true),
        d('50.40'),
      );
      expect(out.amount, d('46.40'));
      expect(out.grossAmount, d('50.40'));
    });

    test('the converted amount follows, as the form keeps it', () {
      final out = expenseAtBankAmount(
        e(invoiceCurrencyId: '3', exchangeRate: '0.9'),
        d('50.40'),
      );
      expect(out.foreignAmount, d('45.36'));
    });
  });

  test('the link sets the payment date always, the reference only over '
      'none', () {
    expect(linkPrediction(e(), bank), {
      'payment_date': '2026-12-11',
      'transaction_reference': 'SQ *BLUE BOTTLE',
    });
    expect(linkPrediction(e(reference: 'R-1'), bank), {
      'payment_date': '2026-12-11',
    });
    final after = expenseAfterLink(e(), bank);
    expect(after.paymentDate, const Date(2026, 12, 11));
    expect(after.transactionReference, 'SQ *BLUE BOTTLE');
  });

  group('the restore after an unlink', () {
    ReviewLinkRecord record(Expense before, {Decimal? bankAmount}) =>
        ReviewLinkRecord(
          transactionId: 't1',
          expenseId: 'e1',
          transactionDate: bank.date,
          before: before,
          referenceSet: before.transactionReference.isEmpty
              ? bank.description
              : null,
          bankAmount: bankAmount,
        );

    test('never sends a payment date other than none or the server\'s own', () {
      for (final (before, server) in [
        (e(), e(paymentDate: '2026-12-11')),
        (e(), e(paymentDate: '2026-12-20')),
        (e(paymentDate: '2026-12-01'), e(paymentDate: '2026-12-11')),
        (e(paymentDate: '2026-12-01'), e(paymentDate: '2026-12-01')),
        (e(), e()),
      ]) {
        final out = expenseRestoredAfterUnlink(server, record(before));
        expect(
          out.paymentDate == null || out.paymentDate == server.paymentDate,
          isTrue,
          reason: '${before.paymentDate} → ${server.paymentDate}',
        );
      }
    });

    test('clears the payment date only when the link set it over none', () {
      expect(
        expenseRestoredAfterUnlink(
          e(paymentDate: '2026-12-11'),
          record(e()),
        ).paymentDate,
        isNull,
      );
      expect(
        expenseRestoredAfterUnlink(
          e(paymentDate: '2026-12-11'),
          record(e(paymentDate: '2026-12-01')),
        ).paymentDate,
        const Date(2026, 12, 11),
        reason: 'it had one: the server\'s stands',
      );
      expect(
        expenseRestoredAfterUnlink(
          e(paymentDate: '2026-12-20'),
          record(e()),
        ).paymentDate,
        const Date(2026, 12, 20),
        reason: 'changed since: the server\'s stands',
      );
    });

    test('restores the reference only while it is the one the link set', () {
      expect(
        expenseRestoredAfterUnlink(
          e(reference: 'SQ *BLUE BOTTLE'),
          record(e()),
        ).transactionReference,
        '',
      );
      expect(
        expenseRestoredAfterUnlink(
          e(reference: 'Paid by card'),
          record(e()),
        ).transactionReference,
        'Paid by card',
      );
    });

    test('puts the amount back only while it is the bank amount', () {
      expect(
        expenseRestoredAfterUnlink(
          e(amount: '50.40'),
          record(e(), bankAmount: d('50.40')),
        ).amount,
        d('42.00'),
      );
      expect(
        expenseRestoredAfterUnlink(
          e(amount: '51.00'),
          record(e(), bankAmount: d('50.40')),
        ).amount,
        d('51.00'),
      );
    });
  });

  test('a new expense for a transaction: no payment date or reference', () {
    final t = BankTransaction.fromApi(
      lineApi('t9', amount: '64.99', vendorId: 'v_amazon', currencyId: '3'),
    );
    final out = expenseForTransaction(
      t,
      blank: e(paymentDate: '2026-12-01', reference: 'x'),
      shouldBeInvoiced: true,
      invoiceDocuments: true,
    );
    expect(out.amount, d('64.99'));
    expect(out.currencyId, '3');
    expect(out.vendorId, 'v_amazon');
    expect(out.date, const Date(2026, 12, 12));
    expect(out.shouldBeInvoiced, isTrue);
    expect(out.paymentDate, isNull);
    expect(out.transactionReference, '');
  });
}
