import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/linux_package.dart';
import 'package:admin/app/secure_storage_unavailable_app.dart';
import 'package:admin/data/services/linux_secret_storage.dart';

import '../_localization_helper.dart';

const _noStore = KeyringFallbackFacts(
  sandboxed: true,
  servicePermitted: false,
  storeExists: false,
);

void main() {
  final strings = bundledLocalization();
  String tr(String key) => strings.lookup(key);

  late List<String> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pump(
    WidgetTester tester, {
    LinuxPackage package = LinuxPackage.flatpak,
    KeyringFallbackFacts? facts = _noStore,
    VoidCallback? onRetry,
    VoidCallback? quit,
    Future<AppFolderOutcome> Function()? onUseAppFolder,
    bool stillFailing = false,
  }) async {
    await tester.pumpWidget(
      SecureStorageUnavailableApp(
        package: package,
        facts: facts,
        onRetry: onRetry ?? () {},
        onUseAppFolder:
            onUseAppFolder ?? () async => AppFolderOutcome.refusedStoreExists,
        stillFailing: stillFailing,
        isDesktop: true,
        quit: quit ?? () {},
        detail: 'secret_password_lookupv_sync: user interaction failed',
        localizationsDelegates: const [
          ...kTestLocalizationsDelegates,
          ...GlobalMaterialLocalizations.delegates,
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  group('never a dead end', () {
    testWidgets('Try again and Quit, Try again focused for the keyboard', (
      tester,
    ) async {
      var retries = 0;
      var quits = 0;
      await pump(tester, onRetry: () => retries++, quit: () => quits++);
      expect(find.text(tr('keyring_unavailable_title')), findsOneWidget);

      // Enter on the focused button retries; nothing to click first.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(retries, 1);
      // Busy until the caller replaces the screen.
      await tester.tap(find.text(tr('keyring_try_again')));
      expect(retries, 1);

      await tester.tap(find.text(tr('keyring_quit')));
      expect(quits, 1);
    });

    testWidgets('a failed retry says so', (tester) async {
      await pump(tester, stillFailing: true);
      expect(find.text(tr('keyring_still_unavailable')), findsOneWidget);
    });
  });

  group('the command for the packaging', () {
    testWidgets('a Flatpak without keyring access gets the override, and '
        'Copy puts exactly it on the clipboard', (tester) async {
      await pump(tester);
      expect(find.text(kFlatpakKeyringOverride), findsOneWidget);
      expect(find.text(tr('keyring_grant_access_hint')), findsOneWidget);
      expect(find.textContaining('snap connect'), findsNothing);

      await tester.tap(find.text(tr('keyring_copy_command')));
      await tester.pump();
      expect(clipboard, [kFlatpakKeyringOverride]);
      expect(find.text(tr('keyring_command_copied')), findsOneWidget);
    });

    testWidgets('a Snap gets snap connect', (tester) async {
      await pump(tester, package: LinuxPackage.snap);
      expect(find.text(kSnapKeyringConnect), findsOneWidget);
      expect(find.textContaining('flatpak override'), findsNothing);
    });

    testWidgets('a sandbox already granted the keyring gets no command', (
      tester,
    ) async {
      await pump(
        tester,
        facts: const KeyringFallbackFacts(
          sandboxed: true,
          servicePermitted: true,
          storeExists: false,
        ),
      );
      expect(find.textContaining('flatpak override'), findsNothing);
      expect(find.text(tr('keyring_unlock_hint')), findsOneWidget);
      expect(find.text(tr('keyring_copy_command')), findsNothing);
    });

    testWidgets('an AppImage or a distro build gets no command', (
      tester,
    ) async {
      await pump(
        tester,
        package: LinuxPackage.none,
        facts: const KeyringFallbackFacts(
          sandboxed: false,
          servicePermitted: false,
          storeExists: false,
        ),
      );
      expect(find.text(tr('keyring_unlock_hint')), findsOneWidget);
      expect(find.text(tr('keyring_copy_command')), findsNothing);
    });

    test('the override names the Linux app ID', () {
      final cmake = File('linux/CMakeLists.txt').readAsStringSync();
      final id = RegExp(
        r'set\(APPLICATION_ID "([^"]+)"\)',
      ).firstMatch(cmake)!.group(1)!;
      expect(kFlatpakKeyringOverride, endsWith(' $id'));
    });

    test('the snap command names the snap and its plug', () {
      final snap = File('snap/snapcraft.yaml').readAsStringSync();
      expect(snap, contains('name: invoiceninja'));
      expect(snap, contains('password-manager-service'));
    });
  });

  group('the app folder, by consent', () {
    testWidgets('offered with no store; Cancel changes nothing, confirming '
        'adopts it and opens the store again', (tester) async {
      var adopted = 0;
      var retries = 0;
      await pump(
        tester,
        onRetry: () => retries++,
        onUseAppFolder: () async {
          adopted++;
          return AppFolderOutcome.adopted;
        },
      );
      expect(find.text(tr('keyring_app_folder_body')), findsOneWidget);

      await tapVisible(tester, find.text(tr('keyring_app_folder_action')));
      await tester.pumpAndSettle();
      expect(find.text(tr('keyring_app_folder_confirm')), findsOneWidget);
      // The trade-off, again, in the dialog that asks.
      expect(find.text(tr('keyring_app_folder_body')), findsNWidgets(2));
      // Cancel holds the focus: Enter is never consent.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(adopted, 0);

      await tapVisible(tester, find.text(tr('keyring_app_folder_action')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('keyring_app_folder_confirm_action')));
      await tester.pumpAndSettle();
      expect(adopted, 1);
      expect(retries, 1);
    });

    testWidgets('a store on the device: no button, and says why', (
      tester,
    ) async {
      await pump(
        tester,
        facts: const KeyringFallbackFacts(
          sandboxed: true,
          servicePermitted: false,
          storeExists: true,
        ),
      );
      expect(find.text(tr('keyring_app_folder_refused')), findsOneWidget);
      expect(find.text(tr('keyring_app_folder_action')), findsNothing);
    });

    testWidgets('off Linux there is no app-folder option', (tester) async {
      await pump(tester, package: LinuxPackage.none, facts: null);
      expect(find.text(tr('keyring_app_folder_title')), findsNothing);
    });
  });

  test('every string the screen asks for is in the bundles', () {
    final source = File(
      'lib/app/secure_storage_unavailable_app.dart',
    ).readAsStringSync();
    final keys = RegExp(
      r"tr\('([a-z_]+)'\)",
    ).allMatches(source).map((m) => m[1]!).toSet();
    expect(keys, isNotEmpty);
    for (final key in keys) {
      expect(tr(key), isNot(key), reason: key);
    }
  });

  testWidgets('readable at 200% text on a small window, nothing overflows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester);
    expect(tester.takeException(), isNull);
    // Every control can be scrolled to and used.
    for (final key in ['keyring_try_again', 'keyring_app_folder_action']) {
      await tester.ensureVisible(find.text(tr(key)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text(tr(key))).bottom, lessThanOrEqualTo(640));
    }
    expect(tester.takeException(), isNull);
  });
}
