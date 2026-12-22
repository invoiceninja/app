/// One new expense split into parts by amount: the arithmetic, and the
/// expenses it makes (docs/splitting-an-expense.md).
///
/// A leaf with no Flutter or Drift in it. **The parts always add up to the
/// whole, to the last digit**: amounts, each tax and the foreign amount.
library;

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/vendor.dart';

/// The taxes an expense can hold.
const int kExpenseTaxTiers = 3;

/// The most parts a split makes.
const int kExpenseSplitMaxParts = 20;

/// [total] shared in the proportions of [weights], at [precision] decimals,
/// or at [total]'s own when it has more. The shares add up to [total]
/// exactly: each is rounded toward zero, and the digits left go one each to
/// the shares that lost the most, the first of equals first.
///
/// All zero when the weights are.
List<Decimal> shareByWeight(
  Decimal total,
  List<Decimal> weights, {
  int precision = 2,
}) {
  final all = weights.fold(Decimal.zero, (a, b) => a + b);
  if (all == Decimal.zero) return [for (final _ in weights) Decimal.zero];
  final digits = total.scale > precision ? total.scale : precision;
  final step = Decimal.ten.pow(-digits).toDecimal();
  final exact = [for (final w in weights) (total * w) / all];
  final shares = [
    for (final e in exact)
      e
          .toDecimal(scaleOnInfinitePrecision: digits + 10)
          .truncate(scale: digits),
  ];
  final left = total - shares.fold(Decimal.zero, (a, b) => a + b);
  final units = (left / step).toBigInt();
  final lost = [
    for (var i = 0; i < shares.length; i++)
      (exact[i] - shares[i].toRational()).abs(),
  ];
  final order = [for (var i = 0; i < shares.length; i++) i]
    ..sort((a, b) {
      final byLost = lost[b].compareTo(lost[a]);
      return byLost != 0 ? byLost : a.compareTo(b);
    });
  final unit = units.isNegative ? -step : step;
  for (var i = 0; i < units.abs().toInt(); i++) {
    shares[order[i % order.length]] += unit;
  }
  return shares;
}

/// What a split wrote in a part's private notes ("Part 1 of 2 of a receipt for
/// \$127.93"), read back. It is in the language the split was made in, so it is
/// known by its numbers: a line of exactly three, two of them whole, the first
/// no more than the second.
class SplitPartNote {
  const SplitPartNote._({
    required this.part,
    required this.count,
    required this.total,
    required this.words,
  });

  final int part;
  final int count;

  /// The receipt's total, as it was written.
  final String total;

  /// The line without its numbers.
  final String words;

  /// The last such line of [expense]'s private notes; null for an expense
  /// that is no part of a split.
  static SplitPartNote? of(Expense expense) {
    final notes = expense.privateNotes;
    if (notes.isEmpty) return null;
    for (final line in notes.split('\n').reversed) {
      final note = _read(line.trim());
      if (note != null) return note;
    }
    return null;
  }

  // An amount keeps its separators, a space among them only before three
  // digits.
  static final _number = RegExp(
    r"\d+(?:[.,'\u2019]\d+|[ \u00a0\u202f]\d{3}(?!\d))*",
  );
  static final _date = RegExp(r'\d-\d|\d/\d+/\d');

  static SplitPartNote? _read(String line) {
    if (line.length > 200 || _date.hasMatch(line)) return null;
    final numbers = [for (final m in _number.allMatches(line)) m[0]!];
    if (numbers.length != 3) return null;
    int? whole(String s) =>
        s.startsWith('0') || s.length > 2 ? null : int.tryParse(s);
    // Either end holds the total: the part and the count are side by side in
    // every language, in whichever order.
    for (final at in const [2, 0]) {
      final rest = [...numbers]..removeAt(at);
      final x = whole(rest[0]);
      final y = whole(rest[1]);
      if (x == null || y == null) continue;
      final (part, count) = x <= y ? (x, y) : (y, x);
      if (count > kExpenseSplitMaxParts) continue;
      return SplitPartNote._(
        part: part,
        count: count,
        total: numbers[at],
        words: line.replaceAll(_number, '#'),
      );
    }
    return null;
  }
}

/// [whole] as it can be shared out: no amount finer than its currency's
/// [precision]. A tax by rate can be (¥999 + 8% is 79.92), and typed
/// arithmetic too, and then no parts in whole yen make it. Unchanged when
/// nothing is finer.
Expense roundedForSplit(Expense whole, {int precision = 2}) {
  final taxes = expenseTaxAmounts(whole);
  if (whole.amount.scale <= precision &&
      taxes.every((t) => t.scale <= precision)) {
    return whole;
  }
  final amount = whole.amount.round(scale: precision);
  return whole.copyWith(
    amount: amount,
    foreignAmount: whole.foreignAmount == whole.amount * whole.exchangeRate
        ? amount * whole.exchangeRate
        : whole.foreignAmount,
    calculateTaxByAmount: true,
    taxAmount1: taxes[0].round(scale: precision),
    taxAmount2: taxes[1].round(scale: precision),
    taxAmount3: taxes[2].round(scale: precision),
    taxRate1: Decimal.zero,
    taxRate2: Decimal.zero,
    taxRate3: Decimal.zero,
  );
}

