import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// Below this card width the two sides of a pair stack, and the actions
/// fold into one primary button and a ⋮ menu.
const double kReviewCardCompactWidth = 560;

/// What a card needs to name things: vendors, bank accounts and currencies
/// by id, and the company's currency for a record with none.
class ReviewCardNames {
  const ReviewCardNames({
    this.vendors = const {},
    this.bankAccounts = const {},
    this.currencies = const {},
    this.companyCurrencyId = '',
  });

  final Map<String, String> vendors;
  final Map<String, String> bankAccounts;
  final Map<String, Currency> currencies;
  final String companyCurrencyId;
}

/// One button of a card: its label and what it does.
class ReviewCardAction {
  const ReviewCardAction(this.label, this.onPressed, {this.icon});

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;
}

/// One review card (docs/expense-review-inbox.md § The inbox screen and its
/// controller): what it is, the records it is about, why, and what to do.
///
/// Laid out from its own width ([kReviewCardCompactWidth]): side by side with
/// a row of buttons when there is room, else the two sides stacked and one
/// primary button with a vertical ⋮ for the rest.
class ReviewCardView extends StatelessWidget {
  const ReviewCardView({
    super.key,
    required this.card,
    required this.formatter,
    required this.names,
    required this.primary,
    this.secondary = const [],
    this.selected,
    this.onSelected,
    this.focused = false,
    this.otherMatches,
    this.bulkCount = 0,
    this.summarized = false,
  });

  final ReviewCard card;
  final Formatter? formatter;
  final ReviewCardNames names;
  final ReviewCardAction primary;
  final List<ReviewCardAction> secondary;

  /// An exact pair's bulk checkbox; null draws none.
  final bool? selected;
  final ValueChanged<bool>? onSelected;

  /// The card the screen's keys act on: drawn with an accent ring.
  final bool focused;

  /// "1 other possible match" on a pair with a runner-up, which opens Choose
  /// another; null draws none.
  final ReviewCardAction? otherMatches;

  /// How many pairs Confirm N takes now: the checkbox's label names it.
  final int bulkCount;

