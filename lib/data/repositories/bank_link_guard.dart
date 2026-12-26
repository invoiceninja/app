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
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/link_refused_exception.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/utils/number_label.dart';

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

  /// The handler. Returns the transaction to apply, or throws — a refusal
  /// naming its expense ([LinkRefusedException.label]).
  Future<BankTransactionApi?> link({
    required OutboxRow row,
    required Map<String, dynamic> payload,
  }) async {
    final entries = (payload['transactions'] as List)
        .cast<Map<String, dynamic>>();
    final expenseIds = '${entries.first['expense_id'] ?? ''}'
        .split(',')
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    try {
      return await _link(row, payload, entries, expenseIds);
    } on LinkRefusedException catch (e) {
      if (e.label != null) rethrow;
      throw e.labelled(await _labelOf(row.companyId, expenseIds));
    }
  }

  /// What a refusal calls the expense: `#number`, else its vendor's name,
  /// as the device holds them (the refusal has applied the server's copy).
  Future<String?> _labelOf(String companyId, List<String> expenseIds) async {
    if (expenseIds.isEmpty) return null;
    try {
      final id = await expenses.resolveId(expenseIds.first);
      final e = await expenses.watch(companyId: companyId, id: id).first;
      if (e == null) return null;
      if (e.number.isNotEmpty) return numberLabel(e.number);
      if (e.vendorId.isEmpty) return null;
      final vendors = await expenses.db.vendorDao
          .watchAllNames(companyId: companyId)
          .first;
      for (final v in vendors) {
        if (v.id == e.vendorId && v.name.trim().isNotEmpty) return v.name;
      }
      return null;
    } catch (_) {
      // A name is a courtesy: never let it change how the row settles.
      return null;
    }
  }

  Future<BankTransactionApi?> _link(
    OutboxRow row,
    Map<String, dynamic> payload,
    List<Map<String, dynamic>> entries,
    List<String> expenseIds,
  ) async {
    final entry = entries.first;
    final transactionId = '${entry['id'] ?? ''}';
    if (payload[kCheckLinkFirstPayloadKey] == true) {
      final line = await _readLine(row, transactionId);
      if (_names(line, expenseIds)) return _landed(row, line, expenseIds);
      await _refuseUnlessFree(row, line, expenseIds);
    }
    final response = await transactionsApi.match(
      transactions: entries,
      idempotencyKey: row.idempotencyKey,
    );
    if (response.data.isNotEmpty && _names(response.data.first, expenseIds)) {
      return _landed(row, response.data.first, expenseIds);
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
    if (_names(line, expenseIds)) return _landed(row, line, expenseIds);
    await _refuseUnlessFree(row, line, expenseIds, afterPost: true);
    // Unreachable: [_refuseUnlessFree] always throws after a post.
    return null;
  }

  /// The link landed: the device's expenses take what the server set on
  /// them, dirty or not (`ExpenseRepository.applyLinkLanded`), and the
  /// transaction is returned for the dispatcher to apply.
  Future<BankTransactionApi> _landed(
    OutboxRow row,
    BankTransactionApi line,
    List<String> expenseIds,
  ) async {
    await expenses.applyLinkLanded(
      companyId: row.companyId,
      line: BankTransaction.fromApi(line),
      expenseIds: expenseIds,
    );
    return line;
  }

  /// The handler of the three conversions (`match_to_payment`,
  /// `link_to_payment`, `match_to_expense`). `MatchBankTransactions` skips a
  /// transaction already converted, and a payment already linked, and
  /// answers 200 with nothing, as it also does a re-send of one that landed.
  /// So an empty answer reads the transaction back: converted the way the
  /// row asked, it landed; otherwise it is refused, with the fresh copy
  /// applied.
  Future<BankTransactionApi?> convert({
    required OutboxRow row,
    required Map<String, dynamic> payload,
  }) async {
    final entries = (payload['transactions'] as List)
        .cast<Map<String, dynamic>>();
    final response = await transactionsApi.match(
      transactions: entries,
      idempotencyKey: row.idempotencyKey,
    );
    if (response.data.isNotEmpty) return response.data.first;
    if (entries.length != 1) return null;
    final entry = entries.single;
    final BankTransactionApi line;
    try {
      line = await _readLine(row, '${entry['id'] ?? ''}');
    } on LinkRefusedException {
      // Gone. Its own words speak of a link.
      _refreshAsked(row, entry);
      throw LinkRefusedException(_notConverted(row));
    } catch (e) {
      throw LinkReadBackFailedException(e);
    }
    if (_convertedAsAsked(row, line, entry)) return line;
    await transactions.applyUpdateResponse(
      companyId: row.companyId,
      serverResponse: line,
    );
    _refreshAsked(row, entry, line);
    final tx = BankTransaction.fromApi(line);
    final name = tx.description.trim().replaceAll(RegExp(r'\s+'), ' ');
    throw LinkRefusedException(
      tx.isConverted ? kConvertRefusedConverted : _notConverted(row),
      // The wide panel moves on after each conversion, so several refusals
      // come at once.
      // Cut by rune, never inside an emoji.
      label: name.runes.length > 60
          ? '${String.fromCharCodes(name.runes.take(60))}…'
          : name,
    );
  }

  /// `createPayment` saves the payment and the invoices' balances before the
  /// transaction's status, so one cut short looks unconverted with its
  /// payment made: that refusal says to look first.
  static String _notConverted(OutboxRow row) =>
      MutationKind.tryParse(row.mutationKind) == MutationKind.matchToPayment
      ? kConvertRefusedCheckPayments
      : kConvertRefusedNotConverted;

  /// Reads back what a refused conversion named, and what [line] names. The
  /// refresh `applyUpdateResponse` queues runs only when the row lands, and
  /// an invoice paid elsewhere would go on being offered as unpaid.
  void _refreshAsked(
    OutboxRow row,
    Map<String, dynamic> entry, [
    BankTransactionApi? line,
  ]) {
    final tx = line == null ? null : BankTransaction.fromApi(line);
    transactions.refreshRelatedNow(
      companyId: row.companyId,
      byType: {
        EntityType.invoice: {
          ..._ids(entry['invoice_ids']),
          ...?tx?.linkedInvoiceIds,
        },
        EntityType.payment: {..._ids(entry['payment_id']), ?tx?.paymentId},
        EntityType.expense: {...?tx?.linkedExpenseIds},
      },
    );
  }

  static Set<String> _ids(Object? csv) => {
    for (final id in '${csv ?? ''}'.split(','))
      if (id.trim().isNotEmpty) id.trim(),
  };

  /// Whether [line] is converted the way [entry] asked: to that payment, to
  /// a payment of those invoices, or to an expense with that vendor and
  /// category.
  static bool _convertedAsAsked(
    OutboxRow row,
    BankTransactionApi line,
    Map<String, dynamic> entry,
  ) {
    final tx = BankTransaction.fromApi(line);
    if (!tx.isConverted) return false;
    // The server names only the invoices the deposit reached: one that pays
    // the first of two lists that one alone.
    bool eitherHolds(Set<String> asked, Set<String> has) =>
        has.isNotEmpty && (asked.containsAll(has) || has.containsAll(asked));
    bool same(String key, String has) =>
        '${entry[key] ?? ''}'.isEmpty || entry[key] == has;
    return switch (MutationKind.tryParse(row.mutationKind)) {
      MutationKind.linkToPayment =>
        tx.paymentId.isNotEmpty && entry['payment_id'] == tx.paymentId,
      MutationKind.matchToPayment =>
        tx.paymentId.isNotEmpty &&
            eitherHolds(_ids(entry['invoice_ids']), _ids(tx.invoiceIds)),
      MutationKind.matchToExpense =>
        tx.linkedExpenseIds.isNotEmpty &&
            same('vendor_id', tx.vendorId) &&
            // Blank for the first category of a self-hosted server, whose id
            // (1) `resolveCategory` ignores.
            (tx.categoryId.isEmpty || same('ninja_category_id', tx.categoryId)),
      _ => false,
    };
  }

  /// The `unlink_transaction` handler. Posts the unlink and applies what the
  /// server answers. A row that names the expense it frees
  /// ([kUnlinkExpensePayloadKey], the review inbox's Undo) is checked after:
  /// `BankTransactionRepository::unlink` answers 200 even when it did nothing
  /// (no `edit` permission on the line, a trashed expense), so the
  /// transaction is read back, and one that still names the expense refuses
  /// the row ([kUnlinkRefusedStillLinked]) — its batch's restore is then
  /// discarded, and the notice says so.
  Future<BankTransactionApi?> unlink({
    required OutboxRow row,
    required Map<String, dynamic> payload,
  }) async {
    final ids = (payload['ids'] as List).cast<String>();
    final response = await transactionsApi.bulkAction(
      action: 'unlink',
      ids: ids,
      idempotencyKey: row.idempotencyKey,
    );
    for (final tx in response.data) {
      await transactions.applyUpdateResponse(
        companyId: row.companyId,
        serverResponse: tx,
      );
    }
    final expenseId = '${payload[kUnlinkExpensePayloadKey] ?? ''}';
    if (expenseId.isEmpty || ids.length != 1) return null;
    final BankTransactionApi line;
    try {
      line = await _readLine(row, ids.single);
    } on LinkRefusedException {
      // Gone: nothing holds the expense any more.
      return null;
    } catch (e) {
      throw LinkReadBackFailedException(e);
    }
    if (!_names(line, [expenseId])) return line;
    await transactions.applyUpdateResponse(
      companyId: row.companyId,
      serverResponse: line,
    );
    throw LinkRefusedException(
      kUnlinkRefusedStillLinked,
      label: await _labelOf(row.companyId, [expenseId]),
    );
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
      // What the batch's update predicted the link would set goes back to
      // the server's value on the device: the row is dirty, so the apply
      // above left it.
      final batchId = row.batchId;
      if (batchId != null) {
        await expenses.revertLinkPrediction(
          companyId: row.companyId,
          batchId: batchId,
          afterRowId: row.id,
          server: e,
        );
      }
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

/// "Not converted: the transaction was already converted."
const String kConvertRefusedConverted = 'convert_refused_converted';

/// "Not converted: the server didn't convert the transaction."
const String kConvertRefusedNotConverted = 'convert_refused_not_converted';

/// The same for Create payment, whose payment may have been made all the
/// same: "… Check the invoices' payments before trying again."
const String kConvertRefusedCheckPayments = 'convert_refused_check_payments';

/// The refusals about the transaction, not the expense: every other link to
/// it would meet the same, so a refused pick's other links go with it
/// (`SyncRepository._settleRefused`).
const Set<String> kTransactionLinkRefusals = {
  kLinkRefusedTransactionGone,
  kLinkRefusedNotWithdrawal,
  kLinkRefusedTransactionLinked,
};

/// "Not undone: the transaction still holds the expense."
const String kUnlinkRefusedStillLinked = 'unlink_refused_still_linked';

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
