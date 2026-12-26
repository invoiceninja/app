import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart'
    show isolatedValue;
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/vendor_name_label.dart';
import 'package:admin/ui/features/expenses/widgets/expense_status_pill.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// "This may be a duplicate" above a saved expense's record screen, when an
/// older expense on the device looks like it (`olderDuplicateOf`,
/// `docs/expense-duplicates.md`) — mostly one the expense mailbox made from
/// a receipt that was already entered.
///
/// It names the other expense and why, shows it as a card that opens it, and
/// offers, in this order: **Open** it, **Move receipt** to it (then delete
/// this one), and **Keep both**, which hides the prompt for the pair on this
/// device. Draws nothing when there is no match.
class ExpenseDuplicateBanner extends StatefulWidget {
  const ExpenseDuplicateBanner({
    super.key,
    required this.expense,
    required this.companyId,
    required this.formatter,
  });

  final Expense expense;
  final String companyId;
  final Formatter? formatter;

  @override
  State<ExpenseDuplicateBanner> createState() => _ExpenseDuplicateBannerState();
}

class _ExpenseDuplicateBannerState extends State<ExpenseDuplicateBanner> {
  late final Services _services;
  StreamSubscription<bool>? _onlineSub;
  StreamSubscription<BankLinkClaims>? _claimsSub;

  /// What queued bank links name: an expense one names is not offered Move
  /// receipt, whose delete would go before the link.
  BankLinkClaims _claims = BankLinkClaims.none;