/// Whether the server emails [vendor] about [expense] when it is created: the
/// company notifies paid vendors ([notifies]), the expense has a payment date,
/// and a contact of the vendor takes email. The server's own test
/// (`ExpenseRepository::save`, `VendorExpenseNotify`); a reference or a
/// payment type without the date sends nothing, and nor does an archived
/// vendor, which the job no longer finds.
bool emailsPaidVendor({
  required bool notifies,
  required Expense expense,
  required Vendor? vendor,
}) =>
    notifies &&
    expense.paymentDate != null &&
    expense.vendorId.isNotEmpty &&
    vendor != null &&
    vendor.archivedAt == null &&
    !vendor.isDeleted &&
    vendor.contacts.any((c) => c.sendEmail && c.email.trim().isNotEmpty);

/// One expense of a split, as the user gives it.
class ExpenseSplitPart {
  const ExpenseSplitPart({
    required this.gross,
    this.taxes,
    this.clientId = '',
    this.projectId = '',
    this.categoryId = '',
    this.publicNotes = '',
    this.shouldBeInvoiced = false,
    this.invoiceDocuments = false,
    this.invoiceIn,
  });

  /// What this part cost, its tax included.
  final Decimal gross;

  /// The part's own tax for each of the expense's three, when the user gave
  /// them; null shares each by amount.
  final List<Decimal>? taxes;

  final String clientId;
  final String projectId;
  final String categoryId;
  final String publicNotes;
  final bool shouldBeInvoiced;

  /// Whether the client gets the receipt with the invoice. Off unless asked:
  /// it lists the other parts and what was paid.
  final bool invoiceDocuments;

  /// The currency this part is invoiced in, for a client who is not the whole
  /// expense's; null keeps the whole's.
  final ({String currencyId, Decimal rate})? invoiceIn;
}

/// The three taxes of [whole], as amounts.
List<Decimal> expenseTaxAmounts(Expense whole) => [
  whole.taxAmount1Computed,
  whole.taxAmount2Computed,
  whole.taxAmount3Computed,
];

/// Whether each tax can be shared by amount without asking: one typed as a
/// rate covers the whole expense, and so, as far as the form can tell, does a
/// single amount. Two amounts are two rates on different items, which only
/// the receipt says.
bool sharesTaxByAmount(Expense whole) =>
    !whole.calculateTaxByAmount ||
    expenseTaxAmounts(whole).where((t) => t != Decimal.zero).length < 2;

/// Each part's taxes: its own where given, else shared by amount, with
/// [leftOut] (no expense is made for it) taking its share too.
List<List<Decimal>> splitTaxes(
  Expense whole,
  List<ExpenseSplitPart> parts, {
  Decimal? leftOut,
  int precision = 2,
}) {
  final weights = [for (final p in parts) p.gross, leftOut ?? Decimal.zero];
  final shared = [
    for (final tax in expenseTaxAmounts(whole))
      shareByWeight(tax, weights, precision: precision),
  ];
  return [
    for (var i = 0; i < parts.length; i++)
      parts[i].taxes ?? [for (final tier in shared) tier[i]],
  ];
}

/// Why a split can't be made yet.
enum ExpenseSplitProblem {
  /// Fewer than two parts (what is left out counts as one), or an expense
  /// with no amount.
  nothingToSplit,

  /// A part with no amount, or one of the other sign (a refund in a bill).
  partAmount,

  /// The parts don't come to the whole ([ExpenseSplitCheck.left]).
  leftOver,

  /// A part's tax is more than the part, or of the other sign.
  partTax,

  /// A tax's parts don't come to that tax ([ExpenseSplitCheck.taxLeft]), or
  /// leave more of it than what is left out.
  taxLeftOver,
}

class ExpenseSplitCheck {
  const ExpenseSplitCheck({
    required this.left,
    required this.taxLeft,
    this.problem,
  });

  /// The whole less its parts: below zero when they come to more.
  final Decimal left;

  /// The same for each of the three taxes.
  final List<Decimal> taxLeft;

  /// The first thing in the way, or null when the split can be made.
  final ExpenseSplitProblem? problem;
}

