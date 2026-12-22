import 'dart:math';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_split.dart';

Decimal d(String s) => Decimal.parse(s);
Decimal sum(Iterable<Decimal> l) => l.fold(Decimal.zero, (a, b) => a + b);

Expense _whole({
  String amount = '127.93',
  bool inclusive = true,
  bool byAmount = true,
  List<String> taxes = const ['9.48', '0', '0'],
  List<String> rates = const ['0', '0', '0'],
  String foreign = '0',
}) => Expense.fromApi(
  ExpenseApi(
    amount: amount,
    foreignAmount: foreign,
    vendorId: 'v1',
    number: 'E-7',
    privateNotes: 'Card 1234',
    usesInclusiveTaxes: inclusive,
    calculateTaxByAmount: byAmount,
    taxName1: 'Tax',
    taxAmount1: taxes[0],
    taxAmount2: taxes[1],
    taxAmount3: taxes[2],
    taxRate1: rates[0],
    taxRate2: rates[1],
    taxRate3: rates[2],
    invoiceDocuments: true,
  ),
);

List<ExpenseSplitPart> _parts(List<String> gross) => [
  for (final g in gross) ExpenseSplitPart(gross: d(g)),
];

void main() {
  group('emailsPaidVendor', () {
    Vendor vendor({String email = 'a@b.co', bool sends = true}) =>
        Vendor.fromApi(
          VendorApi(
            id: 'v1',
            contacts: [VendorContactApi(email: email, sendEmail: sends)],
          ),
        );
    final paid = _whole().copyWith(
      vendorId: 'v1',
      paymentDate: Date.tryParse('2026-12-16'),
    );
    bool emails({bool notifies = true, Expense? expense, Vendor? to}) =>
        emailsPaidVendor(
          notifies: notifies,
          expense: expense ?? paid,
          vendor: to,
        );

    test('only when the server would send one', () {
      expect(emails(to: vendor()), isTrue);
      expect(emails(to: vendor(), notifies: false), isFalse);
      expect(emails(to: vendor(sends: false)), isFalse);
      expect(emails(to: vendor(email: '')), isFalse);
      expect(emails(), isFalse);
      expect(
        emails(to: vendor().copyWith(archivedAt: DateTime.utc(2026, 12))),
        isFalse,
      );
      expect(emails(to: vendor().copyWith(isDeleted: true)), isFalse);
      expect(
        emails(
          to: vendor(),
          expense: paid.copyWith(
            paymentDate: null,
            transactionReference: 'TX 1',
          ),
        ),
        isFalse,
      );
    });
  });

  group('shareByWeight', () {
    test('the odd cent goes to the share that lost the most', () {
      expect(shareByWeight(d('10'), [d('1'), d('1'), d('1')]), [
        d('3.34'),
        d('3.33'),
        d('3.33'),
      ]);
      expect(shareByWeight(d('0.05'), [d('1'), d('3')]), [
        d('0.01'),
        d('0.04'),
      ]);
    });

    test('no decimals, three, and a total finer than the currency', () {
      expect(shareByWeight(d('100'), [d('1'), d('2')], precision: 0), [
        d('33'),
        d('67'),
      ]);
      expect(
        sum(shareByWeight(d('3.251'), [d('1'), d('2')], precision: 3)),
        d('3.251'),
      );
      expect(sum(shareByWeight(d('1.2345'), [d('1'), d('2')])), d('1.2345'));
    });

    test('a refund shares down the same way', () {
      expect(shareByWeight(d('-10'), [d('-1'), d('-1'), d('-1')]), [
        d('-3.34'),
        d('-3.33'),
        d('-3.33'),
      ]);
    });

    test('no weights, no shares', () {
      expect(shareByWeight(d('5'), [d('0'), d('0')]), [d('0'), d('0')]);
    });

    test('always adds up, and no share is more than a step off', () {
      final random = Random(7);
      for (var n = 0; n < 2000; n++) {
        final precision = [0, 2, 3][random.nextInt(3)];
        Decimal money(int max) =>
            Decimal.fromInt(random.nextInt(max) + 1).shift(-precision);
        final total = money(1000000);
        final weights = [
          for (var i = 0; i < 2 + random.nextInt(9); i++) money(500000),
        ];
        final shares = shareByWeight(total, weights, precision: precision);
        expect(sum(shares), total);
        final all = sum(weights);
        for (final (i, s) in shares.indexed) {
          final off = (s.toRational() - (total * weights[i]) / all).abs();
          expect(off <= Decimal.one.shift(-precision).toRational(), isTrue);
        }
      }
    });
  });

  group('checkExpenseSplit', () {
    ExpenseSplitProblem? problem(Expense e, List<ExpenseSplitPart> p) =>
        checkExpenseSplit(e, p).problem;

    test('says what is in the way', () {
      expect(problem(_whole(), _parts(['42.62', '85.31'])), isNull);
      expect(
        problem(_whole(), _parts(['127.93'])),
        ExpenseSplitProblem.nothingToSplit,
      );
      expect(
        problem(
          _whole(amount: '0', taxes: ['0', '0', '0']),
          _parts(['0', '0']),
        ),
        ExpenseSplitProblem.nothingToSplit,
      );
      expect(
        problem(_whole(), _parts(['127.93', '0'])),
        ExpenseSplitProblem.partAmount,
      );
      expect(
        problem(_whole(), _parts(['130.00', '-2.07'])),
        ExpenseSplitProblem.partAmount,
      );
      expect(
        problem(_whole(), _parts(['42.62', '85.30'])),
        ExpenseSplitProblem.leftOver,
      );
    });

    test('left is below zero when the parts come to more', () {
      expect(
        checkExpenseSplit(_whole(), _parts(['42.62', '90'])).left,
        d('-4.69'),
      );
    });

    test('a refund splits into refunds', () {
      final refund = _whole(amount: '-20', taxes: ['-2', '0', '0']);
      expect(problem(refund, _parts(['-5', '-15'])), isNull);
    });

    test('what is left out counts, with its own share of the tax', () {
      final parts = _parts(['25.35', '85.31']);
      final check = checkExpenseSplit(_whole(), parts, leftOut: d('17.27'));
      expect(check.problem, isNull);
      expect(check.left, d('0'));
      final made = splitExpense(_whole(), parts, leftOut: d('17.27'));
      expect(sum(made.map((p) => p.grossAmount)), d('110.66'));
      expect(made.map((p) => p.taxAmount1), [d('1.88'), d('6.32')]);
      // One expense and the rest left out is a split too.
      expect(
        checkExpenseSplit(
          _whole(),
          _parts(['110.66']),
          leftOut: d('17.27'),
        ).problem,
        isNull,
      );
      expect(
        checkExpenseSplit(_whole(), _parts(['25']), leftOut: d('17')).problem,
        ExpenseSplitProblem.leftOver,
      );
    });

    test('typed taxes have to fit the part and come to each tax', () {
      final two = _whole(taxes: ['0.32', '2.96', '0']);
      List<ExpenseSplitPart> typed(List<String> a, List<String> b) => [
        ExpenseSplitPart(gross: d('42.62'), taxes: [for (final t in a) d(t)]),
        ExpenseSplitPart(gross: d('85.31'), taxes: [for (final t in b) d(t)]),
      ];
      expect(
        problem(two, typed(['0.32', '0', '0'], ['0', '2.96', '0'])),
        isNull,
      );
      // 3.28 in all, but under the wrong names.
      expect(
        problem(two, typed(['0', '0.32', '0'], ['2.96', '0', '0'])),
        ExpenseSplitProblem.taxLeftOver,
      );
      expect(
        problem(two, typed(['0.32', '50', '0'], ['0', '-47.04', '0'])),
        ExpenseSplitProblem.partTax,
      );
    });
  });

  test('tax is shared unless two amounts were typed', () {
    expect(sharesTaxByAmount(_whole()), isTrue);
    expect(sharesTaxByAmount(_whole(taxes: ['0.32', '2.96', '0'])), isFalse);
    // Two rates typed on the form each cover the whole expense.
    expect(
      sharesTaxByAmount(
        _whole(byAmount: false, taxes: ['0', '0', '0'], rates: ['5', '7', '0']),
      ),
      isTrue,
    );
  });

  group('splitExpense', () {
    for (final inclusive in [true, false]) {
      for (final byAmount in [true, false]) {
        test('the parts are the whole again: '
            '${inclusive ? 'inclusive' : 'exclusive'}, '
            'by ${byAmount ? 'amount' : 'rate'}', () {
          final whole = _whole(
            inclusive: inclusive,
            byAmount: byAmount,
            taxes: byAmount ? ['9.48', '0', '0'] : ['0', '0', '0'],
            rates: byAmount ? ['0', '0', '0'] : ['5', '7', '0'],
            foreign: '101.01',
          );
          final total = whole.grossAmount;
          final parts = splitExpense(whole, [
            ExpenseSplitPart(gross: d('42.62')),
            ExpenseSplitPart(gross: d('0.01')),
            ExpenseSplitPart(gross: total - d('42.63')),
          ]);
          expect(sum(parts.map((p) => p.grossAmount)), total);
          expect(sum(parts.map((p) => p.netAmount)), whole.netAmount);
          expect(
            sum(parts.map((p) => p.taxAmount1Computed)),
            whole.taxAmount1Computed,
          );
          expect(
            sum(parts.map((p) => p.taxAmount2Computed)),
            whole.taxAmount2Computed,
          );
          expect(sum(parts.map((p) => p.foreignAmount)), d('101.01'));
          expect(parts.every((p) => p.usesInclusiveTaxes == inclusive), isTrue);
        });
      }
    }

    test('a converted amount stays amount x rate, as the form keeps it', () {
      final whole = _whole().copyWith(
        exchangeRate: d('1.0837'),
        foreignAmount: d('127.93') * d('1.0837'),
      );
      final parts = splitExpense(whole, _parts(['42.62', '85.31']));
      for (final p in parts) {
        expect(p.foreignAmount, p.amount * p.exchangeRate);
      }
      expect(sum(parts.map((p) => p.foreignAmount)), whole.foreignAmount);
    });

    test('what each part keeps, and what is its own', () {
      final parts = splitExpense(_whole(), [
        ExpenseSplitPart(gross: d('42.62'), categoryId: 'office'),
        ExpenseSplitPart(
          gross: d('85.31'),
          clientId: 'c1',
          publicNotes: 'Dock',
          shouldBeInvoiced: true,
        ),
      ], partNote: (i, n) => 'Part $i of $n');
      expect(parts.map((p) => p.vendorId), ['v1', 'v1']);
      expect(parts.map((p) => p.number), ['E-7', '']);
      expect(parts.map((p) => p.categoryId), ['office', '']);
      expect(parts.map((p) => p.clientId), ['', 'c1']);
      expect(parts.map((p) => p.publicNotes), ['', 'Dock']);
      expect(parts.map((p) => p.shouldBeInvoiced), [false, true]);
      expect(parts.map((p) => p.privateNotes), [
        'Card 1234\nPart 1 of 2',
        'Card 1234\nPart 2 of 2',
      ]);
      expect(parts.any((p) => p.invoiceDocuments), isFalse);
      expect(parts.map((p) => p.taxName1), ['Tax', 'Tax']);
    });
  });
}
