import 'package:decimal/decimal.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/sync/require_synced.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/utils/number_label.dart';

/// Applies [payment]'s unapplied funds to the client's oldest unpaid invoice.
///
/// **It says which invoice before it does it.** This used to be a button on
/// the payment screen that allocated the money the moment it was pressed, to
/// an invoice the user was never shown — and an allocation cannot be taken
/// back from this app. The invoice is now named in a dialog with what is owed
/// on it and what will be applied; the money moves when that is confirmed.
/// Because it opens its own dialog, the action that calls this is
/// deliberately not `confirm: true`.
///
/// **The dialog opens at once.** It used to wait for a page fetch and up to
/// three re-fetches ([oldestUnpaidInvoice]) with nothing on screen — seconds
/// on a large account over a slow link. It now opens on the oldest candidate
/// the device has cached, saying it is checking the balance, while those run
/// behind it; Apply stays off until they confirm an invoice (and the dialog
/// moves to another if the cached one was paid since, or an older unpaid one
/// turns up). When they fail —
/// offline — the cached invoice may be applied: the outbox holds the change
/// and the server validates it (docs/entering-a-payment.md § The Apply dialog
/// opens at once).
///
/// An explicit "apply to a chosen invoice" picker is still not built; until
/// then, allocating to a specific invoice happens on the create form.
Future<void> applyPaymentToOldestInvoice(
  BuildContext context,
  Services services,
  String companyId,
  Payment payment,
) async {
  if (!requireSynced(context, payment.id)) return;
  try {
    // Less what an earlier Apply still waiting to sync spends: the payment's
    // own `applied` is the server's to update, so it does not show it yet.
    final unapplied = await services.payments.unappliedNow(
      companyId: companyId,
      payment: payment,
    );
    if (!context.mounted) return;
    if (unapplied <= Decimal.zero) {
      Notify.error(context, context.tr('sync_first_generic'));
      return;
    }
    final formatter = await services.formatterFor(companyId);
    final cached = await cachedOldestUnpaidInvoice(
      services.invoices,
      companyId: companyId,
      clientId: payment.clientId,
    );
    if (!context.mounted) return;
    final target = await showDialog<Invoice>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => ApplyPaymentDialog(
        cached: cached,
        check: () => checkApplyTarget(
          services.invoices,
          companyId: companyId,
          clientId: payment.clientId,
          cached: cached,
        ),
        unapplied: unapplied,
        currencyId: payment.currencyId,
        formatter: formatter,
      ),
    );
    if (target == null || !context.mounted) return;
    final amount = applyAmountFor(unapplied, target);
    // A card payment this device took on the invoice may have been charged.
    if (!await InvoiceActions.cardPaymentsSettled(
          context,
          services,
          companyId,
          [target.id],
        ) ||
        !context.mounted) {
      return;
    }
    await services.payments.apply(
      companyId: companyId,
      paymentId: payment.id,
      allocations: [
        // `_id` is a client-row identifier the server ignores (React sends a
        // fresh uuid here); `invoice_id` + `amount` are the fields it reads.
        <String, dynamic>{
          '_id': const Uuid().v4(),
          'invoice_id': target.id,
          'amount': amount.toString(),
        },
      ],
    );
    if (context.mounted) {
      Notify.success(context, context.tr('applied_payment'));
    }
  } on CompanySwitchedException {
    // The company changed under the check. Benign — the payment belongs to
    // the workspace the user just left.
    return;
  } catch (e) {
    // A money action must say when it did not happen. A translated title,
    // with what went wrong beneath it — never the raw exception as the
    // headline.
    if (context.mounted) {
      Notify.error(context, context.tr('an_error_occurred'), error: e);
    }
  }
}

/// What applying [unapplied] to [invoice] moves: all of it, capped at what
/// is owed.
@visibleForTesting
Decimal applyAmountFor(Decimal unapplied, Invoice invoice) =>
    unapplied < invoice.balance ? unapplied : invoice.balance;

/// How many cached winners [oldestUnpaidInvoice] re-checks against the server
/// before it gives up. Each one it re-fetches is corrected in the cache, so a
/// second tap starts past them.
const int _kMaxTargetChecks = 3;

/// [oldestUnpaidInvoice] ran out of re-checks with candidates still unchecked:
/// every one it looked at had been paid since it was cached. Distinct from
/// "none" — there may well be an unpaid invoice further down.
@visibleForTesting
class StaleApplyTargetsException implements Exception {
  const StaleApplyTargetsException();
}

