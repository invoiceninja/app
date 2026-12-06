import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/value/date.dart';

/// A projected invoice row (`AssistantProjection.rows`) read for what it
/// means: whether it is a draft, owed, late. The result rows and the
/// follow-up chips read it the same way, and as the app's own lists do
/// (`Invoice.isPastDueOn`, `Invoice.calculatedStatusId`).
class AssistantInvoiceRow {
  const AssistantInvoiceRow(this.row);

  final Map<String, Object?> row;

  String _text(String key) => '${row[key] ?? ''}'.trim();

  String get id => _text('id');
  String get number => _text('number');
  String get clientId => _text('client_id');
  String get clientName => _text('client_name');

  /// The stored status (`'1'`..`'6'`); empty when the row carries none.
  String get statusId => _text('status_id');

  bool get isDeleted => row['is_deleted'] == true;
  bool get isDraft => !isDeleted && statusId == InvoiceStatus.draft.wireId;

  Decimal get balance => Decimal.tryParse(_text('balance')) ?? Decimal.zero;

  /// Whether its row shows what is owed. One that owes nothing (a draft, a
  /// paid invoice) shows its amount: a zero would say nothing about it.
  bool get showsBalance => balance > Decimal.zero || row['amount'] == null;

  /// Sent or part paid, with something left to pay.
  bool get isUnpaid =>
      !isDeleted &&
      (statusId == InvoiceStatus.sent.wireId ||
          statusId == InvoiceStatus.partial.wireId) &&
      balance > Decimal.zero;

  Date? get date => Date.tryParse(_text('date'));

  /// When it falls due: its partial's date first, as everywhere in the app.
  Date? get due =>
      Date.tryParse(_text('partial_due_date')) ??
      Date.tryParse(_text('due_date'));

  /// Days past due on [today]; 0 when it isn't late.
  int daysLate(Date today) {
    final due = this.due;
    if (!isUnpaid || due == null) return 0;
    final late = today.differenceInDays(due);
    return late > 0 ? late : 0;
  }

  bool isOverdue(Date today) => daysLate(today) > 0;

  /// Worth chasing on [today]: unpaid, and not due on a day still to come.
  bool isChaseable(Date today) {
    if (!isUnpaid) return false;
    final due = this.due;
    return due == null || due.compareTo(today) < 0;
  }

  /// The status the app's pill shows for it on [today]; null when the row
  /// carries no status.
  String? pillStatus(Date today) {
    if (statusId.isEmpty) return null;
    return isOverdue(today) ? InvoiceStatusComputed.pastDue : statusId;
  }
}
