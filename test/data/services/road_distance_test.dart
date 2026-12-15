import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/road_distance.dart';
import 'package:admin/domain/expenses/mileage.dart';

/// The Dart half of `invoice_ninja/mileage_distance`
/// (docs/mileage-distance.md), against a fake of the Swift handler.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/mileage_distance');
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall call) handler) {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  ChannelRoadDistance road({
    TargetPlatform platform = TargetPlatform.iOS,
    bool isWeb = false,
  }) => ChannelRoadDistance(channel: channel, platform: platform, isWeb: isWeb);

  test('only iOS, iPadOS and macOS ask Apple Maps', () {
    expect(road().isAvailable, isTrue);
    expect(road(platform: TargetPlatform.macOS).isAvailable, isTrue);
    for (final other in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.fuchsia,
    ]) {
      expect(road(platform: other).isAvailable, isFalse, reason: '$other');
    }
    expect(road(isWeb: true).isAvailable, isFalse, reason: 'the web');
  });

  test('sends the two addresses and the unit; reads the answer', () async {
    answer((_) => {'metres': 68073.0, 'distance': '42.3'});
    final got = await road().distance(
      from: '200 Pine St',
      to: '1 Infinite Loop',
      unit: MileageUnit.mile,
    );
    expect(calls.single.method, 'distance');
    expect(calls.single.arguments, {
      'from': '200 Pine St',
      'to': '1 Infinite Loop',
      'unit': 'mi',
    });
    expect(got.distance, Decimal.parse('42.3'));
    expect(got.metres, 68073);
    expect(got.distanceIn(MileageUnit.km), Decimal.parse('68.1'));
  });

  test('each refusal is a failure the dialog can name', () async {
    for (final (code, failure) in [
      ('offline', RoadDistanceFailure.offline),
      ('not_found', RoadDistanceFailure.notFound),
      ('cancelled', RoadDistanceFailure.cancelled),
      ('failed', RoadDistanceFailure.failed),
      ('invalid', RoadDistanceFailure.failed),
      ('anything', RoadDistanceFailure.failed),
    ]) {
      answer((_) => throw PlatformException(code: code));
      await expectLater(
        road().distance(from: 'a', to: 'b', unit: MileageUnit.km),
        throwsA(
          isA<RoadDistanceException>().having(
            (e) => e.failure,
            'failure',
            failure,
          ),
        ),
        reason: code,
      );
    }
  });

  test('an unreadable answer, or no handler, is a failure', () async {
    for (final bad in <Object?>[
      null,
      {'metres': 0, 'distance': '0.0'},
      {'metres': -1, 'distance': '1.0'},
      {'metres': double.nan, 'distance': '1.0'},
      {'metres': 1000, 'distance': 'x'},
      {'distance': '1.0'},
    ]) {
      answer((_) => bad);
      await expectLater(
        road().distance(from: 'a', to: 'b', unit: MileageUnit.km),
        throwsA(isA<RoadDistanceException>()),
        reason: '$bad',
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await expectLater(
      road().distance(from: 'a', to: 'b', unit: MileageUnit.km),
      throwsA(isA<RoadDistanceException>()),
    );
  });

  test('elsewhere nothing is sent at all', () async {
    answer((_) => {'metres': 1000.0, 'distance': '1.0'});
    await expectLater(
      road(
        platform: TargetPlatform.android,
      ).distance(from: 'a', to: 'b', unit: MileageUnit.km),
      throwsA(isA<RoadDistanceException>()),
    );
    await road(platform: TargetPlatform.windows).cancel();
    expect(calls, isEmpty);
  });

  test('cancel asks the handler to stop', () async {
    answer((_) => null);
    await road().cancel();
    expect(calls.single.method, 'cancel');
  });

  test('metres to a tenth, the same sum as the Swift side', () {
    expect(metresIn(68073, MileageUnit.mile), Decimal.parse('42.3'));
    expect(metresIn(68073, MileageUnit.km), Decimal.parse('68.1'));
    expect(metresIn(150, MileageUnit.km), Decimal.parse('0.2'));
    expect(metresIn(1609.344, MileageUnit.mile), Decimal.one);
  });
}
