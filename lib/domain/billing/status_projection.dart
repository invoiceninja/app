// What a status verb does to the record itself, worked out on the device so
// the tap changes the screen at once (docs/sync.md § A status verb writes its
// result locally first).
//
// Each function mirrors one server action and returns the record as the
// server will leave it — or null when the server would leave it alone (its
// own guard refuses the state), in which case nothing is written locally and
// the queued row is left to the server. Only what is certain on the record is
// projected: never the number the server may assign, a due date derived from
// payment terms, the payment Mark Paid records, a client balance, or an
// auto-archive a workflow setting may apply. The server's echo replaces the
// whole projection when the row lands.
//
// Money is `Decimal` and every figure here is a sum or difference of stored
// amounts, which are already at the server's scale — nothing needs rounding.

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/credit_status.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/domain/purchase_order.dart';
import 'package:admin/data/models/domain/purchase_order_status.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/quote_status.dart';

/// `Invoice\MarkSent`: only a draft that is not deleted; the balance gains the
/// amount (a draft's server balance is zero, so it owes its amount).
Invoice? invoiceAfterMarkSent(Invoice i) {
  if (i.statusId != InvoiceStatus.draft || i.isDeleted) return null;
  return i.copyWith(
    statusId: InvoiceStatus.sent,
    balance: i.amount - i.paidToDate,
  );
}

/// `Invoice\MarkPaid`: refused for a paid or deleted invoice (the controller
/// answers 400). A draft is marked sent first, so what is paid is its amount;
/// otherwise it is the balance. Balance and partial go to zero and the paid
/// amount is added to `paid_to_date`.
Invoice? invoiceAfterMarkPaid(Invoice i) {
  if (i.isPaid || i.isDeleted || i.isCancelled || i.isReversed) return null;
  final payable = i.isDraft ? i.amount - i.paidToDate : i.balance;
  return i.copyWith(
    statusId: InvoiceStatus.paid,
    balance: Decimal.zero,
    paidToDate: i.paidToDate + payable,
    partial: Decimal.zero,
    partialDueDate: null,
  );
}

/// `Invoice\HandleCancellation`: only a sent or partial invoice that is
/// neither deleted nor archived (`invoiceCancellable`); its balance goes to
/// zero. Under Verifactu the server decides by the client's country and VAT
/// number and issues a credit note instead, so nothing is projected there.
Invoice? invoiceAfterCancel(Invoice i, {required bool verifactu}) {
  if (verifactu) return null;
  if (i.statusId != InvoiceStatus.sent && i.statusId != InvoiceStatus.partial) {
    return null;
  }
  if (i.isDeleted || i.archivedAt != null) return null;
  return i.copyWith(statusId: InvoiceStatus.cancelled, balance: Decimal.zero);
}

/// `Quote\MarkSent`: only a draft.
Quote? quoteAfterMarkSent(Quote q) {
  if (q.statusId != QuoteStatus.draft || q.isDeleted) return null;
  return q.copyWith(statusId: QuoteStatus.sent);
}

/// `QuoteController` `approve`: a draft or sent quote becomes approved (the
/// option-line selection it may also apply is left to the echo). A sent one
/// past its date is STATUS_EXPIRED there, and refused.
Quote? quoteAfterApprove(Quote q) {
  if (q.statusId != QuoteStatus.draft && q.statusId != QuoteStatus.sent) {
    return null;
  }
  if (q.statusId == QuoteStatus.sent && q.isExpired) return null;
  if (q.isDeleted) return null;
  return q.copyWith(statusId: QuoteStatus.approved);
}

/// `QuoteService::cancel`: only a sent quote.
Quote? quoteAfterCancel(Quote q) {
  if (q.statusId != QuoteStatus.sent || q.isDeleted) return null;
  return q.copyWith(statusId: QuoteStatus.cancelled);
}

/// `Credit\MarkSent`: only a draft; its balance gains the amount.
Credit? creditAfterMarkSent(Credit c) {
  if (c.statusId != CreditStatus.draft || c.isDeleted) return null;
  return c.copyWith(statusId: CreditStatus.sent, balance: c.amount);
}

/// `PurchaseOrder\MarkSent`: only a draft; its balance becomes the amount.
PurchaseOrder? purchaseOrderAfterMarkSent(PurchaseOrder p) {
  if (p.statusId != PurchaseOrderStatus.draft || p.isDeleted) return null;
  return p.copyWith(statusId: PurchaseOrderStatus.sent, balance: p.amount);
}

/// `PurchaseOrderController` `cancel`: a draft or sent order.
PurchaseOrder? purchaseOrderAfterCancel(PurchaseOrder p) {
  if (p.statusId != PurchaseOrderStatus.draft &&
      p.statusId != PurchaseOrderStatus.sent) {
    return null;
  }
  if (p.isDeleted) return null;
  return p.copyWith(statusId: PurchaseOrderStatus.cancelled);
}