/// The client's oldest invoice that money can be applied to, re-read from the
/// server so its balance is current; null when there is none.
///
/// Two things made the old pick wrong:
///
/// - **The fetch was the client's newest page of any status.** A client with
///   fifty newer invoices never had the oldest unpaid one in the cache, so the
///   "oldest" was whatever old-enough invoice happened to be there. It now asks
///   for the client's unpaid invoices, oldest first (`client_status`, `sort` —
///   a narrowed fetch, so it neither reads nor advances the list's cursor).
///   Still `ensurePageLoaded`, not `ensureUnpaidForClientLoaded`: that one is
///   newest-first too, and swallows the error this action has to report.
/// - **The pick reads the whole local cache**, which can hold an invoice that
///   was paid since it was cached. So the winner is re-fetched
///   ([InvoiceRepository.refreshByIds]), re-read and re-filtered; one that no
///   longer qualifies yields to the next, up to [_kMaxTargetChecks] times;
///   past that, with candidates left, it throws [StaleApplyTargetsException]
///   rather than claim there are none. `refreshByIds` swallows errors, so a
///   failed re-fetch keeps the cached balance — the server still validates
///   the payment.
@visibleForTesting
Future<Invoice?> oldestUnpaidInvoice(
  InvoiceRepository invoices, {
  required String companyId,
  required String clientId,
}) async {
  // Make sure the client's invoices are in Drift before reading the local
  // cache. Without this, a user landing on the payment before ever opening
  // the invoices list would be told there is nothing unpaid when the server
  // has plenty.
  await invoices.ensurePageLoaded(
    companyId: companyId,
    page: 1,
    extraFilters: {
      'client_id': {clientId},
      // Sent + Partial, server-side — the oldest of them first, so the page
      // holds the invoice this is looking for.
      'client_status': const {'unpaid'},
      'sort': const {'date|asc'},
    },
  );
  final candidates = await _cachedCandidates(
    invoices,
    companyId: companyId,
    clientId: clientId,
  );
  for (final candidate in candidates.take(_kMaxTargetChecks)) {
    await invoices.refreshByIds(companyId: companyId, ids: [candidate.id]);
    final current = await invoices
        .watchByRealId(companyId: companyId, id: candidate.id)
        .first;
    if (current != null && _isApplyTarget(current)) return current;
  }
  if (candidates.length > _kMaxTargetChecks) {
    throw const StaleApplyTargetsException();
  }
  return null;
}

/// What the Apply dialog's check found: the invoice to apply to (null when
/// there is none) and whether the invoice the dialog opened on is now known
/// to be paid.
@visibleForTesting
class ApplyTargetCheck {
  const ApplyTargetCheck(this.invoice, {this.cachedPaid = false});

  final Invoice? invoice;

  /// Whether the cached invoice the dialog opened on reads as paid after the
  /// check — only then may the dialog say it "was paid since". A different
  /// [invoice] alone does not prove it: the check's page fetch can turn up an
  /// older unpaid invoice the device had never cached, leaving the cached one
  /// unpaid and simply no longer the oldest.
  final bool cachedPaid;
}

/// [oldestUnpaidInvoice], then — when that is not [cached] — a re-read of
/// [cached], so the dialog says why it moved only as far as it knows. The
/// check re-fetches each candidate it passes over, so a cached invoice it
/// found paid reads as paid here; one it never reached keeps its cached,
/// unpaid row.
@visibleForTesting
Future<ApplyTargetCheck> checkApplyTarget(
  InvoiceRepository invoices, {
  required String companyId,
  required String clientId,
  required Invoice? cached,
}) async {
  final confirmed = await oldestUnpaidInvoice(
    invoices,
    companyId: companyId,
    clientId: clientId,
  );
  if (cached == null || confirmed == null || confirmed.id == cached.id) {
    return ApplyTargetCheck(confirmed);
  }
  final current = await invoices
      .watchByRealId(companyId: companyId, id: cached.id)
      .first;
  return ApplyTargetCheck(
    confirmed,
    cachedPaid: current != null && _readsAsPaid(current),
  );
}

/// Paid in full: the paid status, or nothing left owing on an invoice that
/// was not cancelled, reversed or deleted (each of those zeroes the balance
/// too, and none of them is a payment).
bool _readsAsPaid(Invoice i) =>
    i.isPaid ||
    (i.balance <= Decimal.zero &&
        !i.isDraft &&
        !i.isCancelled &&
        !i.isReversed &&
        !i.isDeleted);

