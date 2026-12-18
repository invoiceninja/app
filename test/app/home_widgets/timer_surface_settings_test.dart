import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/home_widgets/timer_surface_settings.dart';

// docs/timer-everywhere.md § Device Settings offers the Running timer card
// only once its platform has shipped.
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('the Live Activity runs on iOS 17 and later', () {
    expect(liveActivitiesSupported('Version 17.0 (Build 21A329)'), isTrue);
    expect(liveActivitiesSupported('Version 26.4 (Build 23E244)'), isTrue);
    expect(liveActivitiesSupported('Version 16.7.10 (Build 20H350)'), isFalse);
    expect(liveActivitiesSupported('Version 15.8 (Build 19H370)'), isFalse);
  });

  test('an unreadable version is not a reason to hide it', () {
    expect(liveActivitiesSupported(''), isTrue);
    expect(liveActivitiesSupported('iOS'), isTrue);
    expect(liveActivitiesSupported('Linux 6.5.0-1025-azure'), isTrue);
  });

  test('shipped on the iPhone, not yet on Android', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(
      timerSurfaceShipped(system: () => 'Version 18.1 (Build 22B83)'),
      isTrue,
    );
    expect(
      timerSurfaceShipped(system: () => 'Version 16.4 (Build 20E247)'),
      isFalse,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(timerSurfaceShipped(), isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(timerSurfaceShipped(), isFalse);
  });

  test('Siri and the Task Timer Control fill the block on an iPhone from '
      'iOS 17 only', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(
      timerIntentsSupported(system: () => 'Version 17.0 (Build 21A329)'),
      isTrue,
    );
    expect(
      timerIntentsSupported(system: () => 'Version 16.4 (Build 20E247)'),
      isFalse,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(timerIntentsSupported(), isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(timerIntentsSupported(), isFalse);
  });
}
