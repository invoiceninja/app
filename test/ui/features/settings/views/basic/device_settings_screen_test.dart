// Device Settings, the redesigned content area: every tab at the widths a
// settings pane really gets, at 2x text, right to left and dark; the touch
// floors; the font-size glyphs; the palette dots; the counters card.
//
// `docs/settings-screens.md` § The setting row and § The segmented picker.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/app/lock_after_inactivity_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/text_scale_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/device_contacts_service.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/private_notes_tone.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/domain/sidebar_menu.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/features/settings/settings_routes.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';
import 'package:admin/ui/features/settings/views/basic/device_settings_screen.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';
import 'package:admin/ui/features/settings/widgets/sidebar_counters_section.dart';
import 'package:admin/ui/features/whats_new/whats_new_dialog.dart';

import '../../../../../_localization_helper.dart';
import '../../../../../_support/fake_biometric_service.dart';
import '../../../shell/_shell_test_helpers.dart';

/// No address book: the Contacts card hides itself, as on desktop.
class _NoContacts implements DeviceContactsService {
  @override
  bool get canSync => false;

  @override
  Future<DeviceContactsPermission> checkPermission() async =>
      DeviceContactsPermission.denied;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

const _kTabs = <String>[
  '',
  'security',
  'phone',
  'forms',
  'data',
  'time_tracking',
];

Future<ShellFixture> _fixture({FakeBiometricService? biometric}) async {
  final fixture = await buildFixture(
    companies: const [FakeCompany(id: 'co1', name: 'Acme')],
    closeStreamsSynchronously: true,
    biometricService: biometric ?? FakeBiometricService(),
    deviceContactsService: _NoContacts(),
  );
  addTearDown(fixture.dispose);
  return fixture;
}

/// Pumps Device Settings on [tab] in a pane [width] wide — the window *is*
/// the pane here, so the shell's 24 px padding is all that is taken off.
Future<void> _pump(
  WidgetTester tester,
  ShellFixture fixture, {
  required double width,
  String tab = '',
  double height = 2400,
  double textScale = 1,
  bool rtl = false,
  bool dark = false,
  SettingsRevealController? reveal,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: tab.isEmpty
        ? '/settings/device_settings'
        : '/settings/device_settings/$tab',
    routes: [
      GoRoute(
        path: '/settings/device_settings',
        builder: (_, _) => const DeviceSettingsScreen(),
        routes: [
          GoRoute(
            path: ':tab',
            builder: (_, state) =>
                DeviceSettingsScreen(initialTab: state.pathParameters['tab']),
          ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<Services>.value(value: fixture.services),
        ChangeNotifierProvider<SettingsLevelController>(
          create: (_) => SettingsLevelController(),
        ),
        // As `main.dart` provides it.
        ChangeNotifierProvider<LockAfterInactivityController>.value(
          value: fixture.services.lockAfterInactivity,
        ),
        if (reveal != null)
          ChangeNotifierProvider<SettingsRevealController>.value(value: reveal),
      ],
      child: MaterialApp.router(
        theme: buildInTheme(dark ? InTheme.darkEspresso : InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: child!,
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
}

/// Not `pumpAndSettle`: the counter previews hold live Drift watches.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Drop the tree inside the test body so the watches close before the
/// binding's pending-timer check.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}

final _desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

Finder _visible(Finder f) => find.descendant(
  of: find.byWidgetPredicate((w) => w is TickerMode && w.enabled),
  matching: f,
);

void main() {
  // docs/soft-lock.md: offered only where the device can verify its owner.
  group('lock after inactivity', () {
    testWidgets('offered on Security where the device can verify its owner', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440, tab: 'security');
      expect(_visible(find.text('Lock after inactivity')), findsOneWidget);
      expect(_visible(find.text('Never')), findsOneWidget);
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('absent where it cannot — no device passcode, Linux, the web', (
      tester,
    ) async {
      final fixture = await _fixture(
        biometric: FakeBiometricService()
          ..available = false
          ..ownerAvailable = false,
      );
      await _pump(tester, fixture, width: 1440, tab: 'security');
      expect(find.text('Lock after inactivity'), findsNothing);
      expect(_visible(find.text('Confirm actions')), findsOneWidget);
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('turning it on asks the device first; declined, it stays off', (
      tester,
    ) async {
      final biometric = FakeBiometricService();
      final fixture = await _fixture(biometric: biometric);
      await _pump(tester, fixture, width: 1440, tab: 'security');

      biometric.outcomes.add(false);
      await tester.tap(_visible(find.text('Never')));
      await _frames(tester);
      await tester.tap(find.text('5 Minutes').last);
      await _frames(tester);
      expect(biometric.ownerPrompts, 1);
      expect(fixture.services.lockAfterInactivity.minutes, 0);

      biometric.outcomes.add(true);
      await tester.tap(_visible(find.text('Never')));
      await _frames(tester);
      await tester.tap(find.text('5 Minutes').last);
      await _frames(tester);
      expect(biometric.ownerPrompts, 2);
      expect(fixture.services.lockAfterInactivity.minutes, 5);

      // Another span, or off: no prompt.
      await tester.tap(_visible(find.text('5 Minutes')));
      await _frames(tester);
      await tester.tap(find.text('1 Minute').last);
      await _frames(tester);
      expect(biometric.ownerPrompts, 2);
      expect(fixture.services.lockAfterInactivity.minutes, 1);
      await _dispose(tester);
    }, variant: _desktop);
  });

  group('every tab lays out', () {
    for (final width in const <double>[320, 390, 720, 1000, 1440]) {
      testWidgets('at $width px', (tester) async {
        final fixture = await _fixture();
        for (final tab in _kTabs) {
          await _pump(tester, fixture, width: width, tab: tab);
          expect(find.byType(DeviceSettingsScreen), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '$tab at $width');
        }
        await _dispose(tester);
      }, variant: _desktop);
    }

    for (final (label, scale, rtl, dark) in const [
      ('2x text', 2.0, false, false),
      ('right to left', 1.0, true, false),
      ('dark', 1.0, false, true),
    ]) {
      testWidgets('$label at 390 and 1440 px', (tester) async {
        final fixture = await _fixture();
        for (final width in const <double>[390, 1440]) {
          for (final tab in _kTabs) {
            await _pump(
              tester,
              fixture,
              width: width,
              tab: tab,
              textScale: scale,
              rtl: rtl,
              dark: dark,
            );
            expect(tester.takeException(), isNull, reason: '$tab at $width');
          }
        }
        await _dispose(tester);
      }, variant: _desktop);
    }
  });

  // Beside Task lines: how expenses added to an invoice become lines
  // (docs/invoice-task-lines.md).
  testWidgets('Expense lines sits beside Task lines and remembers a choice', (
    tester,
  ) async {
    final fixture = await _fixture();
    await _pump(tester, fixture, width: 1000, tab: 'forms');
    expect(
      _visible(find.byKey(const ValueKey('task_lines_setting'))),
      findsOneWidget,
    );
    final setting = _visible(
      find.byKey(const ValueKey('expense_lines_setting')),
    );
    expect(setting, findsOneWidget);
    expect(_visible(find.text('Expense lines')), findsOneWidget);

    await tester.tap(setting);
    await _frames(tester);
    await tester.tap(find.text('Grouped by vendor').last);
    await _frames(tester);
    expect(
      fixture.services.devicePrefs.read(DevicePrefKeys.invoiceExpenseLines),
      'by_vendor',
    );
    await _dispose(tester);
  }, variant: _desktop);

  testWidgets('leaving from any tab stays left', (tester) async {
    final fixture = await _fixture();
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/settings/device_settings/data',
      routes: [
        GoRoute(
          path: '/settings',
          builder: (_, _) => const Text('home'),
          routes: [
            ...tabbedSettingsRoutePair(
              path: 'device_settings',
              pageKey: 'device_settings_shell',
              tabSlugs: kDeviceSettingsTabSlugs,
              shellBuilder: (tab) => DeviceSettingsScreen(initialTab: tab),
            ),
            GoRoute(
              path: 'account_management',
              builder: (_, _) => const Scaffold(body: Text('account')),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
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
    await _frames(tester);
    String at() => router.routerDelegate.currentConfiguration.uri.path;
    Future<void> watch(String path) async {
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(at(), path, reason: 'frame $i');
      }
    }

    router.go('/settings/account_management');
    await watch('/settings/account_management');

    // And while a tab is still sliding.
    router.go('/settings/device_settings');
    await _frames(tester);
    await tester.tap(_visible(find.text('Forms')).first);
    await tester.pump(const Duration(milliseconds: 50));
    router.go('/settings/account_management');
    await watch('/settings/account_management');
    await _dispose(tester);
  }, variant: _desktop);

  group('a What\'s New link opens the setting itself on a phone', () {
    for (final (label, setting, tab) in const [
      ('Keep all data on this device', 'keep_all_data', '/data'),
      ('Confirm actions', 'confirm_actions', '/security'),
      ('Private Notes Color', 'private_notes_color', ''),
    ]) {
      testWidgets(label, (tester) async {
        final fixture = await _fixture();
        final reveal = SettingsRevealController();
        addTearDown(reveal.dispose);
        // Short enough that every one starts below the fold of its tab.
        await _pump(tester, fixture, width: 390, height: 420, reveal: reveal);
        final context = tester.element(find.byType(DeviceSettingsScreen));
        final router = GoRouter.of(context);
        unawaited(
          followWhatsNewResult(
            context,
            WhatsNewOpenRoute('/settings/device_settings', setting: setting),
          ),
        );
        await _frames(tester);
        await _frames(tester);
        expect(
          router.routerDelegate.currentConfiguration.uri.path,
          '/settings/device_settings$tab',
        );
        final y = tester.getRect(_visible(find.text(label)).first);
        expect(y.top, greaterThanOrEqualTo(0));
        expect(y.bottom, lessThanOrEqualTo(420));
        expect(reveal.request, isNull, reason: 'found and shown');
        await _dispose(tester);
      });
    }
  });

  // docs/timer-everywhere.md: the Live Activity (iPhone) or the timer
  // notification (Android), offered once that platform's native half ships.
  group('the running timer card', () {
    setUp(() => debugTimerSurfaceShipped = true);
    tearDown(() => debugTimerSurfaceShipped = null);

    // Both phones' native halves have shipped; a platform that hasn't gets
    // no card.
    testWidgets('not offered before its platform has shipped', (tester) async {
      debugTimerSurfaceShipped = false;
      await _pump(tester, await _fixture(), width: 390, tab: 'time_tracking');
      expect(find.text('Running timer'), findsNothing);
      await _dispose(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('iPhone: the Live Activity, names hidden by default, and when '
        'to ask "Still on it?"', (tester) async {
      final fixture = await _fixture();
      final services = fixture.services;
      // Wide enough for the test font's square glyphs to keep the four
      // segments on the line.
      await _pump(
        tester,
        fixture,
        width: 600,
        height: 3600,
        tab: 'time_tracking',
      );
      expect(find.text('Running timer'), findsOneWidget);
      expect(find.text('Live Activity'), findsOneWidget);
      expect(find.text('Timer notification'), findsNothing);
      expect(services.timerLockScreenNames.value, isFalse);
      final hide = tester.widget<RadioGroup<bool>>(
        find.byType(RadioGroup<bool>),
      );
      expect(hide.groupValue, isFalse);

      await tester.tap(find.text('Show names'));
      await tester.pump();
      expect(services.timerLockScreenNames.value, isTrue);

      await tester.tap(find.text('2 h'));
      await tester.pump();
      expect(services.timerStillOnItAfter.value, '2');
      await tester.tap(
        find.descendant(
          of: find.byType(InSegmented<StillOnItAfter>),
          matching: find.text('Never'),
        ),
      );
      await tester.pump();
      expect(services.timerStillOnItAfter.value, 'never');

      // Off: nothing more to choose.
      await tester.tap(find.text('Live Activity'));
      await tester.pump();
      expect(services.timerEverywhere.value, isFalse);
      expect(find.text('Show names'), findsNothing);
      expect(find.text('2 h'), findsNothing);
      await _dispose(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("iPhone: Animate the Icon is in Appearance, in the iPhone's "
        'words', (tester) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 390, height: 3600);
      expect(find.text('Animate the Icon'), findsOneWidget);
      expect(find.textContaining('in the Dynamic Island'), findsOneWidget);
      await tester.tap(find.text('Animate the Icon'));
      await tester.pump();
      expect(fixture.services.menuBarAnimations.value, isFalse);
      await _dispose(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android: offered, its native half having shipped', (
      tester,
    ) async {
      debugTimerSurfaceShipped = null;
      await _pump(
        tester,
        await _fixture(),
        width: 390,
        height: 3600,
        tab: 'time_tracking',
      );
      expect(find.text('Timer notification'), findsOneWidget);
      await _dispose(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('Android: the notification, whose names follow the system, '
        'and nothing to animate', (tester) async {
      final fixture = await _fixture();
      await _pump(
        tester,
        fixture,
        width: 390,
        height: 3600,
        tab: 'time_tracking',
      );
      expect(find.text('Timer notification'), findsOneWidget);
      expect(find.text('Live Activity'), findsNothing);
      expect(find.text('Show names'), findsNothing);
      expect(find.textContaining('sensitive notifications'), findsOneWidget);
      await _dispose(tester);
      await _pump(tester, fixture, width: 390, height: 3600);
      expect(find.text('Animate the Icon'), findsNothing);
      await _dispose(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('it is not on the Phone tab', (tester) async {
      await _pump(tester, await _fixture(), width: 390, tab: 'phone');
      expect(_visible(find.text('Running timer')), findsNothing);
      await _dispose(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('the menu bar card', () {
    testWidgets('on a Mac: shown and animated unless switched off', (
      tester,
    ) async {
      final fixture = await _fixture();
      final services = fixture.services;
      await _pump(tester, fixture, width: 1440, height: 3600);
      expect(find.text('Menu Bar'), findsOneWidget);
      expect(services.menuBarTimer.value, isTrue);
      expect(services.menuBarAnimations.value, isTrue);

      await tester.tap(find.text('Animate the Icon'));
      await tester.pump();
      expect(services.menuBarAnimations.value, isFalse);

      // Nothing to animate.
      await tester.tap(find.text('Show Timer in Menu Bar'));
      await tester.pump();
      expect(services.menuBarTimer.value, isFalse);
      await tester.tap(find.text('Animate the Icon'));
      await tester.pump();
      expect(services.menuBarAnimations.value, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('on Windows: the taskbar, its ninja animated too', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440, height: 3600);
      expect(find.text('Menu Bar'), findsNothing);
      expect(find.text('Taskbar'), findsOneWidget);
      // Its help names no Mac.
      expect(
        find.textContaining('turned off in your system settings'),
        findsOneWidget,
      );
      await tester.tap(find.text('Animate the Icon'));
      await tester.pump();
      expect(fixture.services.menuBarAnimations.value, isFalse);
      await tester.tap(find.text('Show Timer in Taskbar'));
      await tester.pump();
      expect(fixture.services.menuBarTimer.value, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('nowhere else', (tester) async {
      await _pump(tester, await _fixture(), width: 1440, height: 3600);
      expect(find.text('Menu Bar'), findsNothing);
      expect(find.text('Taskbar'), findsNothing);
      expect(find.text('System Tray'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('on Linux: the system tray', (tester) async {
      await _pump(tester, await _fixture(), width: 1440, height: 3600);
      expect(find.text('System Tray'), findsOneWidget);
      expect(find.text('Show Timer in System Tray'), findsOneWidget);
      expect(find.text('Animate the Icon'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  testWidgets('the page subtitle says where these settings live, and which '
      'ones also sync (invoiceninja/app#199)', (tester) async {
    final fixture = await _fixture();
    await _pump(tester, fixture, width: 1440);
    expect(
      find.text(
        kIsWeb
            ? 'Stored in this browser. Your theme, palette and custom colors '
                  'also sync with your account.'
            : 'Stored on this device. Your theme, palette and custom colors '
                  'also sync with your account.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('never synced'), findsNothing);
    // Theme, Palette and Customize colors each say so; nothing else does.
    expect(find.text('Synced with your account'), findsNWidgets(3));
    await _dispose(tester);
  }, variant: _desktop);

  group('sections', () {
    testWidgets('side by side past 960 px of content, like Localization', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440);
      final description = find.text(
        'How the app looks and how much fits on screen.',
      );
      final theme = find.text('Theme');
      // The description in the title column, beside the card's first row.
      expect(
        tester.getTopRight(description).dx,
        lessThan(tester.getTopLeft(theme).dx),
      );
      expect(find.text('Lists & dashboard'), findsOneWidget);
      expect(find.text('Main menu'), findsOneWidget);
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('stacked below it: the description above the first row', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1000);
      final description = find.text(
        'How the app looks and how much fits on screen.',
      );
      expect(
        tester.getBottomLeft(description).dy,
        lessThan(tester.getTopLeft(find.text('Theme')).dy),
      );
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('a narrow row stacks its picker under its text, filling it', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 390);
      final title = find.text('Theme');
      final picker = find.byType(InSegmented<ThemeMode>);
      expect(
        tester.getTopLeft(picker).dy,
        greaterThan(tester.getBottomLeft(title).dy),
      );
      // Starts at the text's edge and runs to the row's end.
      expect(
        tester.getTopLeft(picker).dx,
        moreOrLessEquals(tester.getTopLeft(title).dx, epsilon: 0.5),
      );
      final row = find.ancestor(of: title, matching: find.byType(SettingRow));
      expect(
        tester.getTopRight(picker).dx,
        moreOrLessEquals(tester.getTopRight(row).dx - 12, epsilon: 0.5),
      );
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('a wide row keeps its picker beside its text, segments equal', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440);
      final title = find.text('Theme');
      final picker = find.byType(InSegmented<ThemeMode>);
      expect(
        tester.getCenter(picker).dy,
        moreOrLessEquals(
          tester
              .getCenter(
                find.ancestor(of: title, matching: find.byType(SettingRow)),
              )
              .dy,
          epsilon: 1,
        ),
      );
      final faces = [
        for (final label in const ['Auto', 'Light', 'Dark'])
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.descendant(
                        of: picker,
                        matching: find.text(label),
                      ),
                      matching: find.byType(Container),
                    )
                    .first,
              )
              .width,
      ];
      expect(faces.toSet(), hasLength(1), reason: 'equal segments: $faces');
      await _dispose(tester);
    }, variant: _desktop);
  });

  group('touch', () {
    testWidgets('every control and row is at least 44 px tall', (tester) async {
      // flutter_test's default platform is android: touch-primary.
      final fixture = await _fixture();
      for (final tab in const ['', 'security', 'forms']) {
        await _pump(tester, fixture, width: 390, tab: tab);
        for (final e in _visible(
          find.byWidgetPredicate((w) => w is InSegmented),
        ).evaluate()) {
          expect(
            (e.renderObject! as RenderBox).size.height,
            greaterThanOrEqualTo(44),
          );
        }
        for (final e in _visible(find.byType(SettingRow)).evaluate()) {
          final row = e.widget as SettingRow;
          final h = (e.renderObject! as RenderBox).size.height;
          expect(h, greaterThanOrEqualTo(44), reason: row.title);
        }
        for (final e in _visible(find.byType(Switch)).evaluate()) {
          final row = e.findAncestorWidgetOfExactType<SettingRow>();
          final box = find
              .ancestor(
                of: find.byWidget(e.widget),
                matching: find.byType(SettingRow),
              )
              .evaluate()
              .first
              .renderObject;
          expect(
            (box! as RenderBox).size.height,
            greaterThanOrEqualTo(48),
            reason: '${row?.title}',
          );
        }
      }
      // The counter rows, and the Customize button.
      await _pump(tester, fixture, width: 390);
      for (final e
          in find
              .byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'menu_counter_',
                    ),
              )
              .evaluate()) {
        expect(
          (e.renderObject! as RenderBox).size.height,
          greaterThanOrEqualTo(44),
        );
      }
      expect(
        tester.getSize(find.widgetWithText(OutlinedButton, 'Customize')).height,
        greaterThanOrEqualTo(44),
      );
      await _dispose(tester);
    });
  });

  group('font size', () {
    testWidgets('four "A" glyphs, each named, each step reachable', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440);
      final picker = find.byType(InSegmented<double>);
      expect(
        find.descendant(of: picker, matching: find.text('A')),
        findsNWidgets(4),
      );
      for (final (label, value) in const [
        ('Small', kTextScaleSmall),
        ('Normal', kTextScaleNormal),
        ('Large', kTextScaleLarge),
        ('Extra Large', kTextScaleExtraLarge),
      ]) {
        final segment = find.descendant(
          of: picker,
          matching: find.bySemanticsLabel(label),
        );
        expect(segment, findsOneWidget, reason: label);
        await tester.tap(segment);
        await _frames(tester);
        expect(fixture.services.textScale.value, value, reason: label);
        // The step in effect is the row's subtitle.
        final row = find.ancestor(
          of: find.text('Font Size'),
          matching: find.byType(SettingRow),
        );
        expect(
          find.descendant(of: row, matching: find.text(label)),
          findsOneWidget,
        );
      }
      // Back to Normal, so the 1.4 scale doesn't outlive the test.
      await fixture.services.textScale.set(kTextScaleNormal);
      await _dispose(tester);
      handle.dispose();
    }, variant: _desktop);
  });

  group('palette', () {
    List<Color?> swatches<T>(WidgetTester tester) => [
      for (final s
          in tester
              .widget<InSegmented<T>>(find.byType(InSegmented<T>))
              .segments)
        s.swatch,
    ];

    testWidgets('light shows the light presets, by their own backgrounds', (
      tester,
    ) async {
      final fixture = await _fixture();
      await fixture.services.theme.setThemeMode(ThemeMode.light);
      await _pump(tester, fixture, width: 1440);
      expect(swatches<LightVariant>(tester), [
        for (final v in LightVariant.values) v.tokens.bg,
      ]);
      expect(find.byType(InSegmented<DarkVariant>), findsNothing);
      expect(find.text('Background tint'), findsOneWidget);
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('dark shows the dark presets, by their own backgrounds', (
      tester,
    ) async {
      final fixture = await _fixture();
      await fixture.services.theme.setThemeMode(ThemeMode.dark);
      await _pump(tester, fixture, width: 1440, dark: true);
      expect(swatches<DarkVariant>(tester), [
        for (final v in DarkVariant.values) v.tokens.bg,
      ]);
      expect(find.byType(InSegmented<LightVariant>), findsNothing);
      // The same words in either brightness — never "for light mode".
      expect(find.text('Background tint'), findsOneWidget);
      await fixture.services.theme.setThemeMode(ThemeMode.system);
      await _dispose(tester);
    }, variant: _desktop);
  });

  // Beta feedback (Nov 2026): v1's blue for private notes, and a choice.
  group('private notes colour', () {
    testWidgets('four tones by their own colour; a pick is the theme\'s', (
      tester,
    ) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440);
      final picker = find.byType(InSegmented<PrivateNotesTone>);
      expect(picker, findsOneWidget);
      final tokens = InTheme.light;
      final segments = tester
          .widget<InSegmented<PrivateNotesTone>>(picker)
          .segments;
      expect([for (final s in segments) s.value], PrivateNotesTone.values);
      expect(
        [for (final s in segments) s.label],
        ['Amber', 'Blue', 'Green', 'Red'],
      );
      expect(segments[1].swatch, tokens.partial);
      expect(
        tester.widget<InSegmented<PrivateNotesTone>>(picker).selected,
        PrivateNotesTone.amber,
      );
      expect(find.text('Private Notes Color'), findsOneWidget);

      await tester.tap(
        find.descendant(of: picker, matching: find.text('Blue')),
      );
      await tester.pump();
      expect(fixture.services.privateNotesTone.tone, PrivateNotesTone.blue);
      expect(
        tester.widget<InSegmented<PrivateNotesTone>>(picker).selected,
        PrivateNotesTone.blue,
      );
      await fixture.services.privateNotesTone.setTone(PrivateNotesTone.amber);
      await _dispose(tester);
    }, variant: _desktop);
  });

  group('menu counters', () {
    int expectedOn(ShellFixture fixture) {
      final services = fixture.services;
      final modules =
          services.auth.session.value?.currentCompany?.enabledModules ?? 0;
      var on = 0;
      for (final h in services.entityRegistry.sidebarTop) {
        if (h.disabled || h.badgeStream == null) continue;
        if (!isEntityModuleEnabledForCompany(h.type, modules)) continue;
        // The fixture holds no bank account: Expenses' review is off offer.
        final modes = availableBadgeModes(
          h.badgeModes,
          trackInventory: false,
          hasBankAccount: false,
        );
        if (services.sidebarBadgeModes.modeFor(h.type, available: modes) !=
            kBadgeModeNone) {
          on++;
        }
      }
      return on;
    }

    testWidgets('"N on" counts the rows that are not None', (tester) async {
      final fixture = await _fixture();
      await _pump(tester, fixture, width: 1440);
      final before = expectedOn(fixture);
      expect(before, greaterThan(0));
      expect(find.text('$before on'), findsOneWidget);

      await fixture.services.sidebarBadgeModes.set(
        EntityType.client,
        kBadgeModeTotal,
      );
      await _frames(tester);
      expect(find.text('${before + 1} on'), findsOneWidget);

      await fixture.services.sidebarBadgeModes.set(
        EntityType.invoice,
        kBadgeModeNone,
      );
      await _frames(tester);
      expect(find.text('$before on'), findsOneWidget);
      expect(expectedOn(fixture), before);
      await _dispose(tester);
    }, variant: _desktop);

    test('two columns only when each measures 360 px, never on a phone', () {
      expect(menuCountersTwoColumns(743, phone: false), isFalse);
      expect(menuCountersTwoColumns(744, phone: false), isTrue);
      expect(menuCountersTwoColumns(1200, phone: true), isFalse);
    });

    Future<void> pumpCard(WidgetTester tester, ShellFixture f, double w) async {
      tester.view.physicalSize = Size(w, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrapWithShell(
          f.services,
          const SingleChildScrollView(child: SidebarCountersSection()),
        ),
      );
      await _frames(tester);
    }

    Offset rowAt(WidgetTester tester, EntityType type) =>
        tester.getTopLeft(find.byKey(ValueKey('menu_counter_${type.name}')));

    testWidgets('the columns follow the measured width', (tester) async {
      final fixture = await _fixture();
      // A card standing alone (no shell), so its width is the window's.
      await pumpCard(tester, fixture, 1200);
      final xs = <double>{
        for (final e
            in find
                .byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'menu_counter_',
                      ),
                )
                .evaluate())
          (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx,
      };
      expect(xs, hasLength(2), reason: 'two columns at 1200 px');

      await pumpCard(tester, fixture, 700);
      final narrow = <double>{
        for (final e
            in find
                .byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'menu_counter_',
                      ),
                )
                .evaluate())
          (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx,
      };
      expect(narrow, hasLength(1), reason: 'one column at 700 px');
      await _dispose(tester);
    }, variant: _desktop);

    testWidgets('rows follow the menu order, top to bottom then across', (
      tester,
    ) async {
      final fixture = await _fixture();
      // The menu's last counted row first, its first row last: the user's
      // own arrangement.
      final counted = [
        for (final h in fixture.services.entityRegistry.sidebarTop)
          if (!h.disabled && h.badgeStream != null) h.type,
      ];
      final head = counted.last;
      final tail = counted.first;
      final ids = [
        for (final h in fixture.services.entityRegistry.sidebarTop) h.type.name,
      ];
      final reordered = [
        head.name,
        ...ids.where((id) => id != head.name && id != tail.name),
        tail.name,
      ];
      await fixture.services.sidebarMenu.setEntries([
        for (final id in reordered) SidebarMenuEntryPref(id: id),
      ]);

      await pumpCard(tester, fixture, 700);
      final first = rowAt(tester, head);
      final last = rowAt(tester, tail);
      expect(first.dy, lessThan(rowAt(tester, EntityType.invoice).dy));
      expect(last.dy, greaterThan(rowAt(tester, EntityType.invoice).dy));

      // Two columns: the first half down the start column, then the rest.
      await pumpCard(tester, fixture, 1200);
      final a = rowAt(tester, head);
      final z = rowAt(tester, tail);
      expect(z.dx, greaterThan(a.dx), reason: 'last row in the end column');
      expect(a.dy, lessThanOrEqualTo(z.dy));
      await _dispose(tester);
    }, variant: _desktop);
  });
}
