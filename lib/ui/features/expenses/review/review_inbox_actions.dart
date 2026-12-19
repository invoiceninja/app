import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/review_inbox_links.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/review_amounts.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/standard_entity_actions.dart';
import 'package:admin/ui/core/widgets/document_capture.dart'
    show releaseCapturedPhotos;
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart' show NotifyVariant;
import 'package:admin/ui/features/expenses/review/review_receipt_pick.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart'
    show emptyExpense;
import 'package:admin/ui/features/transactions/widgets/link_expenses_picker.dart';

/// What a review card's buttons do (docs/expense-review-inbox.md § The inbox
/// screen and its controller). An interface so the screen's tests can watch
/// the taps without a sync engine.
abstract interface class ReviewInboxActions {
  /// Queues the pair's link; a toast with Undo.
  Future<void> confirm(BuildContext context, ReviewCard card);

  /// [confirm] for each exact pair ticked; one toast.
  Future<void> confirmAll(BuildContext context, List<ReviewCard> cards);

  /// "Not a pair" / "No receipt needed": a dismissal, with Undo.
  Future<void> dismiss(BuildContext context, ReviewCard card);

  /// A receipt that needs details: its edit screen.
  void addDetails(BuildContext context, ReviewCard card);

  /// A transaction that needs a receipt: its expense's record, where a file
  /// is attached.
  void addReceipt(BuildContext context, ReviewCard card);

  /// A transaction that needs an expense: a new expense made on the device
  /// and linked to it, with Undo. [scan] first asks for a receipt (the
  /// camera on a phone, a file elsewhere), attached to the create.
  Future<void> createExpense(
    BuildContext context,
    ReviewCard card, {
    bool scan = false,
  });

  /// A tip pair: the link, and the expense's amount set to the bank's
  /// (`bankAmountOffered`), with Undo.
  Future<void> confirmUsingBankAmount(BuildContext context, ReviewCard card);

  /// "Choose another…" on a pair, "Choose expense…" on a transaction that
  /// needs one: the shared picker, then one link per expense, with Undo.
  Future<void> chooseAnother(BuildContext context, ReviewCard card);

  /// "Not a business expense": the transaction archived, with Undo.
  Future<void> notBusiness(BuildContext context, ReviewCard card);

  /// A duplicate: the newer expense's record, where R1's banner offers Move
  /// receipt.
  void openDuplicate(BuildContext context, ReviewCard card);

  /// A duplicate: kept both, exactly as R1's banner records it.
  Future<void> keepBoth(BuildContext context, ReviewCard card);
}

/// An Undo toast's time when there is no toast host to ask (a test).
const Duration _kUndoToastFallback = Duration(seconds: 8);

/// One queued change and what its Undo needs: the row to take back, the
/// link to undo once it landed (none when a landed one is not undone here),
/// the expense to put back on the device when an amount change is taken
/// back unsent, and the receipts captured for it, removed from the app's
/// folder when it is taken back.
typedef _Queued = ({
  int rowId,
  ReviewLinkRecord? record,
  Expense? before,
  List<UploadSource> uploads,
});

/// The app's [ReviewInboxActions], over [Services].
class ServicesReviewInboxActions implements ReviewInboxActions {
  ServicesReviewInboxActions(this.services, this.controller);

  final Services services;
  final ReviewInboxController controller;
  late final ReviewInboxLinks _links = ReviewInboxLinks(
    transactions: services.bankTransactions,
    expenses: services.expenses,
    sync: services.sync,
  );

  String get _companyId => controller.companyId;

  @override
  Future<void> confirm(BuildContext context, ReviewCard card) =>
      confirmAll(context, [card]);

  @override
  Future<void> confirmAll(BuildContext context, List<ReviewCard> cards) {
    if (cards.isEmpty) return Future.value();
    final tr = _translator(context);
    return _queueWithUndo(
      context,
      _companyId,
      cards.length == 1
          ? tr('review_pair_confirmed')
          : tr('review_pairs_confirmed', {'count': '${cards.length}'}),
      (companyId, notBefore) async => [
        for (final card in cards)
          (
            rowId: await _links.confirm(
              companyId: companyId,
              card: card,
              notBefore: notBefore,
            ),
            record: _recordOf(card),
            before: null,
            uploads: const <UploadSource>[],
          ),
      ],
    );
  }

  @override
  Future<void> confirmUsingBankAmount(
    BuildContext context,
    ReviewCard card,
  ) async {
    final tr = _translator(context);
    final toasts = Notify.capture(context);
    final companyId = _companyId;
    final e = card.expense;
    // A change of the expense's own waiting to sync would be overwritten by
    // the amount change, or lost with it on an Undo.
    if (e == null || await _links.hasChanges(companyId, e.id)) {
      toasts?.info(tr('review_pending_changes'));
      return;
    }
    if (!context.mounted) return;
    return _queueWithUndo(
      context,
      companyId,
      tr('review_pair_confirmed'),
      (companyId, notBefore) async => [
        (
          rowId: await _links.confirmUsingBankAmount(
            companyId: companyId,
            card: card,
            notBefore: notBefore,
          ),
          record: _recordOf(card, bankAmount: true),
          before: card.expense,
          uploads: const <UploadSource>[],
        ),
      ],
    );
  }

