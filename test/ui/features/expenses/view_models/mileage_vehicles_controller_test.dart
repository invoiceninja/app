import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/ui/features/expenses/view_models/mileage_vehicles_controller.dart';

const _key = MileageDefaults.settingsKey;

void main() {
  late List<Map<String, Object?>> patches;
  late StreamController<Map<String, dynamic>?> updates;

  MileageVehiclesController make(Map<String, dynamic>? settings) {
    patches = [];
    updates = StreamController<Map<String, dynamic>?>();
    final c = MileageVehiclesController(
      settings: settings,
      rememberedName: 'My vehicle',
      fallbackUnit: MileageUnit.km,
      write: (patch) async {
        patches.add(patch);
        return true;
      },
      updates: updates.stream,
    );
    addTearDown(() {
      c.dispose();
      unawaited(updates.close());
    });
    return c;
  }

  test('a change is laid over at once and written as one patch', () {
    final c = make({
      _key: {
        'vehicles': {
          'a': {'name': 'A', 'unit': 'km', 'rate': '0.3'},
        },
      },
    });
    var notified = 0;
    c.addListener(() => notified++);
    final b = MileageVehicle.create(
      name: 'B',
      unit: MileageUnit.km,
      rate: Decimal.parse('0.4'),
    );
    unawaited(c.saveVehicle(b, makeDefault: true));
    expect(c.vehicles.map((v) => v.name), ['A', 'B']);
    expect(c.defaultVehicle!.id, b.id);
    expect(notified, 1);
    expect(patches.single, {
      '$_key.vehicles.${b.id}': b.toJson(),
      '$_key.default_vehicle_id': b.id,
    });
  });

  test('unticking the default clears it; leaving it alone writes nothing', () {
    final c = make({
      _key: {
        'default_vehicle_id': 'a',
        'vehicles': {
          'a': {'name': 'A', 'unit': 'km', 'rate': '0.3'},
        },
      },
    });
    final a = c.vehicles.single.renamed('Auto');
    unawaited(c.saveVehicle(a));
    expect(patches.last.keys, ['$_key.vehicles.a']);
    unawaited(c.saveVehicle(a, makeDefault: false));
    expect(patches.last['$_key.default_vehicle_id'], isNull);
    expect(patches.last.containsKey('$_key.default_vehicle_id'), isTrue);
  });

  test(
    "another device's vehicle comes in; other settings don't notify",
    () async {
      final c = make({
        'flutter_dashboard': {'panels': 'x'},
        _key: {'rate': '0.3', 'unit': 'km'},
      });
      var notified = 0;
      c.addListener(() => notified++);
      updates.add({
        'flutter_dashboard': {'panels': 'y'},
        _key: {'rate': '0.3', 'unit': 'km'},
      });
      await pumpEventQueue();
      expect(notified, 0, reason: 'nothing of ours moved');
      updates.add({
        _key: {
          'rate': '0.3',
          'unit': 'km',
          'vehicles': {
            'v': {'name': 'Van', 'unit': 'km', 'rate': '0.5'},
          },
        },
      });
      await pumpEventQueue();
      expect(notified, 1);
      expect(c.vehicles.single.name, 'Van');
    },
  );

  test('a trip writes the vehicle only when it changed or was unsaved', () {
    final c = make({
      _key: {'rate': '0.3', 'unit': 'km'},
    });
    final remembered = c.vehicles.single;
    expect(c.isUnsaved(remembered.id), isTrue);
    unawaited(
      c.saveTrip(
        used: MileageDefaults(rate: Decimal.parse('0.3'), unit: MileageUnit.km),
        vehicle: remembered,
      ),
    );
    expect(patches.last.keys, contains('$_key.vehicles.remembered'));
    expect(c.isUnsaved(remembered.id), isFalse);
    unawaited(
      c.saveTrip(
        used: MileageDefaults(rate: Decimal.parse('0.3'), unit: MileageUnit.km),
        vehicle: remembered,
      ),
    );
    expect(patches.last.keys, [
      '$_key.rate',
      '$_key.unit',
      '$_key.currency_id',
    ]);
  });

  test('a vehicle added next to the unsaved remembered one keeps it', () {
    final c = make({
      _key: {'rate': '0.3', 'unit': 'km'},
    });
    final truck = MileageVehicle.create(
      name: 'Truck',
      unit: MileageUnit.km,
      rate: Decimal.parse('0.5'),
    );
    unawaited(c.saveVehicle(truck));
    expect(c.vehicles.map((v) => v.name), ['My vehicle', 'Truck']);
    expect(c.defaultVehicle!.name, 'My vehicle');
    final patch = patches.single;
    expect(patch['$_key.vehicles.remembered'], {
      'name': 'My vehicle',
      'unit': 'km',
      'rate': '0.3',
    });
    expect(patch.containsKey('$_key.vehicles.${truck.id}'), isTrue);
  });

  test('making the unsaved remembered one the default writes it', () {
    final c = make({
      _key: {'rate': '0.3', 'unit': 'km'},
    });
    unawaited(c.makeDefault('remembered'));
    expect(patches.single.keys, [
      '$_key.vehicles.remembered',
      '$_key.default_vehicle_id',
    ]);
  });

  test('the first vehicle saved is written as the default', () {
    final c = make(null);
    final car = MileageVehicle.create(
      name: 'Car',
      unit: MileageUnit.km,
      rate: Decimal.parse('0.3'),
    );
    unawaited(c.saveVehicle(car));
    expect(patches.single['$_key.default_vehicle_id'], car.id);
  });

  test('one that sorts ahead of an unchosen default leaves it the default', () {
    final c = make({
      _key: {
        'vehicles': {
          'van': {'name': 'Van', 'unit': 'km', 'rate': '0.5'},
        },
      },
    });
    final audi = MileageVehicle.create(
      name: 'Audi',
      unit: MileageUnit.km,
      rate: Decimal.parse('0.3'),
    );
    unawaited(c.saveVehicle(audi));
    expect(patches.single['$_key.default_vehicle_id'], 'van');
    expect(c.defaultVehicle!.name, 'Van');
    // One that sorts after it moves nothing: nothing more is written.
    final zoe = MileageVehicle.create(
      name: 'Zoe',
      unit: MileageUnit.km,
      rate: Decimal.parse('0.3'),
    );
    unawaited(c.saveVehicle(zoe));
    expect(patches.last.keys, ['$_key.vehicles.${zoe.id}']);
  });

  test('unticked on the default only first by name: another takes it', () {
    final c = make({
      _key: {
        'vehicles': {
          'a': {'name': 'Audi', 'unit': 'km', 'rate': '0.3'},
          'b': {'name': 'Bus', 'unit': 'km', 'rate': '0.5'},
        },
      },
    });
    expect(c.defaultVehicle!.id, 'a');
    unawaited(c.saveVehicle(c.vehicles.first, makeDefault: false));
    expect(patches.single['$_key.default_vehicle_id'], 'b');
    expect(c.defaultVehicle!.id, 'b');
  });

  test('a save made while its screen closes tells no one', () {
    final c = make(null);
    var notified = 0;
    c.addListener(() => notified++);
    unawaited(c.setStartAddress('12 Elm St', notify: false));
    expect(notified, 0);
    expect(patches.single, {'$_key.start_address': '12 Elm St'});
    expect(c.defaults.startAddress, '12 Elm St');
  });
}
