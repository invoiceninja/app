// Device Settings' tab strip on a phone, in the app's own font
// (docs/settings-screens.md § Device Settings is tabbed): all six tabs in
// view. "Time Tracking" as the sixth was cut to "Time T" on every phone.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/lock_after_inactivity_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/device_settings_screen.dart';

import '../../../../../_localization_helper.dart';
import '../../../../../_support/fake_biometric_service.dart';
import '../../../shell/_shell_test_helpers.dart';

void main() {
  setUpAll(() async {
    await (FontLoader(kSansFontFamily)..addFont(
          Future.value(
            File(
              'assets/fonts/InterTight.ttf',
            ).readAsBytesSync().buffer.asByteData(),
          ),
        ))
        .load();
  });

  testWidgets('six tabs, all in view from a 390 px phone up', (tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme')],
      closeStreamsSynchronously: true,
      biometricService: FakeBiometricService(),
    );
    addTearDown(fixture.dispose);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [390.0, 411.4, 430.0, 600.0]) {
      tester.view.physicalSize = Size(width, 900);
      final router = GoRouter(
        initialLocation: '/settings/device_settings',
        routes: [
          GoRoute(
            path: '/settings/device_settings',
            builder: (_, _) => const DeviceSettingsScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MultiProvider(
          key: ValueKey(width),
          providers: [
            Provider<Services>.value(value: fixture.services),
            ChangeNotifierProvider<SettingsLevelController>(
              create: (_) => SettingsLevelController(),
            ),
            ChangeNotifierProvider<LockAfterInactivityController>.value(
              value: fixture.services.lockAfterInactivity,
            ),
          ],
          child: MaterialApp.router(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            routerConfig: router,
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final bar = find.byType(TabBar);
      final tabs = tester.widget<TabBar>(bar).tabs.cast<Tab>();
      expect(tabs, hasLength(6));
      expect(tabs.last.text, width < 600 ? 'Time' : 'Time Tracking');
      final strip = tester.state<ScrollableState>(
        find.descendant(of: bar, matching: find.byType(Scrollable)),
      );
      expect(strip.position.maxScrollExtent, 0, reason: 'at $width px');
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
