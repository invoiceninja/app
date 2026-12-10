import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/services/timer_notification_bridge.dart';
import 'package:admin/ui/features/tasks/widgets/timer_notification_offer.dart';

import '../../../../_localization_helper.dart';

/// The first timer started on an Android phone that hasn't allowed
/// notifications introduces the timer notification, once
/// (docs/timer-everywhere.md, board 09).
void main() {
  const channel = MethodChannel('test/timer_notification');
  late List<String> calls;
  late bool permitted;

  setUp(() {
    calls = [];
    permitted = false;
    debugTimerSurfaceShipped = true;
  });
  tearDown(() => debugTimerSurfaceShipped = null);

  Future<BuildContext> pump(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'state' => {'permitted': permitted, 'promoted': null, 'hidden': false},
        'requestPermission' => true,
        _ => null,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    return captured;
  }

  TimerNotificationBridge bridge() =>
      TimerNotificationBridge(channel: channel, supported: true);

  testWidgets('explains, then Continue raises the system prompt; never '
      'again', (tester) async {
    final context = await pump(tester);
    final prefs = DevicePrefsStore(null);
    final shown = offerTimerNotification(
      context,
      bridge: bridge(),
      prefs: prefs,
      enabled: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('Keep your timer in sight'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(await shown, isTrue);
    expect(calls, ['state', 'requestPermission']);
    expect(prefs.read(DevicePrefKeys.timerNotificationOffered), isTrue);

    calls.clear();
    final again = offerTimerNotification(
      context,
      bridge: bridge(),
      prefs: prefs,
      enabled: true,
    );
    await tester.pumpAndSettle();
    expect(await again, isFalse);
    expect(calls, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Not now asks nothing of the system', (tester) async {
    final context = await pump(tester);
    final shown = offerTimerNotification(
      context,
      bridge: bridge(),
      prefs: DevicePrefsStore(null),
      enabled: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(await shown, isTrue);
    expect(calls, ['state']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('nothing when notifications are allowed, the notification is '
      'off, or not on Android', (tester) async {
    final context = await pump(tester);
    permitted = true;
    final prefs = DevicePrefsStore(null);
    expect(
      await offerTimerNotification(
        context,
        bridge: bridge(),
        prefs: prefs,
        enabled: true,
      ),
      isFalse,
    );
    // Allowed already: never asked later either.
    expect(prefs.read(DevicePrefKeys.timerNotificationOffered), isTrue);
    permitted = false;
    expect(
      await offerTimerNotification(
        context,
        bridge: bridge(),
        prefs: DevicePrefsStore(null),
        enabled: false,
      ),
      isFalse,
    );
    expect(find.text('Keep your timer in sight'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('not on the iPhone', (tester) async {
    final context = await pump(tester);
    expect(
      await offerTimerNotification(
        context,
        bridge: bridge(),
        prefs: DevicePrefsStore(null),
        enabled: true,
      ),
      isFalse,
    );
    expect(calls, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