  @override
  Future<void> chooseAnother(BuildContext context, ReviewCard card) async {
    final t = card.transaction;
    if (t == null) return;
    final companyId = _companyId;
    // The runner-up ("1 other possible match") at the top, ticked by
    // nobody: the user picks it.
    final runnerUp = card.runnerUp?.id;
    final picked = await pickLinkExpenses(
      context,
      companyId: companyId,
      formatter: services.formatterIfReady(companyId),
      first: [?runnerUp],
    );
    if (picked == null || picked.isEmpty || !context.mounted) return;
    final tr = _translator(context);
    await _queueWithUndo(
      context,
      companyId,
      picked.length == 1
          ? tr('linked_expense')
          : tr('review_expenses_linked', {'count': '${picked.length}'}),
      (companyId, notBefore) async => [
        (
          rowId: await _links.linkExpenses(
            companyId: companyId,
            transactionId: t.id,
            expenseIds: picked,
            notBefore: notBefore,
          ),
          // Several expenses on one transaction: Undo after landing would
          // unlink them all, which only the transaction's Unlink does.
          record: null,
          before: null,
          uploads: const <UploadSource>[],
        ),
      ],
    );
  }

  @override
  Future<void> createExpense(
    BuildContext context,
    ReviewCard card, {
    bool scan = false,
  }) async {
    final t = card.transaction;
    if (t == null) return;
    final companyId = _companyId;
    var uploads = const <UploadSource>[];
    if (scan) {
      uploads = await pickReviewReceipt(context);
      if (uploads.isEmpty || !context.mounted) return;
    }
    final company = await services.company.watchCompany(companyId).first;
    if (!context.mounted) return;
    final draft = expenseForTransaction(
      t,
      blank: emptyExpense(),
      shouldBeInvoiced: company?.markExpensesInvoiceable ?? false,
      invoiceDocuments: company?.invoiceExpenseDocuments ?? false,
    );
    final tr = _translator(context);
    await _queueWithUndo(
      context,
      companyId,
      tr('review_expense_created'),
      (companyId, notBefore) async => [
        (
          rowId: (await _links.createAndLink(
            companyId: companyId,
            transactionId: t.id,
            draft: draft,
            uploads: uploads,
            notBefore: notBefore,
          )).rowId,
          record: null,
          before: null,
          uploads: uploads,
        ),
      ],
    );
  }

  /// What Undo needs to put back a link of [card] that landed.
  static ReviewLinkRecord? _recordOf(
    ReviewCard card, {
    bool bankAmount = false,
  }) {
    final t = card.transaction;
    final e = card.expense;
    if (t == null || e == null) return null;
    return ReviewLinkRecord(
      transactionId: t.id,
      expenseId: e.id,
      transactionDate: t.date,
      before: e,
      referenceSet: e.transactionReference.isEmpty ? t.description : null,
      bankAmount: bankAmount ? expenseAtBankAmount(e, t.amount).amount : null,
    );
  }

  /// Queues what [queue] makes, each row parked for as long as the toast's
  /// Undo shows (`ReviewInboxLinks.undoWindow`), then shows that toast.
  Future<void> _queueWithUndo(
    BuildContext context,
    String companyId,
    String message,
    Future<List<_Queued>> Function(String companyId, Duration notBefore) queue,
  ) async {
    final toasts = Notify.capture(context);
    final tr = _translator(context);
    late final List<_Queued> queued;
    final undo = NotifyAction(
      tr('undo'),
      () => unawaited(_undo(companyId, queued, tr, toasts)),
      undo: true,
    );
    final shownFor =
        toasts?.durationOf(NotifyVariant.success, message, action: undo) ??
        _kUndoToastFallback;
    try {
      queued = await queue(companyId, ReviewInboxLinks.undoWindow(shownFor));
      toasts?.success(message, action: undo);
    } catch (e) {
      toasts?.error(tr('could_not_save'), detail: formatNotifyError(e));
    }
  }

