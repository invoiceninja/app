import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/ui/features/expenses/widgets/edit/mileage_dialog.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

Formatter _formatter({String country = '276', bool comma = false}) => Formatter(
  settings: CompanyFormatSettings(
    currencyId: '1',
    countryId: country,
    dateFormatId: '1',
    useCommaAsDecimalPlace: comma,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: 'en',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {},
);

void main() {
  (MileageResult, MileageDefaults)? answer;

  Future<void> pump(
    WidgetTester tester, {
    Formatter? formatter,
    MileageDefaults defaults = const MileageDefaults(),
    Size size = const Size(900, 900),
  }) async {
    answer = null;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showDialog(
              context: context,
              builder: (_) => MileageDialog(
                formatter: formatter ?? _formatter(),
                currencyId: '1',
                defaults: defaults,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );

  testWidgets('a distance and a rate make an amount and a note', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(field('distance'), '42');
    await tester.enterText(field('rate'), '0.30');
    await tester.tap(find.byType(Checkbox));
    await tester.enterText(find.widgetWithText(TextField, 'From'), 'Office');
    await tester.enterText(find.widgetWithText(TextField, 'To'), 'Acme');
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    final (result, used) = answer!;
    expect(result.amount, Decimal.parse('25.2'));
    expect(result.note, 'Office - Acme: 84 km × 0.3 (round trip)');
    expect(used.rate, Decimal.parse('0.3'));
    expect(used.unit, MileageUnit.km);
  });

  testWidgets('the last rate is there already, and Enter applies', (
    tester,
  ) async {
    await pump(
      tester,
      formatter: _formatter(comma: true),
      defaults: MileageDefaults(
        rate: Decimal.parse('0.725'),
        unit: MileageUnit.mile,
      ),
    );
    expect(find.text('0,725'), findsOneWidget);
    expect(find.text('Rate per mile'), findsWidgets);
    await tester.enterText(field('distance'), '10,5');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(answer!.$1.amount, Decimal.parse('7.61'));
    expect(answer!.$2.rate, Decimal.parse('0.725'));
  });

  testWidgets('odometer readings, the right way round', (tester) async {
    await pump(tester, defaults: MileageDefaults(rate: Decimal.one));
    await tester.tap(find.text('Use odometer readings'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNothing);
    await tester.enterText(field('odometer-start'), '45210');
    await tester.enterText(field('odometer-end'), '45168');
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(
      find.byType(MileageDialog),
      findsOneWidget,
      reason: 'nothing to use',
    );
    await tester.enterText(field('odometer-end'), '45252');
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(answer!.$1.amount, Decimal.fromInt(42));
    expect(answer!.$1.note, '42 km × 1');
  });

  testWidgets('miles where roads are measured in them', (tester) async {
    await pump(tester, formatter: _formatter(country: '840'));
    expect(find.text('Rate per mile'), findsWidgets);
  });

  testWidgets('fits a phone', (tester) async {
    await pump(tester, size: const Size(360, 640));
    expect(tester.takeException(), isNull);
  });
}
