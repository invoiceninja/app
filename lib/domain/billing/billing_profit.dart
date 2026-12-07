import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/domain/billing/totals_calculator.dart';

/// What a document's lines make, and the share of their price it is. [percent]
/// is null where they come to nothing or less.
typedef BillingProfit = ({Decimal amount, Decimal? percent});

/// The lines after the discount and before tax, less what their products cost.
/// Null when no line has a cost: that is a company that doesn't record them,
/// not one that keeps everything. A line without one (hours, a fee) costs
/// nothing.
///
/// An optional line is in neither, as in [computeTotals]. The surcharges are
/// taken back off the total: postage is not profit.
BillingProfit? billingProfit(
  BillingTotalsResult totals, {
  required List<LineItem> lineItems,
  List<Decimal> surcharges = const [],
}) {
  final counted = lineItems.where((l) => !l.isOptional);
  if (!counted.any((l) => l.productCost != Decimal.zero)) return null;
  final cost = counted.fold(
    Decimal.zero,
    (sum, l) => sum + l.productCost * l.quantity,
  );
  final net =
      totals.total -
      totals.taxAmount -
      surcharges.fold(Decimal.zero, (sum, s) => sum + s);
  final amount = net - cost;
  return (
    amount: amount,
    percent: net <= Decimal.zero
        ? null
        : (amount * Decimal.fromInt(100) / net)
              .toDecimal(scaleOnInfinitePrecision: 6)
              .round(),
  );
}
