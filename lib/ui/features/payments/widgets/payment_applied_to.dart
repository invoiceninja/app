import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/payments/widgets/detail/payment_detail_allocations_tab.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// Whether the signed-in user may open a record of [type] — an invoice or a
/// credit a payment was applied to: its module is on and they can view it.
bool canOpenPaymentAllocation(BuildContext context, EntityType type) {
  final me = context.read<Services>().auth.session.value?.currentCompany;
  return (me?.moduleEnabled(type) ?? false) &&
      (me?.can(type == EntityType.invoice ? 'view_invoice' : 'view_credit') ??
          false);
}

/// Opens the record of [allocation] — never its editor: a link to what a
/// payment paid is pure navigation (docs/row-actions-and-values.md).
void openPaymentAllocation(BuildContext context, PaymentAllocation allocation) {
  goEntityFullDetail(
    context,
    allocation.type == EntityType.invoice ? '/invoices' : '/credits',
    allocation.id,
  );
}

/// What a saved payment was applied to, one row per invoice or credit —
/// number, its date, and the amount this payment put against it — each the
/// way into that record (beta feedback, 2026-12-05: on a desktop the editor
/// stays open after Save, and admin-portal showed "Invoice: 12707" right on
/// the payment).
///
/// From the payment's own `paymentables` ([paymentAllocationsOf]), so an
/// unsynced payment lists what it will apply. The number and date come from
/// the record in Drift, hydrated on a miss (`ensureLoaded`, which skips a
/// local `tmp_` record), and fall back to the number the payment names.
/// Empty — nothing drawn — when the payment was applied to nothing.
class PaymentAppliedToList extends StatelessWidget {
  const PaymentAppliedToList({
    super.key,
    required this.payment,
    required this.companyId,
    required this.formatter,
  });

  final Payment payment;
  final String companyId;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final rows = paymentAllocationsOf(payment);
    if (rows.isEmpty) return const SizedBox.shrink();
    final tokens = context.inTheme;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: tokens.border),
            PaymentAppliedToRow(
              // The index too: applying more of a payment to the same
              // invoice adds another allocation for it.
              key: ValueKey('$i:${rows[i].type.name}:${rows[i].id}'),
              allocation: rows[i],
              companyId: companyId,
              currencyId: payment.currencyId,
              formatter: formatter,
            ),
          ],
        ],
      ),
    );
  }
}

/// The number and date of an invoice or credit, as the row reads them.
typedef _RecordFacts = ({String number, Date? date});

/// One row of [PaymentAppliedToList].
class PaymentAppliedToRow extends StatefulWidget {
  const PaymentAppliedToRow({
    super.key,
    required this.allocation,
    required this.companyId,
    required this.currencyId,
    required this.formatter,
    this.inset = 0,
  });

  final PaymentAllocation allocation;
  final String companyId;
  final String currencyId;
  final Formatter? formatter;

  /// Space at the row's ends, inside what is tapped: for a row that reaches
  /// its card's edges.
  final double inset;

  @override
  State<PaymentAppliedToRow> createState() => _PaymentAppliedToRowState();
}

class _PaymentAppliedToRowState extends State<PaymentAppliedToRow> {
  late Stream<_RecordFacts?> _facts;
  _RecordFacts? _initial;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(PaymentAppliedToRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.allocation.id != widget.allocation.id ||
        oldWidget.allocation.type != widget.allocation.type ||
        oldWidget.companyId != widget.companyId) {
      _bind();
    }
  }

  /// One watch per row, held across rebuilds (a typed amount elsewhere on the
  /// form rebuilds this subtree).
  void _bind() {
    final services = context.read<Services>();
    final id = widget.allocation.id;
    final companyId = widget.companyId;
    if (companyId.isEmpty || id.isEmpty) {
      _facts = const Stream.empty();
      _initial = null;
      return;
    }
    if (widget.allocation.type == EntityType.invoice) {
      services.invoices.ensureLoaded(companyId: companyId, id: id);
      final peek = services.invoices.peek(companyId: companyId, id: id);
      _initial = peek == null ? null : (number: peek.number, date: peek.date);
      _facts = services.invoices
          .watch(companyId: companyId, id: id)
          .map((i) => i == null ? null : (number: i.number, date: i.date));
    } else {
      services.credits.ensureLoaded(companyId: companyId, id: id);
      final peek = services.credits.peek(companyId: companyId, id: id);
      _initial = peek == null ? null : (number: peek.number, date: peek.date);
      _facts = services.credits
          .watch(companyId: companyId, id: id)
          .map((c) => c == null ? null : (number: c.number, date: c.date));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<_RecordFacts?>(
      initialData: _initial,
      stream: _facts,
      builder: (context, snapshot) => _row(context, snapshot.data),
    );
  }

  Widget _row(BuildContext context, _RecordFacts? facts) {
    final theme = Theme.of(context);
    final tokens = context.inTheme;
    final allocation = widget.allocation;
    final f = widget.formatter;
    final isInvoice = allocation.type == EntityType.invoice;
    final kind = context.tr(isInvoice ? 'invoice' : 'credit');
    final number = (facts?.number ?? '').isNotEmpty
        ? facts!.number
        : allocation.number;
    final title = number.isEmpty ? kind : '$kind ${numberLabel(number)}';
    final date = facts?.date;
    final dateText = date == null || f == null ? '' : f.date(date.toIso());
    final amount =
        f?.money(allocation.amount, clientCurrencyId: widget.currencyId) ?? '';
    final refunded = allocation.refunded == Decimal.zero || f == null
        ? null
        : f.money(allocation.refunded, clientCurrencyId: widget.currencyId);
    final onTap = canOpenPaymentAllocation(context, allocation.type)
        ? () => openPaymentAllocation(context, allocation)
        : null;
    final row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: Env.isTouchPrimary ? InSizes.touchTarget : 40,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget.inset,
          vertical: InSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(
              isInvoice
                  ? Icons.receipt_long_outlined
                  : Icons.credit_card_outlined,
              size: 18,
              color: tokens.ink2,
            ),
            const SizedBox(width: InSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Copies the bare number: a button on hover with a mouse, a
                  // long press on touch, where a tap opens the record.
                  CopyableValue(
                    value: number,
                    fillWidth: false,
                    floatIcon: true,
                    enableTapToCopy: false,
                    enableLongPressToCopy: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: onTap == null ? tokens.ink : tokens.accentInk,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (dateText.isNotEmpty)
                    LtrText(
                      dateText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.ink2,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: InSpacing.sm),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                LtrText(
                  amount,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: tokens.ink, fontWeight: FontWeight.w600)
                      .merge(moneyTextStyle()),
                ),
                if (refunded != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${context.tr('refunded')}: ',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.ink2,
                        ),
                      ),
                      LtrText(
                        refunded,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.ink2,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            if (onTap != null) ...[
              const SizedBox(width: InSpacing.xs),
              Icon(Icons.chevron_right, size: 18, color: tokens.ink3),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: [title, dateText, amount].where((s) => s.isNotEmpty).join(' '),
      onTap: onTap,
      onCopy: number.isEmpty ? null : () => copyToClipboard(context, number),
      excludeSemantics: true,
      child: InkWell(
        // A row that reaches the card's edges has square corners of its own.
        borderRadius: widget.inset > 0
            ? null
            : BorderRadius.circular(InRadii.r1),
        onTap: onTap,
        child: row,
      ),
    );
  }
}
