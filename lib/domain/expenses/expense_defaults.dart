/// Smarter defaults for New Expense, worked out from what this device holds:
/// the category a vendor's expenses usually go under, and whether a client's
/// expenses are usually billed (`docs/expense-value-sources.md`).
///
/// Both are pure functions over rows the caller reads
/// (`ExpenseRepository.recentExpensesForVendor` / `recentExpensesForClient`)
/// and return the prediction with its evidence, so the label can say
/// "From history · 7 of 9". They only predict: deciding whether the form
/// takes a prediction is the caller's, in this order for the category:
///
/// 1. a bank rule actually applied to this expense (its From rule label,
///    `bankSourcesFor`): the line was filed by it, so it wins;
/// 2. the user's own pick: never overwritten, by a prediction or anything
///    else;
/// 3. the prediction here (history, else a rule that would match);
/// 4. nothing: the category stays blank.
///
/// For the billable flag, a [BillablePrediction] stands in place of the
/// company's `mark_expenses_invoiceable` default, never over the user's own
/// choice; with none the company default stays.
library;

import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/transaction_rules/rule_evaluator.dart';

/// How far back the history reads: about a year, so a category the vendor
/// was filed under long ago doesn't outvote what the user does now.
const int kExpenseHistoryWindowDays = 365;

/// At most this many of the newest expenses in the window are read.
const int kExpenseHistoryLimit = 50;

/// The first date inside the history window, counted back from [today].
Date expenseHistorySince(Date today) =>
    today.addDays(-kExpenseHistoryWindowDays);

enum CategoryPredictionKind {
  /// The category more than half of the vendor's recent expenses used.
  mostUsed,

  /// No clear favourite: the category of the vendor's newest expense that
  /// has one, over all time, as New Expense has always filled it
  /// (invoiceninja#2140).
  last,

  /// No history: a live bank rule that files this vendor sets it.
  rule,
}

/// A predicted category and the evidence for it.
class CategoryPrediction {
  const CategoryPrediction({
    required this.categoryId,
    required this.kind,
    this.uses = 0,
    this.outOf = 0,
    this.ruleId = '',
    this.ruleName = '',
  });

  final String categoryId;
  final CategoryPredictionKind kind;

  /// How many of the vendor's recent expenses used [categoryId]: the "7" of
  /// "7 of 9". Always 1 for [CategoryPredictionKind.last]; 0 for a rule.
  final int uses;

  /// How many recent expenses the vendor has, categorised or not: the "9".
  /// 0 for a rule.
  final int outOf;

  /// The rule behind a [CategoryPredictionKind.rule] prediction.
  final String ruleId;
  final String ruleName;

  @override
  bool operator ==(Object other) =>
      other is CategoryPrediction &&
      other.categoryId == categoryId &&
      other.kind == kind &&
      other.uses == uses &&
      other.outOf == outOf &&
      other.ruleId == ruleId &&
      other.ruleName == ruleName;

  @override
  int get hashCode =>
      Object.hash(categoryId, kind, uses, outOf, ruleId, ruleName);

  @override
  String toString() =>
      'CategoryPrediction($categoryId, $kind, $uses of $outOf'
      '${ruleId.isEmpty ? '' : ', rule $ruleId'})';
}

/// The category a new expense with this vendor is likely to go under.
///
/// [vendorExpenses] are the vendor's recent expenses, newest first, as
/// `recentExpensesForVendor` reads them (deleted ones are skipped here too).
/// [isUsableCategory] passes over a category that can no longer be picked
/// (archived or deleted); by default any non-blank one counts.
///
/// - **Most used**: the category used most often wins when it is more than
///   half of all [vendorExpenses], uncategorised ones and those whose
///   category can no longer be picked included, so the label's "N of M" is
///   always a true majority. A tie on count goes to the one used most
///   recently (under the majority rule a tie can't pass, but the order is
///   fixed for whoever loosens it).
/// - **Last**: otherwise the newest expense's category, as before: the
///   newest in [vendorExpenses] that has a usable one, else
///   [lastCategoryId], the vendor's newest over all time
///   (`ExpenseRepository.lastCategoryForVendor`), so a vendor used once a
///   year still fills.
/// - **Rule**: with neither (no vendor, or one whose expenses carry no
///   category), a live debit rule that would file this vendor: one
///   whose own vendor is [vendorId], else one whose name criteria match
///   [vendorName] (`ruleTextMatches`, the rule preview's matcher). Matching
///   rules that set different categories predict nothing.
/// - Otherwise null.
CategoryPrediction? predictExpenseCategory({
  required List<Expense> vendorExpenses,
  bool Function(String categoryId)? isUsableCategory,
  String vendorId = '',
  String vendorName = '',
  String lastCategoryId = '',
  List<TransactionRule> rules = const [],
}) {
  bool usable(String id) =>
      id.isNotEmpty && (isUsableCategory == null || isUsableCategory(id));

  final recent = [
    for (final e in vendorExpenses)
      if (!e.isDeleted) e,
  ];
  final counts = <String, int>{};
  // The index of each category's newest use: a smaller one is more recent.
  final newest = <String, int>{};
  for (var i = 0; i < recent.length; i++) {
    final id = recent[i].categoryId;
    if (!usable(id)) continue;
    counts[id] = (counts[id] ?? 0) + 1;
    newest.putIfAbsent(id, () => i);
  }

  if (counts.isNotEmpty) {
    final ranked = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : newest[a]!.compareTo(newest[b]!);
      });
    final winner = ranked.first;
    final uses = counts[winner]!;
    if (uses * 2 > recent.length) {
      return CategoryPrediction(
        categoryId: winner,
        kind: CategoryPredictionKind.mostUsed,
        uses: uses,
        outOf: recent.length,
      );
    }
    final last = recent.firstWhere((e) => usable(e.categoryId));
    return CategoryPrediction(
      categoryId: last.categoryId,
      kind: CategoryPredictionKind.last,
      uses: 1,
      outOf: recent.length,
    );
  }

  if (usable(lastCategoryId)) {
    return CategoryPrediction(
      categoryId: lastCategoryId,
      kind: CategoryPredictionKind.last,
      uses: 1,
      outOf: recent.length,
    );
  }

  return _ruleCategory(
    rules: rules,
    vendorId: vendorId,
    vendorName: vendorName,
    usable: usable,
  );
}

