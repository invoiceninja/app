import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/product_tax_categories.dart';
import 'package:admin/utils/formatting.dart';

/// Builds the invoice line item for the "Invoice expense" / "Add to invoice"
/// expense actions. A pure mapping (no `BuildContext`) so the billing math is
/// unit-testable in isolation.
///
/// Invoice line tax is governed by the **invoice-level** `usesInclusiveTaxes`
/// flag (there is no per-line flag — see `totals_calculator`), so the seeded
/// `cost` tracks [invoiceInclusive], not the expense's own tax mode:
///   * inclusive invoice → bill the **gross** (the calculator extracts the tax
///     from it),
///   * exclusive invoice → bill the **net** (the calculator adds the tax on
///     top).
/// Either way the resulting line total lands on the expense's (converted)
/// gross, with the correct tax split.
///
/// Amounts are converted into the invoice currency when the expense carries a
/// conversion (`invoice_currency_id` + a non-zero `foreign_amount`), mirroring
/// React's `foreign_amount > 0 ? foreign_amount : amount` and admin-portal's
/// `convertedAmount` / `convertedNetAmount`. Without a conversion the rate is 1
/// (a no-op), so same-currency expenses are unaffected.
///
/// By-amount taxes (`calculate_tax_by_amount`) carry no line rate, so the rate
/// is reconstructed from the stored `tax_amount*` relative to the net base
/// (`tax_amount / net * 100`) and attached with the tax name — mirroring React's
/// `calculatedTaxRate`. Applied against the net base this reproduces the same
/// per-tier tax under both exclusive and (single-tier) inclusive invoices, so
/// the invoice keeps its per-tax-name breakdown / tax reporting instead of
/// folding the tax silently into `cost`. The line total is unchanged either way.
///
/// The expense's four custom values carry over slot for slot, as the server
/// does when it invoices a project's expenses (`ProjectRepository`) and React
/// does for "Invoice expense" — the line then shows them under the company's
/// `product1..4` labels, an expense line being a product row.
///
/// [markupPercent] is the markup the user bills expenses at: the `cost` is
/// `base × fx × (1 + markup / 100)`, on whichever base the invoice's tax mode
/// takes (gross or net). The tax rates are left as they are, so the tax
/// scales with the marked-up price — tax is charged on the full billed
/// price. A by-amount tax's rate is still reconstructed against the expense's
/// own (unmarked-up) net, which is what keeps it the same *rate*: the line
/// then totals the marked-up gross. A zero or negative markup changes
/// nothing, so the line is exactly what it is without one.
///
/// A marked-up cost is rounded to [precision], the invoice currency's
/// decimal places, so the line shows a clean price — and on a one-unit line
/// that price is exactly what the server bills (`qty × cost` rounded at 2,
/// then at the currency precision in the subtotal). Without a markup the cost
/// is not rounded, as before.
LineItem expenseInvoiceLineItem(
  Expense expense, {
  required bool invoiceInclusive,
  Decimal? markupPercent,
  int precision = 2,
}) {
  final hasConversion =
      expense.invoiceCurrencyId.isNotEmpty &&
      expense.foreignAmount > Decimal.zero;
  final fx = hasConversion ? expense.effectiveExchangeRate : Decimal.one;
  final base = invoiceInclusive ? expense.grossAmount : expense.netAmount;
  final markup = markupPercent ?? Decimal.zero;
  final cost = markup > Decimal.zero
      ? (base * fx * (Decimal.one + _percent(markup))).round(scale: precision)
      : base * fx;
  final item = emptyLineItem().copyWith(
    expenseId: expense.id,
    // Physical Goods, as React's expense line is — and what the server gives
    // a blank one (`CleanLineItems`), so the category picker shows the truth.
    taxCategoryId: kDefaultTaxCategoryId,
    notes: expense.publicNotes,
    quantity: Decimal.one,
    cost: cost,
    customValue1: expense.customValue1,
    customValue2: expense.customValue2,
    customValue3: expense.customValue3,
    customValue4: expense.customValue4,
  );

  // In rate mode the stored rate is authoritative; in by-amount mode derive a
  // rate from the stored tax amount against the net base.
  final net = expense.netAmount;
  Decimal rateFor(Decimal storedRate, Decimal storedAmount) {
    if (!expense.calculateTaxByAmount) return storedRate;
    if (net <= Decimal.zero || storedAmount == Decimal.zero) {
      return Decimal.zero;
    }
    return (storedAmount * Decimal.fromInt(100) / net).toDecimal(
      scaleOnInfinitePrecision: 10,
    );
  }

  return item.copyWith(
    taxName1: expense.taxName1,
    taxRate1: rateFor(expense.taxRate1, expense.taxAmount1),
    taxName2: expense.taxName2,
    taxRate2: rateFor(expense.taxRate2, expense.taxAmount2),
    taxName3: expense.taxName3,
    taxRate3: rateFor(expense.taxRate3, expense.taxAmount3),
  );
}

