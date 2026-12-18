import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/review_inbox_links.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/standard_entity_actions.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart' show NotifyVariant;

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

  /// A transaction that needs an expense: its record, whose match panel
  /// converts it.
  void createExpense(BuildContext context, ReviewCard card);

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

/// The app's [ReviewInboxActions], over [Services].
class ServicesReviewInboxActions implements ReviewInboxActions {
  ServicesReviewInboxActions(this.services, this.controller);

  final Services services;
  final ReviewInboxController controller;
  late final ReviewInboxLinks _links = ReviewInboxLinks(
    transactions: services.bankTransactions,
    sync: services.sync,
  );

  String get _companyId => controller.companyId;

  @override
  Future<void> confirm(BuildContext context, ReviewCard card) =>
      _confirm(context, [card]);

  @override
  Future<void> confirmAll(BuildContext context, List<ReviewCard> cards) =>
      _confirm(context, cards);

  /// Queues [cards]' links, each parked for as long as the toast's Undo
  /// shows (`ReviewInboxLinks.undoWindow`), then shows that toast.
  Future<void> _confirm(BuildContext context, List<ReviewCard> cards) async {
    if (cards.isEmpty) return;
    final toasts = Notify.capture(context);
    final tr = _translator(context);
    final companyId = _companyId;
    final message = cards.length == 1
        ? tr('review_pair_confirmed')
        : tr('review_pairs_confirmed', {'count': '${cards.length}'});
    late final List<int> rows;
    final undo = NotifyAction(
      tr('undo'),
      () => unawaited(
        _undo(
          companyId,
          rows,
          tr,
          toasts,
          tooLate: cards.length == 1
              ? 'review_undo_too_late'
              : 'review_undo_some_too_late',
        ),
      ),
      undo: true,
    );
    final shownFor =
        toasts?.durationOf(NotifyVariant.success, message, action: undo) ??
        _kUndoToastFallback;
    try {
      rows = await _links.confirmAll(
        companyId: companyId,
        cards: cards,
        notBefore: ReviewInboxLinks.undoWindow(shownFor),
      );
      toasts?.success(message, action: undo);
    } catch (e) {
      toasts?.error(tr('could_not_save'), detail: formatNotifyError(e));
    }
  }

  Future<void> _undo(
    String companyId,
    List<int> rows,
    String Function(String, [Map<String, String>?]) tr,
    ToastController? toasts, {
    required String tooLate,
  }) async {
    final taken = await _links.takeBack(companyId: companyId, rowIds: rows);
    if (taken < rows.length) toasts?.info(tr(tooLate));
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
  void createExpense(BuildContext context, ReviewCard card) {
    final t = card.transaction;
    if (t != null) goEntityFullDetail(context, '/transactions', t.id);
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
    final pref = services.expenseDuplicatesKept;
    await pref.set(recordKeptBoth(pref.value, _companyId, e.id, other.id));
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
