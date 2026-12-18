/// What queued bank changes have already spoken for
/// (docs/expense-review-inbox.md § A queued link is a claim, not a
/// projection).
///
/// A link, match, convert, unlink or archive of a transaction writes nothing
/// on the device until the server answers (`BankTransactionRepository` has no
/// local projection), so until then the transaction and the expenses it names
/// are *claimed*: the Transactions panel holds the transaction, Move receipt
/// leaves the expense alone, and nothing offers either for another pair. A
/// row that dies or is discarded drops its claim, and the records are free
/// again by themselves.
library;

import 'dart:convert';

import 'package:admin/domain/sync/mutation.dart';

/// The outbox `entity_type` of a transaction's rows.
const String kBankTransactionEntityType = 'bank_transaction';

/// The kinds that convert a transaction: while one is queued the transaction
/// is converted as far as the user is concerned.
const Set<MutationKind> kTransactionConversionKinds = {
  MutationKind.matchToPayment,
  MutationKind.linkToPayment,
  MutationKind.matchToExpense,
  MutationKind.linkToExpense,
};

/// Every kind that claims a transaction: a conversion, or a change that
/// undoes one or puts the transaction away.
const Set<MutationKind> kBankLinkClaimKinds = {
  ...kTransactionConversionKinds,
  MutationKind.convertMatched,
  MutationKind.unlinkTransaction,
  MutationKind.archive,
  MutationKind.delete,
};

/// The transactions and expenses a set of queued rows has spoken for.
class BankLinkClaims {
  const BankLinkClaims({
    this.transactionIds = const {},
    this.expenseIds = const {},
  });

  static const BankLinkClaims none = BankLinkClaims();

  /// Transactions a queued row will change.
  final Set<String> transactionIds;

  /// Expenses a queued link names.
  final Set<String> expenseIds;

  bool get isEmpty => transactionIds.isEmpty && expenseIds.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is BankLinkClaims &&
      _sameSet(other.transactionIds, transactionIds) &&
      _sameSet(other.expenseIds, expenseIds);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(transactionIds),
    Object.hashAllUnordered(expenseIds),
  );

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}

/// One queued row of a transaction, as [bankLinkClaimsOf] reads it — the
/// three columns of an `OutboxRow` it needs, so this stays pure.
typedef BankLinkClaimRow = ({
  String mutationKind,
  String entityId,
  String payload,
});

/// The claims of [rows] — the pending, in-flight and unconfirmed outbox rows
/// of `bank_transaction` records — counting only [kinds]. A payload it can't
/// read claims its row's own transaction, never nothing.
BankLinkClaims bankLinkClaimsOf(
  Iterable<BankLinkClaimRow> rows, {
  Set<MutationKind> kinds = kBankLinkClaimKinds,
}) {
  final transactions = <String>{};
  final expenses = <String>{};
  for (final row in rows) {
    final kind = MutationKind.tryParse(row.mutationKind);
    if (kind == null || !kinds.contains(kind)) continue;
    if (!row.entityId.startsWith('_') && row.entityId.isNotEmpty) {
      transactions.add(row.entityId);
    }
    Object? payload;
    try {
      payload = jsonDecode(row.payload);
    } catch (_) {
      continue;
    }
    if (payload is! Map) continue;
    // `convert_matched` / `unlink`: `{ids: [...]}`, keyed `_bulk` for many.
    if (payload['ids'] case final List<dynamic> ids) {
      for (final id in ids) {
        if (id is String && id.isNotEmpty) transactions.add(id);
      }
    }
    // The `match` kinds: `{transactions: [{id, expense_id?, ...}]}`, where
    // `expense_id` may be comma-joined.
    if (payload['transactions'] case final List<dynamic> entries) {
      for (final entry in entries) {
        if (entry is! Map) continue;
        if (entry['id'] case final String id when id.isNotEmpty) {
          transactions.add(id);
        }
        if (entry['expense_id'] case final String joined) {
          for (final id in joined.split(',')) {
            if (id.trim().isNotEmpty) expenses.add(id.trim());
          }
        }
      }
    }
  }
  if (transactions.isEmpty && expenses.isEmpty) return BankLinkClaims.none;
  return BankLinkClaims(transactionIds: transactions, expenseIds: expenses);
}
