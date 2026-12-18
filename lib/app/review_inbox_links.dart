import 'package:uuid/uuid.dart';

import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/domain/expenses/review_inbox.dart';

/// The review inbox's Confirm and its Undo (docs/expense-review-inbox.md
/// § The inbox screen and its controller).
///
/// * **Confirm** queues the pair's link checked first
///   (`linkToExpense(checkFirst: true)`), in a batch of its own, so whatever
///   is later queued for the pair waits for it and goes with it.
/// * **Confirm N** is one link per pair, each in its own batch
///   (docs/bulk-actions.md): one refusal costs only its own pair.
/// * **Parked for the Undo** ([undoWindow]): the drain a queued row kicks
///   would claim it within milliseconds, and offline a failed check sets its
///   error, so a link goes only once its toast's Undo has had its time.
/// * **Undo** takes back a link not yet sent, with the rest of its batch
///   (`SyncRepository.takeBackUnsent`). One already sent is not undone here:
///   the toast says so, and the transaction's own Unlink remains.
class ReviewInboxLinks {
  ReviewInboxLinks({required this.transactions, required this.sync, Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final BankTransactionRepository transactions;
  final SyncRepository sync;
  final Uuid _uuid;

  /// What a link waits beyond its toast's own time before it is sent: the
  /// tap on Undo, and the take-back's transaction, need a moment.
  static const Duration undoMargin = Duration(seconds: 2);

  /// How long a link is parked when its toast shows for [toastDuration].
  static Duration undoWindow(Duration toastDuration) =>
      toastDuration + undoMargin;

  /// Queues [card]'s link, parked for [notBefore]; the outbox row's id, for
  /// [takeBack].
  Future<int> confirm({
    required String companyId,
    required ReviewCard card,
    Duration? notBefore,
  }) {
    final t = card.transaction;
    final e = card.expense;
    if (card.kind != ReviewCardKind.pair || t == null || e == null) {
      throw ArgumentError.value(card.key, 'card', 'not a pair');
    }
    return transactions.linkToExpense(
      companyId: companyId,
      transactionId: t.id,
      expenseId: e.id,
      checkFirst: true,
      batchId: _uuid.v4(),
      notBefore: notBefore,
    );
  }

  /// [confirm] for each of [cards], in order.
  Future<List<int>> confirmAll({
    required String companyId,
    required List<ReviewCard> cards,
    Duration? notBefore,
  }) async => [
    for (final card in cards)
      await confirm(companyId: companyId, card: card, notBefore: notBefore),
  ];

  /// Takes back each of [rowIds] still unsent; how many were.
  Future<int> takeBack({
    required String companyId,
    required List<int> rowIds,
  }) async {
    var taken = 0;
    for (final id in rowIds) {
      if (await sync.takeBackUnsent(companyId: companyId, rowId: id)) taken++;
    }
    return taken;
  }
}
