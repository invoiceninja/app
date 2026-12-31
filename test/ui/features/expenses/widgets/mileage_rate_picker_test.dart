import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/domain/expenses/mileage_rates.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_rate_picker.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

Formatter _formatter(String country) => Formatter(
  settings: CompanyFormatSettings(
    currencyId: '1',
    countryId: country,
    dateFormatId: '1',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: 'en',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {},
);

/// The published-rate menu on a phone at twice the text size: every row
/// fits the screen, its rate whole.
void main() {
  // The running app has these from its Material localizations.
  setUpAll(() => initializeDateFormatting('en'));

  testWidgets('the picker shows that the keyboard is on it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: MileageRatePicker(
            formatter: _formatter('840'),
            label: 'Rate',
            selected: null,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    bool focused() =>
        tester.widget<InputDecorator>(find.byType(InputDecorator)).isFocused;
    expect(focused(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focused(), isTrue);
  });

  testWidgets('a year split in two says which months each rate is for', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: MileageRatePicker(
            formatter: _formatter('840'),
            label: 'Rate',
            selected: mileageRatePresetById('us_irs_2026_jul'),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('IRS 2026, Jul–Dec · Standard rate'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mileage-rate-picker')));
    await tester.pumpAndSettle();
    for (final (id, year, rate) in const [
      ('us_irs_2027', 'Tax year 2027', '0.765 / mi'),
      ('us_irs_2026_jul', 'Tax year 2026, Jul–Dec', '0.76 / mi'),
      ('us_irs_2026', 'Tax year 2026, Jan–Jun', '0.725 / mi'),
      ('us_irs_2025', 'Tax year 2025', '0.70 / mi'),
    ]) {
      final row = find.byKey(ValueKey('mileage-preset-$id'));
      expect(find.descendant(of: row, matching: find.text(year)), findsOne);
      expect(find.descendant(of: row, matching: find.text(rate)), findsOne);
    }
  });

  for (final country in ['826', '840', '124']) {
    testWidgets('each row fits a 390 px phone at twice the text size '
        '($country)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MileageRatePicker(
                formatter: _formatter(country),
                label: 'Rate',
                selected: null,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('mileage-rate-picker')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final rows = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('mileage-preset-'),
      );
      expect(rows, findsWidgets);
      for (final row in rows.evaluate()) {
        final rect = tester.getRect(find.byWidget(row.widget));
        expect(rect.right, lessThanOrEqualTo(390), reason: '${row.widget.key}');
        expect(rect.left, greaterThanOrEqualTo(0));
      }
      // Each rate whole, on the screen.
      final rates = find.descendant(of: rows, matching: find.byType(LtrText));
      expect(rates, findsWidgets);
      for (final rate in rates.evaluate()) {
        final rect = tester.getRect(find.byWidget(rate.widget));
        expect(rect.right, lessThanOrEqualTo(390));
      }
    });
  }
}
