import 'package:admin/data/models/domain/quote_status.dart';
import 'package:admin/data/models/value/date.dart';

/// What the model reads for a quote's `status_id`, whose numbers it would
/// take for an invoice's (3 is Partial there, Approved here). `-1` is the
/// server's own for one sent and past its valid-until (`Quote::
/// getStatusIdAttribute`). Null for a status this app doesn't know.
String? assistantQuoteStatus(Object? statusId) => switch ('${statusId ?? ''}') {
  QuoteStatusComputed.expired => 'expired',
  final id when QuoteStatus.values.any((s) => s.wireId == id) =>
    QuoteStatus.fromWire(id).name,
  _ => null,
};

/// A projected quote row (`AssistantProjection.rows`) read for what it means,
/// as the app's own lists read a quote (`Quote.isExpired`,
/// `Quote.calculatedStatusId`).
class AssistantQuoteRow {
  const AssistantQuoteRow(this.row);

  final Map<String, Object?> row;

  String _text(String key) => '${row[key] ?? ''}'.trim();

  String get number => _text('number');
  String get clientName => _text('client_name');

  /// `draft`, `sent`, ... ([assistantQuoteStatus]); empty when unknown.
  String get status => _text('status');

  Date? get date => Date.tryParse(_text('date'));
  Date? get validUntil => Date.tryParse(_text('valid_until'));

  bool get isConverted =>
      status == QuoteStatus.converted.name || _text('invoice_id').isNotEmpty;

  /// Waiting for the client's answer, as of [today].
  bool isOpen(Date today) =>
      pillStatus(today) == QuoteStatus.sent.wireId && row['is_deleted'] != true;

  /// The status the app's pill shows for it on [today]; null when the row
  /// carries none.
  String? pillStatus(Date today) {
    if (isConverted) return QuoteStatus.converted.wireId;
    if (status == 'expired') return QuoteStatusComputed.expired;
    final stored = QuoteStatus.values.asNameMap()[status];
    if (stored == null) return null;
    final until = validUntil;
    final lapsed = until != null && until.compareTo(today) < 0;
    return lapsed && (stored == QuoteStatus.draft || stored == QuoteStatus.sent)
        ? QuoteStatusComputed.expired
        : stored.wireId;
  }
}
