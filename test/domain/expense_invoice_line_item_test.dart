import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';

void main() {
  // Run the produced line item through the invoice totals calculator with the
  // matching invoice-level inclusive flag, and return the invoice total. This
  // is the end-to-end check that matters: the invoice total must land on the
  // expense's (converted) gross regardless of inclusive mode or currency.
  Decimal invoiceTotalFor(Expense expense, {required bool invoiceInclusive}) {
    final item = expenseInvoiceLineItem(
      expense,
      invoiceInclusive: invoiceInclusive,
    );
    return computeTotals(
      BillingTotalsInput(
        lineItems: [item],
        discount: Decimal.zero,
        isAmountDiscount: true,
        usesInclusiveTaxes: invoiceInclusive,
      ),
      2,
    ).total;
  }

  group('expenseInvoiceLineItem', () {
    test('exclusive-tax expense → bills net + tax = expense gross', () {
      final expense = Expense.fromApi(
        const ExpenseApi(amount: '100', taxName1: 'GST', taxRate1: '10'),
      );
      // `invoiceExpense` seeds the new invoice exclusive (= the expense mode).
      final item = expenseInvoiceLineItem(expense, invoiceInclusive: false);
      expect(item.cost, Decimal.fromInt(100)); // net == amount for exclusive
      expect(item.taxRate1, Decimal.fromInt(10));
      expect(item.taxName1, 'GST');
      expect(
        invoiceTotalFor(expense, invoiceInclusive: false),
        Decimal.fromInt(110),
      );
    });

    test('custom values carry over slot for slot', () {
      // As the server does when it invoices a project's expenses, and React
      // does for "Invoice expense". The line shows them under the company's
      // product1..4 labels.
      final expense = Expense.fromApi(
        const ExpenseApi(
          amount: '10',
          customValue1: 'Receipt 42',
          customValue4: 'yes',
        ),
      );
      final item = expenseInvoiceLineItem(expense, invoiceInclusive: false);
      expect(item.customValue1, 'Receipt 42');
      expect(item.customValue2, '');
      expect(item.customValue4, 'yes');
    });

    test('inclusive-tax expense → no over-bill (total == gross, not 110)', () {
      final expense = Expense.fromApi(
        const ExpenseApi(
          amount: '100',
          taxName1: 'GST',
          taxRate1: '10',
          usesInclusiveTaxes: true,
        ),
      );
      // `invoiceExpense` seeds the new invoice inclusive (= the expense mode).
      final item = expenseInvoiceLineItem(expense, invoiceInclusive: true);
      expect(item.cost, Decimal.fromInt(100)); // gross == amount for inclusive
      // Pre-fix this billed 110 (tax added on top of an already-inclusive 100).
      expect(
        invoiceTotalFor(expense, invoiceInclusive: true),
        Decimal.fromInt(100),
      );
    });

    test('foreign-currency expense → billed in the invoice currency', () {
      final expense = Expense.fromApi(
        const ExpenseApi(
          amount: '100',
          taxName1: 'GST',
          taxRate1: '10',
          invoiceCurrencyId: '2',
          exchangeRate: '1.2',
          foreignAmount: '120',
        ),
      );
      final item = expenseInvoiceLineItem(expense, invoiceInclusive: false);
      expect(item.cost, Decimal.fromInt(120)); // net(100) × fx(1.2)
      // Converted gross = 110 × 1.2 = 132.
      expect(
        invoiceTotalFor(expense, invoiceInclusive: false),
        Decimal.fromInt(132),
      );
    });

    // L1: a by-amount expense must carry its tax as a derived line rate so the
    // invoice keeps a per-tax-name breakdown — not fold it silently into cost.
    Map<String, Decimal> breakdownFor(
      Expense expense, {
      required bool invoiceInclusive,
    }) {
      final item = expenseInvoiceLineItem(
        expense,
        invoiceInclusive: invoiceInclusive,
      );
      return computeTotals(
        BillingTotalsInput(
          lineItems: [item],
          discount: Decimal.zero,
          isAmountDiscount: true,
          usesInclusiveTaxes: invoiceInclusive,
        ),
        2,
      ).taxBreakdown;
    }

    test(
      'by-amount tax (exclusive invoice) → derived rate + tax breakdown',
      () {
        final expense = Expense.fromApi(
          const ExpenseApi(
            amount: '100',
            taxName1: 'GST',
            taxAmount1: '8',
            calculateTaxByAmount: true,
          ),
        );
        final item = expenseInvoiceLineItem(expense, invoiceInclusive: false);
        expect(item.cost, Decimal.fromInt(100)); // net base, tax added on top
        expect(item.taxName1, 'GST');
        expect(item.taxRate1, Decimal.fromInt(8)); // 8 / 100 * 100
        expect(
          invoiceTotalFor(expense, invoiceInclusive: false),
          Decimal.fromInt(108),
        );
        // The tax is attributed to its name, not dropped.
        expect(
          breakdownFor(expense, invoiceInclusive: false)['GST'],
          Decimal.fromInt(8),
        );
      },
    );

    test(
      'by-amount tax (inclusive invoice) → total stays gross, tax extracted',
      () {
        final expense = Expense.fromApi(
          const ExpenseApi(
            amount: '100',
            taxName1: 'GST',
            taxAmount1: '8',
            calculateTaxByAmount: true,
          ),
        );
        final item = expenseInvoiceLineItem(expense, invoiceInclusive: true);
        expect(item.cost, Decimal.fromInt(108)); // gross base
        expect(item.taxName1, 'GST');
        expect(item.taxRate1, Decimal.fromInt(8));
        expect(
          invoiceTotalFor(expense, invoiceInclusive: true),
          Decimal.fromInt(108),
        );
        expect(
          breakdownFor(expense, invoiceInclusive: true)['GST'],
          Decimal.fromInt(8),
        );
      },
    );
  });

  group('expenseInvoiceLineItem markup', () {
    Decimal d(String v) => Decimal.parse(v);
    BillingTotalsResult totals(LineItem item, {required bool inclusive}) =>
        computeTotals(
          BillingTotalsInput(
            lineItems: [item],
            discount: Decimal.zero,
            isAmountDiscount: true,
            usesInclusiveTaxes: inclusive,
          ),
          2,
        );

    test('exclusive invoice: the net is marked up, the tax goes on top', () {
      final expense = Expense.fromApi(
        const ExpenseApi(amount: '100', taxName1: 'GST', taxRate1: '10'),
      );
      final item = expenseInvoiceLineItem(
        expense,
        invoiceInclusive: false,
        markupPercent: d('10'),
      );
      expect(item.cost, d('110'));
      expect(item.taxRate1, d('10'));
      final t = totals(item, inclusive: false);
      expect(t.total, d('121'));
      expect(t.taxBreakdown['GST'], d('11'));
    });

    test('inclusive invoice: the gross is marked up, the tax extracted', () {
      final expense = Expense.fromApi(
        const ExpenseApi(
          amount: '110',
          taxName1: 'GST',
          taxRate1: '10',
          usesInclusiveTaxes: true,
        ),
      );
      final item = expenseInvoiceLineItem(
        expense,
        invoiceInclusive: true,
        markupPercent: d('10'),
      );
      expect(item.cost, d('121'));
      expect(item.taxRate1, d('10'));
      final t = totals(item, inclusive: true);
      expect(t.total, d('121'));
      expect(t.taxBreakdown['GST'], d('11'));
    });

    test('applies after the currency conversion', () {
      final expense = Expense.fromApi(
        const ExpenseApi(
          amount: '100',
          taxName1: 'GST',
          taxRate1: '10',
          invoiceCurrencyId: '2',
          exchangeRate: '1.2',
          foreignAmount: '120',
        ),
      );
      final item = expenseInvoiceLineItem(
        expense,
        invoiceInclusive: false,
        markupPercent: d('25'),
      );
      expect(item.cost, d('150')); // 100 × 1.2 × 1.25
      expect(totals(item, inclusive: false).total, d('165'));
    });

    for (final inclusive in [false, true]) {
      test('by-amount tax keeps its rate, so the line totals the marked-up '
          'gross (inclusive: $inclusive)', () {
        final expense = Expense.fromApi(
          const ExpenseApi(
            amount: '100',
            taxName1: 'GST',
            taxAmount1: '10',
            calculateTaxByAmount: true,
          ),
        );
        final item = expenseInvoiceLineItem(
          expense,
          invoiceInclusive: inclusive,
          markupPercent: d('10'),
        );
        // Reconstructed against the unmarked-up net: 10 / 100.
        expect(item.taxRate1, d('10'));
        expect(item.cost, inclusive ? d('121') : d('110'));
        final t = totals(item, inclusive: inclusive);
        // The expense's gross (110) marked up by 10 %.
        expect(t.total, d('121'));
        expect(t.taxBreakdown['GST'], d('11'));
      });
    }

    test('zero or negative markup leaves the line exactly as without one', () {
      final expense = Expense.fromApi(
        const ExpenseApi(
          amount: '10.01',
          taxName1: 'GST',
          taxRate1: '7.5',
          invoiceCurrencyId: '2',
          exchangeRate: '1.2345',
          foreignAmount: '12.36',
        ),
      );
      final plain = expenseInvoiceLineItem(expense, invoiceInclusive: false);
      // No markup, no rounding: the converted cost as it always was.
      expect(plain.cost, d('12.357345'));
      expect(
        expenseInvoiceLineItem(
          expense,
          invoiceInclusive: false,
          markupPercent: Decimal.zero,
        ),
        plain,
      );
      expect(
        expenseInvoiceLineItem(
          expense,
          invoiceInclusive: false,
          markupPercent: d('-15'),
        ),
        plain,
      );
    });

    test('a marked-up cost is rounded to the invoice currency precision', () {
      final expense = Expense.fromApi(const ExpenseApi(amount: '10.01'));
      LineItem at(int precision) => expenseInvoiceLineItem(
        expense,
        invoiceInclusive: false,
        markupPercent: d('12.5'),
        precision: precision,
      );
      // 10.01 × 1.125 = 11.26125
      expect(at(2).cost, d('11.26'));
      expect(at(0).cost, d('11'));
      expect(at(3).cost, d('11.261'));
    });
  });

  group('parseExpenseMarkupPercent', () {
    Decimal d(String v) => Decimal.parse(v);

    test('blank is no markup', () {
      expect(parseExpenseMarkupPercent(null), Decimal.zero);
      expect(parseExpenseMarkupPercent(''), Decimal.zero);
      expect(parseExpenseMarkupPercent('  '), Decimal.zero);
    });

    test('plain numbers, a trailing percent sign, the bounds', () {
      expect(parseExpenseMarkupPercent('15'), d('15'));
      expect(parseExpenseMarkupPercent(' 12.5 % '), d('12.5'));
      expect(parseExpenseMarkupPercent('0'), Decimal.zero);
      expect(parseExpenseMarkupPercent('1000'), d('1000'));
      expect(parseExpenseMarkupPercent('.5'), d('0.5'));
    });

    test('up to four decimal places', () {
      expect(parseExpenseMarkupPercent('1.2345'), d('1.2345'));
      expect(parseExpenseMarkupPercent('1.23450'), d('1.2345'));
      expect(parseExpenseMarkupPercent('1.23456'), isNull);
    });

    test('a decimal comma', () {
      expect(
        parseExpenseMarkupPercent('12,5', useCommaAsDecimalPlace: true),
        d('12.5'),
      );
      expect(
        parseExpenseMarkupPercent('7,25%', useCommaAsDecimalPlace: true),
        d('7.25'),
      );
    });

    test('out of range or not a number is null, never zero', () {
      expect(parseExpenseMarkupPercent('-5'), isNull);
      expect(parseExpenseMarkupPercent('1000.0001'), isNull);
      expect(parseExpenseMarkupPercent('1001'), isNull);
      expect(parseExpenseMarkupPercent('abc'), isNull);
      expect(parseExpenseMarkupPercent('10x'), isNull);
      expect(parseExpenseMarkupPercent('5*2'), isNull);
      expect(parseExpenseMarkupPercent('%'), Decimal.zero);
      expect(parseExpenseMarkupPercent('.'), isNull);
      expect(parseExpenseMarkupPercent('1.2.3'), isNull);
    });

    test('isValidExpenseMarkupPercent', () {
      expect(isValidExpenseMarkupPercent(Decimal.zero), isTrue);
      expect(isValidExpenseMarkupPercent(d('1000')), isTrue);
      expect(isValidExpenseMarkupPercent(d('0.0001')), isTrue);
      expect(isValidExpenseMarkupPercent(d('0.00001')), isFalse);
      expect(isValidExpenseMarkupPercent(d('-0.01')), isFalse);
    });
  });

  // invoiceninja/ui#3382 — the bulk Invoice / Add to invoice selection rule.
  group('isBulkBillableExpense', () {
    Expense e({
      String id = 'e1',
      bool shouldBeInvoiced = true,
      String invoiceId = '',
      bool deleted = false,
    }) => Expense.fromApi(
      ExpenseApi(
        id: id,
        shouldBeInvoiced: shouldBeInvoiced,
        invoiceId: invoiceId,
        isDeleted: deleted,
      ),
    );

    test('marked to be invoiced and not yet invoiced', () {
      expect(isBulkBillableExpense(e()), isTrue);
    });

    test('not when it is not marked to be invoiced', () {
      expect(isBulkBillableExpense(e(shouldBeInvoiced: false)), isFalse);
    });

    test('not when already invoiced, deleted, or unsynced', () {
      expect(isBulkBillableExpense(e(invoiceId: 'inv1')), isFalse);
      expect(isBulkBillableExpense(e(deleted: true)), isFalse);
      expect(isBulkBillableExpense(e(id: 'tmp_1')), isFalse);
    });
  });

  group('bulkBillableSelection', () {
    Expense e(String id, {String clientId = 'c1', String invoiceId = ''}) =>
        Expense.fromApi(
          ExpenseApi(
            id: id,
            clientId: clientId,
            shouldBeInvoiced: true,
            invoiceId: invoiceId,
          ),
        );

    test('keeps the billable rows; the rest are what the toast reports', () {
      final s = bulkBillableSelection([e('a'), e('b', invoiceId: 'inv1')]);
      expect(s.billable.map((x) => x.id), ['a']);
      expect(s.multipleClients, isFalse);
    });

    test('an invoiced row of another client does not block the rest', () {
      final s = bulkBillableSelection([
        e('a'),
        e('b', clientId: 'c2', invoiceId: 'inv1'),
      ]);
      expect(s.multipleClients, isFalse);
      expect(s.billable.map((x) => x.id), ['a']);
    });

    test('two clients among the billable rows can not share an invoice', () {
      expect(
        bulkBillableSelection([e('a'), e('b', clientId: 'c2')]).multipleClients,
        isTrue,
      );
    });
  });
}