/// The oldest apply target the device has cached for [clientId], with no
/// network: what the dialog shows while [oldestUnpaidInvoice] checks it.
@visibleForTesting
Future<Invoice?> cachedOldestUnpaidInvoice(
  InvoiceRepository invoices, {
  required String companyId,
  required String clientId,
}) async => (await _cachedCandidates(
  invoices,
  companyId: companyId,
  clientId: clientId,
)).firstOrNull;

Future<List<Invoice>> _cachedCandidates(
  InvoiceRepository invoices, {
  required String companyId,
  required String clientId,
}) async {
  final cached = await invoices
      .watchForClient(companyId: companyId, clientId: clientId)
      .first;
  return cached.where(_isApplyTarget).toList()..sort((a, b) {
    final ad = a.date?.toIso() ?? '';
    final bd = b.date?.toIso() ?? '';
    return ad.compareTo(bd);
  });
}

/// Drafts and archived invoices are NOT targets: this picks "the oldest
/// unpaid invoice" for the user, and a draft has not been sent to the client,
/// so it is not yet owed — while the server would mark it sent AND pay it
/// (`PaymentRepository` calls `markSent()` first). The manual allocation list
/// (`payment_allocations_section.dart`) deliberately differs on drafts: there
/// the user chooses the invoice.
bool _isApplyTarget(Invoice i) =>
    i.balance > Decimal.zero &&
    !i.isDeleted &&
    !i.isDraft &&
    i.archivedAt == null;

/// Names the invoice, what is owed on it and what will be applied — label and
/// value pairs rather than a sentence, so there is no word order for a
/// translation to get wrong. Pops the invoice to apply to, or null.
///
/// Opens on [cached] and runs [check] at once: Apply is enabled once the
/// check confirms an invoice, or — when it fails for any reason but a stale
/// pick or a company switch — on [cached], with a note that the server will
/// check the balance. A check that leaves nothing to apply offers Retry,
/// which runs it again. What the check changes is said in words — "paid
/// since" only when [ApplyTargetCheck.cachedPaid] says so — and the status
/// line is a live region, so a screen reader hears it too; a check that
/// confirms the cached invoice, which changes nothing on screen, is
/// announced.
@visibleForTesting
class ApplyPaymentDialog extends StatefulWidget {
  const ApplyPaymentDialog({
    super.key,
    required this.cached,
    required this.check,
    required this.unapplied,
    required this.currencyId,
    required this.formatter,
  });

  final Invoice? cached;

  /// Looks the invoice up on the server ([checkApplyTarget]); run once when
  /// the dialog opens, and again on Retry.
  final Future<ApplyTargetCheck> Function() check;
  final Decimal unapplied;
  final String currencyId;
  final Formatter formatter;

  @override
  State<ApplyPaymentDialog> createState() => _ApplyPaymentDialogState();
}

class _ApplyPaymentDialogState extends State<ApplyPaymentDialog> {
  late Invoice? _invoice = widget.cached;
  bool _checking = true;

  /// Whether [_invoice] may be applied: confirmed by the check, or the
  /// cached one after a check that could not run.
  bool _ready = false;

  /// Whether the check left nothing to apply in a way another try may fix.
  bool _canRetry = false;

  /// The status line once the check is over, as a translation key and its
  /// params: why there is nothing to apply, the note beside a cached invoice
  /// the check could not confirm, or that the cached one gave way to another.
  String? _messageKey;
  Map<String, String>? _messageParams;

