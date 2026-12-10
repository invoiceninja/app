import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/background_launch.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';

/// A launch for Android's timer-notification drain holds the app's
/// foreground work back until the app is opened (docs/timer-everywhere.md
/// § An Android Stop drains through the app's one engine).
void main() {
  test('the drain argument is read from main\'s arguments', () {
    expect(launchedForDrain(const []), isFalse);
    expect(launchedForDrain(const ['--timer-drain']), isTrue);
    expect(kTimerDrainLaunchArg, '--timer-drain');
  });

  test('an ordinary launch runs foreground work at once', () {
    final gate = ForegroundGate();
    var ran = 0;
    gate.whenOpen(() => ran++);
    expect(gate.isOpen, isTrue);
    expect(ran, 1);
  });

  test('a drain launch holds it, in order, until opened — once', () {
    final gate = ForegroundGate(background: true);
    final order = <int>[];
    gate
      ..whenOpen(() => order.add(1))
      ..whenOpen(() => order.add(2));
    expect(order, isEmpty);
    gate.open();
    expect(order, [1, 2]);
    gate.open();
    expect(order, [1, 2]);
    gate.whenOpen(() => order.add(3));
    expect(order, [1, 2, 3]);
  });

  testWidgets('it opens when the app resumes — its activity attached', (
    tester,
  ) async {
    // An engine that outlived an activity reports detached before the next.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    final gate = ForegroundGate(background: true)..openOnResume();
    var ran = false;
    gate.whenOpen(() => ran = true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(ran, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(ran, isTrue);
    expect(gate.isOpen, isTrue);
  });

  testWidgets('an app already resumed opens it at once', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final gate = ForegroundGate(background: true)..openOnResume();
    expect(gate.isOpen, isTrue);
  });

  group('a company activation on a drain launch', () {
    test('only lets the outbox send until the app is opened, then runs '
        'once for the company active then', () {
      final gate = ForegroundGate(background: true);
      final ran = <String>[];
      var resumed = 0;
      var active = 'co_a';
      final activate = activationAfter(
        gate,
        whenForeground: ran.add,
        meanwhile: () => resumed++,
        current: () => active,
      );
      activate('co_a');
      expect(ran, isEmpty);
      expect(resumed, 1);
      activate('co_b');
      active = 'co_b';
      expect(resumed, 2);
      gate.open();
      expect(ran, ['co_b']);
      // Open: straight through.
      activate('co_c');
      expect(ran, ['co_b', 'co_c']);
      expect(resumed, 2);
    });

    test('a session gone by then runs nothing', () {
      final gate = ForegroundGate(background: true);
      final ran = <String>[];
      final activate = activationAfter(
        gate,
        whenForeground: ran.add,
        meanwhile: () {},
        current: () => null,
      );
      activate('co_a');
      gate.open();
      expect(ran, isEmpty);
    });
  });

  group('the Running timer card ships', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('on Android, with its timer notification', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(timerSurfaceShipped(), isTrue);
    });

    test('on the iPhone from iOS 17', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(
        timerSurfaceShipped(system: () => 'Version 17.2 (Build 21C52)'),
        isTrue,
      );
    });
  });
}
