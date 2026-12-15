import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/user_settings_repository.dart'
    show applySettingsPatch;
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/domain/expenses/mileage_rates.dart';

Decimal _d(String v) => Decimal.parse(v);

void main() {
  group('distance', () {
    test('one way, or there and back', () {
      expect(mileageDistance(odometer: false, distance: _d('42')), _d('42'));
      expect(
        mileageDistance(odometer: false, distance: _d('42'), roundTrip: true),
        _d('84'),
      );
    });

    test('an odometer measured the whole trip: never doubled', () {
      expect(
        mileageDistance(
          odometer: true,
          odometerStart: _d('45168'),
          odometerEnd: _d('45210.5'),
          roundTrip: true,
          distance: _d('999'),
        ),
        _d('42.5'),
      );
    });

    test('nothing until it can be told', () {
      expect(mileageDistance(odometer: false), isNull);
      expect(mileageDistance(odometer: true, odometerStart: _d('100')), isNull);
      expect(
        mileageDistance(
          odometer: true,
          odometerStart: _d('100'),
          odometerEnd: _d('90'),
        ),
        isNull,
        reason: 'the readings the wrong way round',
      );
    });
  });

  test('the amount is rounded to the currency', () {
    expect(mileageAmount(distance: _d('13'), rate: _d('0.725')), _d('9.43'));
    expect(
      mileageAmount(distance: _d('13'), rate: _d('0.725'), precision: 0),
      _d('9'),
    );
    expect(mileageAmount(distance: _d('13'), rate: null), isNull);
    expect(mileageAmount(distance: _d('13'), rate: Decimal.zero), isNull);
  });

  test('the note names the trip, as far as it was named', () {
    String note(String from, String to, {String? back}) => mileageNote(
      from: from,
      to: to,
      distance: '84',
      unit: MileageUnit.km,
      rate: '0.3',
      roundTripLabel: back,
    );
    expect(note('Office', 'Acme'), 'Office - Acme: 84 km × 0.3');
    expect(note('', ' Acme '), 'Acme: 84 km × 0.3');
    expect(note('', '', back: 'round trip'), '84 km × 0.3 (round trip)');
  });

  test('the note joins the notes, and replaces its own last one', () {
    expect(notesWithMileage('', 'A'), 'A');
    expect(notesWithMileage('Lunch\n', 'A'), 'Lunch\nA');
    expect(notesWithMileage('A\nLunch', 'B', previous: 'A'), 'B\nLunch');
    expect(notesWithMileage('A!', 'B', previous: 'A'), 'A!\nB');
  });

  test('the rate and unit come back from the settings', () {
    const key = MileageDefaults.settingsKey;
    final kept = MileageDefaults.fromSettings(const {
      key: {'rate': '0.725', 'unit': 'mi'},
    });
    expect(kept.rate, _d('0.725'));
    expect(kept.unit, MileageUnit.mile);
    expect(kept.toPatch(), {
      '$key.rate': '0.725',
      '$key.unit': 'mi',
      '$key.currency_id': null,
    });
    for (final bad in <Map<String, dynamic>?>[
      null,
      const {},
      const {key: 'x'},
      const {
        key: {'rate': '-1', 'unit': 'furlong'},
      },
    ]) {
      final none = MileageDefaults.fromSettings(bad);
      expect(none.rate, isNull);
      expect(none.unit, isNull);
    }
  });

  group('vehicles', () {
    const key = MileageDefaults.settingsKey;
    const carId = '1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed';
    const vanId = '6ec0bd7f-11c0-43da-975e-2a8ad9ebae0b';

    Map<String, dynamic> stored(Map<String, Object?> mileage) => {key: mileage};

    test('a store from before vehicles still reads, and charges as before', () {
      final old = MileageDefaults.fromSettings(
        stored({'rate': '0.3', 'unit': 'km'}),
      );
      expect(old.vehicles, isEmpty);
      expect(old.defaultVehicle, isNull);
      final charged = old.rateFor(old.defaultVehicle);
      expect(charged.rate, _d('0.3'));
      expect(charged.unit, MileageUnit.km);
    });

    test('vehicles read by name, each its own rate or a preset', () {
      final defaults = MileageDefaults.fromSettings(
        stored({
          'rate': '0.3',
          'unit': 'km',
          'default_vehicle_id': vanId,
          'vehicles': {
            vanId: {'name': 'Van', 'unit': 'km', 'rate': '0.41'},
            carId: {
              'name': ' audi ',
              'unit': 'mi',
              'preset_id': 'gb_hmrc_2026_car_first',
              'rate': '0.45',
            },
          },
        }),
      );
      expect(defaults.vehicles.map((v) => v.name), ['audi', 'Van']);
      expect(defaults.defaultVehicle!.id, vanId);
      expect(defaults.rateFor(defaults.vehicleById(vanId)).rate, _d('0.41'));
      final car = defaults.vehicleById(carId)!;
      expect(car.preset!.id, 'gb_hmrc_2026_car_first');
      expect(car.effectiveRate, _d('0.55'), reason: 'the preset wins');
      expect(defaults.rateFor(null).rate, _d('0.3'));
    });

    test("a preset this build doesn't know falls back to the own rate", () {
      final defaults = MileageDefaults.fromSettings(
        stored({
          'vehicles': {
            carId: {
              'name': 'Car',
              'unit': 'mi',
              'preset_id': 'us_irs_2031',
              'rate': '0.8',
            },
            vanId: {'name': 'Van', 'unit': 'mi', 'preset_id': 'us_irs_2031'},
          },
        }),
      );
      final car = defaults.vehicles.single;
      expect(car.preset, isNull);
      expect(car.presetId, 'us_irs_2031', reason: 'kept for the newer build');
      expect(car.effectiveRate, _d('0.8'));
      expect(car.toJson()['preset_id'], 'us_irs_2031');
    });

    test('a preset supplies a unit the vehicle left out', () {
      final v = MileageVehicle.fromJson({
        'name': 'Car',
        'preset_id': 'ca_cra_2026_first',
      }, id: carId)!;
      expect(v.unit, MileageUnit.km);
      expect(v.effectiveRate, _d('0.73'));
    });

    test('malformed entries are dropped, the rest kept', () {
      final defaults = MileageDefaults.fromSettings(
        stored({
          'vehicles': {
            carId: {'name': 'Car', 'unit': 'km', 'rate': '0.3'},
            'a.b': {'name': 'Dotted id', 'unit': 'km', 'rate': '0.3'},
            'no-name': {'unit': 'km', 'rate': '0.3'},
            'blank-name': {'name': '  ', 'unit': 'km', 'rate': '0.3'},
            'number-name': {'name': 7, 'unit': 'km', 'rate': '0.3'},
            'no-unit': {'name': 'X', 'unit': 'furlong', 'rate': '0.3'},
            'no-rate': {'name': 'X', 'unit': 'km'},
            'bad-rate': {'name': 'X', 'unit': 'km', 'rate': 'abc'},
            'negative': {'name': 'X', 'unit': 'km', 'rate': '-1'},
            'zero': {'name': 'X', 'unit': 'km', 'rate': '0'},
            'not-a-map': 'Car',
            'x' * 65: {'name': 'Long id', 'unit': 'km', 'rate': '0.3'},
          },
        }),
      );
      expect(defaults.vehicles.map((v) => v.id), [carId]);
      for (final junk in <Object?>[null, 'x', 7, true]) {
        expect(
          MileageDefaults.fromSettings(stored({'vehicles': junk})).vehicles,
          isEmpty,
        );
      }
    });

    test('a list is read too (what PHP makes of an emptied object)', () {
      expect(
        MileageDefaults.fromSettings(stored({'vehicles': []})).vehicles,
        isEmpty,
      );
      final listed = MileageDefaults.fromSettings(
        stored({
          'vehicles': [
            {'id': carId, 'name': 'Car', 'unit': 'km', 'rate': '0.3'},
            {'id': carId, 'name': 'Twin', 'unit': 'km', 'rate': '0.4'},
            {'name': 'No id', 'unit': 'km', 'rate': '0.3'},
          ],
        }),
      );
      expect(listed.vehicles.single.name, 'Car');
    });

    test('names are capped; the list is bounded', () {
      final long = MileageVehicle.fromJson({
        'name': '🚗' * 150,
        'unit': 'km',
        'rate': '1',
      }, id: carId)!;
      expect(long.name.runes, hasLength(MileageVehicle.maxNameLength));
      expect(long.name, '🚗' * MileageVehicle.maxNameLength);
      final many = MileageDefaults.fromSettings(
        stored({
          'vehicles': {
            for (var i = 0; i < 80; i++)
              'v$i': {'name': 'V$i', 'unit': 'km', 'rate': '1'},
          },
        }),
      );
      expect(many.vehicles, hasLength(MileageDefaults.maxVehicles));
    });

    test('a default naming a removed vehicle falls to the first', () {
      final defaults = MileageDefaults.fromSettings(
        stored({
          'default_vehicle_id': 'gone',
          'vehicles': {
            vanId: {'name': 'Van', 'unit': 'km', 'rate': '0.4'},
            carId: {'name': 'Car', 'unit': 'km', 'rate': '0.3'},
          },
        }),
      );
      expect(defaults.defaultVehicle!.name, 'Car');
    });

    group('written through applySettingsPatch', () {
      Map<String, dynamic> start() => {
        'flutter_dashboard': {'panels': 'x'},
        key: {
          'rate': '0.3',
          'unit': 'km',
          'default_vehicle_id': vanId,
          'vehicles': {
            vanId: {'name': 'Van', 'unit': 'km', 'rate': '0.41'},
          },
        },
      };

      test('the last-used rate leaves the vehicles alone', () {
        final next = applySettingsPatch(
          start(),
          MileageDefaults(rate: _d('0.5'), unit: MileageUnit.mile).toPatch(),
        );
        final read = MileageDefaults.fromSettings(next);
        expect(read.rate, _d('0.5'));
        expect(read.unit, MileageUnit.mile);
        expect(read.vehicles.single.id, vanId);
        expect(read.defaultVehicleId, vanId);
        expect(next['flutter_dashboard'], {'panels': 'x'});
      });

      test('adding or editing one vehicle keeps the others', () {
        final car = MileageVehicle.create(
          name: 'Car',
          unit: MileageUnit.km,
          preset: mileageRatePresetById('gb_hmrc_2026_car_first'),
        );
        expect(car.id, matches(RegExp(r'^[0-9a-f-]{36}$')));
        expect(car.unit, MileageUnit.mile, reason: "the preset's unit");
        expect(car.rate, _d('0.55'), reason: 'the fallback for older builds');
        var settings = applySettingsPatch(
          start(),
          MileageDefaults.vehiclePatch(car),
        );
        var read = MileageDefaults.fromSettings(settings);
        expect(read.vehicles, [car, read.vehicleById(vanId)]);
        expect(read.vehicleById(car.id), car, reason: 'round-trips');

        final van = read.vehicleById(vanId)!.withRate(_d('0.45'));
        settings = applySettingsPatch(
          settings,
          MileageDefaults.vehiclePatch(van),
        );
        read = MileageDefaults.fromSettings(settings);
        expect(read.vehicleById(vanId)!.rate, _d('0.45'));
        expect(read.vehicleById(car.id), car);
        expect(read.rate, _d('0.3'));
      });

      test('removing the default vehicle clears the default too', () {
        final before = MileageDefaults.fromSettings(start());
        final settings = applySettingsPatch(
          start(),
          before.removeVehiclePatch(vanId),
        );
        final read = MileageDefaults.fromSettings(settings);
        expect(read.vehicles, isEmpty);
        expect(read.defaultVehicleId, isNull);
        expect(
          read.rate,
          isNull,
          reason: 'the last one gone, or it comes back as the remembered one',
        );
        expect(
          read
              .withRememberedVehicle(name: 'Car', unit: MileageUnit.km)
              .vehicles,
          isEmpty,
        );
        // Removing another vehicle leaves the default.
        expect(before.removeVehiclePatch(carId).keys, ['$key.vehicles.$carId']);
      });

      test('a vehicle written over the list shape PHP returns', () {
        final settings = applySettingsPatch(
          {
            key: {'vehicles': <Object?>[]},
          },
          MileageDefaults.vehiclePatch(
            MileageVehicle(
              id: carId,
              name: 'Car',
              unit: MileageUnit.km,
              rate: _d('0.3'),
            ),
          ),
        );
        expect(
          MileageDefaults.fromSettings(settings).vehicles.single.id,
          carId,
        );
      });

      test("a newer build's keys on a vehicle survive an edit here", () {
        final settings = applySettingsPatch(
          {
            key: {
              'vehicles': {
                carId: {
                  'name': 'Car',
                  'unit': 'km',
                  'rate': '0.3',
                  'colour': 'red',
                },
              },
            },
          },
          MileageDefaults.vehiclePatch(
            MileageDefaults.fromSettings({
              key: {
                'vehicles': {
                  carId: {
                    'name': 'Car',
                    'unit': 'km',
                    'rate': '0.3',
                    'colour': 'red',
                  },
                },
              },
            }).vehicles.single.renamed('Audi'),
          ),
        );
        final stored = (settings[key] as Map)['vehicles'][carId] as Map;
        expect(stored['colour'], 'red');
        expect(stored['name'], 'Audi');
      });

      test('the default is set and cleared', () {
        var settings = applySettingsPatch(
          start(),
          MileageDefaults.defaultVehiclePatch(carId),
        );
        expect(MileageDefaults.fromSettings(settings).defaultVehicleId, carId);
        settings = applySettingsPatch(
          settings,
          MileageDefaults.defaultVehiclePatch(null),
        );
        expect(MileageDefaults.fromSettings(settings).defaultVehicleId, isNull);
      });
    });

    test('withPreset and withRate switch what the vehicle charges', () {
      final v = MileageVehicle(
        id: carId,
        name: 'Car',
        unit: MileageUnit.km,
        rate: _d('0.3'),
      );
      final irs = v.withPreset(mileageRatePresetById('us_irs_2026'));
      expect(irs.effectiveRate, _d('0.725'));
      expect(irs.effectiveUnit, MileageUnit.mile);
      final own = irs.withRate(_d('0.5'), unit: MileageUnit.km);
      expect(own.presetId, isNull);
      expect(own.effectiveRate, _d('0.5'));
      expect(own.effectiveUnit, MileageUnit.km);
      expect(own.toJson(), {
        'name': 'Car',
        'unit': 'km',
        'rate': '0.5',
        'currency_id': '1',
      }, reason: "still the IRS rate's dollars until another is given");
    });
  });

  group('where trips start', () {
    const key = MileageDefaults.settingsKey;
    const carId = '1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed';

    test("a vehicle's own start wins over everyone's, then the company", () {
      final defaults = MileageDefaults.fromSettings({
        key: {
          'start_address': ' 12 Elm St, Springfield ',
          'vehicles': {
            carId: {
              'name': 'Car',
              'unit': 'km',
              'rate': '0.3',
              'start_address': '1 Home Rd',
            },
            'van': {'name': 'Van', 'unit': 'km', 'rate': '0.3'},
          },
        },
      });
      expect(defaults.startAddress, '12 Elm St, Springfield');
      expect(defaults.startFor(defaults.vehicleById(carId)), '1 Home Rd');
      expect(
        defaults.startFor(defaults.vehicleById('van')),
        '12 Elm St, Springfield',
      );
      expect(const MileageDefaults().startFor(null), isNull);
    });

    test('blank, junk and overlong starts', () {
      for (final junk in <Object?>['', '   ', 7, true, const <Object?>[]]) {
        expect(
          MileageDefaults.fromSettings({
            key: {'start_address': junk},
          }).startAddress,
          isNull,
        );
      }
      final long = MileageVehicle.cappedAddress('🏠' * 400)!;
      expect(long.runes, hasLength(MileageVehicle.maxAddressLength));
    });

    test('a start round-trips with its vehicle and survives edits', () {
      final car = MileageVehicle.create(
        name: 'Car',
        unit: MileageUnit.km,
        rate: _d('0.3'),
        startAddress: '1 Home Rd',
      );
      final edited = car
          .withPreset(mileageRatePresetById('ca_cra_2026_first'))
          .withRate(_d('0.4'))
          .renamed('Auto');
      expect(edited.startAddress, '1 Home Rd');
      expect(edited.toJson()['start_address'], '1 Home Rd');
      final read = MileageDefaults.fromSettings(
        applySettingsPatch({}, MileageDefaults.vehiclePatch(edited)),
      );
      expect(read.vehicleById(car.id), edited);
      expect(edited.withStartAddress('  ').startAddress, isNull);
      expect(
        edited.withStartAddress(null).toJson(),
        isNot(contains('start_address')),
      );
    });

    test("everyone's start is its own path", () {
      expect(MileageDefaults.startAddressPatch(' 12 Elm St '), {
        '$key.start_address': '12 Elm St',
      });
      expect(MileageDefaults.startAddressPatch(''), {
        '$key.start_address': null,
      });
    });
  });

  group('the remembered rate as the first vehicle', () {
    const key = MileageDefaults.settingsKey;

    test('a rate with no vehicles becomes one, with a fixed id', () {
      final old = MileageDefaults.fromSettings({
        key: {'rate': '0.3', 'unit': 'mi'},
      });
      final shown = old.withRememberedVehicle(
        name: 'Car',
        unit: MileageUnit.km,
      );
      final v = shown.vehicles.single;
      expect(v.id, MileageDefaults.rememberedVehicleId);
      expect(v.name, 'Car');
      expect(v.unit, MileageUnit.mile, reason: 'the unit stored with the rate');
      expect(v.effectiveRate, _d('0.3'));
      expect(shown.defaultVehicle, v);
      // Stored once saved, as any vehicle.
      final read = MileageDefaults.fromSettings(
        applySettingsPatch({
          key: {'rate': '0.3', 'unit': 'mi'},
        }, MileageDefaults.vehiclePatch(v)),
      );
      expect(read.vehicles.single, v);
    });

    test('a rate stored without a unit takes the one given', () {
      final v =
          MileageDefaults.fromSettings({
                key: {'rate': '0.3'},
              })
              .withRememberedVehicle(name: 'Car', unit: MileageUnit.km)
              .vehicles
              .single;
      expect(v.unit, MileageUnit.km);
    });

    test('nothing to remember, or vehicles already: unchanged', () {
      const none = MileageDefaults();
      expect(
        none.withRememberedVehicle(name: 'Car', unit: MileageUnit.km),
        same(none),
      );
      final withVehicles = MileageDefaults.fromSettings({
        key: {
          'rate': '0.3',
          'vehicles': {
            'van': {'name': 'Van', 'unit': 'km', 'rate': '0.4'},
          },
        },
      });
      expect(
        withVehicles
            .withRememberedVehicle(name: 'Car', unit: MileageUnit.km)
            .vehicles
            .single
            .id,
        'van',
      );
    });

    test('removing it forgets the rate, so it stays gone', () {
      final settings = {
        key: {'rate': '0.3', 'unit': 'km'},
      };
      final shown = MileageDefaults.fromSettings(
        settings,
      ).withRememberedVehicle(name: 'Car', unit: MileageUnit.km);
      final after = MileageDefaults.fromSettings(
        applySettingsPatch(
          settings,
          shown.removeVehiclePatch(MileageDefaults.rememberedVehicleId),
        ),
      );
      expect(after.rate, isNull);
      expect(
        after.withRememberedVehicle(name: 'Car', unit: MileageUnit.km).vehicles,
        isEmpty,
      );
    });
  });

  group('the currency a rate is in', () {
    test('a typed rate keeps its currency; one from before reads as the '
        "company's", () {
      final own = MileageVehicle.create(
        name: 'Car',
        unit: MileageUnit.km,
        rate: _d('0.4'),
        currencyId: '9',
      );
      expect(own.toJson()['currency_id'], '9');
      expect(MileageVehicle.fromJson(own.toJson(), id: own.id), own);
      expect(own.rateCurrencyId('1'), '9');
      final old = MileageVehicle.fromJson({
        'name': 'Old',
        'unit': 'km',
        'rate': '0.3',
      }, id: 'old')!;
      expect(old.currencyId, isNull);
      expect(old.rateCurrencyId('2'), '2');
      for (final junk in <Object?>['', 'x', '1.5', true, const <Object?>[]]) {
        expect(
          MileageVehicle.fromJson({
            'name': 'J',
            'unit': 'km',
            'rate': '1',
            'currency_id': junk,
          }, id: 'j')!.currencyId,
          isNull,
          reason: '$junk',
        );
      }
    });

    test("a preset's own currency wins, and stays with its fallback rate", () {
      final v = MileageVehicle.create(
        name: 'Car',
        unit: MileageUnit.km,
        rate: _d('0.4'),
        currencyId: '9',
      ).withPreset(mileageRatePresetById('us_irs_2026'));
      expect(v.rateCurrencyId('9'), '1');
      expect(v.currencyId, '1', reason: 'the stored rate is the preset\'s');
      expect(v.withRate(_d('0.5')).currencyId, '1');
      expect(v.withRate(_d('0.5'), currencyId: '3').currencyId, '3');
    });

    test('the rate last used carries its currency', () {
      final d = MileageDefaults(
        rate: _d('0.3'),
        unit: MileageUnit.km,
        currencyId: '3',
      );
      expect(d.toPatch()['flutter_mileage.currency_id'], '3');
      final read = MileageDefaults.fromSettings(
        applySettingsPatch({}, d.toPatch()),
      );
      expect(read.currencyId, '3');
      expect(
        read
            .withRememberedVehicle(name: 'Car', unit: MileageUnit.km)
            .vehicles
            .single
            .rateCurrencyId('1'),
        '3',
      );
    });
  });

  test('a rate and a distance in the other unit', () {
    expect(
      mileageRateIn(_d('0.725'), MileageUnit.mile, MileageUnit.km),
      _d('0.4505'),
    );
    expect(
      mileageRateIn(_d('0.4505'), MileageUnit.km, MileageUnit.mile),
      _d('0.725'),
    );
    expect(mileageRateIn(_d('0.3'), MileageUnit.km, MileageUnit.km), _d('0.3'));
    expect(
      mileageDistanceIn(_d('42'), MileageUnit.mile, MileageUnit.km),
      _d('67.6'),
    );
    expect(
      mileageDistanceIn(_d('67.6'), MileageUnit.km, MileageUnit.mile),
      _d('42'),
    );
  });
}