  /// Counts checks, so the answer to one a Retry superseded cannot land.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _runCheck();
  }

  void _runCheck() {
    final attempt = ++_attempt;
    widget.check().then(
      (confirmed) => _onChecked(attempt, confirmed),
      onError: (Object error) => _onCheckFailed(attempt, error),
    );
  }

  void _retry() {
    setState(() {
      _checking = true;
      _canRetry = false;
      _messageKey = null;
      _messageParams = null;
    });
    _runCheck();
  }

  void _onChecked(int attempt, ApplyTargetCheck result) {
    if (!mounted || attempt != _attempt) return;
    final cached = widget.cached;
    final confirmed = result.invoice;
    final sameAsCached = cached != null && confirmed?.id == cached.id;
    setState(() {
      _checking = false;
      _invoice = confirmed;
      _ready = confirmed != null;
      _canRetry = false;
      _messageParams = null;
      if (confirmed == null) {
        _messageKey = 'no_unpaid_invoices';
      } else if (cached != null && !sameAsCached) {
        // The figures above just changed: say why, or it reads as a glitch —
        // but "paid" only when the re-read says so. The check can instead
        // have found an older unpaid invoice the device never cached.
        _messageKey = result.cachedPaid
            ? 'invoice_paid_since'
            : 'invoice_no_longer_oldest';
        _messageParams = {'number': _numberOf(cached)};
      } else {
        _messageKey = null;
      }
    });
    if (sameAsCached) {
      // Nothing on screen changes but Apply coming on, and the live region
      // only empties — so a screen reader is told the check is done.
      SemanticsService.sendAnnouncement(
        View.of(context),
        context.tr('balance_checked'),
        Directionality.of(context),
      );
    }
  }

  void _onCheckFailed(int attempt, Object error) {
    if (!mounted || attempt != _attempt) return;
    if (error is CompanySwitchedException) {
      // The payment belongs to the workspace the user just left.
      Navigator.of(context).pop();
      return;
    }
    final cached = widget.cached;
    setState(() {
      _checking = false;
      _messageParams = null;
      if (error is StaleApplyTargetsException) {
        // Not "no unpaid invoices": an unchecked one may well be unpaid, and
        // the re-fetches corrected the cache, so trying again gets past them.
        _invoice = null;
        _ready = false;
        _canRetry = true;
        _messageKey = 'an_error_occurred_try_again';
      } else if (cached == null) {
        // Offline, most likely, with nothing on the device to fall back on.
        _invoice = null;
        _ready = false;
        _canRetry = true;
        _messageKey = 'no_unpaid_invoice_on_device';
      } else {
        // Offline, most likely: the outbox holds the change until it can go,
        // and the server checks the balance then.
        _invoice = cached;
        _ready = true;
        _canRetry = false;
        _messageKey = 'balance_not_checked';
      }
    });
  }

  String _numberOf(Invoice invoice) => invoice.number.isEmpty
      ? context.tr('no_name_fallback')
      : numberLabel(invoice.number);

  @override
  Widget build(BuildContext context) {
    final formatter = widget.formatter;
    String money(Decimal value) {
      final text = formatter.money(value, clientCurrencyId: widget.currencyId);
      return text.isEmpty ? value.toString() : text;
    }

    final theme = Theme.of(context);
    final tokens = context.inTheme;
    final invoice = _invoice;
    final date = invoice?.date;
    final note = theme.textTheme.bodySmall?.copyWith(color: tokens.ink2);
    final messageKey = _messageKey;
    final Widget? status = _checking
        ? Row(
            children: [
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: Text(
                  // With nothing cached there is no balance on screen yet.
                  context.tr(
                    invoice == null
                        ? 'looking_for_unpaid_invoice'
                        : 'checking_balance',
                  ),
                  style: note,
                ),
              ),
            ],
          )
        : messageKey == null
        ? null
        : Text(
            context.tr(messageKey, _messageParams),
            style: invoice == null ? theme.textTheme.bodyMedium : note,
          );
    return AlertDialog(
      title: Text(context.tr('apply_payment')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (invoice != null) ...[
              _Line(label: context.tr('invoice'), value: _numberOf(invoice)),
              if (date != null)
                _Line(
                  label: context.tr('date'),
                  value: formatter.date(date.toIso()),
                ),
              _Line(
                label: context.tr('balance_due'),
                value: money(invoice.balance),
              ),
              _Line(
                label: context.tr('amount'),
                value: money(applyAmountFor(widget.unapplied, invoice)),
                strong: true,
              ),
            ],
            // Announced as it changes: the check finishing is what enables
            // Apply, and nothing else on screen says so.
            Semantics(
              // Its own node, so the region is the status line alone and a
              // change to it is not merged into a neighbour's.
              container: true,
              liveRegion: true,
              child: status == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: EdgeInsetsDirectional.only(
                        top: invoice == null ? 0 : InSpacing.sm,
                      ),
                      child: status,
                    ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          // The safe action takes focus, as in the shared confirm dialog: a
          // stray Enter must not be what moves the money.
          autofocus: true,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        if (_canRetry)
          PrimaryDialogAction(
            label: context.tr('retry'),
            autofocus: false,
            showEnterHint: false,
            onPressed: _retry,
          )
        else
          PrimaryDialogAction(
            label: context.tr('apply'),
            autofocus: false,
            showEnterHint: false,
            enabled: _ready && invoice != null,
            onPressed: () => Navigator.of(context).pop(invoice),
          ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.strong = false});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: InSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.ink2),
            ),
          ),
          const SizedBox(width: InSpacing.sm),
          LtrText(
            value,
            style: theme.textTheme.bodyMedium
                ?.copyWith(
                  color: tokens.ink,
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                )
                .merge(moneyTextStyle()),
          ),
        ],
      ),
    );
  }
}
