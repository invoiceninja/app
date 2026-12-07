import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/money.dart';

/// How many days ahead the forecast looks.
const int kForecastDays = 90;

/// A day of the forecast, in the company's currency.
typedef ForecastDay = ({
  Date date,

  /// What unpaid invoices should bring in.
  Decimal expected,
  Decimal recurring,
  Decimal quotes,
});

/// The money unpaid invoices should bring in (`POST /charts/cashflow_forecast`,
/// asked for a day at a time), for the Expected Payments panel.
///
/// The server's estimate: each unpaid invoice is expected its client's average
/// days to pay after its date (the company's average, or 14 days, where that
/// client has paid none), and today once that has passed. What isn't owed yet
/// (recurring invoices still to be sent, open quotes) is kept beside it, never
/// added in. Expenses aren't read: the forecast converts them the wrong way.
///
/// `amount` is read and never `weighted_amount`, which shrinks what a client
/// owes by how few invoices they have paid (BACKEND.md § Cash-flow forecast).
class DashboardForecast {
  const DashboardForecast({required this.days, this.unsupported = false});

  /// What the repository writes for a server without the endpoint (self-hosted
  /// before 5.13.10).
  static const String unsupportedMarker = 'forecast_unsupported';

  static const DashboardForecast none = DashboardForecast(
    days: [],
    unsupported: true,
  );

  final List<ForecastDay> days;
  final bool unsupported;

  static DashboardForecast fromJson(Map<String, dynamic> json) {
    if (json[unsupportedMarker] == true) return none;
    final buckets = json['buckets'];
    final days = <ForecastDay>[];
    if (buckets is List) {
      for (final bucket in buckets) {
        if (bucket is! Map) continue;
        final date = Date.tryParse('${bucket['period']}');
        if (date == null) continue;
        Decimal amount(String key) {
          final group = bucket['inflows'];
          final entry = group is Map ? group[key] : null;
          return parseMoney(entry is Map ? entry['amount'] : null);
        }

        days.add((
          date: date,
          expected: amount('outstanding_invoices'),
          recurring: amount('recurring_invoices'),
          quotes: amount('quote_pipeline'),
        ));
      }
    }
    return DashboardForecast(days: days);
  }

  /// The forecast as seen on [today]. Late money lands on the server's own day
  /// ([utcToday]), which may be ahead of this device's, so whichever is later
  /// is "by now".
  ForecastOutlook outlook({required Date today, required Date utcToday}) {
    final now = utcToday.compareTo(today) > 0 ? utcToday : today;
    final weeks = List.filled(kForecastDays ~/ 7 + 1, Decimal.zero);
    var byNow = Decimal.zero;
    var recurring = Decimal.zero;
    var quotes = Decimal.zero;
    for (final day in days) {
      if (day.date.compareTo(now) <= 0) {
        byNow += day.expected;
      } else {
        final week = (day.date.differenceInDays(now) - 1) ~/ 7;
        if (week < weeks.length) weeks[week] += day.expected;
      }
      recurring += day.recurring;
      quotes += day.quotes;
    }
    return ForecastOutlook(
      from: now.addDays(1),
      until: today.addDays(kForecastDays),
      byNow: byNow,
      weeks: weeks,
      recurring: recurring,
      quotes: quotes,
    );
  }
}

/// [DashboardForecast] as the panel draws it.
class ForecastOutlook {
  const ForecastOutlook({
    required this.from,
    required this.until,
    required this.byNow,
    required this.weeks,
    required this.recurring,
    required this.quotes,
  });

  /// The first day of the first of [weeks]; each later one is seven days on.
  final Date from;

  /// The last day looked at.
  final Date until;

  /// Expected by now: what is past its day, and what is due in today, which the
  /// server puts on the same one.
  final Decimal byNow;

  /// Expected in each week to come.
  final List<Decimal> weeks;

  /// Not owed yet, over the same days.
  final Decimal recurring;
  final Decimal quotes;

  Decimal get total => weeks.fold(byNow, (sum, week) => sum + week);

  bool get isEmpty =>
      total == Decimal.zero &&
      recurring == Decimal.zero &&
      quotes == Decimal.zero;
}

/// How one client pays (`POST /charts/client_payment_analytics`).
typedef ClientPaymentHabit = ({int averageDays, int paid, int late});

/// [clientPaymentHabits] as it is cached.
Map<String, dynamic> clientPaymentHabitsToJson(
  Map<String, ClientPaymentHabit> habits,
) => {
  for (final MapEntry(key: id, value: h) in habits.entries)
    id: [h.averageDays, h.paid, h.late],
};

/// One client's, from that.
ClientPaymentHabit? clientPaymentHabitFrom(
  Map<String, dynamic> json,
  String clientId,
) => switch (json[clientId]) {
  [final int days, final int paid, final int late] => (
    averageDays: days,
    paid: paid,
    late: late,
  ),
  _ => null,
};

/// Every client that has paid, by id. [minPaid]: fewer invoices than that say
/// nothing about what a client usually does.
Map<String, ClientPaymentHabit> clientPaymentHabits(
  Object? json, {
  int minPaid = 3,
}) {
  final rows = json is Map ? json['clients'] : null;
  num number(Object? v) => num.tryParse('${v ?? ''}') ?? 0;
  return {
    if (rows is List)
      for (final row in rows)
        if (row is Map && number(row['total_invoices']) >= minPaid)
          '${row['client_id']}': (
            averageDays: number(row['avg_payment_days']).round(),
            paid: number(row['total_invoices']).toInt(),
            late: number(row['late_invoices']).toInt(),
          ),
  };
}