  /// Unknown reads as online: the move itself says so if the fetch fails, and
  /// a button that starts disabled and then enables is a flicker every time.
  bool _online = true;
  DuplicateMatch? _match;
  int _run = 0;
  bool _moving = false;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _services.expenseDuplicatesKept.addListener(_check);
    _onlineSub = _services.connectivity.isOnlineStream.listen((online) {
      if (mounted && online != _online) setState(() => _online = online);
    });
    _claimsSub = _services.bankTransactions
        .watchLinkClaims(companyId: widget.companyId)
        .listen((claims) {
          if (mounted) setState(() => _claims = claims);
        });
    _check();
  }

  @override
  void didUpdateWidget(ExpenseDuplicateBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expense != widget.expense) _check();
  }

  @override
  void dispose() {
    _services.expenseDuplicatesKept.removeListener(_check);
    unawaited(_onlineSub?.cancel());
    unawaited(_claimsSub?.cancel());
    super.dispose();
  }

  void _check() {
    final run = ++_run;
    final e = widget.expense;
    if (!canHaveDuplicate(e)) {
      if (_match != null) setState(() => _match = null);
      return;
    }
    final companyId = widget.companyId;
    final kept = _services.expenseDuplicatesKept.value;
    unawaited(
      _services.company
          .watchCompany(companyId)
          .first
          .then(
            (company) => _services.expenses.olderDuplicates(
              companyId: companyId,
              expenses: [e],
              companyCurrencyId: company?.settings.currencyId ?? '',
              keptBothJson: kept,
            ),
          )
          .then((found) {
            if (!mounted || run != _run) return;
            setState(() => _match = found[e.id]);
          })
          .catchError((Object _) {
            // A prompt is a hint: a failed read shows none.
          }),
    );
  }

  String _label(Expense e) =>
      e.number.isEmpty ? context.tr('expense') : numberLabel(e.number);

  bool _mayEdit(Expense e) =>
      _services.auth.session.value?.canEditRecord(
        'expense',
        createdBy: e.userId,
        assignedTo: e.assignedUserId,
        recordId: e.id,
      ) ??
      false;

  Future<void> _keepBoth(Expense other) async {
    final pref = _services.expenseDuplicatesKept;
    await pref.set(
      recordKeptBoth(pref.value, widget.companyId, widget.expense.id, other.id),
    );
  }

  Future<void> _move(Expense other) async {
    final e = widget.expense;
    if (receiptDocumentsOf(e).isEmpty) return;
    // What [other] already holds stays where it is: with nothing left to
    // add, Move is the delete alone.
    final toMove = receiptsToMove(e, other);
    final otherLabel = _isolatedLabel(context, other, _label(other));
    final thisLabel = _isolatedLabel(context, e, _label(e));
    final ok = await showConfirmActionDialog(
      context,
      title: toMove.isEmpty
          ? context.tr('expense_delete_duplicate_title')
          : context.tr('expense_move_receipt_title', {'number': otherLabel}),
      message: toMove.isEmpty
          ? context.tr('expense_delete_duplicate_message', {
              'number': otherLabel,
              'current': thisLabel,
            })
          : toMove.length == 1
          ? context.tr('expense_move_receipt_message', {
              'file': toMove.single.name,
              'number': otherLabel,
              'current': thisLabel,
            })
          : context.tr('expense_move_receipts_message', {
              'count': '${toMove.length}',
              'number': otherLabel,
              'current': thisLabel,
            }),
      destructive: true,
      confirmLabel: toMove.isEmpty
          ? context.tr('delete')
          : context.tr('expense_move_and_delete'),
    );
    if (!ok || !mounted) return;
    final toasts = Notify.capture(context);
    final l10n = Localization.of(context);
    String tr(String key, [Map<String, String>? params]) =>
        l10n?.lookup(key, params) ?? key;
    // Read now: the move deletes this expense, which takes this banner off
    // the screen before the jump below.
    final goToOther = goEntityRecordLater(
      context,
      EntityType.expense,
      other.id,
    );
    setState(() => _moving = true);
    try {
      final files = await _services.expenses.moveReceiptsAndDelete(
        companyId: widget.companyId,
        from: e,
        toId: other.id,
        download: _services.documentsApi.download,
      );
      // The files are the other expense's now: a later attach of the same
      // receipt finds it there.
      final fingerprints = _services.receiptFingerprints;
      await fingerprints.set(
        recordReceiptFingerprints(
          fingerprints.value,
          widget.companyId,
          files.map((f) => receiptFingerprint(f.bytes)),
          other.id,
        ),
      );
      toasts?.success(
        files.isEmpty
            ? tr('expense_duplicate_deleted', {'number': otherLabel})
            : tr('expense_receipt_moved', {'number': otherLabel}),
      );
      // This expense is deleted: go where the receipt is now.
      goToOther();
    } on ExpenseLinkedException {
      toasts?.error(tr('expense_move_receipt_linked'));
    } on DuplicateGoneException {
      toasts?.error(tr('expense_duplicate_gone', {'number': otherLabel}));
      if (mounted) _check();
    } on NotFoundException {
      toasts?.error(tr('document_not_found'));
    } on EmptyDocumentException {
      toasts?.error(tr('document_file_empty'));
    } catch (err) {
      toasts?.error(
        tr('failed_to_load_with_error', {'error': formatNotifyError(err)}),
      );
    } finally {
      if (mounted) setState(() => _moving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final match = _match;
    final e = widget.expense;
    if (match == null || e.isDeleted) return const SizedBox.shrink();
    final other = match.expense;
    final tokens = context.inTheme;
    final otherLabel = _label(other);
    // Nothing to add when [other] holds every receipt already: then Move is
    // the delete alone, which needs neither a connection nor attachments.
    final deleteOnly = receiptsToMove(e, other).isEmpty;
    final moveOffered =
        moveReceiptOffered(e, other, claimedIds: _claims.expenseIds) &&
        _mayEdit(e) &&
        _mayEdit(other) &&
        (deleteOnly ||
            (_services.auth.session.value?.canAttachDocuments ?? false));
    final moveEnabled = (_online || deleteOnly) && !_moving;
    final days = match.daysApart ?? 0;
    final shownLabel = _isolatedLabel(context, other, otherLabel);
    final reason = match.reason == DuplicateReason.sameFile
        ? context.tr('expense_duplicate_same_file', {'number': shownLabel})
        : days == 0
        ? context.tr('expense_duplicate_same_day', {'number': shownLabel})
        : days == 1
        ? context.tr('expense_duplicate_one_day', {'number': shownLabel})
        : context.tr('expense_duplicate_days', {
            'number': shownLabel,
            'count': '$days',
          });
    final subline = [
      if (cameInByEmail(e)) context.tr('expense_came_in_by_email'),
      reason,
    ].join(' ');
    final touch = Env.isTouchPrimary;
    final buttonHeight = touch ? InSizes.touchTarget : 40.0;
    // Everything under the title lines up with its text, past the icon.
    const indent = 18.0 + InSpacing.sm;
    return Material(
      color: tokens.warningSoft,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: InSpacing.lg(context),
          vertical: InSpacing.md(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.file_copy_outlined, size: 18, color: tokens.warning),
                const SizedBox(width: InSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('expense_may_be_duplicate'),
                        style: TextStyle(
                          color: tokens.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subline,
                        style: TextStyle(color: tokens.ink2, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: InSpacing.md(context)),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: indent),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: _MatchCard(
                      other: other,
                      label: otherLabel,
                      formatter: widget.formatter,
                      onTap: () =>
                          goEntityRecord(context, EntityType.expense, other.id),
                    ),
                  ),
                  SizedBox(height: InSpacing.md(context)),
                  // Wraps to a second line on a narrow pane, Keep both first
                  // to go; never a stack of full-width buttons.
                  Wrap(
                    spacing: InSpacing.md(context),
                    runSpacing: InSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: Size(64, buttonHeight),
                        ),
                        onPressed: () => goEntityRecord(
                          context,
                          EntityType.expense,
                          other.id,
                        ),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: Text(
                          context.tr('expense_duplicate_open', {
                            'number': shownLabel,
                          }),
                        ),
                      ),
                      if (moveOffered)
                        OutlinedButton.icon(
                          key: const ValueKey('expense-move-receipt'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: Size(64, buttonHeight),
                          ),
                          onPressed: moveEnabled ? () => _move(other) : null,
                          icon: _moving
                              ? const SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  deleteOnly
                                      ? Icons.delete_outline
                                      : _online
                                      ? Icons.attach_file
                                      : Icons.cloud_off_outlined,
                                  size: 16,
                                ),
                          label: Text(
                            deleteOnly
                                ? context.tr('expense_delete_duplicate')
                                : context.tr('expense_move_receipt_to', {
                                    'number': shownLabel,
                                  }),
                          ),
                        ),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: Size(
                            64,
                            touch ? InSizes.touchTarget : 36,
                          ),
                        ),
                        onPressed: () => _keepBoth(other),
                        child: Text(context.tr('expense_keep_both')),
                      ),
                    ],
                  ),
                  if (moveOffered && !deleteOnly && !_online) ...[
                    const SizedBox(height: InSpacing.sm),
                    Text(
                      context.tr('expense_move_needs_connection'),
                      style: TextStyle(color: tokens.ink2, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [label] of [e], its number held left to right; the word "Expense" is the
/// language's own.
String _isolatedLabel(BuildContext context, Expense e, String label) =>
    e.number.isEmpty ? label : isolatedValue(context, label);

/// The other expense: who, its number, date and receipt, and what it came
/// to. Tapping it opens it.
class _MatchCard extends StatelessWidget {
  const _MatchCard({
    required this.other,
    required this.label,
    required this.formatter,
    required this.onTap,
  });

  final Expense other;
  final String label;
  final Formatter? formatter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final receipts = receiptDocumentsOf(other);
    final date = other.date;
    final details = [
      _isolatedLabel(context, other, label),
      if (date != null && formatter != null)
        isolatedValue(context, formatter!.date(date.toIso())),
      if (receipts.isNotEmpty) receipts.first.name,
    ].join(' · ');
    final amount =
        formatter?.money(other.grossAmount, currencyId: other.currencyId) ?? '';
    final muted = TextStyle(color: tokens.ink3, fontSize: 12);
    // Beside a name at a large text size the amount left it a few letters.
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final total = LtrText(amount, style: moneyTextStyle(color: tokens.ink));
    final status = ExpenseStatusPill(statusId: other.calculatedStatusId);
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(InSpacing.sm + 4),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  border: Border.all(color: tokens.border),
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                child: Icon(
                  receipts.isEmpty
                      ? Icons.account_balance_wallet_outlined
                      : Icons.receipt_long_outlined,
                  size: 18,
                  color: tokens.ink2,
                ),
              ),
              const SizedBox(width: InSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (other.vendorId.isNotEmpty)
                      VendorNameLabel(
                        vendorId: other.vendorId,
                        style: TextStyle(
                          color: tokens.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    else
                      Text(
                        _isolatedLabel(context, other, label),
                        style: TextStyle(
                          color: tokens.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      details,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                    if (stacked) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: InSpacing.sm,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [total, status],
                      ),
                    ],
                  ],
                ),
              ),
              if (!stacked) ...[
                const SizedBox(width: InSpacing.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [total, const SizedBox(height: 4), status],
                ),
              ],
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: tokens.ink3),
            ],
          ),
        ),
      ),
    );
  }
}