/// [leftOut] is what of the whole is no expense (a personal item): the parts
/// and it make the whole, and what the parts leave of each tax is its tax.
ExpenseSplitCheck checkExpenseSplit(
  Expense whole,
  List<ExpenseSplitPart> parts, {
  Decimal? leftOut,
  int precision = 2,
}) {
  final total = whole.grossAmount;
  final out = leftOut ?? Decimal.zero;
  final taxes = splitTaxes(whole, parts, leftOut: out, precision: precision);
  final left = parts.fold(total - out, (a, p) => a - p.gross);
  final wholeTaxes = expenseTaxAmounts(whole);
  final taxLeft = [
    for (var t = 0; t < kExpenseTaxTiers; t++)
      taxes.fold(wholeTaxes[t], (a, part) => a - part[t]),
  ];
  bool sameSide(Decimal d) => d == Decimal.zero || d.sign == total.sign;
  ExpenseSplitProblem? problem;
  if (total == Decimal.zero ||
      parts.isEmpty ||
      parts.length + (out == Decimal.zero ? 0 : 1) < 2) {
    problem = ExpenseSplitProblem.nothingToSplit;
  } else if (!sameSide(out) || parts.any((p) => p.gross.sign != total.sign)) {
    problem = ExpenseSplitProblem.partAmount;
  } else if (left != Decimal.zero) {
    problem = ExpenseSplitProblem.leftOver;
  } else {
    for (var i = 0; i < parts.length && problem == null; i++) {
      final sum = taxes[i].fold(Decimal.zero, (a, b) => a + b);
      if (!taxes[i].every(sameSide) || sum.abs() > parts[i].gross.abs()) {
        problem = ExpenseSplitProblem.partTax;
      }
    }
    final outTax = taxLeft.fold(Decimal.zero, (a, b) => a + b);
    if (problem == null &&
        (out == Decimal.zero
            ? taxLeft.any((t) => t != Decimal.zero)
            : !taxLeft.every(sameSide) || outTax.abs() > out.abs())) {
      problem = ExpenseSplitProblem.taxLeftOver;
    }
  }
  return ExpenseSplitCheck(left: left, taxLeft: taxLeft, problem: problem);
}

/// The expenses a valid split makes, in order. Everything the parts share
/// stays as [whole] has it (vendor, date, currency, rate, payment, custom
/// fields, tags); [partNote] ("Part 1 of 2 of a receipt for $127.93") goes
/// under the private notes.
///
/// - Taxes are saved by amount: a rate over a rounded part can come out a
///   cent off its share.
/// - A number typed on the form goes to the first part only, since the server
///   refuses one used twice.
/// - A part shows its client the receipt only where
///   [ExpenseSplitPart.invoiceDocuments] says so.
List<Expense> splitExpense(
  Expense whole,
  List<ExpenseSplitPart> parts, {
  Decimal? leftOut,
  int precision = 2,
  String Function(int part, int of)? partNote,
}) {
  assert(
    checkExpenseSplit(
          whole,
          parts,
          leftOut: leftOut,
          precision: precision,
        ).problem ==
        null,
    'an invalid split reached splitExpense',
  );
  final taxes = splitTaxes(
    whole,
    parts,
    leftOut: leftOut,
    precision: precision,
  );
  final amounts = [
    for (final (i, p) in parts.indexed)
      whole.usesInclusiveTaxes
          ? p.gross
          : p.gross - taxes[i].fold(Decimal.zero, (a, b) => a + b),
  ];
  // The form keeps it as amount x rate, and works it out again on any change
  // to the amount: a part has to hold the same. One typed over is shared.
  final foreign = whole.foreignAmount == whole.amount * whole.exchangeRate
      ? [for (final a in amounts) a * whole.exchangeRate]
      : shareByWeight(whole.foreignAmount, [
          ...amounts,
          whole.amount - amounts.fold(Decimal.zero, (a, b) => a + b),
        ], precision: precision);
  final hasTax = expenseTaxAmounts(whole).any((t) => t != Decimal.zero);
  return [
    for (final (i, p) in parts.indexed)
      whole.copyWith(
        amount: amounts[i],
        foreignAmount: switch (p.invoiceIn) {
          null => foreign[i],
          (currencyId: '', rate: _) => Decimal.zero,
          (currencyId: _, :final rate) => amounts[i] * rate,
        },
        invoiceCurrencyId: p.invoiceIn?.currencyId ?? whole.invoiceCurrencyId,
        exchangeRate: p.invoiceIn?.rate ?? whole.exchangeRate,
        calculateTaxByAmount: hasTax || whole.calculateTaxByAmount,
        taxAmount1: taxes[i][0],
        taxAmount2: taxes[i][1],
        taxAmount3: taxes[i][2],
        taxRate1: hasTax ? Decimal.zero : whole.taxRate1,
        taxRate2: hasTax ? Decimal.zero : whole.taxRate2,
        taxRate3: hasTax ? Decimal.zero : whole.taxRate3,
        number: i == 0 ? whole.number : '',
        clientId: p.clientId,
        projectId: p.projectId,
        categoryId: p.categoryId,
        publicNotes: p.publicNotes,
        shouldBeInvoiced: p.shouldBeInvoiced,
        invoiceDocuments: p.invoiceDocuments,
        privateNotes: [
          whole.privateNotes.trim(),
          partNote?.call(i + 1, parts.length) ?? '',
        ].where((s) => s.isNotEmpty).join('\n'),
      ),
  ];
}
