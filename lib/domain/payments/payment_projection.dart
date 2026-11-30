import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/invoice_status.dart';

/// The money fields of an invoice that applying a payment changes — read from
/// the local row before the payment is queued, written back projected.
///
/// The rules are the server's, read from `App\Services\Invoice\ApplyPayment`
/// and `MarkSent` (docs/entering-a-payment.md § A payment shows its effect at
/// once): a projection that disagrees with the server would show a balance
/// the server never had.
class InvoicePaymentState {
  const InvoicePaymentState({
    required this.statusId,
    required this.amount,
    required this.balance,
    required this.paidToDate,
    required this.partial,
    required this.partialDueDate,
  });

  final String statusId;
  final Decimal amount;
  final Decimal balance;
  final Decimal paidToDate;
  final Decimal partial;
  final String partialDueDate;

  InvoicePaymentState copyWith({
    String? statusId,
    Decimal? balance,
    Decimal? paidToDate,
    Decimal? partial,
    String? partialDueDate,
  }) => InvoicePaymentState(
    statusId: statusId ?? this.statusId,
    amount: amount,
    balance: balance ?? this.balance,
    paidToDate: paidToDate ?? this.paidToDate,
    partial: partial ?? this.partial,
    partialDueDate: partialDueDate ?? this.partialDueDate,
  );

  @override
  bool operator ==(Object other) =>
      other is InvoicePaymentState &&
      other.statusId == statusId &&
      other.amount == amount &&
      other.balance == balance &&
      other.paidToDate == paidToDate &&
      other.partial == partial &&
      other.partialDueDate == partialDueDate;

  @override
  int get hashCode => Object.hash(
    statusId,
    amount,
    balance,
    paidToDate,
    partial,
    partialDueDate,
  );

  @override
  String toString() =>
      'InvoicePaymentState(status: $statusId, amount: $amount, '
      'balance: $balance, paid: $paidToDate, partial: $partial, '
      'partialDue: $partialDueDate)';
}

/// What applying a payment did to one invoice: its new state, and how far
/// its client's balance moves (negative: the client owes less).
class InvoicePaymentProjection {
  const InvoicePaymentProjection({
    required this.invoice,
    required this.clientBalanceDelta,
  });

  final InvoicePaymentState invoice;
  final Decimal clientBalanceDelta;
}

/// [state] after [payment] is applied to it, or null when the outcome is not
/// certain enough to show before the server answers — left to its copy.
///
/// The server, per allocation (`PaymentRepository::applyPayment`):
///
/// 1. `markSent()` — a draft becomes Sent, its balance grows by its amount
///    (a draft's balance is 0 on the server: `InvoiceSum` leaves it alone),
///    and so does the client's.
/// 2. `ApplyPayment::run`:
///    - **less than a partial (deposit) still owed**: the partial, the balance
///      and paid-to-date move by the payment; the status is not touched.
///    - **otherwise**: the payment, capped at the balance, comes off the
///      balance and onto paid-to-date; Paid when it covered the balance, else
///      Partial; a partial in play is cleared with its due date.
///    - `updateBalance` marks it Paid whenever the balance rounds to zero at 2.
///    - The client's balance moves by what came off.
///
/// [sentByQueuedMarkSent]: the invoice reads Sent only because a Mark Sent
/// of it is still queued, and no payment queued since has counted it. The
/// local Mark Sent moves the invoice alone (`invoiceAfterMarkSent` projects
/// no client balance), while the server's adds the amount to the client's
/// balance too — so that step is the payment's to project, as for a draft,
/// and [localDraftEdit] (an edit of it queued too) skips it the same way.
///
/// Not projected: a cancelled or reversed invoice (the server's answer
/// depends on more than the payment), a non-positive payment, and a draft the
/// device holds a local edit of (its stored amount may not be the server's).
/// Left to the server even when projected: the due date `setDueDate` may fill
/// in on a draft, reminders, and the auto-archive of a paid invoice.
InvoicePaymentProjection? projectInvoicePayment(
  InvoicePaymentState state,
  Decimal payment, {
  bool localDraftEdit = false,
  bool sentByQueuedMarkSent = false,
}) {
  if (payment <= Decimal.zero) return null;
  final status = state.statusId;
  if (status != InvoiceStatus.draft.wireId &&
      status != InvoiceStatus.sent.wireId &&
      status != InvoiceStatus.partial.wireId &&
      status != InvoiceStatus.paid.wireId) {
    return null;
  }
  var s = state;
  var clientDelta = Decimal.zero;
  if (status == InvoiceStatus.draft.wireId) {
    if (localDraftEdit) return null;
    s = s.copyWith(
      statusId: InvoiceStatus.sent.wireId,
      balance: s.balance + s.amount,
    );
    clientDelta += s.amount;
  } else if (sentByQueuedMarkSent && status == InvoiceStatus.sent.wireId) {
    if (localDraftEdit) return null;
    clientDelta += s.amount;
  }
  final hadPartial = s.partial > Decimal.zero;
  final Decimal paid;
  if (hadPartial && payment < s.partial) {
    paid = payment;
    s = s.copyWith(
      partial: s.partial - paid,
      balance: s.balance - paid,
      paidToDate: s.paidToDate + paid,
    );
  } else {
    final String next;
    if (payment == s.balance) {
      paid = payment;
      next = InvoiceStatus.paid.wireId;
    } else if (payment < s.balance) {
      paid = payment;
      next = InvoiceStatus.partial.wireId;
    } else {
      paid = s.balance;
      next = InvoiceStatus.paid.wireId;
    }
    s = s.copyWith(
      statusId: next,
      balance: s.balance - paid,
      paidToDate: s.paidToDate + paid,
      partial: hadPartial ? Decimal.zero : null,
      partialDueDate: hadPartial ? '' : null,
    );
  }
  if (s.balance.round(scale: 2) == Decimal.zero) {
    s = s.copyWith(statusId: InvoiceStatus.paid.wireId);
  }
  clientDelta -= paid;
  return InvoicePaymentProjection(invoice: s, clientBalanceDelta: clientDelta);
}

/// How far a new payment moves its client's paid-to-date: the amount
/// received, or — sent as zero — what it applies (`StorePaymentRequest`
/// derives the amount from the allocations). Unapplied money counts: the
/// server adds the whole payment (`ClientService::updatePaidToDate`). An
/// applied existing payment moves nothing; it was counted when created.
Decimal clientPaidToDateDelta({
  required Decimal amount,
  required Decimal invoicesTotal,
}) => amount == Decimal.zero ? invoicesTotal : amount;
