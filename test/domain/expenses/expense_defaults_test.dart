import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_defaults.dart';

/// New Expense's smarter defaults: the category a vendor's history predicts
/// (or a rule, with none), and the billable flag a client's history agrees
/// on. Pure functions; the rows are given newest first.
void main() {
  var seq = 0;
  Expense e(String categoryId, {bool billed = false, bool deleted = false}) =>
      Expense.fromApi(
        ExpenseApi(id: 'e${seq++}', vendorId: 'v1', categoryId: categoryId),
      ).copyWith(shouldBeInvoiced: billed, isDeleted: deleted);

  /// Newest first, as `recentExpensesForVendor` reads them.
  List<Expense> history(List<String> categories) => [
    for (final c in categories) e(c),
  ];

  TransactionRule rule({
    String id = 'r1',
    String name = 'Rides',
    String vendorId = '',
    String categoryId = 'travel',
    List<RuleCriterion> criteria = const [],
    bool matchesOnAll = false,
    String appliesTo = kTransactionRuleAppliesDebit,
    bool deleted = false,
    DateTime? archivedAt,
  }) => TransactionRule(
    id: id,
    name: name,
    appliesTo: appliesTo,
    matchesOnAll: matchesOnAll,
    autoConvert: false,
    vendorId: vendorId,
    categoryId: categoryId,
    rules: criteria,
    isDeleted: deleted,
    updatedAt: DateTime.utc(2026),
    createdAt: DateTime.utc(2026),
    archivedAt: archivedAt,
  );

  const descContainsUber = RuleCriterion(
    searchKey: kRuleSearchKeyDescription,
    operator: kRuleOperatorContains,
    value: 'UBER',
  );

  group('predictExpenseCategory: history', () {
    test('the category most of them used, with its evidence', () {
      final p = predictExpenseCategory(
        vendorExpenses: history([
          'food',
          'travel',
          'travel',
          '',
          'travel',
          'travel',
          'office',
        ]),
      );
      expect(
        p,
        const CategoryPrediction(
          categoryId: 'travel',
          kind: CategoryPredictionKind.mostUsed,
          uses: 4,
          outOf: 7,
        ),
      );
    });

    test('a tie is no majority, so it falls to the newest expense', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['office', 'food', 'travel', 'food', 'travel']),
      );
      expect(p!.kind, CategoryPredictionKind.last);
      expect(p.categoryId, 'office');
      // Food and travel tie at 2 of 5 categorised: neither is a majority.
      expect(p.uses, 1);
      expect(p.outOf, 5);
    });

    test('a tie for the top falls to the newest category, not the older', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['travel', 'food', 'travel', 'food']),
      );
      expect(p!.kind, CategoryPredictionKind.last);
      expect(p.categoryId, 'travel');
    });

    test('half is not more than half: falls back to the last', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['food', 'travel', 'travel', 'office']),
      );
      expect(
        p,
        const CategoryPrediction(
          categoryId: 'food',
          kind: CategoryPredictionKind.last,
          uses: 1,
          outOf: 4,
        ),
      );
    });

    test('one use is not enough to call it a favourite', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['food', 'travel', 'office']),
      );
      expect(p!.kind, CategoryPredictionKind.last);
      expect(p.categoryId, 'food');
    });

    test('the newest with a category is the last, past blank ones', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['', 'food', 'travel']),
      );
      expect(p!.kind, CategoryPredictionKind.last);
      expect(p.categoryId, 'food');
      expect(p.outOf, 3);
    });

    test('the majority is of all their expenses, uncategorised ones '
        'included: 3 of 9 is no habit, whatever the rest are', () {
      final p = predictExpenseCategory(
        vendorExpenses: history([
          '',
          'food',
          'travel',
          '',
          'travel',
          '',
          'travel',
          '',
          '',
        ]),
      );
      expect(
        p,
        const CategoryPrediction(
          categoryId: 'food',
          kind: CategoryPredictionKind.last,
          uses: 1,
          outOf: 9,
        ),
      );
    });

    test('the only category used is a habit only past half of them', () {
      expect(
        predictExpenseCategory(vendorExpenses: history(['', 'travel', ''])),
        const CategoryPrediction(
          categoryId: 'travel',
          kind: CategoryPredictionKind.last,
          uses: 1,
          outOf: 3,
        ),
      );
      expect(
        predictExpenseCategory(vendorExpenses: history(['travel'])),
        const CategoryPrediction(
          categoryId: 'travel',
          kind: CategoryPredictionKind.mostUsed,
          uses: 1,
          outOf: 1,
        ),
      );
    });

    test('an unusable (archived) category is passed over, and still counts '
        'against the majority', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['old', 'travel', 'old', 'travel', 'travel']),
        isUsableCategory: (id) => id != 'old',
      );
      expect(p!.categoryId, 'travel');
      expect(p.kind, CategoryPredictionKind.mostUsed);
      expect(p.outOf, 5);

      final minority = predictExpenseCategory(
        vendorExpenses: history(['old', 'old', 'old', 'travel']),
        isUsableCategory: (id) => id != 'old',
      );
      expect(minority!.categoryId, 'travel');
      expect(minority.kind, CategoryPredictionKind.last);
      expect(minority.outOf, 4);
    });

    test('nothing usable in the year: the vendor\'s last category over all '
        'time, ahead of a rule', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['', '']),
        lastCategoryId: 'fuel',
        vendorId: 'v1',
        rules: [rule(vendorId: 'v1')],
      );
      expect(
        p,
        const CategoryPrediction(
          categoryId: 'fuel',
          kind: CategoryPredictionKind.last,
          uses: 1,
          outOf: 2,
        ),
      );
      // One that can no longer be picked is passed over, for the rule.
      final archived = predictExpenseCategory(
        vendorExpenses: const [],
        lastCategoryId: 'old',
        isUsableCategory: (id) => id != 'old',
        vendorId: 'v1',
        rules: [rule(vendorId: 'v1')],
      );
      expect(archived!.kind, CategoryPredictionKind.rule);
    });

    test('a deleted expense neither votes nor counts', () {
      final p = predictExpenseCategory(
        vendorExpenses: [
          e('food', deleted: true),
          e('food', deleted: true),
          e('travel'),
          e('travel'),
          e('food'),
        ],
      );
      expect(
        p,
        const CategoryPrediction(
          categoryId: 'travel',
          kind: CategoryPredictionKind.mostUsed,
          uses: 2,
          outOf: 3,
        ),
      );
    });

    test('history beats a rule that would match', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['food']),
        vendorId: 'v1',
        vendorName: 'Uber',
        rules: [rule(vendorId: 'v1')],
      );
      expect(p!.categoryId, 'food');
      expect(p.kind, CategoryPredictionKind.mostUsed);
    });

    test('no history, no rules: nothing', () {
      expect(predictExpenseCategory(vendorExpenses: const []), isNull);
      expect(predictExpenseCategory(vendorExpenses: history(['', ''])), isNull);
    });
  });

  group('predictExpenseCategory: a rule, with no history', () {
    test('a rule that names the vendor sets its category', () {
      final p = predictExpenseCategory(
        vendorExpenses: history(['', '']),
        vendorId: 'v1',
        rules: [
          rule(id: 'other', vendorId: 'v2', categoryId: 'food'),
          rule(vendorId: 'v1', name: ' Rides '),
        ],
      );
      expect(
        p,
        const CategoryPrediction(
          categoryId: 'travel',
          kind: CategoryPredictionKind.rule,
          ruleId: 'r1',
          ruleName: 'Rides',
        ),
      );
    });

    test('a rule whose description criterion matches the name', () {
      final p = predictExpenseCategory(
        vendorExpenses: const [],
        vendorName: 'uber',
        rules: [
          rule(criteria: const [descContainsUber]),
        ],
      );
      expect(p!.kind, CategoryPredictionKind.rule);
      expect(p.categoryId, 'travel');
    });

    test('no vendor picked yet: a name alone still matches', () {
      final p = predictExpenseCategory(
        vendorExpenses: const [],
        vendorName: 'Uber',
        rules: [
          rule(
            criteria: const [
              RuleCriterion(
                searchKey: kRuleSearchKeyParticipantName,
                operator: kRuleOperatorIs,
                value: 'uber',
              ),
            ],
          ),
        ],
      );
      expect(p!.categoryId, 'travel');
    });

    test('a rule naming the vendor beats one matching its name', () {
      final p = predictExpenseCategory(
        vendorExpenses: const [],
        vendorId: 'v1',
        vendorName: 'Uber',
        rules: [
          rule(
            id: 'byName',
            categoryId: 'food',
            criteria: const [descContainsUber],
          ),
          rule(id: 'byVendor', vendorId: 'v1'),
        ],
      );
      expect(p!.ruleId, 'byVendor');
      expect(p.categoryId, 'travel');
    });

    test('matching rules that disagree predict nothing', () {
      final p = predictExpenseCategory(
        vendorExpenses: const [],
        vendorName: 'Uber',
        rules: [
          rule(id: 'a', criteria: const [descContainsUber]),
          rule(id: 'b', categoryId: 'food', criteria: const [descContainsUber]),
        ],
      );
      expect(p, isNull);
    });

    test('a deleted, archived, credit or category-less rule says nothing', () {
      for (final r in [
        rule(vendorId: 'v1', deleted: true),
        rule(vendorId: 'v1', archivedAt: DateTime.utc(2026)),
        rule(vendorId: 'v1', appliesTo: kTransactionRuleAppliesCredit),
        rule(vendorId: 'v1', categoryId: ''),
      ]) {
        expect(
          predictExpenseCategory(
            vendorExpenses: const [],
            vendorId: 'v1',
            rules: [r],
          ),
          isNull,
          reason: '$r',
        );
      }
    });

    test('a rule setting an unusable category says nothing', () {
      expect(
        predictExpenseCategory(
          vendorExpenses: const [],
          vendorId: 'v1',
          isUsableCategory: (id) => id != 'travel',
          rules: [rule(vendorId: 'v1')],
        ),
        isNull,
      );
    });
  });

  group('ruleMatchesVendorName', () {
    const amountOver10 = RuleCriterion(
      searchKey: kRuleSearchKeyAmount,
      operator: kRuleOperatorGreaterThan,
      value: '10',
    );
    test('match-all needs every criterion to be a matching name one', () {
      expect(
        ruleMatchesVendorName(
          rule(matchesOnAll: true, criteria: const [descContainsUber]),
          'Uber',
        ),
        isTrue,
      );
      // An amount can't be judged from a name.
      expect(
        ruleMatchesVendorName(
          rule(
            matchesOnAll: true,
            criteria: const [descContainsUber, amountOver10],
          ),
          'Uber',
        ),
        isFalse,
      );
    });

    test('match-any needs one matching name criterion', () {
      expect(
        ruleMatchesVendorName(
          rule(criteria: const [amountOver10, descContainsUber]),
          'Uber',
        ),
        isTrue,
      );
      expect(
        ruleMatchesVendorName(rule(criteria: const [amountOver10]), 'Uber'),
        isFalse,
      );
    });

    test('the account, is_empty and a blank name never match', () {
      expect(
        ruleMatchesVendorName(
          rule(
            criteria: const [
              RuleCriterion(
                searchKey: kRuleSearchKeyParticipant,
                operator: kRuleOperatorContains,
                value: 'uber',
              ),
              RuleCriterion(
                searchKey: kRuleSearchKeyDescription,
                operator: kRuleOperatorIsEmpty,
              ),
            ],
          ),
          'Uber',
        ),
        isFalse,
      );
      expect(
        ruleMatchesVendorName(rule(criteria: const [descContainsUber]), ' '),
        isFalse,
      );
    });

    test('a name that does not hold the value does not match', () {
      expect(
        ruleMatchesVendorName(rule(criteria: const [descContainsUber]), 'Lyft'),
        isFalse,
      );
    });
  });

  group('predictBillable', () {
    List<Expense> flags(int billed, int notBilled) => [
      for (var i = 0; i < billed; i++) e('', billed: true),
      for (var i = 0; i < notBilled; i++) e(''),
    ];

    test('12 of 14 billed says billed', () {
      expect(
        predictBillable(flags(12, 2)),
        const BillablePrediction(
          shouldBeInvoiced: true,
          agreeing: 12,
          outOf: 14,
        ),
      );
    });

    test('exactly 75% agreeing is enough, either way', () {
      expect(
        predictBillable(flags(3, 1)),
        const BillablePrediction(shouldBeInvoiced: true, agreeing: 3, outOf: 4),
      );
      expect(
        predictBillable(flags(1, 3)),
        const BillablePrediction(
          shouldBeInvoiced: false,
          agreeing: 3,
          outOf: 4,
        ),
      );
    });

    test('below 75% says nothing', () {
      expect(predictBillable(flags(5, 2)), isNull); // 71%
      expect(predictBillable(flags(2, 2)), isNull);
    });

    test('fewer than three expenses say nothing, however they agree', () {
      expect(predictBillable(flags(2, 0)), isNull);
      expect(predictBillable(flags(0, 2)), isNull);
      expect(predictBillable(const []), isNull);
      expect(
        predictBillable(flags(3, 0)),
        const BillablePrediction(shouldBeInvoiced: true, agreeing: 3, outOf: 3),
      );
    });

    test('a deleted expense is not counted', () {
      expect(
        predictBillable([
          e('', billed: true),
          e('', billed: true),
          e('', deleted: true),
        ]),
        isNull,
      );
    });
  });

  test('the history window is a year back from today', () {
    expect(
      expenseHistorySince(const Date(2026, 12, 14)),
      const Date(2025, 12, 14),
    );
  });
}