Decimal _percent(Decimal value) =>
    (value / Decimal.fromInt(100)).toDecimal(scaleOnInfinitePrecision: 10);

/// The largest expense markup, in percent, [parseExpenseMarkupPercent] takes.
final Decimal kMaxExpenseMarkupPercent = Decimal.fromInt(1000);

/// The most decimal places an expense markup percent may carry.
const int kExpenseMarkupPercentScale = 4;

/// Whether [value] is a markup percent [expenseInvoiceLineItem] may be given:
/// 0 to [kMaxExpenseMarkupPercent] inclusive, with at most
/// [kExpenseMarkupPercentScale] decimal places.
bool isValidExpenseMarkupPercent(Decimal value) =>
    value >= Decimal.zero &&
    value <= kMaxExpenseMarkupPercent &&
    value.scale <= kExpenseMarkupPercentScale;

/// Reads a typed expense markup percent: blank is no markup (zero), a
/// trailing `%` is allowed, and the company's decimal comma is honoured
/// ([parseDecimal]). Null for anything that is not a plain number, or not
/// [isValidExpenseMarkupPercent] (negative, over 1000, more than four
/// decimal places).
///
/// Plain numbers only: [parseDecimal] reads garbage as zero and works out
/// arithmetic, so the text is checked to be digits and separators first —
/// `abc` must not save as "no markup".
Decimal? parseExpenseMarkupPercent(
  String? input, {
  bool useCommaAsDecimalPlace = false,
}) {
  var text = (input ?? '').replaceAll(RegExp(r'\s'), '');
  if (text.endsWith('%')) text = text.substring(0, text.length - 1);
  if (text.isEmpty) return Decimal.zero;
  if (!RegExp(r'^\+?[0-9]*[.,]?[0-9]*$').hasMatch(text) ||
      !RegExp('[0-9]').hasMatch(text)) {
    return null;
  }
  final value = parseDecimal(
    text,
    useCommaAsDecimalPlace: useCommaAsDecimalPlace,
  );
  if (value == null || !isValidExpenseMarkupPercent(value)) return null;
  return value;
}

/// Whether [e] can go on an invoice from a bulk selection (the expense list's
/// Invoice / Add to invoice, React #3382): marked to be invoiced and not yet
/// invoiced (`should_be_invoiced && !invoice_id`), not deleted, and not a
/// `tmp_` row a line couldn't reference.
bool isBulkBillableExpense(Expense e) =>
    !e.id.startsWith('tmp_') &&
    !e.isDeleted &&
    e.invoiceId.isEmpty &&
    e.shouldBeInvoiced;

/// The billable part of a bulk selection ([isBulkBillableExpense]), and
/// whether it spans more than one client — expenses of two clients can't
/// share an invoice. The client count is over the billable rows only, so an
/// already-invoiced expense of another client in the selection doesn't block
/// the rest.
({List<Expense> billable, bool multipleClients}) bulkBillableSelection(
  Iterable<Expense> expenses,
) {
  final billable = expenses.where(isBulkBillableExpense).toList();
  final clients = {
    for (final e in billable)
      if (e.clientId.isNotEmpty) e.clientId,
  };
  return (billable: billable, multipleClients: clients.length > 1);
}
