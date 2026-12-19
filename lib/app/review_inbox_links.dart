import 'package:uuid/uuid.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/review_amounts.dart';
import 'package:admin/domain/expenses/review_inbox.dart';

/// The fields a review inbox create leaves to the link
/// ([ReviewInboxLinks.createAndLink]).
const Set<String> kReviewCreateLeavesOut = {
  'payment_date',
  'transaction_reference',
};

/// How an Undo of a link that already landed went
/// ([ReviewInboxLinks.undoLanded]).
enum UndoLandedOutcome {
  /// The unlink and the restore are queued, in one batch.
  queued,

  /// The transaction holds other expenses too: an unlink would detach them
  /// all, so nothing is queued.
  shared,

  /// The transaction no longer holds the expense: nothing to undo.
  notLinked,

  /// The link is still on its way: try again once it has landed.
  stillSending,

  /// The server could not be asked.
  offline,

  /// The expense has a change of its own waiting to sync, which a restore
  /// built on the server's copy would overwrite: nothing is queued.
  pendingChanges,

  /// Sent, and not undone from the inbox: several expenses picked together,
  /// or an expense the inbox created. The transaction's Unlink remains.
  notHere,

  /// Not yet sent, but the user has edited the expense since, and the edit
  /// was merged into the batch's update ("Confirm, use bank amount"): taking
  /// the batch back would delete it, so nothing is taken back.
  editedSince,
}

