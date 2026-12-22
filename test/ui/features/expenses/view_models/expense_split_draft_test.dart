import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/view_models/expense_split_draft.dart';

Decimal d(String s) => Decimal.parse(s);

/// $127.93 with $9.48 of it tax, as the receipt in the design.
Expense _receipt({String tax2 = '0'}) => emptyExpense().copyWith(
  amount: d('127.93'),
  usesInclusiveTaxes: true,
  calculateTaxByAmount: true,
  taxName1: 'Sales tax',
  taxAmount1: d('9.48'),
  taxName2: 'City tax',
  taxAmount2: d(tax2),
  clientId: 'c1',
  categoryId: 'cat1',
  publicNotes: 'Office things',
  shouldBeInvoiced: true,
);

List<String> _amounts(ExpenseSplitDraft s) => [
  for (final r in s.rows) '${s.amountOf(r)}',
];

void main() {
  test('starts as the form\'s own expense and a blank one', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    expect(s.rows, hasLength(2));
    expect(s.rows.first.clientId, 'c1');
    expect(s.rows.first.categoryId, 'cat1');
    expect(s.rows.first.publicNotes, 'Office things');
    expect(s.rows.last.clientId, '');
    expect(_amounts(s), ['0', '0']);
    expect(s.status, ExpenseSplitStatus.amounts);
    expect(s.touched, isFalse);
  });

  test('one amount typed, the other is what is left', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    expect(_amounts(s), ['42.62', '85.31']);
    expect(s.status, ExpenseSplitStatus.ready);
    expect(s.taxIsShared, isTrue);
    expect(s.taxOf(s.rows[0], 0)! + s.taxOf(s.rows[1], 0)!, d('9.48'));

    // The other way round as well.
    final t = ExpenseSplitDraft(whole: _receipt());
    t.setAmount(t.rows[1], d('85.31'));
    expect(_amounts(t), ['42.62', '85.31']);
  });

  test('a third expense takes from the one still working itself out', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.addRow();
    expect(_amounts(s), ['42.62', '85.31', '0']);
    expect(s.status, ExpenseSplitStatus.amounts);
    s.setAmount(s.rows[2], d('20'));
    expect(_amounts(s), ['42.62', '65.31', '20']);
    expect(s.status, ExpenseSplitStatus.ready);
  });

  test('typed amounts are never changed: too little and too much are said', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.setAmount(s.rows[1], d('80'));
    expect(s.status, ExpenseSplitStatus.left);
    expect(s.difference, d('5.31'));
    s.setAmount(s.rows[1], d('90'));
    expect(s.status, ExpenseSplitStatus.over);
    expect(s.difference, d('4.69'));
    // One amount past the whole leaves nothing for the other.
    final t = ExpenseSplitDraft(whole: _receipt());
    t.setAmount(t.rows[0], d('200'));
    expect(_amounts(t), ['200', '0']);
    expect(t.status, ExpenseSplitStatus.over);
  });

  test('a part left out makes no expense and takes its share of the tax', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('25.35'));
    s.startLeavingOut();
    s.setLeftOut(d('17.27'));
    expect(_amounts(s), ['25.35', '85.31']);
    expect(s.status, ExpenseSplitStatus.ready);
    final made = s.build();
    expect(made.map((e) => e.grossAmount), [d('25.35'), d('85.31')]);
    expect(made.map((e) => e.taxAmount1), [d('1.88'), d('6.32')]);

    // One expense and the rest left out is enough of a split.
    s.removeRow(s.rows[0]);
    expect(s.rows, hasLength(1));
    expect(_amounts(s), ['110.66']);
    expect(s.status, ExpenseSplitStatus.ready);
    expect(s.canStopLeavingOut, isFalse);
    expect(s.canRemoveRow, isFalse);
  });

  group('two taxes', () {
    test('each expense\'s tax is asked for, the last one worked out', () {
      final s = ExpenseSplitDraft(whole: _receipt(tax2: '2'));
      s.setAmount(s.rows[0], d('42.62'));
      expect(s.taxTiers, [0, 1]);
      expect(s.taxOf(s.rows[0], 0), isNull);
      expect(s.status, ExpenseSplitStatus.taxesNeeded);
      s.setTax(s.rows[0], 0, d('0.32'));
      expect(s.taxOf(s.rows[1], 0), d('9.16'));
      expect(s.status, ExpenseSplitStatus.taxesNeeded);
      s.setTax(s.rows[0], 1, d('2'));
      expect(s.status, ExpenseSplitStatus.ready);
      expect(s.build().map((e) => (e.taxAmount1, e.taxAmount2)), [
        (d('0.32'), d('2')),
        (d('9.16'), d('0')),
      ]);
    });

    test('with a part left out nobody can say what is its tax', () {
      final s = ExpenseSplitDraft(whole: _receipt(tax2: '2'));
      s.setAmount(s.rows[0], d('42.62'));
      s.startLeavingOut();
      s.setLeftOut(d('10'));
      for (final tier in [0, 1]) {
        s.setTax(s.rows[0], tier, d('1'));
      }
      expect(s.status, ExpenseSplitStatus.taxesNeeded);
      s.setTax(s.rows[1], 0, d('8'));
      s.setTax(s.rows[1], 1, d('1'));
      expect(s.status, ExpenseSplitStatus.ready);
    });
  });

  test('a tax typed over leaves the rest to the others, never more', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.setTax(s.rows[0], 0, d('1'));
    expect(s.taxOf(s.rows[1], 0), d('8.48'));
    expect(s.taxIsShared, isFalse);
    expect(s.status, ExpenseSplitStatus.ready);
    s.setTax(s.rows[1], 0, d('8'));
    expect(s.status, ExpenseSplitStatus.taxLeft);
    s.setTax(s.rows[0], 0, d('50'));
    expect(s.status, ExpenseSplitStatus.taxOver);
  });

  test('a client picked turns on Should be invoiced, unless they chose', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    final row = s.rows[1];
    s.setClient(row, 'c2');
    expect(row.shouldBeInvoiced, isTrue);
    s.setClient(row, '');
    expect(row.shouldBeInvoiced, isFalse);
    s.setShouldBeInvoiced(row, value: false);
    s.setClient(row, 'c2');
    expect(row.shouldBeInvoiced, isFalse);
  });

  test('another client\'s part is invoiced in that client\'s currency', () {
    final whole = _receipt().copyWith(
      invoiceCurrencyId: '3',
      exchangeRate: d('0.5'),
      foreignAmount: d('63.965'),
    );
    Decimal rate({required String from, required String to}) =>
        from == '9' ? d('4') : d('2');
    final s = ExpenseSplitDraft(whole: whole, rateBetween: rate);
    s.setAmount(s.rows[0], d('27.93'));
    s.setClient(s.rows[1], 'c2', currencyId: '2');
    var made = s.build();
    expect(
      made.map((e) => (e.invoiceCurrencyId, e.exchangeRate, e.foreignAmount)),
      [('3', d('0.5'), d('13.965')), ('2', d('2'), d('200'))],
    );
    // A client with no currency of their own: the company's, not converted.
    s.setClient(s.rows[1], 'c3');
    made = s.build();
    expect(made[1].invoiceCurrencyId, '');
    expect(made[1].foreignAmount, d('0'));
    // The form's currency changed meanwhile: the rate is worked out again.
    s.setClient(s.rows[1], 'c2', currencyId: '2');
    s.reopenOn(whole.copyWith(currencyId: '9'));
    expect(s.build()[1].exchangeRate, d('4'));

    // One picked on the form with no client there is the user's own choice.
    final t = ExpenseSplitDraft(
      whole: whole.copyWith(clientId: ''),
      rateBetween: rate,
    );
    t.setAmount(t.rows[0], d('27.93'));
    t.setClient(t.rows[1], 'c2', currencyId: '2');
    expect(t.build()[1].invoiceCurrencyId, '3');
  });

  test('the receipt is shown to a client only where asked, and invoiced', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.setShowReceipt(s.rows[0], value: true);
    s.setShowReceipt(s.rows[1], value: true);
    expect(s.build().map((e) => e.invoiceDocuments), [true, false]);
  });

  test('reopening keeps what was entered, over the form as it is now', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.reopenOn(_receipt().copyWith(clientId: 'c9'));
    expect(s.rows.first.clientId, 'c9', reason: 'nobody had touched it');
    s.setAmount(s.rows[0], d('42.62'));
    s.reopenOn(_receipt().copyWith(amount: d('100')));
    expect(_amounts(s), ['42.62', '57.38']);
  });

  test('reopened, the first expense follows the form where it still did', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.setCategory(s.rows[0], 'mine');
    s.reopenOn(
      _receipt().copyWith(clientId: 'c9', categoryId: 'cat9', projectId: 'p9'),
    );
    expect(s.rows[0].clientId, 'c9');
    expect(s.rows[0].projectId, 'p9');
    expect(s.rows[0].categoryId, 'mine');
    expect(s.rows[1].clientId, '');
  });

  test('a tax taken off the form takes what was typed for it along', () {
    final s = ExpenseSplitDraft(whole: _receipt(tax2: '2'));
    s.setAmount(s.rows[0], d('42.62'));
    for (final tier in [0, 1]) {
      s.setTax(s.rows[0], tier, d('1'));
    }
    expect(s.status, ExpenseSplitStatus.ready);
    s.reopenOn(_receipt());
    expect(s.taxTiers, [0]);
    expect(s.status, ExpenseSplitStatus.ready);
  });

  test('an emptied field is left alone while typed in, then filled again', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.setAmount(s.rows[1], d('80'));
    s.setAmount(s.rows[1], null);
    expect(s.amountOf(s.rows[1]), d('0'));
    s.settle();
    expect(s.amountOf(s.rows[1]), d('85.31'));
    expect(s.status, ExpenseSplitStatus.ready);
  });

  test('an amount finer than a cent is saved as the field then shows it', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('63.965')); // 127.93/2
    expect(s.amountOf(s.rows[0]), d('63.965'), reason: 'still being typed');
    final other = s.amountOf(s.rows[1]);
    s.settle();
    expect(s.amountOf(s.rows[0]) + other, d('127.93'));
    expect(s.amountOf(s.rows[0]).scale, 2);
    expect(s.build().map((e) => e.amount), [s.amountOf(s.rows[0]), other]);
  });

  test('a yen receipt with tax on top splits in whole yen', () {
    final s = ExpenseSplitDraft(
      whole: emptyExpense().copyWith(
        amount: d('999'),
        taxName1: 'Tax',
        taxRate1: d('8'),
      ),
      precision: 0,
    );
    expect(s.total, d('1079'));
    s.setAmount(s.rows[0], d('500'));
    s.setAmount(s.rows[1], d('579'));
    expect(s.status, ExpenseSplitStatus.ready);
    final made = s.build();
    expect(made.map((e) => e.grossAmount), [d('500'), d('579')]);
    expect(
      made.every((e) => e.amount.scale == 0 && e.taxAmount1.scale == 0),
      isTrue,
    );
  });

  test('two taxes by rate cover it all, so they are shared', () {
    final s = ExpenseSplitDraft(
      whole: emptyExpense().copyWith(
        amount: d('99.99'),
        taxName1: 'GST',
        taxRate1: d('5'),
        taxName2: 'PST',
        taxRate2: d('7'),
      ),
    );
    s.setAmount(s.rows[0], d('40'));
    expect(s.status, ExpenseSplitStatus.ready);
    expect(s.taxIsShared, isTrue);
  });

  test('taxes typed past the receipt are a wrong sum, not a wrong expense', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.setTax(s.rows[0], 0, d('10'));
    expect(s.status, ExpenseSplitStatus.taxLeft);
  });

  test('settling says when it filled an emptied field', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('63.965'));
    expect(s.settle(), isFalse);
    s.setTax(s.rows[1], 0, null);
    // Ready, with all of the tax on the first: why Create settles first.
    expect(s.status, ExpenseSplitStatus.ready);
    expect(s.taxOf(s.rows[0], 0), d('9.48'));
    expect(s.settle(), isTrue);
    expect(s.taxOf(s.rows[1], 0), isNot(d('0')));
    expect(s.status, ExpenseSplitStatus.ready);
  });

  test('reopened in a coarser currency, typed amounts show what is saved', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setAmount(s.rows[0], d('42.62'));
    s.reopenOn(_receipt(), precision: 0);
    expect(s.amountOf(s.rows[0]), d('43'));
  });

  test('a kept client is not invoiced in the currency of the form\'s next', () {
    final a = _receipt().copyWith(clientId: 'a', invoiceCurrencyId: '');
    final s = ExpenseSplitDraft(whole: a);
    s.setAmount(s.rows[0], d('42.62'));
    s.setProject(s.rows[0], 'p1');
    s.reopenOn(
      a.copyWith(clientId: 'b', invoiceCurrencyId: '3', exchangeRate: d('0.9')),
    );
    final first = s.build().first;
    expect(first.clientId, 'a');
    expect(first.invoiceCurrencyId, '');
    expect(first.exchangeRate, d('1'));
  });

  test('another client takes no project of the last one with it', () {
    final s = ExpenseSplitDraft(whole: _receipt());
    s.setProject(s.rows[0], 'p1');
    s.setClient(s.rows[0], 'c1');
    expect(s.rows[0].projectId, 'p1');
    s.setClient(s.rows[0], 'c2');
    expect(s.rows[0].projectId, '');
  });

  test('a refund splits too', () {
    final s = ExpenseSplitDraft(
      whole: emptyExpense().copyWith(amount: d('-50')),
    );
    s.setAmount(s.rows[0], d('-20'));
    expect(_amounts(s), ['-20', '-30']);
    expect(s.status, ExpenseSplitStatus.ready);
    s.setAmount(s.rows[0], d('20'));
    expect(s.status, isNot(ExpenseSplitStatus.ready));
  });
}
