import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/bank_transactions_api.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/domain/sync/link_refused_exception.dart';
import 'package:admin/domain/sync/mutation.dart';

/// The `link_to_expense` handler (docs/expense-review-inbox.md § A link is
/// checked before and after).
///
/// The server's `MatchBankTransactions::linkExpense` links only an expense
/// with no `transaction_id`, and otherwise answers 200 with an empty `data` —
/// which the dispatcher used to count as landed. It also checks neither the
/// transaction's status nor its type, and finds a deleted expense. So:
///
/// * **Before** (rows queued with `checkFirst`, [kCheckLinkFirstPayloadKey]):
///   read the transaction. If it already names the expense, the link landed
///   on an earlier attempt whose answer was lost: done, nothing posted.
///   Otherwise refuse unless both records are free ([linkRefusalReason]).
/// * **After** (every row): an empty answer reads the transaction back. If it
///   names the expense, the link landed; otherwise it was refused.
///
/// A refusal applies the fresh copies it read, then throws
/// [LinkRefusedException], which `SyncRepository` settles on its own path.
/// Every read runs in the row's request scope, and a read never marks it
/// committed.
class BankLinkGuard {
  BankLinkGuard({
    required this.transactionsApi,
    required this.expensesApi,
    required this.transactions,
    required this.expenses,
  });

  final BankTransactionsApi transactionsApi;
  final ExpensesApi expensesApi;
  final BankTransactionRepository transactions;
  final ExpenseRepository expenses;

  /// The handler. Returns the transaction to apply, or throws.
  Future<BankTransactionApi?> link({
    required OutboxRow row,
    required Map<String, dynamic> payload,
  }) async {
    final entries = (payload['transactions'] as List)
        .cast<Map<String, dynamic>>();
    final entry = entries.first;
    final transactionId = '${entry['id'] ?? ''}';
    final expenseIds = '${entry['expense_id'] ?? ''}'
        .split(',')
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    if (payload[kCheckLinkFirstPayloadKey] == true) {
      final line = await _readLine(row, transactionId);
      if (_names(line, expenseIds)) return line;
      await _refuseUnlessFree(row, line, expenseIds);
    }
    final response = await transactionsApi.match(
      transactions: entries,
      idempotencyKey: row.idempotencyKey,
    );
    if (response.data.isNotEmpty && _names(response.data.first, expenseIds)) {
      return response.data.first;
    }
    // Skipped, or a re-send of a link that already landed: the server answers
    // both with nothing. A read that fails here leaves it unknown, so the row
    // is retried — never counted as landed, which would send what its batch
    // built on the link.
    final BankTransactionApi line;
    try {
      line = await _readLine(row, transactionId);
    } on LinkRefusedException {
      rethrow;
    } catch (e) {
      throw LinkReadBackFailedException(e);
    }
    if (_names(line, expenseIds)) return line;
    await _refuseUnlessFree(row, line, expenseIds, afterPost: true);
    // Unreachable: [_refuseUnlessFree] always throws after a post.
    return null;
  }

  /// The transaction as the server holds it; refused when it is gone.
  Future<BankTransactionApi> _readLine(OutboxRow row, String id) async {
    try {
      return (await transactionsApi.get(id)).data;
    } on NotFoundException {
      throw const LinkRefusedException(kLinkRefusedTransactionGone);
    }
  }

  /// Throws unless [line] and every expense of [expenseIds] are free to link.
  /// After a post the link did not happen, so it throws whatever it finds:
  /// [kLinkRefusedNotLinked] when nothing explains it.
  Future<void> _refuseUnlessFree(
    OutboxRow row,
    BankTransactionApi line,
    List<String> expenseIds, {
    bool afterPost = false,
  }) async {
    final read = <ExpenseApi>[];
    String? reason;
    for (final id in expenseIds) {
      try {
        read.add((await expensesApi.get(id)).data);
      } on NotFoundException {
        reason ??= kLinkRefusedExpenseGone;
      } catch (_) {
        // Offline before the post: let the row fail and retry as any other.
        if (!afterPost) rethrow;
      }
    }
    // After a post only the expense can explain it: `linkExpense` never
    // looks at the transaction, which another expense of the same pick may
    // just have converted.
    reason ??= afterPost
        ? linkRefusalReason(
            line: null,
            expenses: [for (final e in read) Expense.fromApi(e)],
          )
        : linkRefusalReason(
            line: BankTransaction.fromApi(line),
            expenses: [for (final e in read) Expense.fromApi(e)],
          );
    if (reason == null && !afterPost) return;
    await transactions.applyUpdateResponse(
      companyId: row.companyId,
      serverResponse: line,
    );
    for (final e in read) {
      await expenses.applyUpdateResponse(
        companyId: row.companyId,
        serverResponse: e,
      );
    }
    throw LinkRefusedException(reason ?? kLinkRefusedNotLinked);
  }

  static bool _names(BankTransactionApi line, List<String> expenseIds) {
    if (expenseIds.isEmpty) return false;
    final linked = BankTransaction.fromApi(line).linkedExpenseIds.toSet();
    return linked.containsAll(expenseIds);
  }
}

/// "Not linked: the transaction was archived or deleted."
const String kLinkRefusedTransactionGone = 'link_refused_transaction_gone';

/// "Not linked: the transaction is a deposit."
const String kLinkRefusedNotWithdrawal = 'link_refused_not_withdrawal';

/// "Not linked: the transaction is already linked to an expense."
const String kLinkRefusedTransactionLinked = 'link_refused_transaction_linked';

/// "Not linked: the expense was deleted."
const String kLinkRefusedExpenseGone = 'link_refused_expense_gone';

/// "Not linked: the expense is already linked to another transaction."
const String kLinkRefusedExpenseLinked = 'link_refused_expense_linked';

/// "Not linked: the server did not link the expense to the transaction."
const String kLinkRefusedNotLinked = 'link_refused_not_linked';

/// Why [line] can't take [expenses], as the key of its notice, or null when
/// both are free: a live withdrawal not yet converted or linked, and live
/// expenses with no transaction of their own. A null [line] checks the
/// expenses only.
@visibleForTesting
String? linkRefusalReason({
  required BankTransaction? line,
  required List<Expense> expenses,
}) {
  if (line != null) {
    if (line.isDeleted || line.archivedAt != null) {
      return kLinkRefusedTransactionGone;
    }
    if (!line.isWithdrawal) return kLinkRefusedNotWithdrawal;
    if (line.isConverted || line.linkedExpenseIds.isNotEmpty) {
      return kLinkRefusedTransactionLinked;
    }
  }
  for (final e in expenses) {
    if (e.isDeleted) return kLinkRefusedExpenseGone;
    if (e.transactionId.isNotEmpty) return kLinkRefusedExpenseLinked;
  }
  return null;
}
