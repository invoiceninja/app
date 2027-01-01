import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/ui/features/expenses/view_models/mileage_vehicles_controller.dart';
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_vehicles_section.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

Formatter _formatter({String country = '840'}) => Formatter(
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

const _key = MileageDefaults.settingsKey;
const _car = 'car-1';
const _van = 'van-1';

Map<String, dynamic> _stored() => {
  _key: {
    'rate': '0.6',
    'unit': 'mi',
    'default_vehicle_id': _van,
    'vehicles': {
      _car: {'name': 'Prius', 'unit': 'mi', 'rate': '0.6'},
      _van: {
        'name': 'Transit',
        'unit': 'mi',
        'preset_id': 'us_irs_2026',
        'rate': '0.725',
      },
    },
  },
};

void main() {
  // The running app has these from its Material localizations.
  setUpAll(() => initializeDateFormatting('en'));

  late List<Map<String, Object?>> patches;
  late MileageVehiclesController controller;

  Future<void> pump(
    WidgetTester tester, {
    Map<String, dynamic>? settings,
    String country = '840',
    Size size = const Size(1000, 1000),
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
    // The stored preset's own half of the year: nothing newer to offer.
    Date today = const Date(2026, 3, 1),
  }) async {
    patches = [];
    controller = MileageVehiclesController(
      settings: settings ?? _stored(),
      rememberedName: 'My vehicle',
      fallbackUnit: MileageUnit.forCountry(country),
      write: (patch) async {
        patches.add(patch);
        return true;
      },
    );
    addTearDown(controller.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Directionality(
            textDirection: direction,
            child: SingleChildScrollView(
              child: MileageVehiclesSection(
                controller: controller,
                formatter: _formatter(country: country),
                companyAddress: '200 Pine St, San Francisco',
                today: today,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );

  Future<void> menu(WidgetTester tester, String id, String item) async {
    await tester.tap(find.byKey(ValueKey('mileage-vehicle-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets("a vehicle on an earlier year's rate is offered today's", (
    tester,
  ) async {
    await pump(tester, today: const Date(2027, 1, 2));
    final use = find.byKey(const ValueKey('mileage-newer-rate-$_van'));
    expect(find.text('Newer rate: 0.765 / mi (IRS 2027)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mileage-newer-rate-$_car')),
      findsNothing,
      reason: 'its own rate is never questioned',
    );
    expect(patches, isEmpty);
    await tester.tap(use);
    await tester.pumpAndSettle();
    expect(use, findsNothing);
    expect(
      find.text('Miles · IRS 2027 · Standard rate, 0.765 / mi'),
      findsOneWidget,
    );
    expect(
      (patches.single['$_key.vehicles.$_van'] as Map)['preset_id'],
      'us_irs_2027',
    );
  });

  testWidgets("no older rate is offered: next year's picked in December", (
    tester,
  ) async {
    final stored = _stored();
    ((stored[_key] as Map)['vehicles'] as Map)[_van] = {
      'name': 'Transit',
      'unit': 'mi',
      'preset_id': 'us_irs_2027',
    };
    await pump(tester, settings: stored, today: const Date(2026, 12, 30));
    expect(
      find.byKey(const ValueKey('mileage-newer-rate-$_van')),
      findsNothing,
    );
  });

  testWidgets('lists the vehicles, the default marked, what each charges', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Prius'), findsOneWidget);
    expect(find.text('Transit'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
    expect(
      find.text('Miles · IRS 2026, Jan–Jun · Standard rate, 0.725 / mi'),
      findsOneWidget,
    );
    expect(find.text('Miles · Custom rate, 0.60 / mi'), findsOneWidget);
    expect(
      find.text('Company Address · 200 Pine St, San Francisco'),
      findsOneWidget,
    );
  });

  testWidgets('a vehicle with no rate leaves nothing dangling', (tester) async {
    late String summary;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) {
            summary = mileageVehicleSummary(
              context,
              _formatter(),
              const MileageVehicle(
                id: 'bike-1',
                name: 'Bike',
                unit: MileageUnit.km,
              ),
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(summary, 'Kilometers · Custom rate');
  });

  testWidgets('the remembered rate shows as the first vehicle', (tester) async {
    await pump(
      tester,
      settings: {
        _key: {'rate': '0.3', 'unit': 'km'},
      },
    );
    expect(find.text('My vehicle'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
    await menu(tester, MileageDefaults.rememberedVehicleId, 'Remove');
    expect(patches.single, {
      '$_key.vehicles.${MileageDefaults.rememberedVehicleId}': null,
      '$_key.rate': null,
      '$_key.unit': null,
      '$_key.currency_id': null,
    });
    expect(find.text('My vehicle'), findsNothing, reason: 'and stays gone');
  });

  testWidgets("adding one writes it alone, on the country's rate", (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('mileage-add-vehicle')));
    await tester.pumpAndSettle();
    expect(find.text('Add vehicle'), findsWidgets);
    expect(find.text('IRS 2027 · Standard rate'), findsOneWidget);
    await tester.enterText(field('vehicle-name'), 'Bolt');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final patch = patches.single;
    expect(patch, hasLength(1), reason: 'no other vehicle, no default');
    final MapEntry(:key, :value) = patch.entries.single;
    expect(key, startsWith('$_key.vehicles.'));
    expect(value, {
      'name': 'Bolt',
      'unit': 'mi',
      'preset_id': 'us_irs_2027',
      'rate': '0.765',
      'currency_id': '1',
    });
    expect(find.text('Bolt'), findsOneWidget);
  });

  testWidgets('a custom rate, its own start, and the default', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('mileage-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.enterText(field('vehicle-name'), 'Bike');
    await tester.tap(find.byKey(const ValueKey('mileage-rate-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mileage-preset-custom')));
    await tester.pumpAndSettle();
    await tester.enterText(field('vehicle-rate'), '0.2');
    await tester.tap(find.text('Another address').last);
    await tester.pumpAndSettle();
    await tester.enterText(field('vehicle-start'), '12 Elm St');
    await tester.tap(find.byKey(const ValueKey('vehicle-default')));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final patch = patches.single;
    final id = patch.keys
        .firstWhere((k) => k.startsWith('$_key.vehicles.'))
        .split('.')
        .last;
    expect(patch, {
      '$_key.vehicles.$id': {
        'name': 'Bike',
        'unit': 'mi',
        'rate': '0.2',
        'currency_id': '1',
        'start_address': '12 Elm St',
      },
      '$_key.default_vehicle_id': id,
    });
  });

  testWidgets('the vehicle editor keeps the field being typed in across the '
      'breakpoint', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('mileage-vehicle-$_car')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.showKeyboard(field('vehicle-rate'));
    await tester.enterText(field('vehicle-rate'), '12.');
    await tester.pump();
    EditableText rate() => tester.widget<EditableText>(field('vehicle-rate'));
    final node = rate().focusNode;
    expect(node.hasFocus, isTrue);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(rate().focusNode, same(node));
    expect(node.hasFocus, isTrue);
    expect(rate().controller.text, '12.');
  });

  testWidgets('editing one writes only that one', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('mileage-vehicle-$_car')));
    await tester.pumpAndSettle();
    expect(find.text('Edit vehicle'), findsOneWidget);
    await tester.enterText(field('vehicle-name'), 'Prius Prime');
    await tester.enterText(field('vehicle-rate'), '0.65');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(patches.single, {
      '$_key.vehicles.$_car': {
        'name': 'Prius Prime',
        'unit': 'mi',
        'rate': '0.65',
        'currency_id': '1',
      },
    });
  });

  testWidgets("France's scale asks for the fiscal horsepower", (tester) async {
    await pump(
      tester,
      country: '250',
      settings: {
        _key: {
          'vehicles': {
            _car: {
              'name': 'Peugeot 308',
              'unit': 'km',
              'preset_id': 'fr_bareme_2025_5cv',
            },
          },
        },
      },
    );
    await tester.tap(find.byKey(const ValueKey('mileage-vehicle-$_car')));
    await tester.pumpAndSettle();
    expect(find.text('Fiscal horsepower'), findsWidgets);
    expect(find.text('5 CV'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vehicle-horsepower')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7 CV or more').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      (patches.single['$_key.vehicles.$_car'] as Map)['preset_id'],
      'fr_bareme_2025_7cv',
    );
  });

  testWidgets('make default and remove, from the row menu', (tester) async {
    await pump(tester);
    await menu(tester, _car, 'Make default');
    expect(patches.last, {'$_key.default_vehicle_id': _car});
    await menu(tester, _car, 'Remove');
    expect(patches.last, {
      '$_key.vehicles.$_car': null,
      '$_key.default_vehicle_id': null,
    });
    expect(find.text('Prius'), findsNothing);
    expect(find.text('Transit'), findsOneWidget);
  });

  testWidgets('where trips start: another address, then the company again', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Another address'));
    await tester.pumpAndSettle();
    await tester.enterText(field('mileage-start-address'), '12 Elm St');
    await tester.pump(const Duration(milliseconds: 100));
    expect(patches, isEmpty, reason: 'written once typing pauses');
    await tester.pump(const Duration(milliseconds: 700));
    expect(patches.single, {'$_key.start_address': '12 Elm St'});
    await tester.tap(find.text('Company Address · 200 Pine St, San Francisco'));
    await tester.pumpAndSettle();
    expect(patches.last, {'$_key.start_address': null});
    expect(find.byKey(const ValueKey('mileage-start-address')), findsNothing);
  });

  testWidgets('fits a phone at a large text scale', (tester) async {
    await pump(tester, size: const Size(360, 800), textScale: 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('mileage-add-vehicle')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('"Distance in" converts a published rate and says so', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('mileage-vehicle-$_van')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kilometers').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(field('vehicle-rate')).controller.text,
      '0.4505',
    );
    expect(
      find.text('Converted from 0.725 / mi (IRS 2026, Jan–Jun)'),
      findsOneWidget,
    );
    expect(find.text('Custom rate'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(patches.single['$_key.vehicles.$_van'], {
      'name': 'Transit',
      'unit': 'km',
      'rate': '0.4505',
      'currency_id': '1',
    });
  });

  testWidgets('an own rate picked as Custom again keeps its currency', (
    tester,
  ) async {
    final settings = _stored();
    ((settings[_key] as Map)['vehicles'] as Map)[_car] = {
      'name': 'Prius',
      'unit': 'mi',
      'rate': '0.6',
      'currency_id': '9',
    };
    await pump(tester, settings: settings);
    await tester.tap(find.byKey(const ValueKey('mileage-vehicle-$_car')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mileage-rate-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mileage-preset-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    // 0.6 Canadian dollars, never 0.6 of the company's.
    expect((patches.single['$_key.vehicles.$_car'] as Map)['currency_id'], '9');
  });

  testWidgets('right to left, a vehicle\'s rate reads left to right', (
    tester,
  ) async {
    await pump(tester, direction: TextDirection.rtl);
    expect(find.textContaining('\u20660.60 / mi\u2069'), findsOneWidget);
    expect(find.textContaining('\u20660.725 / mi\u2069'), findsOneWidget);
    await pump(tester);
    expect(find.textContaining('\u2066'), findsNothing);
  });

  group('the typed start', () {
    testWidgets('is not reseeded from the store while typing', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Another address'));
      await tester.pumpAndSettle();
      await tester.enterText(field('mileage-start-address'), '12 Elm St ');
      await tester.pump(const Duration(milliseconds: 700));
      expect(patches.single, {'$_key.start_address': '12 Elm St'});
      final text = tester
          .widget<EditableText>(field('mileage-start-address'))
          .controller
          .text;
      expect(text, '12 Elm St ', reason: 'the space the next word follows');
    });

    testWidgets('cleared, "Another address" stays chosen', (tester) async {
      final settings = _stored();
      (settings[_key] as Map)['start_address'] = '12 Elm St';
      await pump(tester, settings: settings);
      expect(field('mileage-start-address'), findsOneWidget);
      await tester.enterText(field('mileage-start-address'), '');
      await tester.pump(const Duration(milliseconds: 700));
      expect(patches.single, {'$_key.start_address': null});
      await tester.pumpAndSettle();
      expect(field('mileage-start-address'), findsOneWidget);
    });

    testWidgets('a save pending as the screen closes tells no one', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Another address'));
      await tester.pumpAndSettle();
      await tester.enterText(field('mileage-start-address'), '9 Oak Ave');
      var notified = 0;
      controller.addListener(() => notified++);
      await tester.pumpWidget(const SizedBox());
      expect(patches.single, {'$_key.start_address': '9 Oak Ave'});
      expect(notified, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
