import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/dashboard/dashboard_forecast.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/ui/features/clients/widgets/detail/client_payment_habit_line.dart';
import 'package:admin/ui/features/dashboard/view_models/async_section.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_panel_grid.dart';
import 'package:admin/ui/features/dashboard/widgets/expected_payments_card.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

const _today = Date(2026, 12, 7);

final _formatter = Formatter(
  settings: CompanyFormatSettings.fallback,
  currencies: {
    '1': Currency(
      id: '1',
      name: 'USD',
      code: 'USD',
      symbol: r'$',
      precision: 2,
      thousandSeparator: ',',
      decimalSeparator: '.',
      swapCurrencySymbol: false,
      exchangeRate: Decimal.one,
    ),
  },
  countries: const {},
  dateFormats: const {'5': DatetimeFormat(id: '5', format: 'MMM d, yyyy')},
);

ForecastDay _day(
  Date date, {
  int expected = 0,
  int recurring = 0,
  int quotes = 0,
}) => (
  date: date,
  expected: Decimal.fromInt(expected),
  recurring: Decimal.fromInt(recurring),
  quotes: Decimal.fromInt(quotes),
);

final _forecast = DashboardForecast(
  days: [
    _day(_today, expected: 2400),
    _day(const Date(2026, 12, 10), expected: 3200),
    _day(const Date(2026, 12, 17), expected: 1850),
    _day(const Date(2027, 1, 12), expected: 5100, recurring: 4000),
    _day(const Date(2027, 2, 20), expected: 900, quotes: 6500),
  ],
);

void main() {
  Future<void> pump(
    WidgetTester tester,
    AsyncSection<DashboardForecast> section, {
    double width = 520,
    bool spans = false,
    bool paired = false,
    bool own = false,
    VoidCallback? onRetry,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget card = DashboardPanelCell(
      stretched: paired,
      spans: spans,
      child: ExpectedPaymentsCard(
        section: section,
        formatter: _formatter,
        today: _today,
        utcToday: _today,
        ownRecordsOnly: own,
        onRetry: onRetry,
      ),
    );
    // As the panel grid lays out two to a row.
    if (paired) {
      card = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: card),
            const Expanded(child: SizedBox(height: 620)),
          ],
        ),
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        theme: buildInTheme(InTheme.light),
        home: Scaffold(body: SingleChildScrollView(child: card)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('what is owed is the total; the rest is listed beside it', (
    tester,
  ) async {
    await pump(tester, AsyncSection.ready(_forecast));
    expect(find.text('Expected by Mar 7, 2027'), findsOneWidget);
    expect(find.text(r'$13,450.00'), findsOneWidget);
    expect(find.text(r'Expected by now: $2,400.00'), findsOneWidget);
    expect(find.text('Not included'), findsOneWidget);
    expect(find.text(r'$4,000.00'), findsOneWidget);
    expect(find.text(r'$6,500.00'), findsOneWidget);
  });

  testWidgets('a column says what it stands for', (tester) async {
    await pump(tester, AsyncSection.ready(_forecast));
    final messages = [
      for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip)))
        t.message,
    ];
    expect(messages, contains(r'Expected by now: $2,400.00'));
    expect(messages, contains('Dec 8, 2026 – Dec 14, 2026: \$3,200.00'));
    // The last week stops where the forecast does.
    expect(messages, contains('Mar 2, 2027 – Mar 7, 2027: \$0.00'));
  });

  testWidgets('it lays out in a pair, across a row and on a small phone', (
    tester,
  ) async {
    await pump(
      tester,
      AsyncSection.ready(_forecast),
      width: 1100,
      paired: true,
    );
    expect(tester.takeException(), isNull);
    await pump(tester, AsyncSection.ready(_forecast), width: 1100, spans: true);
    expect(tester.takeException(), isNull);
    await pump(tester, AsyncSection.ready(_forecast), width: 320);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading is not nothing, and neither is a failure', (
    tester,
  ) async {
    const none =
        'No unpaid invoices are expected to be paid in the next 90 days.';
    await pump(tester, const AsyncSection.idle());
    expect(find.text(none), findsNothing);

    var retried = 0;
    await pump(
      tester,
      AsyncSection.error(Exception('x')),
      onRetry: () => retried++,
    );
    expect(find.text(none), findsNothing);
    await tester.tap(find.text('Retry'));
    expect(retried, 1);

    await pump(tester, AsyncSection.ready(const DashboardForecast(days: [])));
    expect(find.text(none), findsOneWidget);
  });

  testWidgets('nothing expected by now has no line for it', (tester) async {
    await pump(
      tester,
      AsyncSection.ready(
        DashboardForecast(days: [_day(const Date(2026, 12, 10), expected: 5)]),
      ),
    );
    expect(find.textContaining('Expected by now'), findsNothing);
    expect(find.text('Not included'), findsNothing);
  });

  group('axisStep', () {
    test('is round, and reaches the top in four', () {
      expect(ForecastBars.axisStep(0), 1);
      expect(ForecastBars.axisStep(5600), 2000);
      expect(ForecastBars.axisStep(100), 25);
      expect(ForecastBars.axisStep(40), 10);
      for (final max in [0.03, 1.0, 7.0, 99.0, 101.0, 12345.0, 9.9e8]) {
        expect(ForecastBars.axisStep(max) * 4, greaterThanOrEqualTo(max));
      }
    });
  });

  testWidgets('whose invoices are counted is said when it is not everyone\'s', (
    tester,
  ) async {
    const own = 'Only invoices you created are counted.';
    await pump(tester, AsyncSection.ready(_forecast));
    expect(find.textContaining(own), findsNothing);
    await pump(tester, AsyncSection.ready(_forecast), own: true);
    expect(find.textContaining(own), findsOneWidget);
    await pump(
      tester,
      AsyncSection.ready(const DashboardForecast(days: [])),
      own: true,
    );
    expect(find.textContaining(own), findsOneWidget);
  });

  group('how a client pays', () {
    late StreamController<ClientPaymentHabit?> habits;
    late int refreshed;

    setUp(() {
      habits = StreamController.broadcast();
      refreshed = 0;
    });
    tearDown(() => habits.close());

    Future<void> pumpLine(WidgetTester tester, {String id = 'c1'}) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          theme: buildInTheme(InTheme.light),
          home: Scaffold(
            body: ClientPaymentHabitLine(
              clientId: id,
              watch: (id) => id == 'c1' ? habits.stream : const Stream.empty(),
              refresh: () async {
                refreshed++;
                throw Exception('offline');
              },
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('days, and how often late', (tester) async {
      await pumpLine(tester);
      expect(find.byType(Text), findsNothing);
      habits.add((averageDays: 23, paid: 18, late: 4));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Usually pays in 23 days · 4 of 18 paid after the due date'),
        findsOneWidget,
      );
      // The next client is not shown the last one's.
      await pumpLine(tester, id: 'c2');
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('never late says only the days', (tester) async {
      await pumpLine(tester);
      habits.add((averageDays: 1, paid: 9, late: 0));
      await tester.pump();
      await tester.pump();
      expect(find.text('Usually pays within a day'), findsOneWidget);
    });

    testWidgets('a client not on the server yet is not asked about', (
      tester,
    ) async {
      await pumpLine(tester, id: 'tmp_1');
      expect(refreshed, 0);
      await pumpLine(tester);
      expect(refreshed, 1);
    });
  });
}
