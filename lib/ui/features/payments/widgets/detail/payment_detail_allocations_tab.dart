import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/features/payments/widgets/payment_applied_to.dart';
import 'package:admin/utils/formatting.dart';

/// One thing a payment was put against: an invoice it paid, or a credit that
/// was used alongside it.
@immutable
class PaymentAllocation {
  const PaymentAllocation({
    required this.type,
    required this.id,
    required this.number,
    required this.amount,
    required this.refunded,
  });

  /// [EntityType.invoice] or [EntityType.credit].
  final EntityType type;
  final String id;

  /// Empty when the payment's own payload does not name it.
  final String number;
  final Decimal amount;
  final Decimal refunded;
}

/// What [payment] was applied to, in the order the server lists it.
///
/// From the payment's own payload — `paymentables` for the amounts, the
/// `invoices` / `credits` includes for the numbers — so it needs no request
/// and the count on the tab is exact.
List<PaymentAllocation> paymentAllocationsOf(Payment payment) {
  final invoiceNumbers = {for (final i in payment.invoices) i.id: i.number};
  final creditNumbers = {for (final c in payment.credits) c.id: c.number};
  return [
    for (final pa in payment.paymentables)
      if (pa.invoiceId.isNotEmpty)
        PaymentAllocation(
          type: EntityType.invoice,
          id: pa.invoiceId,
          number: invoiceNumbers[pa.invoiceId] ?? '',
          amount: pa.amount,
          refunded: pa.refunded,
        )
      else if (pa.creditId.isNotEmpty)
        PaymentAllocation(
          type: EntityType.credit,
          id: pa.creditId,
          number: creditNumbers[pa.creditId] ?? '',
          amount: pa.amount,
          refunded: pa.refunded,
        ),
  ];
}

/// The Invoices tab on a payment: every invoice (and credit) it was applied
/// to, with how much.
///
/// The old screen showed "Applied $500.00" and no way to find out to what —
/// the allocations were only listed on the refund screen.
///
/// A row is the link to its record when the user may open it; the amount is
/// what this payment put against it, with whatever of that has since been
/// refunded on a second line.
class PaymentDetailAllocationsTab extends StatelessWidget {
  const PaymentDetailAllocationsTab({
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
    if (rows.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: InSpacing.lg(context)),
        child: EmptyStateBody(
          icon: Icons.receipt_long_outlined,
          title: context.tr('no_invoices_found'),
        ),
      );
    }
    final tokens = context.inTheme;
    return Padding(
      padding: EdgeInsets.only(top: InSpacing.md(context)),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(InRadii.r3),
          border: Border.all(color: tokens.border),
          boxShadow: tokens.shadow1,
        ),
        clipBehavior: Clip.antiAlias,
        // The colour is painted by this `Material`, so the rows' ink shows.
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  Divider(height: 1, thickness: 1, color: tokens.border),
                // Looks up a number the payment doesn't carry: a payment just
                // entered names none of its invoices, and every row of this
                // tab read "Invoice" (beta feedback, 2026-12-07).
                PaymentAppliedToRow(
                  // The index too, as in [PaymentAppliedToList].
                  key: ValueKey('$i:${rows[i].type.name}:${rows[i].id}'),
                  allocation: rows[i],
                  companyId: companyId,
                  currencyId: payment.currencyId,
                  formatter: formatter,
                  inset: InSpacing.lg(context),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