/// The review inbox's writes around a link (docs/expense-review-inbox.md
/// § Confirm and its Undo).
///
/// * **Confirm** queues the pair's link checked first
///   (`linkToExpense(checkFirst: true)`), in a batch of its own, so whatever
///   is later queued for the pair waits for it and goes with it.
/// * **Confirm N** is one link per pair, each in its own batch
///   (docs/bulk-actions.md): one refusal costs only its own pair.
/// * **Confirm, use bank amount** queues the link, then in its batch the
///   expense built as the record after the link at the bank's amount.
/// * **Choose another** queues one link per picked expense in one batch, only
///   the first checked first: once it lands the transaction is converted, and
///   a pre-flight would refuse the rest.
/// * **Create expense** queues a `tmp_` expense and its link in one batch.
/// * **Parked for the Undo** ([undoWindow]): the drain a queued row kicks
///   would claim it within milliseconds, and offline a failed check sets its
///   error, so a link goes only once its toast's Undo has had its time.
/// * **Undo** takes back what was not yet sent, with the rest of its batch
///   (`SyncRepository.takeBackUnsent`); one that landed is unlinked and the
///   expense put back ([undoLanded]).
class ReviewInboxLinks {
  ReviewInboxLinks({
    required this.transactions,
    required this.expenses,
    required this.sync,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final BankTransactionRepository transactions;
  final ExpenseRepository expenses;
  final SyncRepository sync;
  final Uuid _uuid;

  /// What a link waits beyond its toast's own time before it is sent: the
  /// tap on Undo, and the take-back's transaction, need a moment.
  static const Duration undoMargin = Duration(seconds: 2);

  /// How long a link is parked when its toast shows for [toastDuration].
  static Duration undoWindow(Duration toastDuration) =>
      toastDuration + undoMargin;

  static (BankTransaction, Expense) _pairOf(ReviewCard card) {
    final t = card.transaction;
    final e = card.expense;
    if (card.kind != ReviewCardKind.pair || t == null || e == null) {
      throw ArgumentError.value(card.key, 'card', 'not a pair');
    }
    return (t, e);
  }

  /// Queues [card]'s link, parked for [notBefore]; the outbox row's id, for
  /// [takeBack].
  Future<int> confirm({
    required String companyId,
    required ReviewCard card,
    Duration? notBefore,
  }) {
    final (t, e) = _pairOf(card);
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

  /// "Confirm, use bank amount" on [card] (offered per [bankAmountOffered]):
  /// the link, then in its batch the expense as the record after the link —
  /// the bank's amount, the transaction's date as the payment date, its
  /// description as the reference when there is none — so the update neither
  /// wipes what the link set nor sends a different payment date. What it
  /// predicted rides the row (`ExpenseRepository.save(linkPrediction:)`). A
  /// refused link discards the update. The link row's id, for [takeBack].
  Future<int> confirmUsingBankAmount({
    required String companyId,
    required ReviewCard card,
    Duration? notBefore,
  }) async {
    final (t, e) = _pairOf(card);
    final batchId = _uuid.v4();
    final row = await transactions.linkToExpense(
      companyId: companyId,
      transactionId: t.id,
      expenseId: e.id,
      checkFirst: true,
      batchId: batchId,
      notBefore: notBefore,
    );
    await expenses.save(
      companyId: companyId,
      expense: expenseAfterLink(expenseAtBankAmount(e, t.amount), t),
      batchId: batchId,
      linkPrediction: bankAmountLinkPrediction(e, t),
    );
    return row;
  }

  /// Links [expenseIds] to [transactionId], picked together ("Choose
  /// another…"): one row per expense in one batch, only the first checked
  /// first. The first row's id, for [takeBack].
  Future<int> linkExpenses({
    required String companyId,
    required String transactionId,
    required List<String> expenseIds,
    Duration? notBefore,
  }) async {
    if (expenseIds.isEmpty) throw ArgumentError.value(expenseIds);
    final batchId = _uuid.v4();
    int? first;
    for (final (i, id) in expenseIds.indexed) {
      final row = await transactions.linkToExpense(
        companyId: companyId,
        transactionId: transactionId,
        expenseId: id,
        checkFirst: i == 0,
        batchId: batchId,
        notBefore: notBefore,
      );
      first ??= row;
    }
    return first!;
  }

  /// Creates [draft] (`expenseForTransaction`) on the device and links it to
  /// [transactionId], in one batch: the create, then the link naming the
  /// `tmp_` id, then each of [uploads], which the sync engine rewrites once the
  /// create lands. The create sends no payment date or reference
  /// ([kReviewCreateLeavesOut]). The create row's id, for [takeBack], which
  /// takes the `tmp_` expense away with the batch.
  Future<({int rowId, String expenseId})> createAndLink({
    required String companyId,
    required String transactionId,
    required Expense draft,
    List<UploadSource> uploads = const [],
    Duration? notBefore,
  }) async {
    final batchId = _uuid.v4();
    final created = await expenses.create(
      companyId: companyId,
      draft: draft,
      batchId: batchId,
      notBefore: notBefore,
      leaveOut: kReviewCreateLeavesOut,
    );
    final expenseId = created.entity.id;
    await transactions.linkToExpense(
      companyId: companyId,
      transactionId: transactionId,
      expenseId: expenseId,
      checkFirst: true,
      batchId: batchId,
      notBefore: notBefore,
    );
    // After the link: an upload writes no field, so a refused link does not
    // hold it and the receipt still lands on the expense, and a failed
    // upload never kills the link.
    for (final source in uploads) {
      await expenses.uploadDocument(
        companyId: companyId,
        entityId: expenseId,
        source: source,
        batchId: batchId,
        notBefore: notBefore,
      );
    }
    return (rowId: created.outboxRowId, expenseId: expenseId);
  }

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

  /// Whether expense [expenseId] has a change of its own waiting to sync
  /// (`OutboxDao.hasChangesForEntity`): no amount change and no Undo after
  /// landing over it.
  Future<bool> hasChanges(String companyId, String expenseId) =>
      transactions.db.outboxDao.hasChangesForEntity(
        companyId: companyId,
        entityType: expenses.entityTypeName,
        entityId: expenseId,
      );

  /// Whether row [rowId]'s batch carries a form save merged into it, which a
  /// take-back refuses to delete (`OutboxDao.batchCarriesMergedSave`).
  Future<bool> editedSince(String companyId, int rowId) => transactions
      .db
      .outboxDao
      .batchCarriesMergedSave(companyId: companyId, rowId: rowId);

  /// Why row [rowId] could not be taken back ([takeBack] answered 0), or
  /// null when it is gone — sent, for an Undo after landing to handle:
  /// edited since ([editedSince]), or still on its way — said as offline
  /// when [online] says the device is, since it then waits for a connection,
  /// not a moment.
  Future<UndoLandedOutcome?> notTakenBack(
    String companyId,
    int rowId, {
    required Future<bool> Function() online,
  }) async {
    if (await editedSince(companyId, rowId)) {
      return UndoLandedOutcome.editedSince;
    }
    if (!await stillQueued(rowId)) return null;
    return await online()
        ? UndoLandedOutcome.stillSending
        : UndoLandedOutcome.offline;
  }

  /// Whether row [rowId] is still in the outbox (on its way, or waiting).
  Future<bool> stillQueued(int rowId) async =>
      await transactions.db.outboxDao.byId(rowId) != null;

  /// Undo of a link that landed ([record]): offered only while the
  /// transaction holds exactly this expense — an unlink detaches every
  /// expense on it. Reads the expense from the server and builds the restore
  /// from that copy ([expenseRestoredAfterUnlink]), then queues the unlink
  /// (checked after, `kUnlinkExpensePayloadKey`) and the restore in one
  /// batch: the restore goes only if the unlink did.
  Future<UndoLandedOutcome> undoLanded({
    required String companyId,
    required ReviewLinkRecord record,
  }) async {
    if (await hasChanges(companyId, record.expenseId)) {
      return UndoLandedOutcome.pendingChanges;
    }
    final BankTransaction line;
    final ExpenseApi serverApi;
    try {
      (line, serverApi) = await RequestScope(companyId).run(() async {
        final l = (await transactions.api.get(record.transactionId)).data;
        final e = (await expenses.api.get(record.expenseId)).data;
        return (BankTransaction.fromApi(l), e);
      });
    } on NotFoundException {
      return UndoLandedOutcome.notLinked;
    } catch (_) {
      return UndoLandedOutcome.offline;
    }
    final linked = line.linkedExpenseIds;
    if (!linked.contains(record.expenseId)) return UndoLandedOutcome.notLinked;
    if (linked.length != 1) return UndoLandedOutcome.shared;
    // The device takes the server's copy first, so the restore's local write
    // starts from what the server holds.
    await expenses.applyUpdateResponse(
      companyId: companyId,
      serverResponse: serverApi,
    );
    final batchId = _uuid.v4();
    await transactions.unlinkTransactions(
      companyId: companyId,
      transactionIds: [record.transactionId],
      batchId: batchId,
      expenseId: record.expenseId,
    );
    await expenses.save(
      companyId: companyId,
      expense: expenseRestoredAfterUnlink(Expense.fromApi(serverApi), record),
      batchId: batchId,
    );
    return UndoLandedOutcome.queued;
  }
}
