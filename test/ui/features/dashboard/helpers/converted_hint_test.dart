import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/dashboard/dashboard_totals.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/country.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/dashboard_filter.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/ui/features/dashboard/helpers/converted_hint.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

/// app#22: the dashboard told a GBP-only company its untouched GBP totals
/// were "Converted to GBP". The caption may only appear when the company
/// genuinely trades in a second currency — i.e. when the server's `currencies`
/// map (which always carries the company currency) holds more than the base.
Currency _currency(String id, String code, String symbol) => Currency(
  id: id,
  name: code,
  code: code,
  symbol: symbol,
  precision: 2,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.one,
);

/// Company base currency is GBP (`'2'`), matching the issue report.
Formatter _formatter({Map<String, Currency>? currencies}) => Formatter(
  settings: CompanyFormatSettings.fallback.copyWith(currencyId: '2'),
  currencies:
      currencies ??
      {'2': _currency('2', 'GBP', '£'), '3': _currency('3', 'EUR', '€')},
  countries: const {
    '840': Country(
      id: '840',
      name: 'United States',
      iso2: 'US',
      iso3: 'USA',
      swapCurrencySymbol: false,
      thousandSeparator: '',
      decimalSeparator: '',
      swapPostalCode: false,
    ),
  },
  dateFormats: const {'5': DatetimeFormat(id: '5', format: 'MMM d, yyyy')},
);

DashboardTotals _totals(Map<String, String> currencies) =>
    DashboardTotals.fromJson({'currencies': currencies});

/// Pumps a throwaway tree just to get a localized `BuildContext`, and returns
/// what `convertedToBaseCaption` produced.
Future<String?> _caption(
  WidgetTester tester, {
  required int selectedCurrencyId,
  required DashboardTotals? totals,
  Formatter? formatter,
}) async {
  String? result;
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Builder(
        builder: (context) {
          result = convertedToBaseCaption(
            context,
            selectedCurrencyId: selectedCurrencyId,
            totals: totals,
            formatter: formatter ?? _formatter(),
          );
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('single-currency company gets no caption (app#22)', (
    tester,
  ) async {
    expect(
      await _caption(
        tester,
        selectedCurrencyId: kDashboardCurrencyAll,
        totals: _totals(const {'2': 'GBP - British Pound'}),
      ),
      isNull,
    );
  });

  testWidgets('multi-currency company under "All currencies" is flagged', (
    tester,
  ) async {
    expect(
      await _caption(
        tester,
        selectedCurrencyId: kDashboardCurrencyAll,
        totals: _totals(const {'2': 'GBP - British Pound', '3': 'EUR - Euro'}),
      ),
      // Also guards the `:currency` interpolation and the `_app_pending.json`
      // key that carries this string.
      'Converted to GBP',
    );
  });

  group('amounts added without exchange rates', () {
    Map<String, Object?> bucket({
      String invoiced = '0',
      String unpaid = '0',
    }) => {
      'invoices': {'invoiced_amount': invoiced, 'code': 'x'},
      'revenue': {'paid_to_date': '0', 'code': 'x'},
      'outstanding': {'amount': unpaid, 'outstanding_count': 1, 'code': 'x'},
      'expenses': {'amount': '0', 'code': 'x'},
    };
    Future<String?> caption(
      WidgetTester tester,
      Map<String, Object?> buckets,
    ) => _caption(
      tester,
      selectedCurrencyId: kDashboardCurrencyAll,
      totals: DashboardTotals.fromJson({
        'currencies': {'2': 'GBP - British Pound', '3': 'EUR - Euro'},
        ...buckets,
      }),
    );
    const note = 'Not converted: no exchange rates';

    testWidgets('are not called converted', (tester) async {
      expect(
        await caption(tester, {
          '2': bucket(unpaid: '10074.00'),
          '3': bucket(unpaid: '229.17'),
          '999': bucket(unpaid: '10303.17'),
        }),
        note,
      );
      // A foreign amount and none in the company currency.
      expect(
        await caption(tester, {
          '3': bucket(unpaid: '229.17'),
          '999': bucket(unpaid: '229.17'),
        }),
        note,
      );
    });

    testWidgets('one figure that used a rate: converted', (tester) async {
      expect(
        await caption(tester, {
          '2': bucket(invoiced: '100', unpaid: '100'),
          '3': bucket(invoiced: '50', unpaid: '50'),
          '999': bucket(invoiced: '142.50', unpaid: '150'),
        }),
        'Converted to GBP',
      );
    });

    testWidgets('no foreign amount in the period: nothing to warn about', (
      tester,
    ) async {
      expect(
        await caption(tester, {
          '2': bucket(unpaid: '100'),
          '3': bucket(),
          '999': bucket(unpaid: '100'),
        }),
        'Converted to GBP',
      );
    });
  });

  testWidgets('a specific currency renders native amounts — no caption', (
    tester,
  ) async {
    expect(
      await _caption(
        tester,
        selectedCurrencyId: 3,
        totals: _totals(const {'2': 'GBP - British Pound', '3': 'EUR - Euro'}),
      ),
      isNull,
    );
  });

  testWidgets('no caption while totals are still loading', (tester) async {
    expect(
      await _caption(
        tester,
        selectedCurrencyId: kDashboardCurrencyAll,
        totals: null,
      ),
      isNull,
    );
  });

  testWidgets('no caption when the base currency code cannot be resolved', (
    tester,
  ) async {
    expect(
      await _caption(
        tester,
        selectedCurrencyId: kDashboardCurrencyAll,
        totals: _totals(const {'2': 'GBP - British Pound', '3': 'EUR - Euro'}),
        formatter: _formatter(currencies: {'3': _currency('3', 'EUR', '€')}),
      ),
      isNull,
    );
  });

  group('approxInBaseCurrency', () {
    String? approx({
      String? currencyId = '3',
      String rate = '0.8',
      String amount = '100',
    }) => approxInBaseCurrency(
      formatter: _formatter(),
      amount: Decimal.parse(amount),
      documentCurrencyId: currencyId,
      exchangeRate: Decimal.parse(rate),
    );

    test('divides by the stored rate, as the server totals do', () {
      // 100 EUR at 0.8 EUR per GBP is 125 GBP.
      expect(approx(), contains('125.00'));
      expect(approx(), startsWith('≈ '));
      expect(approx(), contains('£'));
    });

    test('a document in the company currency has no estimate', () {
      expect(approx(currencyId: '2'), isNull);
      // Unresolved / company default.
      expect(approx(currencyId: null), isNull);
      expect(approx(currencyId: ''), isNull);
    });

    test('a missing rate, or 1 between two currencies, shows nothing', () {
      expect(approx(rate: '0'), isNull);
      expect(approx(rate: '1'), isNull);
    });

    test('a zero amount says nothing', () {
      expect(approx(amount: '0'), isNull);
    });
  });
}
