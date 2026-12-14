import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/install_channel.dart';
import 'package:admin/app/linux_package.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/features/auth/views/client_too_old_screen.dart';

import '../_localization_helper.dart';

/// The "Update required" screen (`ClientTooOldScreen`) names where each
/// build updates from. It used to say "Please update from the App Store" on
/// every platform, Windows, Linux, Android and the web included, and an
/// Apple build must name only Apple's store (App Review 2.3.10,
/// docs/mobile-app-promo.md).
void main() {
  final pending = pendingStrings();

  String keyFor(
    TargetPlatform platform, {
    bool isWeb = false,
    bool isStoreBuild = true,
    LinuxPackage linuxPackage = LinuxPackage.none,
    bool isAppImage = false,
  }) => updateRequiredInstructionKeyFor(
    isWeb: isWeb,
    platform: platform,
    isStoreBuild: isStoreBuild,
    linuxPackage: linuxPackage,
    isAppImage: isAppImage,
  );

  /// Every build surface, with the English it must show.
  final surfaces = <String, (String, String)>{
    'iOS': (
      keyFor(TargetPlatform.iOS),
      'Please update from the App Store and try again.',
    ),
    'macOS': (
      keyFor(TargetPlatform.macOS),
      'Please update from the Mac App Store and try again.',
    ),
    'Android, Play build': (
      keyFor(TargetPlatform.android),
      'Please update from Google Play and try again.',
    ),
    'Android, F-Droid build': (
      keyFor(TargetPlatform.android, isStoreBuild: false),
      'Please update from F-Droid and try again.',
    ),
    'Windows': (
      keyFor(TargetPlatform.windows),
      'Please update from the Microsoft Store and try again.',
    ),
    'Linux, Flatpak': (
      keyFor(TargetPlatform.linux, linuxPackage: LinuxPackage.flatpak),
      'Please update from Flathub and try again.',
    ),
    'Linux, Snap': (
      keyFor(TargetPlatform.linux, linuxPackage: LinuxPackage.snap),
      'Please update from the Snap Store and try again.',
    ),
    'Linux, AppImage': (
      keyFor(TargetPlatform.linux, isAppImage: true),
      'Please update the app from where you installed it and try again.',
    ),
    'Linux, source build': (
      keyFor(TargetPlatform.linux),
      'Please update the app from where you installed it and try again.',
    ),
    'Fuchsia': (
      keyFor(TargetPlatform.fuchsia),
      'Please update the app from where you installed it and try again.',
    ),
    'web': (
      keyFor(TargetPlatform.macOS, isWeb: true),
      'Please reload the page and try again.',
    ),
  };

  surfaces.forEach((surface, expected) {
    test('$surface: ${expected.$2}', () {
      expect(pending[expected.$1], expected.$2);
    });
  });

  test('the web reloads on every platform, whatever the build', () {
    for (final platform in TargetPlatform.values) {
      for (final isStoreBuild in [true, false]) {
        expect(
          keyFor(platform, isWeb: true, isStoreBuild: isStoreBuild),
          'update_required_reload_page',
        );
      }
    }
  });

  test('TestFlight updates from the App Store (an Apple store either way)', () {
    expect(
      updateRequiredInstructionKey(InstallChannel.testFlight),
      'update_required_from_app_store',
    );
    expect(
      updateRequiredInstructionKey(InstallChannel.unknown),
      'update_required_from_install_source',
    );
  });

  test('only Apple builds say "App Store" (the old single string did not '
      'care)', () {
    surfaces.forEach((surface, expected) {
      final isApple = surface == 'iOS' || surface == 'macOS';
      expect(
        pending[expected.$1]!.contains('App Store'),
        isApple,
        reason: '$surface: ${pending[expected.$1]}',
      );
    });
  });

  group('an Apple build names only Apple\'s store, in every language', () {
    const otherStores = [
      'Google',
      'Play',
      'Android',
      'F-Droid',
      'Microsoft',
      'Windows',
      'Flathub',
      'Snap',
      'Linux',
    ];
    final appleKeys = {
      keyFor(TargetPlatform.iOS),
      keyFor(TargetPlatform.iOS, isStoreBuild: false),
      keyFor(TargetPlatform.macOS),
      keyFor(TargetPlatform.macOS, isStoreBuild: false),
    };
    final files = Directory('assets/i18n')
        .listSync()
        .whereType<File>()
        .where((f) => f.uri.pathSegments.last.startsWith('_app_pending'))
        .toList();

    test('the keys are the two Apple ones', () {
      expect(appleKeys, {
        'update_required_from_app_store',
        'update_required_from_mac_app_store',
      });
    });

    for (final file in files) {
      final name = file.uri.pathSegments.last;
      test(name, () {
        final strings = (jsonDecode(file.readAsStringSync()) as Map)
            .cast<String, Object?>();
        for (final key in [...appleKeys, 'update_required_versions']) {
          final text = strings[key];
          if (text is! String) continue;
          for (final other in otherStores) {
            expect(text, isNot(contains(other)), reason: '$name $key');
          }
          if (key != 'update_required_versions') {
            expect(text, contains('App Store'), reason: '$name $key');
          }
        }
      });
    }
  });

  group('the screen', () {
    Future<String> pumpScreen(
      WidgetTester tester, {
      ClientTooOldScreen screen = const ClientTooOldScreen(),
    }) async {
      await tester.pumpWidget(
        Provider<Services>.value(
          value: _TooOldServices(),
          child: MaterialApp(
            localizationsDelegates: kTestLocalizationsDelegates,
            home: screen,
          ),
        ),
      );
      await tester.pump();
      return tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? '')
          .join('\n');
    }

    testWidgets('Windows names the Microsoft Store, never the App Store', (
      tester,
    ) async {
      final text = await pumpScreen(tester);
      expect(
        text,
        contains(
          'Your Invoice Ninja client is at v5.0.1. '
          'This server requires at least v5.2.0.',
        ),
      );
      expect(
        text,
        contains('Please update from the Microsoft Store and try again.'),
      );
      expect(text, isNot(contains('App Store')));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('an iPhone names the App Store and nothing else', (
      tester,
    ) async {
      final text = await pumpScreen(tester);
      expect(text, contains('Please update from the App Store and try again.'));
      for (final other in ['Google', 'Android', 'Microsoft', 'F-Droid']) {
        expect(text, isNot(contains(other)));
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('an Android Play build names Google Play', (tester) async {
      final text = await pumpScreen(tester);
      expect(text, contains('Please update from Google Play and try again.'));
      expect(text, isNot(contains('App Store')));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    final reloadButton = find.byKey(const ValueKey('client_too_old_reload'));

    testWidgets('a native build has no Reload, only Sign out', (tester) async {
      await pumpScreen(tester);
      expect(reloadButton, findsNothing);
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('the web offers Reload beside Sign out, and it reloads', (
      tester,
    ) async {
      var reloads = 0;
      final text = await pumpScreen(
        tester,
        screen: ClientTooOldScreen(isWeb: true, reload: () => reloads++),
      );
      expect(text, contains('Please reload the page and try again.'));
      expect(reloadButton, findsOneWidget);
      expect(
        find.descendant(of: reloadButton, matching: find.text('Reload')),
        findsOneWidget,
      );
      // Side by side, Sign out first and the primary at the end.
      final signOut = tester.getCenter(find.text('Sign out'));
      final reload = tester.getCenter(reloadButton);
      expect(reload.dy, moreOrLessEquals(signOut.dy, epsilon: 1));
      expect(reload.dx, greaterThan(signOut.dx));

      await tester.tap(reloadButton);
      expect(reloads, 1);
    });
  });
}

class _TooOldServices implements Services {
  @override
  final clientTooOld = ValueNotifier<({String minRequired, String current})?>((
    minRequired: '5.2.0',
    current: '5.0.1',
  ));

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
