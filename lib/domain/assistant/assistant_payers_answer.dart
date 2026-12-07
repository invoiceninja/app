import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';

/// How one client has paid: what happened, never what it says about them.
class AssistantPayer {
  const AssistantPayer({
    required this.clientId,
    required this.averageDays,
    required this.paid,
    required this.late,
    this.name = '',
    this.label = '',
  });

  final String clientId;

  /// From an invoice's date to its first payment, on average.
  final int averageDays;

  /// The invoices they paid, and how many of those after the due date, by the
  /// first payment: a deposit on time hides a late balance, and an invoice with
  /// no due date is never late. So none late isn't proof of paying on time.
  final int paid;
  final int late;

  /// The client's own name, which the model may read, and what this user's
  /// screen calls them (a contact's, for a client without one). Both the
  /// app's: the server's falls back to a contact's name.
  final String name;
  final String label;

  AssistantPayer named({required String name, required String label}) =>
      AssistantPayer(
        clientId: clientId,
        averageDays: averageDays,
        paid: paid,
        late: late,
        name: name,
        label: label,
      );
}

/// The most clients listed, and the fewest invoices a client must have paid to
/// be compared: one says nothing about what is usual.
const int kAssistantPayersShown = 10;
const int _kMinPaid = 2;

/// The clients of `charts.client_payment_analytics` that have paid late, the
/// most often first; only [client], whatever they did, where one is asked
/// about. Nothing of the server's risk score, level or indicators is read.
List<AssistantPayer> assistantLatePayers(Object? body, {String? client}) {
  final rows = body is Map ? body['clients'] : null;
  if (rows is! List) throw const FormatException('Expected clients');
  final payers = [
    for (final row in rows)
      if (row is Map && row['client_id'] is String)
        AssistantPayer(
          clientId: row['client_id'] as String,
          averageDays: _number(row['avg_payment_days']).round(),
          paid: _number(row['total_invoices']).toInt(),
          late: _number(row['late_invoices']).toInt(),
        ),
  ];
  if (client != null) {
    return [
      for (final p in payers)
        if (p.clientId == client) p,
    ];
  }
  // The share of what they paid, then how many, then how long they take; the
  // id last, so that the same figures always come in the same order.
  final late =
      [
        for (final p in payers)
          if (p.late > 0 && p.paid >= _kMinPaid) p,
      ]..sort((a, b) {
        var order = (b.late * a.paid).compareTo(a.late * b.paid);
        if (order == 0) order = b.late.compareTo(a.late);
        if (order == 0) order = b.averageDays.compareTo(a.averageDays);
        return order != 0 ? order : a.clientId.compareTo(b.clientId);
      });
  return late.take(kAssistantPayersShown).toList();
}

double _number(Object? value) => double.tryParse('${value ?? ''}') ?? 0;

/// Which clients pay after the due date (`late_payers`). Only paid invoices
/// count, so a client who hasn't paid at all isn't here; both the card and the
/// model say so.
class AssistantPayersAnswer extends AssistantAnswer {
  const AssistantPayersAnswer({
    required this.payers,
    this.averageDays,
    this.oneClient = false,
    this.ownRecordsOnly = false,
  });

  factory AssistantPayersAnswer.read(
    Object? body, {
    String? client,
    ({String name, String label})? Function(String clientId)? nameOf,
    bool ownRecordsOnly = false,
  }) {
    final payers = assistantLatePayers(body, client: client);
    final summary = (body as Map)['company_summary'];
    return AssistantPayersAnswer(
      payers: [
        for (final p in payers)
          if (nameOf?.call(p.clientId) case (:final name, :final label))
            p.named(name: name, label: label)
          else
            p,
      ],
      averageDays: summary is Map && _number(summary['total_invoices']) > 0
          ? _number(summary['avg_payment_days']).round()
          : null,
      oneClient: client != null,
      ownRecordsOnly: ownRecordsOnly,
    );
  }

  static const String kKind = 'payers';

  final List<AssistantPayer> payers;

  @override
  Set<AssistantRecordRef> get records => {
    for (final p in payers) (type: 'client', id: p.clientId),
  };

  /// The company's average days to be paid; null where nothing was.
  final int? averageDays;

  /// One client was asked about, rather than whoever pays late.
  final bool oneClient;

  /// The server counted only the invoices this user created.
  final bool ownRecordsOnly;

  @override
  String get kind => kKind;

  // Nobody paying late is an answer too.
  @override
  bool get isEmpty => false;

  @override
  List<Map<String, Object?>> get modelRows => [
    for (final p in payers)
      {
        'client': p.name.isEmpty
            ? '(a name only on the user\'s screen)'
            : p.name,
        'client_id': p.clientId,
        'average_days_to_pay': p.averageDays,
        'paid_invoices': p.paid,
        'paid_after_due_date': p.late,
      },
  ];

  @override
  Map<String, Object?> get modelMeta => {
    'company_average_days': ?averageDays,
    'note': [
      if (payers.isEmpty && oneClient)
        'This client has no paid invoice to go on yet: say so, and look up '
            'what they owe with find_invoices.'
      else if (payers.isEmpty)
        'None found among clients with $_kMinPaid or more paid invoices.',
      if (!oneClient)
        'These are only the clients who paid late most often. Only paid '
            'invoices count, so someone who has paid nothing is not here: '
            'find_invoices with status overdue has those.',
      if (payers.isNotEmpty || !oneClient)
        'Late goes by the first payment, and an invoice with no due date is '
            'never late: never say anyone pays on time.',
      if (ownRecordsOnly)
        'Only the invoices this user created are counted: say so.',
    ].join(' '),
  };
}
