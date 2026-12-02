import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/service_dates.dart';

/// invoiceninja/app#224: one From / To pair maps onto the server's two
/// encodings — one date is the delivery date (BT-72), two different dates the
/// period (BG-14) — and writing one always clears the other.
void main() {
  final d1 = Date(2026, 11, 1);
  final d30 = Date(2026, 11, 30);

  Map<String, dynamic> period(String? start, String? end) => {
    'Invoice': {
      'InvoicePeriod': [
        {'StartDate': ?start, 'EndDate': ?end},
      ],
    },
  };
  Map<String, dynamic> delivery(String date) => {
    'Invoice': {
      'Delivery': [
        {'ActualDeliveryDate': date},
      ],
    },
  };

  group('readServiceDates', () {
    test('nothing stored', () {
      expect(readServiceDates(null), ServiceDates.empty);
      expect(readServiceDates(const {}), ServiceDates.empty);
    });

    test('a delivery date reads as From', () {
      expect(readServiceDates(delivery('2026-11-01')), ServiceDates(from: d1));
    });

    test('a period reads as From and To', () {
      expect(
        readServiceDates(period('2026-11-01', '2026-11-30')),
        ServiceDates(from: d1, to: d30),
      );
    });

    test('a period wins over a delivery date, as in the ZUGFeRD writer', () {
      final both = period('2026-11-01', '2026-11-30');
      (both['Invoice'] as Map)['Delivery'] = [
        {'ActualDeliveryDate': '2026-12-15'},
      ];
      expect(readServiceDates(both), ServiceDates(from: d1, to: d30));
    });

    test('a one-sided or same-day period reads as a single date', () {
      expect(
        readServiceDates(period(null, '2026-11-30')),
        ServiceDates(from: d30),
      );
      expect(
        readServiceDates(period('2026-11-01', '2026-11-01')),
        ServiceDates(from: d1),
      );
    });

    test('the {date: …} shape a PHP DateTime serializes to', () {
      expect(
        readServiceDates({
          'Invoice': {
            'Delivery': [
              {
                'ActualDeliveryDate': {
                  'date': '2026-11-01 00:00:00.000000',
                  'timezone': 'UTC',
                },
              },
            ],
          },
        }),
        ServiceDates(from: d1),
      );
    });

    test('the flat keys older builds wrote are a fallback', () {
      expect(
        readServiceDates(const {
          'invoice_period_start': '2026-11-01',
          'invoice_period_end': '2026-11-30',
        }),
        ServiceDates(from: d1, to: d30),
      );
      expect(
        readServiceDates(const {'actual_delivery_date': '2026-11-01'}),
        ServiceDates(from: d1),
      );
    });
  });

  group('serviceDateWrites', () {
    Map<List<Object>, String?> writes(ServiceDates d) => {
      for (final (path, value) in serviceDateWrites(d)) path: value,
    };

    test('one date: the delivery date, the period cleared', () {
      for (final d in [
        ServiceDates(from: d1),
        ServiceDates(to: d1),
        ServiceDates(from: d1, to: d1),
      ]) {
        expect(writes(d), {
          kServicePeriodStartPath: null,
          kServicePeriodEndPath: null,
          kServiceDeliveryPath: '2026-11-01',
        }, reason: '$d');
      }
    });

    test('two dates: the period, the delivery date cleared', () {
      expect(writes(ServiceDates(from: d1, to: d30)), {
        kServicePeriodStartPath: '2026-11-01',
        kServicePeriodEndPath: '2026-11-30',
        kServiceDeliveryPath: null,
      });
    });

    test('nothing: everything cleared', () {
      expect(writes(ServiceDates.empty).values, everyElement(isNull));
    });
  });

  test('a period that ends before it starts is reversed', () {
    expect(ServiceDates(from: d30, to: d1).isReversed, isTrue);
    expect(ServiceDates(from: d1, to: d30).isReversed, isFalse);
    expect(ServiceDates(from: d1).isReversed, isFalse);
  });
}