  /// True when the screen labels the card itself with
  /// [semanticsSummary]: its text is then left out of the semantics tree,
  /// so a screen reader does not read it twice, while the checkbox and the
  /// buttons stay its own children, each announced when it takes the focus.
  final bool summarized;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < kReviewCardCompactWidth;
        final reason = _reason(context);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surface,
            border: focused
                ? Border.all(color: tokens.accent, width: 2)
                : Border.all(color: tokens.border),
            borderRadius: BorderRadius.circular(InRadii.r3),
          ),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: compact
                  ? InSpacing.md(context)
                  : InSpacing.lg(context),
              vertical: InSpacing.md(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _header(context),
                SizedBox(height: InSpacing.md(context)),
                ExcludeSemantics(
                  excluding: summarized,
                  child: _body(context, compact),
                ),
                if (reason != null) ...[
                  SizedBox(height: InSpacing.md(context)),
                  ExcludeSemantics(excluding: summarized, child: reason),
                ],
                if (otherMatches case final others?)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: ValueKey('review_other_matches_${card.key}'),
                      onPressed: others.onPressed,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      child: Text(others.label),
                    ),
                  ),
                SizedBox(height: InSpacing.md(context)),
                _actions(context, compact),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Header ───────────────────────────────────────────────────────────

  Widget _header(BuildContext context) {
    final tokens = context.inTheme;
    final (icon, key) = switch (card.kind) {
      ReviewCardKind.pair => (Icons.link, 'review_card_pair'),
      ReviewCardKind.transactionNeedsReceipt => (
        Icons.account_balance_outlined,
        'review_card_needs_receipt',
      ),
      ReviewCardKind.transactionNeedsExpense => (
        Icons.account_balance_outlined,
        'review_card_needs_expense',
      ),
      ReviewCardKind.receiptNeedsDetails => (
        Icons.document_scanner_outlined,
        'review_card_needs_details',
      ),
      ReviewCardKind.duplicate => (
        Icons.file_copy_outlined,
        'review_card_duplicate',
      ),
    };
    final selected = this.selected;
    final touch = Env.isTouchPrimary;
    return Row(
      children: [
        if (selected != null) ...[
          SizedBox(
            // The touch-target floor on touch; compact beside a pointer.
            width: touch ? InSizes.touchTarget : 24,
            height: touch ? InSizes.touchTarget : 24,
            child: Checkbox(
              value: selected,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              // What it is; its tick is read as its state.
              semanticLabel: context.tr('review_include_in_confirm', {
                'count': '$bulkCount',
              }),
              onChanged: onSelected == null
                  ? null
                  : (v) => onSelected!(v ?? false),
            ),
          ),
          const SizedBox(width: InSpacing.sm),
        ],
        Icon(icon, size: 16, color: tokens.ink3),
        const SizedBox(width: InSpacing.sm),
        Expanded(
          child: ExcludeSemantics(
            excluding: summarized,
            child: Text(
              context.tr(key),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tokens.ink3,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The card's title: what kind of card it is.
  String _kindTitle(BuildContext context) => context.tr(switch (card.kind) {
    ReviewCardKind.pair => 'review_card_pair',
    ReviewCardKind.transactionNeedsReceipt => 'review_card_needs_receipt',
    ReviewCardKind.transactionNeedsExpense => 'review_card_needs_expense',
    ReviewCardKind.receiptNeedsDetails => 'review_card_needs_details',
    ReviewCardKind.duplicate => 'review_card_duplicate',
  });

  /// What a screen reader says for the whole card: its kind, each side
  /// (title, subtitle, amount) and its reason, as [summarized] leaves out.
  String semanticsSummary(BuildContext context) {
    final t = card.transaction;
    final e = card.expense;
    final sides = switch (card.kind) {
      ReviewCardKind.pair => [
        _receiptParts(context, e!),
        _transactionParts(context, t!),
      ],
      ReviewCardKind.duplicate => [
        _receiptParts(context, e!, numbered: true),
        _receiptParts(context, card.duplicate!.expense, numbered: true),
      ],
      ReviewCardKind.transactionNeedsReceipt => [
        _transactionParts(context, t!, converted: true),
      ],
      ReviewCardKind.transactionNeedsExpense => [
        _transactionParts(context, t!),
      ],
      ReviewCardKind.receiptNeedsDetails => [_receiptParts(context, e!)],
    };
    final reason = reviewReasonText(
      context,
      card,
      formatter: formatter,
      names: names,
    );
    return [
      _kindTitle(context),
      for (final side in sides)
        [
          side.title,
          side.subtitle,
          side.amount,
        ].where((x) => x.isNotEmpty).join(', '),
      ?reason,
    ].join('. ');
  }

  // ── Body ─────────────────────────────────────────────────────────────

  Widget _body(BuildContext context, bool compact) {
    final t = card.transaction;
    final e = card.expense;
    switch (card.kind) {
      case ReviewCardKind.pair:
        return _twoSides(
          context,
          compact,
          _receiptTile(context, e!),
          _transactionTile(context, t!),
          Icons.link,
        );
      case ReviewCardKind.duplicate:
        return _twoSides(
          context,
          compact,
          _receiptTile(context, e!, numbered: true),
          _receiptTile(context, card.duplicate!.expense, numbered: true),
          Icons.file_copy_outlined,
        );
      case ReviewCardKind.transactionNeedsReceipt:
        return _transactionTile(context, t!, converted: true);
      case ReviewCardKind.transactionNeedsExpense:
        return _transactionTile(context, t!);
      case ReviewCardKind.receiptNeedsDetails:
        return _receiptTile(context, e!);
    }
  }

  Widget _twoSides(
    BuildContext context,
    bool compact,
    Widget start,
    Widget end,
    IconData glyph,
  ) {
    final tokens = context.inTheme;
    final mark = ExcludeSemantics(
      child: Icon(glyph, size: compact ? 18 : 20, color: tokens.ink3),
    );
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          start,
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Center(child: mark),
          ),
          end,
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: start),
          SizedBox(width: 36, child: Center(child: mark)),
          Expanded(child: end),
        ],
      ),
    );
  }

  String? _currencyOf(String id) => id.isEmpty ? null : id;

  String _money(Decimal amount, String currencyId) =>
      formatter?.money(amount, currencyId: _currencyOf(currencyId)) ??
      amount.toString();

  String _date(BuildContext context, Expense? e, BankTransaction? t) {
    final d = e?.date ?? t?.date;
    if (d == null) return '';
    return formatter?.date(d.toIso()) ?? d.toIso();
  }

  /// A receipt's title, subtitle and amount. One that is missing its amount
  /// shows none: its title is "Receipt · date", and its amount a dash.
  ({String title, String subtitle, String amount}) _receiptParts(
    BuildContext context,
    Expense e, {
    bool numbered = false,
  }) {
    final vendor = names.vendors[e.vendorId] ?? '';
    final noAmount =
        card.kind == ReviewCardKind.receiptNeedsDetails &&
        card.expense?.id == e.id &&
        card.missing.contains('amount');
    final amount = noAmount ? '' : _money(e.grossAmount, e.currencyId);
    final date = _date(context, e, null);
    final receipts = receiptDocumentsOf(e);
    final String title;
    if (vendor.isNotEmpty) {
      title = vendor;
    } else if (card.kind == ReviewCardKind.receiptNeedsDetails) {
      title = noAmount
          ? context.tr('review_receipt_title_no_amount', {
              'date': isolatedValue(context, date),
            })
          : context.tr('review_receipt_title', {
              'amount': isolatedValue(context, amount),
              'date': isolatedValue(context, date),
            });
    } else {
      title = context.tr('receipt');
    }
    final subtitle = [
      if (numbered && e.number.isNotEmpty) isolatedValue(context, e.number),
      if (receipts.isNotEmpty) receipts.first.name,
      if (date.isNotEmpty) isolatedValue(context, date),
    ].join(' · ');
    return (title: title, subtitle: subtitle, amount: amount);
  }

  ({String title, String subtitle, String amount}) _transactionParts(
    BuildContext context,
    BankTransaction t, {
    bool converted = false,
  }) {
    final account = names.bankAccounts[t.bankAccountId] ?? '';
    final date = _date(context, null, t);
    final subtitle = [
      if (account.isNotEmpty) account,
      if (date.isNotEmpty) isolatedValue(context, date),
      if (converted) context.tr('review_converted'),
    ].join(' · ');
    return (
      title: t.description.isEmpty ? context.tr('transaction') : t.description,
      subtitle: subtitle,
      amount: _money(t.amount, t.currencyId),
    );
  }

  Widget _receiptTile(
    BuildContext context,
    Expense e, {
    bool numbered = false,
  }) {
    final parts = _receiptParts(context, e, numbered: numbered);
    return _Tile(
      icon: Icons.image_outlined,
      title: parts.title,
      subtitle: parts.subtitle,
      // A dash in the amount's own slot: the receipt has none yet.
      amount: parts.amount.isEmpty ? '—' : parts.amount,
    );
  }

  Widget _transactionTile(
    BuildContext context,
    BankTransaction t, {
    bool converted = false,
  }) {
    final parts = _transactionParts(context, t, converted: converted);
    return _Tile(
      icon: Icons.account_balance_outlined,
      title: parts.title,
      subtitle: parts.subtitle,
      amount: parts.amount,
    );
  }

  // ── Reason ───────────────────────────────────────────────────────────

  Widget? _reason(BuildContext context) {
    final tokens = context.inTheme;
    final text = reviewReasonText(
      context,
      card,
      formatter: formatter,
      names: names,
    );
    if (text == null) return null;
    final (icon, color) = switch (card.kind) {
      ReviewCardKind.pair when card.pairKind == PairKind.exact => (
        Icons.check_circle_outline,
        tokens.paidInk,
      ),
      ReviewCardKind.pair when card.pairKind == PairKind.tip => (
        Icons.warning_amber_outlined,
        tokens.warning,
      ),
      ReviewCardKind.duplicate => (
        Icons.warning_amber_outlined,
        tokens.warning,
      ),
      _ => (Icons.info_outline, tokens.ink2),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: TextStyle(color: color, fontSize: 13)),
        ),
      ],
    );
  }

  // ── Actions ──────────────────────────────────────────────────────────

  Widget _actions(BuildContext context, bool compact) {
    final touch = Env.isTouchPrimary;
    final height = touch ? InSizes.touchTarget : 40.0;
    final filled = FilledButton(
      onPressed: primary.onPressed,
      style: FilledButton.styleFrom(minimumSize: Size(64, height)),
      child: Text(primary.label, textAlign: TextAlign.center),
    );
    if (compact) {
      return Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: filled,
            ),
          ),
          if (secondary.isNotEmpty)
            BackDismissibleMenuAnchor(
              menuChildren: [
                for (final a in secondary)
                  MenuItemButton(onPressed: a.onPressed, child: Text(a.label)),
              ],
              builder: (context, controller, _) => IconButton(
                tooltip: context.tr('more_actions'),
                icon: const Icon(Icons.more_vert),
                onPressed: () =>
                    controller.isOpen ? controller.close() : controller.open(),
              ),
            ),
        ],
      );
    }
    return Wrap(
      spacing: InSpacing.md(context),
      runSpacing: InSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        filled,
        for (final a in secondary)
          TextButton(
            onPressed: a.onPressed,
            style: TextButton.styleFrom(minimumSize: Size(64, height)),
            child: Text(a.label),
          ),
      ],
    );
  }
}

