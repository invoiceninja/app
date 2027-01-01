import 'dart:async';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/road_distance.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/ui/features/expenses/view_models/mileage_vehicles_controller.dart';
import 'package:admin/ui/features/expenses/widgets/edit/mileage_dialog.dart';
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_rate_picker.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

Currency _currency(String id, String code, String rate) => Currency(
  id: id,
  name: code,
  code: code,
  symbol: '',
  precision: 2,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.parse(rate),
);

/// USD, CAD and EUR, by their rates against the dollar.
final _currencies = {
  '1': _currency('1', 'USD', '1'),
  '9': _currency('9', 'CAD', '1.35'),
  '3': _currency('3', 'EUR', '0.92'),
};

Formatter _formatter({
  String country = '276',
  bool comma = false,
  Map<String, Currency> currencies = const {},
}) => Formatter(
  settings: CompanyFormatSettings(
    currencyId: '1',
    countryId: country,
    dateFormatId: '1',
    useCommaAsDecimalPlace: comma,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: 'en',
  ),
  currencies: currencies,
  countries: const {},
  dateFormats: const {},
);

Decimal _d(String v) => Decimal.parse(v);

const _key = MileageDefaults.settingsKey;
const _car = 'car-1';
const _van = 'van-1';

/// A Car charging its own 0.3 per km and a Van on the IRS's 2026 rate, the
/// Van the default.
Map<String, dynamic> _twoVehicles({
  String defaultId = _van,
  String? vanStart,
}) => {
  _key: {
    'default_vehicle_id': defaultId,
    'vehicles': {
      _car: {'name': 'Car', 'unit': 'km', 'rate': '0.3'},
      _van: {
        'name': 'Van',
        'unit': 'mi',
        'preset_id': 'us_irs_2026',
        'rate': '0.725',
        'start_address': ?vanStart,
      },
    },
  },
};

Map<String, dynamic> _remembered() => {
  _key: {'rate': '1', 'unit': 'km'},
};

Client _client({
  String id = 'c1',
  String name = 'Acme',
  Map<String, Object?> address = const {},
}) => Client.fromApi(
  ClientApi.fromJson({
    'id': id,
    'name': name,
    'display_name': name,
    ...address,
  }),
);