  /// Takes back what was not sent; undoes a link that landed
  /// ([ReviewInboxLinks.undoLanded]); and says what could not be.
  Future<void> _undo(
    String companyId,
    List<_Queued> queued,
    String Function(String, [Map<String, String>?]) tr,
    ToastController? toasts,
  ) async {
    final outcomes = <UndoLandedOutcome>[];
    for (final q in queued) {
      if (await _links.takeBack(companyId: companyId, rowIds: [q.rowId]) == 1) {
        final before = q.before;
        if (before != null) {
          await services.expenses.putBackLocal(
            companyId: companyId,
            expense: before,
          );
        }
        // A photo captured for it is personal data, and nothing names it
        // now (`releaseCapturedPhotos` keeps any an upload still names).
        if (q.uploads.isNotEmpty) {
          await releaseCapturedPhotos(services.sharedIntakeFiles, q.uploads);
        }
        continue;
      }
      final why = await _links.notTakenBack(
        companyId,
        q.rowId,
        online: _online,
      );
      if (why != null) {
        outcomes.add(why);
        continue;
      }
      final record = q.record;
      outcomes.add(
        record == null
            ? UndoLandedOutcome.notHere
            : await _links.undoLanded(companyId: companyId, record: record),
      );
    }
    final unlinking = outcomes.where((o) => o == UndoLandedOutcome.queued);
    if (unlinking.isNotEmpty) toasts?.success(tr('review_undo_unlinking'));
    for (final o in outcomes.toSet()) {
      final key = switch (o) {
        UndoLandedOutcome.queued => null,
        UndoLandedOutcome.shared => 'review_undo_shared',
        UndoLandedOutcome.notLinked => 'review_undo_not_linked',
        UndoLandedOutcome.stillSending => 'review_undo_still_sending',
        UndoLandedOutcome.offline => 'review_undo_offline',
        UndoLandedOutcome.notHere => 'review_undo_sent',
        UndoLandedOutcome.pendingChanges => 'review_pending_changes',
        UndoLandedOutcome.editedSince => 'review_undo_edited_since',
      };
      if (key != null) toasts?.info(tr(key));
    }
  }

  /// Whether the device is online; online when it can't tell.
  Future<bool> _online() async {
    try {
      return await services.connectivity.isOnline;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> dismiss(BuildContext context, ReviewCard card) async {
    final toasts = Notify.capture(context);
    final tr = _translator(context);
    final key = card.key;
    // The company it was dismissed in, whatever is open when Undo is tapped.
    final companyId = _companyId;
    await controller.dismiss(key, companyId: companyId);
    toasts?.success(
      card.kind == ReviewCardKind.pair
          ? tr('review_marked_not_a_pair')
          : tr('review_marked_no_receipt'),
      action: NotifyAction(
        tr('undo'),
        () => unawaited(controller.undismiss(key, companyId: companyId)),
        undo: true,
      ),
    );
  }

  @override
  void addDetails(BuildContext context, ReviewCard card) {
    final e = card.expense;
    if (e != null) goEntityEdit(context, '/expenses', e.id);
  }

  @override
  void addReceipt(BuildContext context, ReviewCard card) {
    final e = card.expense;
    if (e != null) goEntityFullDetail(context, '/expenses', e.id);
  }

  @override
  Future<void> notBusiness(BuildContext context, ReviewCard card) async {
    final t = card.transaction;
    if (t == null) return;
    final companyId = _companyId;
    await StandardEntityActions.archive(
      context: context,
      wireName: 'transaction',
      op: () =>
          services.bankTransactions.archive(companyId: companyId, id: t.id),
      undoOp: () =>
          services.bankTransactions.restore(companyId: companyId, id: t.id),
    );
  }

  @override
  void openDuplicate(BuildContext context, ReviewCard card) {
    final e = card.expense;
    if (e != null) goEntityFullDetail(context, '/expenses', e.id);
  }

  @override
  Future<void> keepBoth(BuildContext context, ReviewCard card) async {
    final e = card.expense;
    final other = card.duplicate?.expense;
    if (e == null || other == null) return;
    final toasts = Notify.capture(context);
    final tr = _translator(context);
    final pref = services.expenseDuplicatesKept;
    // The company it was kept in, whatever is open when Undo is tapped.
    final companyId = _companyId;
    // Kept already (on the expense's banner, say): Undo leaves it kept.
    final already = keptBothWith(
      pref.value,
      companyId,
      e.id,
    ).contains(other.id);
    await pref.set(recordKeptBoth(pref.value, companyId, e.id, other.id));
    toasts?.success(
      tr('review_kept_both'),
      action: NotifyAction(tr('undo'), () {
        if (already) return;
        unawaited(
          pref.set(forgetKeptBoth(pref.value, companyId, e.id, other.id)),
        );
      }, undo: true),
    );
  }

  static String Function(String, [Map<String, String>?]) _translator(
    BuildContext context,
  ) {
    final l10n = Localization.of(context);
    return (key, [params]) => l10n?.lookup(key, params) ?? key;
  }
}

/// The inbox's actions from the widget tree: the app's, unless a test put
/// its own above the screen.
ReviewInboxActions reviewInboxActionsOf(
  BuildContext context,
  ReviewInboxController controller,
) =>
    context.read<ReviewInboxActions?>() ??
    ServicesReviewInboxActions(context.read<Services>(), controller);
