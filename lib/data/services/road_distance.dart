import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:admin/domain/expenses/mileage.dart';

/// The distance by road between two addresses, from Apple Maps, for a
/// mileage trip (`docs/mileage-distance.md`).
///
/// One channel, `invoice_ninja/mileage_distance`, answered by
/// `ios/Runner/MileageDistance.swift` in the iOS and macOS runners: Core
/// Location geocodes the two address strings and MapKit's `MKDirections`
/// measures the driving route between them. No location permission, no
/// entitlement, no key; only the two addresses go to Apple, and only when the
/// user taps Get distance. Every other platform types the distance.
abstract class RoadDistance {
  /// Whether this platform can ask at all: iOS, iPadOS and macOS.
  bool get isAvailable;

  /// The driving distance from [from] to [to], one way, in [unit]. Throws
  /// [RoadDistanceException] when there is none to give.
  Future<RoadDistanceAnswer> distance({
    required String from,
    required String to,
    required MileageUnit unit,
  });

  /// Stops the request in flight, if any. Its future then throws
  /// [RoadDistanceFailure.cancelled]; the caller has usually stopped
  /// listening already.
  Future<void> cancel();
}

/// What Apple Maps answered: the route's length in metres, and in the unit
/// asked for, to a tenth.
@immutable
class RoadDistanceAnswer {
  const RoadDistanceAnswer({required this.metres, required this.distance});

  final double metres;
  final Decimal distance;

  /// [metres] in [unit], to a tenth: for a trip whose unit changed after the
  /// distance came back (a vehicle that counts in the other one).
  Decimal distanceIn(MileageUnit unit) => metresIn(metres, unit);
}

/// [metres] in [unit], rounded to a tenth (the precision an odometer shows).
/// The same sum as `MileageDistanceCore.distance` in Swift.
Decimal metresIn(double metres, MileageUnit unit) {
  final per = switch (unit) {
    MileageUnit.km => 1000.0,
    MileageUnit.mile => 1609.344,
  };
  final tenths = (metres / per * 10).round();
  return (Decimal.fromInt(tenths) / Decimal.fromInt(10)).toDecimal();
}

enum RoadDistanceFailure {
  /// No connection (or Apple refused for now, which it reports the same way).
  offline,

  /// An address Apple Maps can't place, or no road between the two.
  notFound,

  /// The user stopped it.
  cancelled,

  /// Anything else.
  failed,
}

class RoadDistanceException implements Exception {
  const RoadDistanceException(this.failure);

  final RoadDistanceFailure failure;

  static RoadDistanceFailure failureFor(String code) => switch (code) {
    'offline' => RoadDistanceFailure.offline,
    'not_found' => RoadDistanceFailure.notFound,
    'cancelled' => RoadDistanceFailure.cancelled,
    _ => RoadDistanceFailure.failed,
  };

  @override
  String toString() => 'RoadDistanceException($failure)';
}

class ChannelRoadDistance implements RoadDistance {
  ChannelRoadDistance({
    MethodChannel channel = kChannel,
    TargetPlatform? platform,
    bool isWeb = kIsWeb,
  }) : _channel = channel,
       _platform = platform,
       _isWeb = isWeb;

  /// Same name as `MileageDistance.channelName` in Swift.
  static const kChannel = MethodChannel('invoice_ninja/mileage_distance');

  final MethodChannel _channel;
  final TargetPlatform? _platform;
  final bool _isWeb;
  final _log = Logger('RoadDistance');

  @override
  bool get isAvailable {
    if (_isWeb) return false;
    final platform = _platform ?? defaultTargetPlatform;
    return platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
  }

  @override
  Future<RoadDistanceAnswer> distance({
    required String from,
    required String to,
    required MileageUnit unit,
  }) async {
    if (!isAvailable) {
      throw const RoadDistanceException(RoadDistanceFailure.failed);
    }
    final Map<Object?, Object?>? answer;
    try {
      answer = await _channel.invokeMapMethod<Object?, Object?>('distance', {
        'from': from,
        'to': to,
        'unit': unit.id,
      });
    } on PlatformException catch (e) {
      throw RoadDistanceException(RoadDistanceException.failureFor(e.code));
    } on MissingPluginException {
      throw const RoadDistanceException(RoadDistanceFailure.failed);
    }
    final metres = answer?['metres'];
    final distance = Decimal.tryParse('${answer?['distance']}');
    if (metres is! num || !metres.isFinite || metres <= 0 || distance == null) {
      _log.warning('Unreadable road distance: $answer');
      throw const RoadDistanceException(RoadDistanceFailure.failed);
    }
    return RoadDistanceAnswer(metres: metres.toDouble(), distance: distance);
  }

  @override
  Future<void> cancel() async {
    if (!isAvailable) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }
}