void main() {
  // The running app has these from its Material localizations.
  setUpAll(() => initializeDateFormatting('en'));

  MileageResult? answer;
  late List<Map<String, Object?>> patches;
  late WidgetTester tester0;

  const channel = MethodChannel('test/mileage_distance');
  final roadCalls = <MethodCall>[];
  Completer<Object?>? pendingRoad;

  setUp(() {
    roadCalls.clear();
    pendingRoad = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          roadCalls.add(call);
          if (call.method == 'cancel') return Future.value();
          pendingRoad = Completer<Object?>();
          return pendingRoad!.future;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pump(
    WidgetTester tester, {
    Formatter? formatter,
    Map<String, dynamic>? settings,
    Size size = const Size(900, 1000),
    String companyAddress = '',
    Client? client,
    Future<Client?> Function()? loadClient,
    MileageClientPicker? pickClient,
    TargetPlatform platform = TargetPlatform.android,
    String currencyId = '1',
    Date? date,
  }) async {
    tester0 = tester;
    answer = null;
    patches = [];
    final f = formatter ?? _formatter();
    final controller = MileageVehiclesController(
      settings: settings,
      rememberedName: 'My vehicle',
      fallbackUnit: MileageUnit.forCountry(f.settings.countryId),
      write: (patch) async {
        patches.add(patch);
        return true;
      },
    );
    addTearDown(controller.dispose);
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
                formatter: f,
                currencyId: currencyId,
                controller: controller,
                companyAddress: companyAddress,
                date: date,
                client: client,
                loadClient: loadClient,
                pickClient: pickClient,
                roadDistance: ChannelRoadDistance(
                  channel: channel,
                  platform: platform,
                  isWeb: false,
                ),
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

  String text(String key) =>
      tester0.widget<EditableText>(field(key)).controller.text;

  Future<void> apply(WidgetTester tester) async {
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
  }

  testWidgets('a distance and a rate make an amount and a note', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(field('distance'), '42');
    await tester.enterText(field('rate'), '0.30');
    await tester.tap(find.byType(Checkbox));
    await tester.enterText(field('from'), 'Office');
    await tester.enterText(field('to'), 'Acme');
    await tester.pump();
    await apply(tester);
    expect(answer!.amount, _d('25.2'));
    expect(answer!.note, 'Office - Acme: 84 km × 0.3 (round trip)');
    expect(answer!.client, isNull);
    expect(patches.single, {
      '$_key.rate': '0.3',
      '$_key.unit': 'km',
      '$_key.currency_id': '1',
    });
  });

  testWidgets('the last rate is the first vehicle, saved once used', (
    tester,
  ) async {
    await pump(
      tester,
      formatter: _formatter(comma: true),
      settings: {
        _key: {'rate': '0.725', 'unit': 'mi'},
      },
    );
    expect(text('mileage-vehicle'), 'My vehicle');
    expect(text('rate'), '0,725');
    expect(find.text('Rate per mile'), findsWidgets);
    await tester.enterText(field('distance'), '10,5');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(answer!.amount, _d('7.61'));
    final patch = patches.single;
    expect(patch['$_key.rate'], '0.725');
    expect(patch['$_key.vehicles.${MileageDefaults.rememberedVehicleId}'], {
      'name': 'My vehicle',
      'unit': 'mi',
      'rate': '0.725',
    });
  });

  testWidgets('odometer readings, the right way round', (tester) async {
    await pump(tester, settings: _remembered());
    await tester.tap(find.text('Use odometer readings'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNothing);
    await tester.enterText(field('odometer-start'), '45210');
    await tester.enterText(field('odometer-end'), '45168');
    await tester.pump();
    await apply(tester);
    expect(find.byType(MileageDialog), findsOneWidget, reason: 'nothing');
    await tester.enterText(field('odometer-end'), '45252');
    await tester.pump();
    await apply(tester);
    expect(answer!.amount, _d('42'));
    expect(answer!.note, '42 km × 1');
  });

  testWidgets('miles where roads are measured in them', (tester) async {
    await pump(tester, formatter: _formatter(country: '840'));
    expect(find.text('Rate per mile'), findsWidgets);
  });

  group('vehicles', () {
    testWidgets('the default vehicle sets the unit, rate and start', (
      tester,
    ) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(vanStart: '1 Home Rd'),
        companyAddress: '200 Pine St, San Francisco',
      );
      expect(text('mileage-vehicle'), 'Van');
      expect(find.text('Rate per mile'), findsWidgets);
      expect(text('rate'), '0.725');
      expect(text('from'), '1 Home Rd');
      expect(find.text("Van's start address"), findsOneWidget);
      expect(find.text("Van's rate"), findsOneWidget);
    });

    testWidgets('switching vehicle switches unit, rate and start', (
      tester,
    ) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(vanStart: '1 Home Rd'),
        companyAddress: '200 Pine St, San Francisco',
      );
      await tester.tap(field('mileage-vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Car').last);
      await tester.pumpAndSettle();
      expect(find.text('Rate per kilometer'), findsWidgets);
      expect(text('rate'), '0.3');
      expect(text('from'), '200 Pine St, San Francisco');
      expect(find.text('Company Address'), findsOneWidget);
      await tester.enterText(field('distance'), '10');
      await tester.pump();
      await apply(tester);
      expect(answer!.amount, _d('3'));
      expect(answer!.note, '200 Pine St, San Francisco: 10 km × 0.3');
      expect(patches.single.keys, [
        '$_key.rate',
        '$_key.unit',
        '$_key.currency_id',
      ], reason: 'the Car charged as stored: not written again');
    });

    testWidgets('a preset picked for the trip is saved with the vehicle', (
      tester,
    ) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(defaultId: _car),
      );
      expect(find.text('Custom rate'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mileage-rate-picker')));
      await tester.pumpAndSettle();
      expect(find.text('IRS'), findsOneWidget, reason: "the country's own");
      await tester.tap(
        find.byKey(const ValueKey('mileage-preset-us_irs_2026')),
      );
      await tester.pumpAndSettle();
      expect(text('rate'), '0.725');
      expect(find.text('Rate per mile'), findsWidgets);
      expect(find.text('Saved with Car when you apply'), findsOneWidget);
      await tester.enterText(field('distance'), '100');
      await tester.pump();
      await apply(tester);
      expect(answer!.amount, _d('72.5'));
      expect(patches.single['$_key.vehicles.$_car'], {
        'name': 'Car',
        'unit': 'mi',
        'preset_id': 'us_irs_2026',
        'rate': '0.725',
        'currency_id': '1',
      });
    });

    group("the rate for the trip's date", () {
      final use = find.byKey(const ValueKey('mileage-use-rate-for-date'));

      testWidgets('a trip in a later year: offered, then saved with the '
          'vehicle', (tester) async {
        await pump(
          tester,
          formatter: _formatter(country: '840'),
          settings: _twoVehicles(),
          date: const Date(2027, 1, 5),
        );
        expect(text('rate'), '0.725', reason: 'offered, never charged');
        expect(find.textContaining('0.765 / mi (IRS 2027)'), findsOneWidget);
        await tester.tap(use);
        await tester.pumpAndSettle();
        expect(text('rate'), '0.765');
        expect(use, findsNothing);
        expect(find.text('Saved with Van when you apply'), findsOneWidget);
        await tester.enterText(field('distance'), '100');
        await tester.pump();
        await apply(tester);
        expect(answer!.amount, _d('76.5'));
        expect(
          (patches.single['$_key.vehicles.$_van'] as Map)['preset_id'],
          'us_irs_2027',
        );
      });

      testWidgets("a trip from before the vehicle's rate: this trip's only", (
        tester,
      ) async {
        await pump(
          tester,
          formatter: _formatter(country: '840'),
          settings: _twoVehicles(),
          date: const Date(2025, 12, 30),
        );
        await tester.tap(use);
        await tester.pumpAndSettle();
        expect(text('rate'), '0.7');
        expect(
          find.text('For this trip only. Van keeps its own rate.'),
          findsOneWidget,
        );
        await tester.enterText(field('distance'), '10');
        await tester.pump();
        await apply(tester);
        expect(answer!.amount, _d('7'));
        expect(
          patches.single.keys,
          isNot(contains('$_key.vehicles.$_van')),
          reason: 'the vehicle stays on its newer rate',
        );
      });

      testWidgets('ignored, the rate stays and nothing is written', (
        tester,
      ) async {
        await pump(
          tester,
          formatter: _formatter(country: '840'),
          settings: _twoVehicles(),
          date: const Date(2027, 1, 5),
        );
        await tester.enterText(field('distance'), '100');
        await tester.pump();
        await apply(tester);
        expect(answer!.amount, _d('72.5'));
        expect(patches.single.keys, isNot(contains('$_key.vehicles.$_van')));
      });

      for (final (name, date, settings) in [
        ('the right year', const Date(2026, 3, 1), _twoVehicles()),
        ('no date', null, _twoVehicles()),
        ('no rate published', const Date(2023, 3, 1), _twoVehicles()),
        (
          "a vehicle's own rate",
          const Date(2027, 1, 5),
          _twoVehicles(defaultId: _car),
        ),
      ]) {
        testWidgets('$name: nothing offered', (tester) async {
          await pump(
            tester,
            formatter: _formatter(country: '840'),
            settings: settings,
            date: date,
          );
          expect(use, findsNothing);
        });
      }

      testWidgets('fits a phone at twice the text size', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(
          tester,
          formatter: _formatter(country: '840'),
          settings: _twoVehicles(),
          size: const Size(390, 844),
          date: const Date(2027, 1, 5),
        );
        await tester.ensureVisible(use);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets("another country's preset, from its submenu", (tester) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(),
        currencyId: '9',
      );
      await tester.tap(find.byKey(const ValueKey('mileage-rate-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mileage-country-124')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mileage-preset-ca_cra_2026_first')),
      );
      await tester.pumpAndSettle();
      expect(text('rate'), '0.73');
      expect(find.text('Rate per kilometer'), findsWidgets);
    });

    testWidgets("a typed rate is the vehicle's own from then on", (
      tester,
    ) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(),
      );
      await tester.enterText(field('rate'), '0.8');
      await tester.enterText(field('distance'), '10');
      await tester.pump();
      expect(find.text('Custom rate'), findsOneWidget);
      await apply(tester);
      expect(answer!.amount, _d('8'));
      expect(patches.single['$_key.vehicles.$_van'], {
        'name': 'Van',
        'unit': 'mi',
        'rate': '0.8',
        'currency_id': '1',
      });
    });

    testWidgets('a tiered rate: the band is picked for the trip', (
      tester,
    ) async {
      await pump(
        tester,
        formatter: _formatter(country: '826'),
        currencyId: '2',
        settings: {
          _key: {
            'vehicles': {
              _car: {
                'name': 'Audi',
                'unit': 'mi',
                'preset_id': 'gb_hmrc_2026_car_first',
              },
            },
          },
        },
      );
      expect(text('rate'), '0.55');
      expect(find.byKey(const ValueKey('mileage-band')), findsOneWidget);
      await tester.tap(find.textContaining('Over 10'));
      await tester.pumpAndSettle();
      expect(text('rate'), '0.25');
      await tester.enterText(field('distance'), '100');
      await tester.pump();
      await apply(tester);
      expect(answer!.amount, _d('25'));
      expect(
        (patches.single['$_key.vehicles.$_car'] as Map)['preset_id'],
        'gb_hmrc_2026_car_over',
      );
    });

    testWidgets('no bands, no band choice', (tester) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(),
      );
      expect(find.byKey(const ValueKey('mileage-band')), findsNothing);
    });
  });

  group('Get distance', () {
    Future<void> route(WidgetTester tester) async {
      await tester.enterText(field('from'), '200 Pine St');
      await tester.enterText(field('to'), '1 Infinite Loop');
      await tester.pump();
    }

    testWidgets('asks Apple Maps, shows it asking, then the distance', (
      tester,
    ) async {
      await pump(
        tester,
        platform: TargetPlatform.iOS,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(),
      );
      final button = find.widgetWithText(TextButton, 'Get distance');
      expect(
        tester.widget<TextButton>(button).onPressed,
        isNull,
        reason: 'no addresses yet',
      );
      await route(tester);
      await tester.tap(button);
      await tester.pump();
      expect(roadCalls.single.arguments, {
        'from': '200 Pine St',
        'to': '1 Infinite Loop',
        'unit': 'mi',
      });
      expect(find.text('Getting the distance by road…'), findsOneWidget);
      await tester.tap(find.text('Apply'));
      await tester.pump();
      expect(answer, isNull, reason: 'no Apply while asking');
      pendingRoad!.complete({'metres': 68073.0, 'distance': '42.3'});
      await tester.pumpAndSettle();
      expect(text('distance'), '42.3');
      expect(find.text('By road, from Apple Maps'), findsOneWidget);
      expect(find.text('Get again'), findsOneWidget);
      // The note starts under its field, the action beside it or not.
      expect(
        tester.getTopLeft(find.text('By road, from Apple Maps')).dx -
            tester.getTopLeft(find.byKey(const ValueKey('distance'))).dx,
        lessThan(20),
      );
      await apply(tester);
      expect(answer!.amount, _d('30.67'));
    });

    testWidgets('offline: says so and leaves the distance to type', (
      tester,
    ) async {
      await pump(tester, platform: TargetPlatform.macOS);
      await route(tester);
      await tester.tap(find.text('Get distance'));
      await tester.pump();
      pendingRoad!.completeError(PlatformException(code: 'offline'));
      await tester.pumpAndSettle();
      expect(find.textContaining("you're offline"), findsOneWidget);
      expect(find.text('Get distance'), findsOneWidget);
      await tester.enterText(field('distance'), '5');
      await tester.pump();
      expect(find.textContaining("you're offline"), findsNothing);
    });

    testWidgets('not found, and any other failure', (tester) async {
      await pump(tester, platform: TargetPlatform.iOS);
      await route(tester);
      await tester.tap(find.text('Get distance'));
      await tester.pump();
      pendingRoad!.completeError(PlatformException(code: 'not_found'));
      await tester.pumpAndSettle();
      expect(find.textContaining('found no road route'), findsOneWidget);
      await tester.tap(find.text('Get distance'));
      await tester.pump();
      pendingRoad!.completeError(PlatformException(code: 'failed'));
      await tester.pumpAndSettle();
      expect(find.textContaining('found no road route'), findsNothing);
      expect(
        find.text("Couldn't get the distance. Type it, or try again."),
        findsOneWidget,
      );
    });

    testWidgets('an address changed while asking drops the late answer', (
      tester,
    ) async {
      await pump(tester, platform: TargetPlatform.iOS);
      await route(tester);
      await tester.tap(find.text('Get distance'));
      await tester.pump();
      final late = pendingRoad!;
      await tester.enterText(field('to'), '2 Infinite Loop');
      await tester.pump();
      expect(find.text('Getting the distance by road…'), findsNothing);
      // The answer was for 1 Infinite Loop.
      late.complete({'metres': 5000.0, 'distance': '5.0'});
      await tester.pumpAndSettle();
      expect(text('distance'), '');
      expect(roadCalls.map((c) => c.method), ['distance', 'cancel']);
    });

    testWidgets('Cancel stops it, and a late answer is ignored', (
      tester,
    ) async {
      await pump(tester, platform: TargetPlatform.iOS);
      await route(tester);
      await tester.tap(find.text('Get distance'));
      await tester.pump();
      final late = pendingRoad!;
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('distance-getting')),
          matching: find.text('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(roadCalls.map((c) => c.method), ['distance', 'cancel']);
      expect(find.text('Getting the distance by road…'), findsNothing);
      late.complete({'metres': 5000.0, 'distance': '5.0'});
      await tester.pumpAndSettle();
      expect(text('distance'), '');
    });

    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      testWidgets('$platform types the distance: no Get distance', (
        tester,
      ) async {
        await pump(tester, platform: platform);
        await route(tester);
        expect(find.text('Get distance'), findsNothing);
        expect(find.text('Get again'), findsNothing);
      });
    }
  });

  group('Trip to client', () {
    testWidgets("fills To from the expense's client, shipping first", (
      tester,
    ) async {
      await pump(
        tester,
        client: _client(
          address: {
            'address1': '9 Billing Way',
            'city': 'Austin',
            'shipping_address1': '1 Infinite Loop',
            'shipping_city': 'Cupertino',
          },
        ),
        settings: _remembered(),
      );
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(text('to'), contains('1 Infinite Loop'));
      expect(text('to'), contains('Cupertino'));
      expect(text('to'), isNot(contains('Billing')));
      expect(find.text("Acme's address"), findsOneWidget);
      await tester.enterText(field('distance'), '2');
      await tester.pump();
      await apply(tester);
      expect(answer!.client, isNull, reason: 'the expense has its client');
    });

    testWidgets('with no client: picks one, fills To and sets the client', (
      tester,
    ) async {
      var asked = 0;
      await pump(
        tester,
        pickClient: (_) async {
          asked++;
          return asked == 1
              ? _client(
                  id: 'c9',
                  name: 'Globex',
                  address: {
                    'address1': '742 Evergreen Terrace',
                    'city': 'Springfield',
                  },
                )
              : _client(
                  id: 'c10',
                  name: 'Initech',
                  address: {'address1': '4120 Freidrich Ln', 'city': 'Austin'},
                );
        },
        settings: _remembered(),
      );
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(asked, 1);
      expect(text('to'), contains('742 Evergreen Terrace'));
      expect(find.text("Globex's address"), findsOneWidget);
      // Picked again: the trip goes to another client.
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(asked, 2);
      expect(text('to'), contains('4120 Freidrich Ln'));
      expect(find.text("Initech's address"), findsOneWidget);
      await tester.enterText(field('distance'), '2');
      await tester.pump();
      await apply(tester);
      expect(answer!.client!.id, 'c10');
    });

    testWidgets('a client with no address fills nothing but is still set', (
      tester,
    ) async {
      await pump(
        tester,
        pickClient: (_) async => _client(id: 'c5', name: 'Hooli'),
        settings: _remembered(),
      );
      await tester.enterText(field('to'), 'Hooli HQ');
      await tester.pump();
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(text('to'), 'Hooli HQ');
      await tester.enterText(field('distance'), '2');
      await tester.pump();
      await apply(tester);
      expect(answer!.client!.id, 'c5');
    });

    testWidgets('a To typed after the pick is not that client\'s trip', (
      tester,
    ) async {
      await pump(
        tester,
        pickClient: (_) async => _client(
          id: 'c9',
          name: 'Globex',
          address: {'address1': '742 Evergreen Terrace'},
        ),
        settings: _remembered(),
      );
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(text('to'), contains('742 Evergreen Terrace'));
      await tester.enterText(field('to'), '1 Elsewhere Rd');
      await tester.enterText(field('distance'), '2');
      await tester.pump();
      await apply(tester);
      expect(answer!.client, isNull);
    });

    testWidgets("the expense's client not loaded in time: loaded on the tap, "
        'never another picked in its place', (tester) async {
      var picked = 0;
      Client? loaded;
      await pump(
        tester,
        loadClient: () async => loaded,
        pickClient: (_) async {
          picked++;
          return _client(id: 'c9', name: 'Globex');
        },
        settings: _remembered(),
      );
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(picked, 0);
      expect(
        find.text(
          "This expense's client isn't on this device yet. Try again once "
          'the app has synced.',
        ),
        findsOneWidget,
      );
      expect(text('to'), '');

      loaded = _client(address: {'address1': '1 Infinite Loop'});
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(picked, 0);
      expect(text('to'), contains('1 Infinite Loop'));
      expect(find.textContaining("isn't on this device"), findsNothing);
      await tester.enterText(field('distance'), '2');
      await tester.pump();
      await apply(tester);
      expect(answer!.client, isNull, reason: 'the expense has its client');
    });

    testWidgets('backing out of the picker changes nothing', (tester) async {
      await pump(
        tester,
        pickClient: (_) async => null,
        settings: _remembered(),
      );
      await tester.tap(find.text('Trip to client'));
      await tester.pumpAndSettle();
      expect(text('to'), '');
      await tester.enterText(field('distance'), '2');
      await tester.pump();
      await apply(tester);
      expect(answer!.client, isNull);
    });
  });

  testWidgets('a phone gets it full screen, Apply in the bar', (tester) async {
    await pump(
      tester,
      size: const Size(360, 640),
      platform: TargetPlatform.iOS,
      settings: _twoVehicles(),
      client: _client(address: {'address1': '1 Infinite Loop'}),
    );
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Apply')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a phone at a large text scale', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
      formatter: _formatter(country: '826'),
      settings: {
        _key: {
          'vehicles': {
            _car: {
              'name': 'A vehicle with a rather long name indeed',
              'unit': 'mi',
              'preset_id': 'gb_hmrc_2026_car_first',
            },
          },
        },
      },
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a resize across the breakpoint keeps the field being typed in', (
    tester,
  ) async {
    await pump(tester, settings: _remembered());
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.showKeyboard(field('distance'));
    await tester.enterText(field('distance'), '12.');
    await tester.pump();
    EditableText distance() => tester.widget<EditableText>(field('distance'));
    final node = distance().focusNode;
    expect(node.hasFocus, isTrue);

    // Folded: the full screen.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(distance().focusNode, same(node));
    expect(distance().focusNode.hasFocus, isTrue);
    expect(text('distance'), '12.');

    // From and To swap a row for a column there too.
    await tester.showKeyboard(field('from'));
    await tester.enterText(field('from'), '1 Main St');
    await tester.pump();
    final from = tester.widget<EditableText>(field('from')).focusNode;
    tester.view.physicalSize = const Size(900, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<EditableText>(field('from')).focusNode, same(from));
    expect(from.hasFocus, isTrue);
  });

  testWidgets('fits a desktop dialog at a large text scale', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(
      tester,
      size: const Size(1000, 900),
      platform: TargetPlatform.macOS,
      formatter: _formatter(country: '826'),
      settings: {
        _key: {
          'vehicles': {
            _car: {
              'name': 'A vehicle with a rather long name indeed',
              'unit': 'mi',
              'preset_id': 'gb_hmrc_2026_car_first',
            },
          },
        },
      },
    );
    expect(tester.takeException(), isNull);
  });
  group('currency', () {
    testWidgets(
      'a USD preset on a CAD expense: converted, and says from what',
      (tester) async {
        await pump(
          tester,
          formatter: _formatter(country: '840', currencies: _currencies),
          settings: _twoVehicles(),
          currencyId: '9',
        );
        expect(text('rate'), '0.9788');
        expect(find.textContaining('Converted from'), findsOneWidget);
        expect(find.textContaining('(IRS 2026, Jan–Jun)'), findsOneWidget);
        await tester.enterText(field('distance'), '100');
        await tester.pump();
        await apply(tester);
        expect(answer!.amount, _d('97.88'));
        expect(patches.single['$_key.rate'], '0.9788');
        expect(patches.single['$_key.currency_id'], '9');
        expect(
          patches.single.keys.where((k) => k.contains('vehicles')),
          isEmpty,
          reason: 'the Van still charges the IRS rate',
        );
      },
    );

    testWidgets('a USD preset on a EUR expense', (tester) async {
      await pump(
        tester,
        formatter: _formatter(country: '840', currencies: _currencies),
        settings: _twoVehicles(),
        currencyId: '3',
      );
      expect(text('rate'), '0.667');
      await tester.enterText(field('distance'), '100');
      await tester.pump();
      await apply(tester);
      expect(answer!.amount, _d('66.7'));
    });

    testWidgets('the same currency: the rate as published', (tester) async {
      await pump(
        tester,
        formatter: _formatter(country: '840', currencies: _currencies),
        settings: _twoVehicles(),
      );
      expect(text('rate'), '0.725');
      expect(find.textContaining('Converted from'), findsNothing);
    });

    testWidgets('a CAD rate typed on a car, charged on a USD expense', (
      tester,
    ) async {
      final settings = _twoVehicles(defaultId: _car);
      ((settings[_key] as Map)['vehicles'] as Map)[_car]['currency_id'] = '9';
      await pump(
        tester,
        formatter: _formatter(country: '840', currencies: _currencies),
        settings: settings,
      );
      // 0.3 CAD at 1 / 1.35.
      expect(text('rate'), '0.2222');
    });

    testWidgets('no exchange rate: no rate, and the user is asked to type it', (
      tester,
    ) async {
      await pump(
        tester,
        formatter: _formatter(country: '840', currencies: _currencies),
        settings: _twoVehicles(),
        currencyId: '77',
      );
      expect(text('rate'), '');
      expect(find.textContaining('No exchange rate'), findsOneWidget);
      await tester.enterText(field('distance'), '100');
      await tester.pump();
      await apply(tester);
      expect(answer, isNull, reason: 'never the plain number');
      await tester.enterText(field('rate'), '0.5');
      await tester.pump();
      expect(find.textContaining('No exchange rate'), findsNothing);
      await apply(tester);
      expect(answer!.amount, _d('50'));
      expect(patches.single['$_key.vehicles.$_van'], {
        'name': 'Van',
        'unit': 'mi',
        'rate': '0.5',
        'currency_id': '77',
      });
    });
  });

  group('the unit changes under a distance', () {
    testWidgets('with no vehicle, Miles converts the rate too: the amount '
        'stays', (tester) async {
      await pump(tester);
      await tester.enterText(field('distance'), '100');
      await tester.enterText(field('rate'), '0.30');
      await tester.pump();
      await tester.tap(find.text('Miles'));
      await tester.pumpAndSettle();
      expect(text('distance'), '62.1');
      expect(text('rate'), '0.4828');
      await apply(tester);
      // 62.1 mi × 0.4828, not 62.1 × 0.30 = 18.63.
      expect(answer!.amount, _d('29.98'));
    });

    testWidgets('switching back gives exactly what was typed', (tester) async {
      await pump(tester);
      await tester.enterText(field('distance'), '100');
      await tester.enterText(field('rate'), '0.30');
      await tester.pump();
      await tester.tap(find.text('Miles'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kilometers'));
      await tester.pumpAndSettle();
      // Not 99.9 at 0.3 (29.97): each way rounds.
      expect(text('distance'), '100');
      expect(text('rate'), '0.3');
      await apply(tester);
      expect(answer!.amount, _d('30'));
    });

    testWidgets('odometer readings come back as typed', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Use odometer readings'));
      await tester.pumpAndSettle();
      await tester.enterText(field('odometer-start'), '100');
      await tester.enterText(field('odometer-end'), '142');
      await tester.pump();
      await tester.tap(find.text('Miles'));
      await tester.pumpAndSettle();
      expect(text('odometer-start'), '62.1');
      await tester.tap(find.text('Kilometers'));
      await tester.pumpAndSettle();
      expect(text('odometer-start'), '100');
      expect(text('odometer-end'), '142');
    });

    testWidgets('a typed distance is converted', (tester) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(),
      );
      await tester.enterText(field('distance'), '42');
      await tester.pump();
      await tester.tap(field('mileage-vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Car').last);
      await tester.pumpAndSettle();
      expect(text('distance'), '67.6');
    });

    testWidgets('odometer readings are converted', (tester) async {
      await pump(
        tester,
        formatter: _formatter(country: '840'),
        settings: _twoVehicles(),
      );
      await tester.tap(find.text('Use odometer readings'));
      await tester.pumpAndSettle();
      await tester.enterText(field('odometer-start'), '100');
      await tester.enterText(field('odometer-end'), '142');
      await tester.pump();
      await tester.tap(field('mileage-vehicle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Car').last);
      await tester.pumpAndSettle();
      expect(text('odometer-start'), '160.9');
      expect(text('odometer-end'), '228.5');
    });
  });

  testWidgets('a road distance goes when a vehicle switch moves From', (
    tester,
  ) async {
    await pump(
      tester,
      platform: TargetPlatform.iOS,
      formatter: _formatter(country: '840'),
      settings: _twoVehicles(vanStart: '1 Home Rd'),
      companyAddress: '200 Pine St, San Francisco',
    );
    await tester.enterText(field('to'), '1 Infinite Loop');
    await tester.pump();
    await tester.tap(find.text('Get distance'));
    await tester.pump();
    pendingRoad!.complete({'metres': 68073.0, 'distance': '42.3'});
    await tester.pumpAndSettle();
    expect(find.text('By road, from Apple Maps'), findsOneWidget);
    await tester.tap(field('mileage-vehicle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Car').last);
    await tester.pumpAndSettle();
    expect(text('from'), '200 Pine St, San Francisco');
    expect(text('distance'), '');
    expect(find.text('By road, from Apple Maps'), findsNothing);
  });

  testWidgets('a distance from Apple Maps takes no focus back', (tester) async {
    // From and To filled without typing, so the distance field (focused on
    // opening) is the only place the focus has been.
    await pump(
      tester,
      platform: TargetPlatform.iOS,
      companyAddress: '200 Pine St',
      client: _client(address: {'address1': '1 Infinite Loop'}),
    );
    await tester.tap(find.text('Trip to client'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get distance'));
    await tester.pump();
    pendingRoad!.complete({'metres': 68073.0, 'distance': '42.3'});
    await tester.pumpAndSettle();
    expect(text('distance'), '42.3');
    expect(
      tester.widget<EditableText>(field('distance')).focusNode.hasFocus,
      isFalse,
    );
  });

  testWidgets('a vehicle added in Vehicles keeps "My vehicle" and the trip', (
    tester,
  ) async {
    await pump(
      tester,
      settings: {
        _key: {'rate': '0.3', 'unit': 'km'},
      },
    );
    expect(text('mileage-vehicle'), 'My vehicle');
    await tester.tap(find.text('Vehicles'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mileage-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.enterText(field('vehicle-name'), 'Truck');
    await tester.enterText(field('vehicle-rate'), '0.5');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('My vehicle'), findsWidgets);
    expect(find.text('Truck'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(text('mileage-vehicle'), 'My vehicle');
    expect(text('rate'), '0.3');
  });

  testWidgets('on a narrow phone at twice the text size Vehicles stays on one '
      'line and the published rate goes under the rate', (tester) async {
    // The app's own fonts: the test font's letters are about twice as wide.
    // Last in the file, as a loaded font stays for the tests after it.
    await tester.runAsync(() async {
      for (final (family, path) in const [
        ('Inter Tight', 'assets/fonts/InterTight.ttf'),
        ('JetBrains Mono', 'assets/fonts/JetBrainsMono.ttf'),
      ]) {
        final bytes = File(path).readAsBytes();
        await (FontLoader(
          family,
        )..addFont(bytes.then((b) => ByteData.view(b.buffer)))).load();
      }
    });
    await pump(
      tester,
      formatter: _formatter(country: '840'),
      settings: _twoVehicles(),
      size: const Size(320, 1700),
    );
    // Side by side at the usual size, the two boxes level.
    expect(
      tester.getRect(find.byKey(const ValueKey('mileage-rate-picker'))).top,
      moreOrLessEquals(
        tester
            .getRect(
              find.descendant(
                of: find.byKey(const ValueKey('rate')),
                matching: find.byType(InputDecorator),
              ),
            )
            .top,
        epsilon: 1,
      ),
    );
    final oneLine = tester.getSize(find.text('Vehicles')).height;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.text('Vehicles')).height,
      lessThan(oneLine * 2.5),
    );
    final picker = tester.getRect(find.byType(MileageRatePicker));
    expect(picker.width, greaterThan(270));
  });

  // After the test above, in the fonts it loaded.
  testWidgets('with no vehicle yet, Kilometers stays on one line on a narrow '
      'phone at twice the text size', (tester) async {
    await pump(
      tester,
      formatter: _formatter(country: '840'),
      size: const Size(320, 1700),
    );
    final km = tester.getSize(find.text('Kilometers')).height;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('Kilometers')).height, lessThan(km * 2.5));
  });
}
