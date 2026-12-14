import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/transaction_rule_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';

/// docs/expense-value-sources.md: which fields of a bank-made expense say
/// From bank / From rule, as a pure function of the draft.
void main() {
  BankTransaction line({
    String id = 'bt1',
    String amount = '38.50',
    String currencyId = '1',
    String date = '2026-12-11',
    String ruleId = '',
    String vendorId = '',
    String categoryId = '',
  }) => BankTransaction.fromApi(
    BankTransactionApi.fromJson({
      'id': id,
      'amount': amount,
      'currency_id': currencyId,
      'date': date,
      'base_type': 'DEBIT',
      'bank_transaction_rule_id': ruleId,
      'vendor_id': vendorId,
      'ninja_category_id': categoryId,
    }),
  );

  TransactionRule rule({
    String id = 'r1',
    String name = 'Coffee shops',
    String vendorId = 'v1',
    String categoryId = 'c1',
    bool deleted = false,
  }) => TransactionRule.fromApi(
    TransactionRuleApi.fromJson({
      'id': id,
      'name': name,
      'vendor_id': vendorId,
      'category_id': categoryId,
      'is_deleted': deleted,
    }),
  );

  Expense expense({
    String transactionId = 'bt1',
    String amount = '38.50',
    String currencyId = '1',
    Date? date,
    String vendorId = 'v1',
    String categoryId = 'c1',
  }) => emptyExpense().copyWith(
    id: 'e1',
    transactionId: transactionId,
    amount: Decimal.parse(amount),
    currencyId: currencyId,
    date: date ?? Date(2026, 12, 11),
    vendorId: vendorId,
    categoryId: categoryId,
  );

  const bank = SourcedValue(ExpenseValueSource.bank);
  const fromRule = SourcedValue(
    ExpenseValueSource.rule,
    ruleName: 'Coffee shops',
  );

  group('From bank', () {
    test('amount, date and currency equal to the line are labelled', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(transaction: line()),
      );
      expect(out, {
        ExpenseSourcedField.amount: bank,
        ExpenseSourcedField.date: bank,
        ExpenseSourcedField.currency: bank,
      });
    });

    test('a changed value loses its label, the others keep theirs', () {
      final origin = ExpenseBankOrigin(transaction: line());
      expect(
        bankSourcesFor(expense(amount: '38.49'), origin).keys,
        unorderedEquals([
          ExpenseSourcedField.date,
          ExpenseSourcedField.currency,
        ]),
      );
      expect(
        bankSourcesFor(expense(date: Date(2026, 12, 12)), origin).keys,
        unorderedEquals([
          ExpenseSourcedField.amount,
          ExpenseSourcedField.currency,
        ]),
      );
      expect(
        bankSourcesFor(expense(currencyId: '2'), origin).keys,
        unorderedEquals([ExpenseSourcedField.amount, ExpenseSourcedField.date]),
      );
    });

    test('the same amount written differently is the same amount', () {
      final out = bankSourcesFor(
        expense(amount: '38.5'),
        ExpenseBankOrigin(transaction: line(amount: '38.500')),
      );
      expect(out[ExpenseSourcedField.amount], bank);
    });

    test('an inclusive tax leaves the amount the line\'s', () {
      final draft = expense().copyWith(
        usesInclusiveTaxes: true,
        calculateTaxByAmount: true,
        taxName1: 'VAT',
        taxAmount1: Decimal.parse('3.50'),
      );
      expect(draft.grossAmount, Decimal.parse('38.50'));
      final out = bankSourcesFor(draft, ExpenseBankOrigin(transaction: line()));
      expect(out[ExpenseSourcedField.amount], bank);
    });

    test('a net amount whose gross equals the line is not the bank\'s', () {
      // The field shows the net, 35.00: the bank never said that figure.
      final draft = expense(amount: '35.00').copyWith(
        usesInclusiveTaxes: false,
        calculateTaxByAmount: true,
        taxName1: 'VAT',
        taxAmount1: Decimal.parse('3.50'),
      );
      expect(draft.grossAmount, Decimal.parse('38.50'));
      final out = bankSourcesFor(draft, ExpenseBankOrigin(transaction: line()));
      expect(out.containsKey(ExpenseSourcedField.amount), isFalse);
    });

    test('a zero line labels no blank amount', () {
      final out = bankSourcesFor(
        expense(amount: '0'),
        ExpenseBankOrigin(transaction: line(amount: '0')),
      );
      expect(out.containsKey(ExpenseSourcedField.amount), isFalse);
    });

    test('a line with no date or currency labels neither', () {
      final out = bankSourcesFor(
        expense(currencyId: ''),
        ExpenseBankOrigin(
          transaction: line(date: '', currencyId: ''),
        ),
      );
      expect(out.keys, [ExpenseSourcedField.amount]);
    });

    test('a different transaction, or none, labels nothing', () {
      final origin = ExpenseBankOrigin(transaction: line(ruleId: 'r1'));
      expect(bankSourcesFor(expense(transactionId: 'bt2'), origin), isEmpty);
      expect(bankSourcesFor(expense(transactionId: ''), origin), isEmpty);
      expect(bankSourcesFor(expense(), null), isEmpty);
    });
  });

  group('From rule', () {
    test('vendor and category equal to what the rule sets, with its name', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(
          transaction: line(ruleId: 'r1'),
          rule: rule(),
        ),
      );
      expect(out[ExpenseSourcedField.vendor], fromRule);
      expect(out[ExpenseSourcedField.category], fromRule);
    });

    test('a vendor or category the user changed is not labelled', () {
      final origin = ExpenseBankOrigin(
        transaction: line(ruleId: 'r1'),
        rule: rule(),
      );
      final vendorChanged = bankSourcesFor(expense(vendorId: 'v2'), origin);
      expect(vendorChanged.containsKey(ExpenseSourcedField.vendor), isFalse);
      expect(vendorChanged[ExpenseSourcedField.category], fromRule);
      final categoryChanged = bankSourcesFor(expense(categoryId: ''), origin);
      expect(
        categoryChanged.containsKey(ExpenseSourcedField.category),
        isFalse,
      );
      expect(categoryChanged[ExpenseSourcedField.vendor], fromRule);
    });

    test('a rule that sets no category labels only the vendor', () {
      final out = bankSourcesFor(
        expense(categoryId: ''),
        ExpenseBankOrigin(
          transaction: line(ruleId: 'r1'),
          rule: rule(categoryId: ''),
        ),
      );
      expect(out.containsKey(ExpenseSourcedField.category), isFalse);
      expect(out[ExpenseSourcedField.vendor], fromRule);
    });

    test('a deleted rule still vouches for what it set, read as deleted', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(
          transaction: line(ruleId: 'r1'),
          rule: rule(deleted: true),
        ),
      );
      const deleted = SourcedValue(ExpenseValueSource.rule, ruleDeleted: true);
      expect(out[ExpenseSourcedField.vendor], deleted);
      expect(out[ExpenseSourcedField.category], deleted);
    });

    test('a rule this device lacks labels nothing: the line\'s own vendor '
        'and category are the conversion\'s pick, not the rule\'s', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(
          transaction: line(ruleId: 'r1', vendorId: 'v1', categoryId: 'c1'),
        ),
      );
      expect(out.containsKey(ExpenseSourcedField.vendor), isFalse);
      expect(out.containsKey(ExpenseSourcedField.category), isFalse);
      expect(out[ExpenseSourcedField.amount], bank);
    });

    test('a rule other than the one the line names labels nothing', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(
          transaction: line(ruleId: 'r2'),
          rule: rule(),
        ),
      );
      expect(out.containsKey(ExpenseSourcedField.vendor), isFalse);
    });

    test('a line no rule matched labels no vendor or category', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(transaction: line(), rule: rule()),
      );
      expect(out.containsKey(ExpenseSourcedField.vendor), isFalse);
      expect(out.containsKey(ExpenseSourcedField.category), isFalse);
    });

    test('a rule with no name reads plain From rule', () {
      final out = bankSourcesFor(
        expense(),
        ExpenseBankOrigin(
          transaction: line(ruleId: 'r1'),
          rule: rule(name: ' '),
        ),
      );
      expect(
        out[ExpenseSourcedField.vendor],
        const SourcedValue(ExpenseValueSource.rule),
      );
    });
  });

  group('watchExpenseBankOrigin', () {
    test(
      'pairs the line with the rule it names, and follows a new one',
      () async {
        final lines = StreamController<BankTransaction?>();
        final rules = <String, StreamController<TransactionRule?>>{};
        final seen = <ExpenseBankOrigin?>[];
        final sub = watchExpenseBankOrigin(
          transaction: lines.stream,
          rule: (id) =>
              (rules[id] = StreamController<TransactionRule?>()).stream,
        ).listen(seen.add);
        addTearDown(sub.cancel);

        lines.add(line(ruleId: 'r1'));
        await pumpEventQueue();
        expect(seen.single!.rule, isNull);
        rules['r1']!.add(rule());
        await pumpEventQueue();
        expect(seen.last!.rule!.id, 'r1');

        lines.add(line(ruleId: 'r2'));
        await pumpEventQueue();
        expect(seen.last!.rule, isNull, reason: 'r1 no longer applies');
        expect(rules['r1']!.hasListener, isFalse);
        rules['r2']!.add(rule(id: 'r2'));
        await pumpEventQueue();
        expect(seen.last!.rule!.id, 'r2');

        lines.add(null);
        await pumpEventQueue();
        expect(seen.last, isNull);
        expect(rules['r2']!.hasListener, isFalse);
      },
    );

    test('cancelling stops both watches', () async {
      final lines = StreamController<BankTransaction?>();
      final r1 = StreamController<TransactionRule?>();
      final sub = watchExpenseBankOrigin(
        transaction: lines.stream,
        rule: (_) => r1.stream,
      ).listen((_) {});
      lines.add(line(ruleId: 'r1'));
      await pumpEventQueue();
      expect(r1.hasListener, isTrue);
      await sub.cancel();
      expect(lines.hasListener, isFalse);
      expect(r1.hasListener, isFalse);
    });
  });
}
