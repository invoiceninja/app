/// Where an expense's values came from, for the label under each field
/// (`docs/expense-value-sources.md`): From receipt (a read on this form,
/// drawn by `ReceiptFieldMarker`), From bank, From rule, From history.
///
/// A label shows only while the field still holds that source's value, so a
/// value the user changed says nothing: [bankSourcesFor] is a pure function
/// of the draft and its bank line, worked out again on every build.
library;

import 'dart:async';

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';

enum ExpenseValueSource { receipt, bank, rule, history }

/// A field a source label can sit under.
enum ExpenseSourcedField { amount, date, currency, vendor, category }

/// One field's source, as its label reads.
class SourcedValue {
  const SourcedValue(this.source, {this.ruleName, this.ruleDeleted = false});
  final ExpenseValueSource source;

  /// The rule's name, for [ExpenseValueSource.rule]; null when the rule is
  /// deleted or has no name.
  final String? ruleName;

  /// The rule that set the value has since been deleted.
  final bool ruleDeleted;

  @override
  bool operator ==(Object other) =>
      other is SourcedValue &&
      other.source == source &&
      other.ruleName == ruleName &&
      other.ruleDeleted == ruleDeleted;

  @override
  int get hashCode => Object.hash(source, ruleName, ruleDeleted);

  @override
  String toString() => 'SourcedValue($source, $ruleName, $ruleDeleted)';
}

/// The bank line behind an expense, and the rule that matched it.
class ExpenseBankOrigin {
  const ExpenseBankOrigin({required this.transaction, this.rule});
  final BankTransaction transaction;

  /// The rule [transaction] names (`bank_transaction_rule_id`), as this
  /// device holds it: null when it holds none, soft-deleted rows included.
  final TransactionRule? rule;
}

/// The labels [draft]'s fields carry because a bank line is behind it:
/// amount, date and currency From bank while they still equal the line's;
/// vendor and category From rule while they equal what the matching rule
/// sets.
///
/// Only the rule itself vouches for a vendor or category. The line's own
/// `vendor_id` / `ninja_category_id` are no proof: converting it overwrites
/// them with whatever the user picked (`MatchBankTransactions`), so a rule
/// this device doesn't hold labels nothing. A soft-deleted rule still
/// carries what it set, and reads as deleted.
Map<ExpenseSourcedField, SourcedValue> bankSourcesFor(
  Expense draft,
  ExpenseBankOrigin? origin,
) {
  if (origin == null) return const {};
  final t = origin.transaction;
  if (draft.transactionId.isEmpty || draft.transactionId != t.id) {
    return const {};
  }
  const bank = SourcedValue(ExpenseValueSource.bank);
  final out = <ExpenseSourcedField, SourcedValue>{
    // The field shows `amount`, so that is what must equal the line. With
    // exclusive taxes the gross may equal it while the field holds the net,
    // which the bank never said. A zero amount is a blank field.
    if (t.amount != Decimal.zero && t.amount == draft.amount)
      ExpenseSourcedField.amount: bank,
    if (t.date != null && t.date == draft.date) ExpenseSourcedField.date: bank,
    if (t.currencyId.isNotEmpty && t.currencyId == draft.currencyId)
      ExpenseSourcedField.currency: bank,
  };
  final rule = origin.rule;
  if (t.transactionRuleId.isNotEmpty &&
      rule != null &&
      rule.id == t.transactionRuleId) {
    final name = rule.name.trim();
    final value = SourcedValue(
      ExpenseValueSource.rule,
      ruleName: rule.isDeleted || name.isEmpty ? null : name,
      ruleDeleted: rule.isDeleted,
    );
    if (rule.vendorId.isNotEmpty && rule.vendorId == draft.vendorId) {
      out[ExpenseSourcedField.vendor] = value;
    }
    if (rule.categoryId.isNotEmpty && rule.categoryId == draft.categoryId) {
      out[ExpenseSourcedField.category] = value;
    }
  }
  return out;
}

/// The bank line [transaction] emits, with the rule it names from
/// [rule] (re-subscribed when the line names another). Both are device-store
/// watches, never the network. Emits null while the line is absent.
Stream<ExpenseBankOrigin?> watchExpenseBankOrigin({
  required Stream<BankTransaction?> transaction,
  required Stream<TransactionRule?> Function(String ruleId) rule,
}) {
  late final StreamController<ExpenseBankOrigin?> out;
  StreamSubscription<BankTransaction?>? lineSub;
  StreamSubscription<TransactionRule?>? ruleSub;
  BankTransaction? line;
  TransactionRule? matched;
  String ruleId = '';

  void emit() {
    if (out.isClosed) return;
    final t = line;
    out.add(
      t == null ? null : ExpenseBankOrigin(transaction: t, rule: matched),
    );
  }

  out = StreamController<ExpenseBankOrigin?>(
    onListen: () {
      lineSub = transaction.listen(
        (next) {
          line = next;
          final id = next?.transactionRuleId ?? '';
          if (id != ruleId) {
            ruleId = id;
            matched = null;
            unawaited(ruleSub?.cancel());
            ruleSub = id.isEmpty
                ? null
                : rule(id).listen((r) {
                    matched = r;
                    emit();
                  }, onError: out.addError);
          }
          emit();
        },
        onError: out.addError,
        onDone: () => unawaited(out.close()),
      );
    },
    onCancel: () async {
      await ruleSub?.cancel();
      await lineSub?.cancel();
    },
  );
  return out.stream;
}
