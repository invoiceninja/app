import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';

Map<String, Object?> _part(num amount, [int count = 1]) => {
  'amount': amount,
  'count': count,
  // Never read: it shrinks what a client with few paid invoices owes.
  'weighted_amount': amount / 100,
};

/// A day of `charts.cashflow_forecast`.
Map<String, Object?> _day(
  Date day, {
  num owed = 0,
  num recurring = 0,
  num quotes = 0,
  num expenses = 0,
}) => {
  'period': day.toIso(),
  'inflows': {
    'outstanding_invoices': _part(owed, owed == 0 ? 0 : 1),
    'recurring_invoices': _part(recurring, recurring == 0 ? 0 : 1),
    'quote_pipeline': _part(quotes, quotes == 0 ? 0 : 1),
    'total': 1e9,
  },
  'outflows': {
    'recurring_expenses': _part(expenses, expenses == 0 ? 0 : 1),
    'one_off_expenses': _part(0, 0),
    'total': 1e9,
  },
};

void main() {
  const today = Date(2026, 12, 6);

  group('the outlook', () {
    AssistantCashflowAnswer read(
      List<Map<String, Object?>> days, {
      Date utcToday = today,
      bool own = false,
    }) => AssistantCashflowAnswer.read(
      {'buckets': days},
      today: today,
      utcToday: utcToday,
      currencyId: '1',
      ownRecordsOnly: own,
    );
    List<String> amounts(AssistantCashflowAnswer a) => [
      for (final s in AssistantCashflowSpan.values) '${a.spans[s]!.amount}',
    ];

    test('adds the days up into by now, 30, 60 and 90', () {
      final a = read([
        _day(today.addDays(-1), owed: 1),
        _day(today, owed: 10.10),
        _day(today.addDays(1), owed: 100),
        _day(today.addDays(30), owed: 200),
        _day(today.addDays(31), owed: 1000),
        _day(today.addDays(60), owed: 2000),
        _day(today.addDays(61), owed: 10000),
        _day(today.addDays(90), owed: 20000),
      ]);
      expect(amounts(a), ['11.1', '300', '3000', '30000']);
      expect(a.invoices, 8);
      expect(a.total, Decimal.parse('33311.1'));
      expect(a.until, const Date(2027, 3, 6));
    });

    test('late money is due by now, whichever side of midnight the server is '
        'on', () {
      // Behind: the device is in Auckland.
      expect(
        amounts(
          read([_day(today.addDays(-1), owed: 5)], utcToday: today.addDays(-1)),
        ).first,
        '5',
      );
      // Ahead: it is the evening in Los Angeles.
      expect(
        amounts(
          read([_day(today.addDays(1), owed: 5)], utcToday: today.addDays(1)),
        ).first,
        '5',
      );
    });

    test('what isn\'t owed is kept apart', () {
      final a = read([
        _day(today, owed: 5, expenses: 1000),
        _day(today.addDays(10), recurring: 70, quotes: 900, expenses: 30),
        _day(today.addDays(40), recurring: 70),
      ]);
      expect(amounts(a), ['5', '0', '0', '0']);
      expect(a.recurring, (amount: Decimal.fromInt(140), count: 2));
      expect(a.quotes, (amount: Decimal.fromInt(900), count: 1));
      // Today's is most likely paid.
      expect(a.expenses, (amount: Decimal.fromInt(30), count: 1));
    });

    test('anything else is refused, never drawn as nothing', () {
      for (final body in <Object?>[
        null,
        const {'data': <Object>[]},
        {
          'buckets': [
            {'period': '2026-W49'},
          ],
        },
      ]) {
        expect(
          () =>
              AssistantCashflowAnswer.read(body, today: today, utcToday: today),
          throwsFormatException,
        );
      }
    });

    test('the model reads it as an estimate, and never as more than it is', () {
      Map<String, dynamic> model(AssistantCashflowAnswer a) =>
          jsonDecode(
                AssistantResultProjector(
                  clientLookup: (_) => null,
                ).projectAnswer(a).modelJson,
              )
              as Map<String, dynamic>;
      final json = model(
        read([
          _day(today, owed: 5),
          _day(today.addDays(40), owed: 0.005, quotes: 900),
        ], own: true),
      );
      expect(json['rows'], [
        {'period': 'expected_by_now', 'amount': '5', 'invoices': 1},
        {'period': 'next_30_days', 'amount': '0', 'invoices': 0},
        {'period': '31_to_60_days', 'amount': '0.01', 'invoices': 1},
        {'period': '61_to_90_days', 'amount': '0', 'invoices': 0},
      ]);
      final meta = json['meta'] as Map;
      expect(meta['open_quotes'], '900');
      expect(meta.containsKey('recurring_to_send'), isFalse);
      expect(meta['until'], '2027-03-06');
      expect(meta['currency_id'], '1');
      final note = '${meta['note']}';
      expect(note, contains('An estimate'));
      expect(note, contains('14 days where nobody has'));
      expect(note, contains('converted'));
      expect(note, contains('this user created'));
      expect(note, isNot(endsWith('…')));
      expect('${(model(read([]))['meta'] as Map)['note']}', contains('say so'));
    });

    test('is asked for from yesterday, a day at a time', () {
      final call = mapAssistantToolCall(
        'cashflow_outlook',
        const <String, Object?>{},
        phase: AssistantPhase.readOnly,
        today: today,
      );
      expect(call.toJson(), {
        'tool': 'charts',
        'operation': 'cashflow_forecast',
        'parameters': <String, String>{},
        'query': <String, String>{},
        'data': {
          'start_date': '2026-12-05',
          'end_date': '2027-03-06',
          'bucket_type': 'daily',
        },
      });
    });
  });

  group('who pays late', () {
    Map<String, Object?> client(
      String id, {
      int paid = 12,
      int late = 7,
      num days = 41.4,
    }) => {
      'client_id': id,
      'client_name': 'Jane Doe',
      'currency_id': 1,
      'avg_payment_days': days,
      'stddev_payment_days': 12,
      'total_invoices': paid,
      'late_invoices': late,
      'late_payment_ratio': paid == 0 ? 0 : late / paid,
      'risk_score': 87.5,
      'risk_level': 'high',
      'indicators': {'late_rate': 'red'},
    };
    Map<String, Object?> body(List<Map<String, Object?>> clients) => {
      'company_summary': {'avg_payment_days': 28.6, 'total_invoices': 300},
      'thresholds': {'late_rate': 'x'},
      'clients': clients,
    };

    test('by the share paid late, then how many, then how long; the same order '
        'every time', () {
      final order = assistantLatePayers(
        body([
          client('third', paid: 12, late: 6),
          client('once', paid: 1, late: 1),
          client('never', paid: 40, late: 0),
          client('b', paid: 4, late: 2, days: 10),
          client('first', paid: 2, late: 2),
          client('a', paid: 4, late: 2, days: 10),
          client('slower', paid: 4, late: 2, days: 90),
        ]),
      );
      expect(
        [for (final p in order) p.clientId],
        ['first', 'third', 'slower', 'a', 'b'],
      );
      expect(
        assistantLatePayers(body([for (var i = 0; i < 30; i++) client('c$i')])),
        hasLength(10),
      );
    });

    test('one client is looked at whatever they did', () {
      final all = body([
        client('never', paid: 40, late: 0),
        client('once', paid: 1, late: 1),
      ]);
      expect(assistantLatePayers(all, client: 'never').single.late, 0);
      expect(assistantLatePayers(all, client: 'once').single.paid, 1);
      expect(assistantLatePayers(all, client: 'nobody1'), isEmpty);
    });

    Map<String, dynamic> model(
      Map<String, Object?> body, {
      String? client,
      bool own = false,
    }) =>
        jsonDecode(
              AssistantResultProjector(
                    clientLookup: (id) => switch (id) {
                      'named' => const AssistantClientInfo(name: 'Acme'),
                      'person' => const AssistantClientInfo(
                        name: '',
                        displayName: 'Jane Doe',
                      ),
                      _ => null,
                    },
                    ownRecordsOnly: () => own,
                  )
                  .project(
                    mapAssistantToolCall('late_payers', {
                      'client_id': ?client,
                    }, phase: AssistantPhase.readOnly),
                    body,
                    tool: 'late_payers',
                  )
                  .modelJson,
            )
            as Map<String, dynamic>;

    test('the model hears what happened, and the app\'s name for them; never a '
        'risk, nor the server\'s name', () {
      final json = model(
        body([client('named'), client('person'), client('unknown')]),
        own: true,
      );
      expect((json['rows'] as List).first, {
        'client': 'Acme',
        'client_id': 'named',
        'average_days_to_pay': 41,
        'paid_invoices': 12,
        'paid_after_due_date': 7,
      });
      final meta = json['meta'] as Map;
      expect(meta['company_average_days'], 29);
      expect(meta['note'], contains('someone who has paid nothing'));
      expect(meta['note'], contains('never say anyone pays on time'));
      expect(meta['note'], contains('this user created'));
      expect('${meta['note']}', isNot(endsWith('…')));
      final text = jsonEncode(json['rows']);
      for (final leak in ['Jane', 'Doe', '87.5', 'high', 'red', 'score']) {
        expect(text, isNot(contains(leak)), reason: leak);
      }
    });

    test('a client not in the list isn\'t said to pay on time', () {
      final json = model(body([client('named')]), client: 'nobody1');
      expect(json['rows'], isEmpty);
      expect(
        (json['meta'] as Map)['note'],
        contains('no paid invoice to go on'),
      );
      expect(
        (model(body([]))['meta'] as Map)['note'],
        contains('None found among clients with 2 or more'),
      );
    });

    test('the client asked about never leaves with the call', () {
      final call = mapAssistantToolCall('late_payers', {
        'client_id': 'Wpmbk5ezJn',
      }, phase: AssistantPhase.readOnly);
      expect(call.onlyClient, 'Wpmbk5ezJn');
      expect(jsonEncode(call.toToolsCallParams()), isNot(contains('Wpmbk')));
    });

    test('what isn\'t the analytics is refused', () {
      expect(
        () => AssistantPayersAnswer.read(const {'data': <Object>[]}),
        throwsFormatException,
      );
    });
  });
}
