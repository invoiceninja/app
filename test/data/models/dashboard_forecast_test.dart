import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/dashboard/dashboard_forecast.dart';
import 'package:admin/data/models/value/date.dart';

Map<String, dynamic> _day(
  String date, {
  num expected = 0,
  num recurring = 0,
  num quotes = 0,
}) => {
  'period': date,
  'inflows': {
    'outstanding_invoices': {
      'amount': expected,
      'count': 1,
      // Never read.
      'weighted_amount': 999999,
    },
    'recurring_invoices': {'amount': recurring},
    'quote_pipeline': {'amount': quotes},
    'total': 999999,
  },
  // Never read.
  'outflows': {
    'one_off_expenses': {'amount': 999999},
  },
};

ForecastOutlook _outlook(List<Map<String, dynamic>> days, {Date? utcToday}) {
  const today = Date(2026, 12, 7);
  return DashboardForecast.fromJson({
    'buckets': days,
  }).outlook(today: today, utcToday: utcToday ?? today);
}

void main() {
  final d = Decimal.fromInt;

  test('what is expected by now, then week by week', () {
    final o = _outlook([
      _day('2026-12-06', expected: 1),
      _day('2026-12-07', expected: 2),
      _day('2026-12-08', expected: 10),
      _day('2026-12-14', expected: 20),
      _day('2026-12-15', expected: 100),
      _day('2027-03-07', expected: 1000),
    ]);
    expect(o.byNow, d(3));
    expect(o.from, const Date(2026, 12, 8));
    expect(o.until, const Date(2027, 3, 7));
    expect(o.weeks, hasLength(13));
    expect(o.weeks[0], d(30));
    expect(o.weeks[1], d(100));
    expect(o.weeks.last, d(1000));
    expect(o.total, d(1133));
  });

  test('a server a day ahead puts late money on its own day', () {
    final o = _outlook([
      _day('2026-12-08', expected: 5),
      _day('2026-12-09', expected: 7),
    ], utcToday: const Date(2026, 12, 8));
    expect(o.byNow, d(5));
    expect(o.weeks.first, d(7));
  });

  test('what is not owed is beside it, never in it', () {
    final o = _outlook([_day('2026-12-20', recurring: 1, quotes: 2)]);
    expect(o.total, Decimal.zero);
    expect(o.recurring, d(1));
    expect(o.quotes, d(2));
    expect(o.isEmpty, isFalse);
    expect(_outlook([]).isEmpty, isTrue);
  });

  test('a server without it, and an answer that is not one', () {
    expect(
      DashboardForecast.fromJson({
        DashboardForecast.unsupportedMarker: true,
      }).unsupported,
      isTrue,
    );
    expect(DashboardForecast.fromJson({'buckets': 'x'}).days, isEmpty);
    expect(
      DashboardForecast.fromJson({
        'buckets': [
          5,
          {'period': '2026-W50'},
        ],
      }).days,
      isEmpty,
    );
  });

  test('how clients pay, where there is enough to go on', () {
    final habits = clientPaymentHabits({
      'clients': [
        {
          'client_id': 'a',
          'avg_payment_days': 22.6,
          'total_invoices': 18,
          'late_invoices': '4',
        },
        {'client_id': 'b', 'avg_payment_days': 1, 'total_invoices': 2},
        'x',
      ],
    });
    expect(habits.keys, ['a']);
    expect(habits['a'], (averageDays: 23, paid: 18, late: 4));
    expect(clientPaymentHabits(null), isEmpty);

    final cached =
        jsonDecode(jsonEncode(clientPaymentHabitsToJson(habits)))
            as Map<String, dynamic>;
    expect(clientPaymentHabitFrom(cached, 'a'), habits['a']);
    expect(clientPaymentHabitFrom(cached, 'b'), isNull);
  });
}
