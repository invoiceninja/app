/// Cross-checks what a receipt read says before any of it fills a form
/// (`docs/receipt-ocr.md`): subtotal + tax = total, and
/// each tax's amount is its rate of the net.
///
/// A value that passes is filled. A total that fails is still filled — it is
/// the labelled TOTAL, the one figure the user paid — but flagged with the
/// sums. A tax that fails is not filled; it is offered under the taxes with
/// Use. A tax that can't be checked at all (no subtotal, no rate) is filled
/// as before: nothing contradicts it. A receipt's only tax that disagrees
/// with its rate, with no subtotal to settle it, is filled and flagged: a
/// rate printed for some lines only is common, and the amount is usually
/// right.
library;

import 'package:decimal/decimal.dart';

import 'package:admin/domain/expenses/receipt_parser.dart';

/// How each tax of a scan fared.
enum ReceiptTaxVerdict {
  /// Subtotal + taxes = total, or its rate of the net is its amount.
  agrees,

  /// No subtotal and no rate (or no amount): nothing to check it against.
  unchecked,

  /// The receipt's only tax, its rate of the net not its amount, and no
  /// subtotal to settle it: usually a rate that covers only some lines
  /// (untaxed groceries). Filled, and flagged.
  doubtful,

  /// Its rate of the net is not its amount (beside other taxes), or the sums
  /// fail and nothing else vouches for it.
  disagrees,
}

class ReceiptArithmetic {
  const ReceiptArithmetic({
    required this.taxVerdicts,
    this.totalsMatch,
    this.subtotal,
    this.taxSum,
    this.net,
    this.expectedTaxes = const {},
  });

  /// One per `scan.taxes`, in order.
  final List<ReceiptTaxVerdict> taxVerdicts;

  /// Subtotal + tax = total: true or false when the receipt prints all
  /// three, null when it doesn't.
  final bool? totalsMatch;

  final Decimal? subtotal;

  /// The printed tax amounts, summed.
  final Decimal? taxSum;

  /// What each tax was checked against: the subtotal, else total − taxes.
  final Decimal? net;

  /// For a tax that [ReceiptTaxVerdict.disagrees] with its own rate: what
  /// the rate on [net] comes to, by its index in `scan.taxes`.
  final Map<int, Decimal> expectedTaxes;

  bool taxFills(int i) => taxVerdicts[i] != ReceiptTaxVerdict.disagrees;
}

/// [scan]'s arithmetic, amounts compared to one unit of [precision]'s
/// smallest coin per printed figure (each was rounded on its own).
ReceiptArithmetic checkReceiptArithmetic(
  ReceiptScan scan, {
  int precision = 2,
}) {
  final unit = Decimal.parse('1e-$precision');
  final total = scan.total?.value;
  final amounts = [for (final t in scan.taxes) t.amount];
  final printed = amounts.whereType<Decimal>().toList();
  final taxSum = printed.isEmpty
      ? null
      : printed.fold(Decimal.zero, (a, b) => a + b);
  // `SUBTOTAL 42.30 / TOTAL 42.30 / GST INCL. 3.85`: a subtotal equal to the
  // total already holds the tax, so it is no net to check against.
  final subtotal =
      scan.subtotal != null &&
          total != null &&
          taxSum != null &&
          taxSum > Decimal.zero &&
          (scan.subtotal! - total).abs() <= unit
      ? null
      : scan.subtotal;

  bool? totalsMatch;
  if (total != null &&
      subtotal != null &&
      scan.taxes.isNotEmpty &&
      printed.length == scan.taxes.length) {
    final tolerance = unit * Decimal.fromInt(scan.taxes.length);
    totalsMatch = (subtotal + taxSum! - total).abs() <= tolerance;
  }

  final net =
      subtotal ??
      (total != null && taxSum != null && printed.length == amounts.length
          ? total - taxSum
          : null);

  // Two or more rates that each tax only their own lines (7% food and 19%
  // the rest, 5.5% and 20%, 8% and 10%): no one rate is of the whole net,
  // but the bases the amounts imply add up to it.
  final splitRates =
      totalsMatch != true && net != null && _basesAddUp(scan.taxes, net, unit);

  final verdicts = <ReceiptTaxVerdict>[];
  final expected = <int, Decimal>{};
  for (var i = 0; i < scan.taxes.length; i++) {
    final t = scan.taxes[i];
    if (totalsMatch == true || splitRates) {
      // The sums vouch for every printed amount, even one taxing only some
      // lines (8.625% printed, untaxed groceries).
      verdicts.add(ReceiptTaxVerdict.agrees);
      continue;
    }
    final rate = t.rate;
    final amount = t.amount;
    if (rate != null && amount != null && net != null) {
      final due = (net * rate / Decimal.fromInt(100))
          .toDecimal(scaleOnInfinitePrecision: precision + 2)
          .round(scale: precision);
      if ((due - amount).abs() <= unit) {
        verdicts.add(ReceiptTaxVerdict.agrees);
      } else {
        verdicts.add(
          scan.taxes.length == 1 && subtotal == null
              ? ReceiptTaxVerdict.doubtful
              : ReceiptTaxVerdict.disagrees,
        );
        expected[i] = due;
      }
      continue;
    }
    verdicts.add(
      totalsMatch == false
          ? ReceiptTaxVerdict.disagrees
          : ReceiptTaxVerdict.unchecked,
    );
  }

  return ReceiptArithmetic(
    taxVerdicts: verdicts,
    totalsMatch: totalsMatch,
    subtotal: subtotal,
    taxSum: taxSum,
    net: net,
    expectedTaxes: expected,
  );
}

/// Whether [taxes] are rates on separate parts of [net]: two or more, each
/// with a rate and an amount, the rates all different, and Σ amount × 100 /
/// rate within rounding of [net]. Each printed amount may be off by up to a
/// [unit], which a rate of r% grows to 100 / r units of base.
bool _basesAddUp(List<ReceiptTax> taxes, Decimal net, Decimal unit) {
  if (taxes.length < 2) return false;
  var bases = Decimal.zero;
  var tolerance = unit;
  final rates = <Decimal>{};
  for (final t in taxes) {
    final rate = t.rate;
    final amount = t.amount;
    if (rate == null || amount == null || rate <= Decimal.zero) return false;
    if (!rates.add(rate)) return false;
    bases += (amount * Decimal.fromInt(100) / rate).toDecimal(
      scaleOnInfinitePrecision: 6,
    );
    tolerance += (unit * Decimal.fromInt(100) / rate).toDecimal(
      scaleOnInfinitePrecision: 6,
    );
  }
  return (bases - net).abs() <= tolerance;
}