/// [value] (an amount, a date, a rate, a number) held left to right inside a
/// sentence when the layout is right to left, else as it is: `tr()` output
/// stays plain, so the isolate is added at render time.
String isolatedValue(BuildContext context, String value) =>
    value.isNotEmpty && Directionality.of(context) == TextDirection.rtl
    ? ltrIsolate(value)
    : value;

/// Why [card] is there, as one sentence, or null for none.
String? reviewReasonText(
  BuildContext context,
  ReviewCard card, {
  required Formatter? formatter,
  required ReviewCardNames names,
}) {
  final r = card.reason;
  String money(Decimal amount, String currencyId) => isolatedValue(
    context,
    formatter?.money(
          amount,
          currencyId: currencyId.isEmpty ? null : currencyId,
        ) ??
        amount.toString(),
  );
  switch (card.kind) {
    case ReviewCardKind.pair:
      final t = card.transaction!;
      final e = card.expense!;
      switch (card.pairKind) {
        case PairKind.tip:
          return context.tr('review_reason_tip', {
            'amount': money(r.extra ?? Decimal.zero, t.currencyId),
            'percent': isolatedValue(context, '${r.extraPercent ?? 0}'),
          });
        case PairKind.currency:
          final currencyId = e.currencyId.isEmpty
              ? names.companyCurrencyId
              : e.currencyId;
          final currency = names.currencies[currencyId];
          final rate = r.rate;
          return context.tr('review_reason_currency', {
            'currency': currency?.name ?? currencyId,
            'amount': money(t.amount, t.currencyId),
            'rate': isolatedValue(
              context,
              rate == null
                  ? ''
                  : formatter?.decimal(rate.toDouble(), maxDecimals: 6) ??
                        rate.toString(),
            ),
          });
        case PairKind.exact:
        case null:
          final days = r.daysApart;
          if (r.vendor != VendorAgreement.none) {
            return switch (days) {
              0 => context.tr('review_reason_same_day_vendor'),
              1 => context.tr('review_reason_vendor_one_later'),
              < 0 => context.tr('review_reason_vendor_earlier'),
              _ => context.tr('review_reason_vendor_later', {
                'count': isolatedValue(context, '$days'),
              }),
            };
          }
          // The bank's own text, in either script: a unit of its own, so a
          // Hebrew or Arabic name (or a Latin one in an RTL sentence) can't
          // pull the sentence's neutrals and digits apart.
          // A transaction with no description has no name to give: the
          // sentence without it, never "the bank calls it ."
          if (r.bankName.trim().isEmpty) {
            return switch (days) {
              0 => context.tr('review_reason_same_day_unnamed'),
              1 => context.tr('review_reason_one_later_unnamed'),
              < 0 => context.tr('review_reason_earlier_unnamed'),
              _ => context.tr('review_reason_later_unnamed', {
                'count': isolatedValue(context, '$days'),
              }),
            };
          }
          final name = {'name': firstStrongIsolate(r.bankName)};
          return switch (days) {
            0 => context.tr('review_reason_same_day_bank', name),
            1 => context.tr('review_reason_one_later_bank', name),
            < 0 => context.tr('review_reason_earlier_bank', name),
            _ => context.tr('review_reason_later_bank', {
              ...name,
              'count': isolatedValue(context, '$days'),
            }),
          };
      }
    case ReviewCardKind.receiptNeedsDetails:
      final fields = [
        if (card.missing.contains('vendor')) context.tr('vendor'),
        if (card.missing.contains('amount')) context.tr('amount'),
        if (card.missing.contains('category')) context.tr('category'),
      ];
      if (fields.isEmpty) return null;
      return context.tr('review_missing', {'fields': fields.join(', ')});
    case ReviewCardKind.duplicate:
      final match = card.duplicate!;
      final other = match.expense;
      final number = isolatedValue(
        context,
        other.number.isEmpty
            ? context.tr('expense')
            : numberLabel(other.number),
      );
      final days = match.daysApart ?? 0;
      return match.reason == DuplicateReason.sameFile
          ? context.tr('expense_duplicate_same_file', {'number': number})
          : days == 0
          ? context.tr('expense_duplicate_same_day', {'number': number})
          : days == 1
          ? context.tr('expense_duplicate_one_day', {'number': number})
          : context.tr('expense_duplicate_days', {
              'number': number,
              'count': '$days',
            });
    case ReviewCardKind.transactionNeedsReceipt:
    case ReviewCardKind.transactionNeedsExpense:
      return null;
  }
}

/// One side of a card: a thumbnail, a title, a subtitle and the amount.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.amount,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String amount;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    // Beside a name at a large text size the amount left it a few letters.
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final total = LtrText(
      amount,
      style: TextStyle(
        color: tokens.ink,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceAlt,
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 10),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 40,
              decoration: BoxDecoration(
                color: tokens.surface,
                border: Border.all(color: tokens.border),
                borderRadius: BorderRadius.circular(InRadii.r1),
              ),
              child: Icon(icon, size: 16, color: tokens.ink3),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: tokens.ink3, fontSize: 12.5),
                    ),
                  ],
                  if (stacked) ...[const SizedBox(height: 2), total],
                ],
              ),
            ),
            if (!stacked) ...[const SizedBox(width: InSpacing.sm), total],
          ],
        ),
      ),
    );
  }
}
