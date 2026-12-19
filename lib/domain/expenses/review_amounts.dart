/// What the review inbox writes onto an expense around a link
/// (docs/expense-review-inbox.md § Confirm, use bank amount and § Undo after
/// the link landed). Pure: the server's `MatchBankTransactions::linkExpense`
/// and `ExpenseRepository` rules restated over the domain model.
library;

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';

/// Whether "Confirm, use bank amount" may be offered for [e] and [t]: the
/// expense has no tax, or taxes by amount (so its tax stays as it is), is not
/// invoiced (the invoice's line would no longer match), and is in the
/// transaction's currency (an empty one is the company's).
bool bankAmountOffered(
  Expense e,
  BankTransaction t, {
  required String companyCurrencyId,
}) {
  if (e.invoiceId.isNotEmpty) return false;
  String currencyOf(String id) => id.isEmpty ? companyCurrencyId : id;
  if (currencyOf(e.currencyId) != currencyOf(t.currencyId)) return false;
  final noTax =
      e.taxRate1 == Decimal.zero &&
      e.taxRate2 == Decimal.zero &&
      e.taxRate3 == Decimal.zero &&
      e.taxAmount1 == Decimal.zero &&
      e.taxAmount2 == Decimal.zero &&
      e.taxAmount3 == Decimal.zero;
  return noTax || e.calculateTaxByAmount;
}

/// [e] charged [bank] in all: the tax amounts stay as they are, so the amount
/// is [bank] when tax is inclusive, or [bank] less the tax when it is added
/// on top. The converted amount follows, as the edit form keeps it.
Expense expenseAtBankAmount(Expense e, Decimal bank) {
  final amount = e.usesInclusiveTaxes ? bank : bank - e.taxAmountSum;
  var out = e.copyWith(amount: amount);
  if (out.invoiceCurrencyId.isNotEmpty) {
    out = out.copyWith(foreignAmount: amount * out.exchangeRate);
  }
  return out;
}

/// The fields `linkExpense` sets on [e] when it links [t]: the payment date
/// always (the transaction's date), and the reference when [e] has none (the
/// transaction's description). By wire name, as an update row carries them.
Map<String, Object?> linkPrediction(Expense e, BankTransaction t) => {
  'payment_date': t.date?.toIso() ?? '',
  if (e.transactionReference.isEmpty) 'transaction_reference': t.description,
};

/// [linkPrediction] for "Confirm, use bank amount": also the amount the
/// update sets ([expenseAtBankAmount]), and the foreign amount when it moves
/// with it, by wire value — so a refused link takes those out of a save it
/// holds, and puts them back on the device, only while they still equal what
/// was predicted (docs/expense-review-inbox.md § Confirm, use bank amount).
Map<String, Object?> bankAmountLinkPrediction(Expense e, BankTransaction t) {
  final at = expenseAtBankAmount(e, t.amount);
  return {
    ...linkPrediction(e, t),
    'amount': at.amount.toString(),
    if (at.invoiceCurrencyId.isNotEmpty)
      'foreign_amount': at.foreignAmount.toString(),
  };
}

/// [e] as `linkExpense` leaves it after linking [t] ([linkPrediction]).
Expense expenseAfterLink(Expense e, BankTransaction t) => e.copyWith(
  paymentDate: t.date,
  transactionReference: e.transactionReference.isEmpty
      ? t.description
      : e.transactionReference,
);

/// What a link changed, kept from Confirm for an Undo after it landed.
class ReviewLinkRecord {
  const ReviewLinkRecord({
    required this.transactionId,
    required this.expenseId,
    required this.transactionDate,
    required this.before,
    this.referenceSet,
    this.bankAmount,
  });

  final String transactionId;
  final String expenseId;

  /// The transaction's date: the payment date the link set.
  final Date? transactionDate;

  /// The expense as the device held it before the link.
  final Expense before;

  /// The reference the link set (the transaction's description), or null
  /// when the expense had one of its own, which the link leaves.
  final String? referenceSet;

  /// The amount "use bank amount" wrote, or null when it was kept.
  final Decimal? bankAmount;
}

/// [server], the expense as the server holds it now, put back as it was
/// before the link in [record] — field by field, and only where nothing has
/// changed it since:
///
/// * the amount (and converted amount) only if it still is the bank amount
///   the link's update wrote;
/// * the reference only if it still is the one the link set;
/// * the payment date cleared only if the link set it over none and it is
///   still that date; otherwise the server's own.
///
/// So the restore never sends a payment date other than empty or the server's
/// current one: a different non-empty date emails the vendor
/// (`VendorExpenseNotify`).
Expense expenseRestoredAfterUnlink(Expense server, ReviewLinkRecord record) {
  var out = server;
  final bank = record.bankAmount;
  if (bank != null && server.amount == bank) {
    out = out.copyWith(
      amount: record.before.amount,
      foreignAmount: record.before.foreignAmount,
    );
  }
  final reference = record.referenceSet;
  if (reference != null && server.transactionReference == reference) {
    out = out.copyWith(
      transactionReference: record.before.transactionReference,
    );
  }
  if (record.before.paymentDate == null &&
      server.paymentDate != null &&
      server.paymentDate == record.transactionDate) {
    out = out.copyWith(paymentDate: null);
  }
  return out;
}

/// A new expense for [t], as the server's convert makes one
/// (`MatchBankTransactions::matchExpense`): its amount, currency and date,
/// the vendor and category a bank rule set on it, and the company's
/// invoiceable and invoice-documents defaults. Never its payment date or
/// reference: the link that follows sets both, without emailing the vendor
/// (a create with a vendor and a payment date does). [blank] is the app's
/// empty expense.
Expense expenseForTransaction(
  BankTransaction t, {
  required Expense blank,
  required bool shouldBeInvoiced,
  required bool invoiceDocuments,
}) => blank.copyWith(
  amount: t.amount,
  currencyId: t.currencyId,
  date: t.date,
  vendorId: t.vendorId,
  categoryId: t.categoryId,
  shouldBeInvoiced: shouldBeInvoiced,
  invoiceDocuments: invoiceDocuments,
  paymentDate: null,
  transactionReference: '',
);
