import 'package:decimal/decimal.dart';

final Decimal _oneHundredth = Decimal.parse('0.01');
final Decimal _oneHundred = Decimal.fromInt(100);

/// Tax amount for one expense tax tier, computed from its rate.
///
/// Mirrors the server's `InclusiveTax::backout` (which its Expense model and
/// `ExpenseExport` share), admin-portal `expense_model.dart`
/// `calculateTaxAmountN` and React `useCalculateExpenseAmount`:
///   * exclusive: `amount * rate / 100`
///   * inclusive: `amount * rate / (100 + Σr)`, where `Σr` ([totalRate]) is
///     the sum of ALL inclusive rates on this same gross amount (issue
///     invoiceninja/invoiceninja#12072): each tier's share of one shared net.
///     With a single rate `Σr == rate`, the classic `amount - amount/(1 +
///     rate/100)`. [totalRate] defaults to [rate] when omitted.
///
/// The inclusive share is computed exactly and rounded once, half away from
/// zero as PHP's `round` does: cutting a repeating net to a fixed scale first
/// rounded a tax that lands exactly on a half (1.00 at 15% + 5%: 0.125)
/// down. A value on a half has a finite expansion, so `toDecimal` is exact
/// for it; a repeating one is never on a half, and ten digits past
/// [precision] round it as the whole expansion would. An inclusive rate
/// whose `100 + Σr` is zero or less yields no tax, the server's guard; a
/// negative `Σr` above -100% still backs out.
///
/// Rounded to [precision] decimals, 2 by default — admin-portal's convention,
/// which the expense screens keep; the `Formatter` applies the final
/// per-currency precision on display. The Expense Tax report passes the
/// expense currency's own precision, as the server's `ExpenseExport` rounds
/// (0 for yen, 3 for dinar), so its tax lines and their sums match the
/// server's. A zero rate yields zero.
///
/// In `calculate_tax_by_amount` mode the rate is not used at all — the stored
/// `tax_amount*` is the source of truth — so callers pass the stored amount
/// straight through rather than calling this.
Decimal expenseTierTaxAmount({
  required Decimal amount,
  required Decimal rate,
  required bool usesInclusiveTaxes,
  Decimal? totalRate,
  int precision = 2,
}) {
  if (rate == Decimal.zero) return Decimal.zero;
  if (usesInclusiveTaxes) {
    final denominator = _oneHundred + (totalRate ?? rate);
    if (denominator <= Decimal.zero) return Decimal.zero;
    return (amount * rate / denominator)
        .toDecimal(scaleOnInfinitePrecision: precision + 10)
        .round(scale: precision);
  }
  return (amount * rate * _oneHundredth).round(scale: precision);
}
