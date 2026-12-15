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
    expect(patches.last.keys, ['$_key.rate', '$_key.unit']);
  });
}
