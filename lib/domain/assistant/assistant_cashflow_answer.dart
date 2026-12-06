import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';

/// How far ahead the outlook looks.
const int kAssistantCashflowDays = 90;

/// The stretches of an outlook, the soonest first.
enum AssistantCashflowSpan {
  /// When it usually comes has passed, and it hasn't.
  byNow('expected_by_now'),
  next30('next_30_days'),
  next60('31_to_60_days'),
  next90('61_to_90_days');

  const AssistantCashflowSpan(this.id);

  /// What the model reads it called, and the end of its string's key.
  final String id;
}

/// An amount in the company's currency, and how many records make it up.
typedef AssistantCashflowSum = ({Decimal amount, int count});

/// The money unpaid invoices should bring in (`cashflow_outlook`), by the
/// server's forecast (`charts.cashflow_forecast`): each is expected its
/// client's average days to pay after its date (the company's average, or 14,
/// where the client has paid none), and today where that has passed. An
/// estimate, which the card says in as many words.
///
/// What isn't owed yet is kept apart, never added in: recurring invoices still
/// to be sent, quotes nobody has accepted, expenses to come.
class AssistantCashflowAnswer extends AssistantAnswer {
  const AssistantCashflowAnswer({
    required this.spans,
    required this.until,
    required this.recurring,
    required this.quotes,
    required this.expenses,
    this.currencyId,
    this.ownRecordsOnly = false,
  });

  /// Reads the forecast's daily buckets, the spans counted from [today]
  /// (this device's day). [utcToday] is the server's: overdue money lands on
  /// it, so whichever is later is "now".
  factory AssistantCashflowAnswer.read(
    Object? body, {
    required Date today,
    required Date utcToday,
    String? currencyId,
    bool ownRecordsOnly = false,
  }) {
    final buckets = body is Map ? body['buckets'] : null;
    if (buckets is! List) throw const FormatException('Expected a forecast');
    final now = utcToday.compareTo(today) > 0 ? utcToday : today;
    final spans = {for (final s in AssistantCashflowSpan.values) s: _Sum()};
    final recurring = _Sum(), quotes = _Sum(), expenses = _Sum();
    for (final bucket in buckets) {
      if (bucket is! Map) throw const FormatException('Expected a bucket');
      // A day each, as asked; a longer one could belong to two spans.
      final day = Date.tryParse('${bucket['period']}');
      if (day == null) throw const FormatException('Expected daily buckets');
      final ahead = day.differenceInDays(today);
      final span = day.compareTo(now) <= 0
          ? AssistantCashflowSpan.byNow
          : ahead <= 30
          ? AssistantCashflowSpan.next30
          : ahead <= 60
          ? AssistantCashflowSpan.next60
          : AssistantCashflowSpan.next90;
      final inflows = bucket['inflows'], outflows = bucket['outflows'];
      if (inflows is Map) {
        spans[span]!.add(inflows['outstanding_invoices']);
        recurring.add(inflows['recurring_invoices']);
        quotes.add(inflows['quote_pipeline']);
      }
      // Today's and yesterday's have mostly been paid already.
      if (outflows is Map && day.compareTo(today) > 0) {
        expenses
          ..add(outflows['recurring_expenses'])
          ..add(outflows['one_off_expenses']);
      }
    }
    return AssistantCashflowAnswer(
      spans: {for (final e in spans.entries) e.key: e.value.total},
      until: today.addDays(kAssistantCashflowDays),
      recurring: recurring.total,
      quotes: quotes.total,
      expenses: expenses.total,
      currencyId: currencyId,
      ownRecordsOnly: ownRecordsOnly,
    );
  }

  static const String kKind = 'cashflow';

  final Map<AssistantCashflowSpan, AssistantCashflowSum> spans;

  /// The last day looked at.
  final Date until;

  /// Recurring invoices still to be sent, quotes still open and expenses to
  /// come, over the same days.
  final AssistantCashflowSum recurring;
  final AssistantCashflowSum quotes;
  final AssistantCashflowSum expenses;

  /// The company's, which every figure is in; null where the app's formats
  /// aren't read yet (they then give it).
  final String? currencyId;

  /// The server counted only the invoices this user created.
  final bool ownRecordsOnly;

  Decimal get total =>
      spans.values.fold(Decimal.zero, (sum, s) => sum + s.amount);

  int get invoices => spans.values.fold(0, (sum, s) => sum + s.count);

  @override
  String get kind => kKind;

  // Nothing on its way is an answer too.
  @override
  bool get isEmpty => false;

  @override
  List<Map<String, Object?>> get modelRows => [
    for (final e in spans.entries)
      {
        'period': e.key.id,
        'amount': _figure(e.value.amount),
        'invoices': e.value.count,
      },
  ];

  @override
  Map<String, Object?> get modelMeta => {
    if (currencyId case final id? when id.isNotEmpty) 'currency_id': id,
    'expected_total': _figure(total),
    'until': until.toIso(),
    if (recurring.count > 0) 'recurring_to_send': _figure(recurring.amount),
    if (quotes.count > 0) 'open_quotes': _figure(quotes.amount),
    if (expenses.count > 0) 'planned_expenses': _figure(expenses.amount),
    'note': [
      'An estimate: each unpaid invoice is expected its client\'s average days '
          'to pay after its date (all clients\' where it has paid none, 14 days '
          'where nobody has). Other currencies are converted to the '
          'company\'s. Recurring invoices still to send, open quotes and '
          'planned expenses are not in expected_total.',
      if (invoices == 0) 'No unpaid invoice is expected by then: say so.',
      if (ownRecordsOnly)
        'Only the invoices this user created are counted: say so.',
    ].join(' '),
  };

  static String _figure(Decimal value) => value.round(scale: 2).toString();
}

class _Sum {
  Decimal _amount = Decimal.zero;
  int _count = 0;

  void add(Object? part) {
    if (part is! Map) return;
    // The amount, never the `weighted_amount` beside it: that one shrinks what
    // a client with few paid invoices owes.
    _amount += Decimal.tryParse('${part['amount'] ?? ''}') ?? Decimal.zero;
    _count += switch (part['count']) {
      final num n => n.toInt(),
      _ => 0,
    };
  }

  AssistantCashflowSum get total => (amount: _amount, count: _count);
}
