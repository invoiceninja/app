import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/value/date.dart';

/// The server's save rules that can be decided on the device, as pure
/// functions of the draft — each returning the API keys it would refuse,
/// keyed exactly as the server's 422 keys them, so the edit form shows the
/// error on the field before anything is queued (docs/form-fields.md § A
/// save the server would refuse is refused on the device). The view models
/// turn each [SaveRuleError] into their own words.
///
/// Rules that need server-only state (`exists`, plan limits, locked
/// statuses) are not here; neither is number uniqueness, which needs a
/// lookup (`NumberAvailabilityRepository`).

/// Why a value breaks a rule.
enum SaveRuleError {
  /// Above the server's `max:99999999999999`.
  tooLarge,

  /// A `required` / `required_if` the draft leaves blank.
  required,

  /// Not an address Laravel's `email` rule accepts.
  invalidEmail,

  /// Another row of the same list holds it (`distinct`).
  duplicate,

  /// Before the earliest date the rule allows.
  tooEarly,

  /// More than the invoice it pays still owes.
  exceedsBalance,

  /// A project of another client (`ValidProjectForClient`).
  projectClientMismatch,
}

/// `max:99999999999999` — the cap the server puts on every money column a
/// request validates (`amount`, `discount`, `custom_surcharge1..4`).
final Decimal kServerMaxAmount = Decimal.parse('99999999999999');

/// The keys of [values] above [kServerMaxAmount]. Laravel's numeric `max`
/// compares the value itself, so a large negative passes, as it does there.
Map<String, SaveRuleError> overServerMax(Map<String, Decimal> values) => {
  for (final MapEntry(:key, :value) in values.entries)
    if (value > kServerMaxAmount) key: SaveRuleError.tooLarge,
};

/// The money a billing document's request caps: `amount` — which the server
/// recomputes as the sum of cost × quantity over the line items before the
/// rule runs (`CleanLineItems`, before any tax or discount) — `discount` and
/// the four custom surcharges (`Store*Request` / `Update*Request` of all five
/// documents).
Map<String, SaveRuleError> billingDocAmountErrors(BillingDocFields draft) {
  var amount = Decimal.zero;
  for (final item in draft.lineItems) {
    amount += item.cost * item.quantity;
  }
  return overServerMax({
    'amount': amount,
    'discount': draft.discount,
    'custom_surcharge1': draft.customSurcharge1,
    'custom_surcharge2': draft.customSurcharge2,
    'custom_surcharge3': draft.customSurcharge3,
    'custom_surcharge4': draft.customSurcharge4,
  });
}

/// `due_date` is `required_if` a partial due date is set
/// (`Update{Invoice,Quote}Request`). Checked on an update only: a create's
/// blank due date is filled by the server (from the payment terms, or a
/// quote's valid-until days) before the rule runs, and an update's only
/// when the stored one is blank too — so clearing it on an existing record
/// with a partial due date is a 422. A zero partial drops the partial due
/// date first (`exclude_if:partial,0`), so it asks nothing.
///
/// [serverFillsBlank]: an invoice update gets the create's treatment when
/// the stored invoice has no due date either —
/// `UpdateInvoiceRequest::prepareForValidation` fills it from the client's
/// payment terms. `UpdateQuoteRequest` fills nothing.
Map<String, SaveRuleError> partialNeedsDueDate(
  BillingDocFields draft, {
  bool serverFillsBlank = false,
}) {
  if (draft is! BillingDocPartialFields) return const {};
  if (draft.partial == Decimal.zero || draft.partialDueDate == null) {
    return const {};
  }
  if (draft.dueDate != null || serverFillsBlank) return const {};
  return const {'due_date': SaveRuleError.required};
}

/// `next_send_date` is `after_or_equal:yesterday` on every recurring invoice
/// save (`StoreRecurringInvoiceRequest` / `UpdateRecurringInvoiceRequest`),
/// yesterday on the server's clock, which runs in UTC. A blank date asks
/// nothing: the server keeps the stored one, or takes today on a create.
Map<String, SaveRuleError> nextSendDateErrors(
  Date? nextSendDate, {
  DateTime? now,
}) {
  if (nextSendDate == null) return const {};
  final utc = (now ?? DateTime.now()).toUtc();
  final yesterday = Date(utc.year, utc.month, utc.day).addDays(-1);
  if (nextSendDate.compareTo(yesterday) >= 0) return const {};
  return const {'next_send_date': SaveRuleError.tooEarly};
}

/// Whether [email] — trimmed, as the server trims it — passes Laravel's
/// `email` rule (RFC validation, which accepts `a@b`): one `@` with something
/// on both sides, no whitespace, no `@` or dot at either end of the domain.
/// Loose on purpose: refusing an address the server accepts would be worse
/// than letting the server refuse one.
bool isAcceptableEmail(String email) {
  final e = email.trim();
  if (e.isEmpty || RegExp(r'\s').hasMatch(e)) return false;
  final at = e.lastIndexOf('@');
  if (at <= 0 || at == e.length - 1) return false;
  final local = e.substring(0, at);
  final domain = e.substring(at + 1);
  if (local.contains('@') && !(local.startsWith('"') && local.endsWith('"'))) {
    return false;
  }
  return !domain.startsWith('.') &&
      !domain.endsWith('.') &&
      !domain.contains('..');
}

/// `contacts.*.email` is `nullable|distinct|email` on a client and a vendor
/// (`Store{Client,Vendor}Request` / `Update…`): a blank email asks nothing;
/// a malformed one is refused, and so is every contact of a set holding the
/// same address (`distinct` is exact — case counts — and flags each row).
Map<String, SaveRuleError> contactEmailErrors(List<String> emails) {
  final trimmed = [for (final e in emails) e.trim()];
  final counts = <String, int>{};
  for (final e in trimmed) {
    if (e.isNotEmpty) counts[e] = (counts[e] ?? 0) + 1;
  }
  return {
    for (var i = 0; i < trimmed.length; i++)
      if (trimmed[i].isNotEmpty)
        if (!isAcceptableEmail(trimmed[i]))
          'contacts.$i.email': SaveRuleError.invalidEmail
        else if (counts[trimmed[i]]! > 1)
          'contacts.$i.email': SaveRuleError.duplicate,
  };
}

/// A new payment's invoice rows that pay more than the invoice still owes
/// (`StorePaymentRequest::withValidator`: "You cannot overpay an invoice";
/// a draft invoice is held to its amount, which is what [openAmounts]
/// carries for one). [invoiceRows] is the payment's `invoices` array in wire
/// order; an invoice whose open amount the form never learned asks nothing.
Map<String, SaveRuleError> paymentOverpaysInvoices(
  List<({String invoiceId, Decimal amount})> invoiceRows,
  Map<String, Decimal> openAmounts,
) => {
  for (var i = 0; i < invoiceRows.length; i++)
    if (openAmounts[invoiceRows[i].invoiceId] case final open?)
      if (open > Decimal.zero && invoiceRows[i].amount > open)
        'invoices.$i.amount': SaveRuleError.exceedsBalance,
};