CategoryPrediction? _ruleCategory({
  required List<TransactionRule> rules,
  required String vendorId,
  required String vendorName,
  required bool Function(String) usable,
}) {
  final live = [
    for (final r in rules)
      if (r.isDebit &&
          !r.isDeleted &&
          r.archivedAt == null &&
          usable(r.categoryId))
        r,
  ];
  if (live.isEmpty) return null;
  // The rule's own vendor first: it names this vendor outright. A name match
  // is weaker, so it is only asked when no rule names the vendor.
  final byVendor = vendorId.isEmpty
      ? const <TransactionRule>[]
      : [
          for (final r in live)
            if (r.vendorId == vendorId) r,
        ];
  final matched = byVendor.isNotEmpty
      ? byVendor
      : [
          for (final r in live)
            if (ruleMatchesVendorName(r, vendorName)) r,
        ];
  if (matched.isEmpty) return null;
  final categories = {for (final r in matched) r.categoryId};
  if (categories.length != 1) return null;
  final rule = matched.first;
  return CategoryPrediction(
    categoryId: rule.categoryId,
    kind: CategoryPredictionKind.rule,
    ruleId: rule.id,
    ruleName: rule.name.trim(),
  );
}

/// The criteria a vendor name can be held against: a line's description or
/// payee name compared as text. The payee's account (`participant`), the
/// amount and the credit side say nothing about a name, and `is_empty` is
/// never true of one.
bool _isNameCriterion(RuleCriterion c) =>
    (c.searchKey == kRuleSearchKeyDescription ||
        c.searchKey == kRuleSearchKeyParticipantName) &&
    (c.operator == kRuleOperatorIs ||
        c.operator == kRuleOperatorContains ||
        c.operator == kRuleOperatorStartsWith);

/// Whether [rule] would match a bank line whose description or payee name
/// is [vendorName]. A match-all rule must consist only of name criteria, all
/// matching (an amount criterion can't be judged from a name); a match-any
/// rule needs one name criterion that matches.
bool ruleMatchesVendorName(TransactionRule rule, String vendorName) {
  final name = vendorName.trim();
  if (name.isEmpty) return false;
  final criteria = [
    for (final c in rule.rules)
      if (c.searchKey.isNotEmpty) c,
  ];
  if (criteria.isEmpty) return false;
  bool matches(RuleCriterion c) =>
      _isNameCriterion(c) && ruleTextMatches(name, c.operator, c.value);
  return rule.matchesOnAll ? criteria.every(matches) : criteria.any(matches);
}

/// Whether a new expense for a client is likely billable, from the client's
/// recent expenses.
class BillablePrediction {
  const BillablePrediction({
    required this.shouldBeInvoiced,
    required this.agreeing,
    required this.outOf,
  });

  final bool shouldBeInvoiced;

  /// How many of the client's recent expenses had [shouldBeInvoiced]: the
  /// "12" of "12 of 14 billed".
  final int agreeing;

  /// How many recent expenses the client has: the "14".
  final int outOf;

  @override
  bool operator ==(Object other) =>
      other is BillablePrediction &&
      other.shouldBeInvoiced == shouldBeInvoiced &&
      other.agreeing == agreeing &&
      other.outOf == outOf;

  @override
  int get hashCode => Object.hash(shouldBeInvoiced, agreeing, outOf);

  @override
  String toString() =>
      'BillablePrediction($shouldBeInvoiced, $agreeing of $outOf)';
}

/// At least this many of the client's recent expenses before their billable
/// flags say anything.
const int kBillableMinExpenses = 3;

/// The billable flag most of [clientExpenses] (the client's recent ones, as
/// `recentExpensesForClient` reads them) agree on: when there are at least
/// [kBillableMinExpenses] and at least 75% of them agree. Otherwise null, and
/// the company's default stays. Deleted ones are skipped.
BillablePrediction? predictBillable(List<Expense> clientExpenses) {
  final recent = [
    for (final e in clientExpenses)
      if (!e.isDeleted) e,
  ];
  if (recent.length < kBillableMinExpenses) return null;
  final billed = recent.where((e) => e.shouldBeInvoiced).length;
  final notBilled = recent.length - billed;
  final value = billed >= notBilled;
  final agreeing = value ? billed : notBilled;
  // 75%, in whole numbers.
  if (agreeing * 4 < recent.length * 3) return null;
  return BillablePrediction(
    shouldBeInvoiced: value,
    agreeing: agreeing,
    outOf: recent.length,
  );
}
