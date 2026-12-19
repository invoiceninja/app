import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/ui/features/transactions/widgets/link_expenses_picker.dart';

import '../../../app/_review_inbox_fixtures.dart';

/// The shared Link expense picker's rows (docs/expense-review-inbox.md
/// § Choose another).
void main() {
  test('live, unlinked and unclaimed expenses only', () {
    final rows = linkableExpenses([
      expense('free'),
      expense('claimed'),
      Expense.fromApi(expenseApi('linked', transactionId: 't9')),
      Expense.fromApi(expenseApi('deleted', deleted: true)),
      Expense.fromApi(expenseApi('archived', archived: true)),
    ], const BankLinkClaims(expenseIds: {'claimed'}));
    expect(rows.map((e) => e.id), ['free']);
  });

  test('the runner-up is listed first, the rest as they were', () {
    final rows = expensesListedFirst(
      [expense('a'), expense('b'), expense('runner'), expense('c')],
      ['runner', 'gone'],
    );
    expect(rows.map((e) => e.id), ['runner', 'a', 'b', 'c']);
    expect(
      expensesListedFirst([
        expense('a'),
        expense('b'),
      ], const []).map((e) => e.id),
      ['a', 'b'],
    );
  });
}
