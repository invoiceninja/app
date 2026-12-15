import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/guide_shot_connectivity.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/ui/core/detail/entity_detail_tabs.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

/// The user guide's screenshot hooks exist for the demo build only. Outside
/// it (every store and release build, and this test run) each one is inert —
/// and compiled out, because its guard is the constant `Env.isDemoBuild`.
void main() {
  tearDown(() {
    GuideShotFlags.debugEnabled = false;
    GuideShotFlags.stayOffline.value = false;
  });

  group('outside a demo build every hook is inert', () {
    test('the guard is the demo build, a constant', () {
      expect(Env.isDemoBuild, isFalse);
      expect(GuideShotFlags.enabled, isFalse);
      expect(GuideShotHooks.enabled, isFalse);
      // Constant-false in release: the only other way on is a debug-only
      // test switch.
      final flags = File('lib/app/guide_shot_flags.dart').readAsStringSync();
      expect(
        flags,
        contains(
          'static bool get enabled => Env.isDemoBuild || '
          '(kDebugMode && _debugEnabled);',
        ),
      );
    });

    test('?tab=, a tab request, a dialog by name, the bridge, the outbox, '
        'a control\'s rect', () async {
      expect(
        GuideShotFlags.tabFromQuery(Uri.parse('/invoices/1?tab=history')),
        isNull,
      );
      GuideShotFlags.requestTab('history');
      expect(GuideShotFlags.requestedTab.value, isNull);
      expect(GuideShotHooks.openable, isEmpty);
      final fake = _NoServices();
      expect(
        GuideShotHooks.register(HelpDialogs.addComment, (_) async {}),
        isNotNull,
      );
      expect(GuideShotHooks.openable, isEmpty);
      expect(await GuideShotHooks.discardOutbox(fake), 0);
      expect(GuideShotHooks.rectOf('help_button'), isNull);
      expect(GuideShotHooks.countText('Tasks'), 0);
      final router = GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
      );
      addTearDown(router.dispose);
      expect(
        GuideShotHooks.install(
          router: router,
          services: fake,
          contextOf: () => null,
        ),
        isFalse,
      );
    });

    testWidgets('a dialog by name opens nothing', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(await GuideShotHooks.openDialog(context, '@about'), isFalse);
      await tester.pump();
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('?tab= on a record route leaves the landing tab', (
      tester,
    ) async {
      await _pumpRecord(tester, '/invoices/1?tab=history');
      expect(_selected(tester), 'overview');
    });

    test('the app is offline only through the demo wrapper, which only a '
        'demo build makes', () {
      final services = File('lib/app/services.dart').readAsStringSync();
      expect(
        RegExp(
          r'GuideShotFlags\.enabled\s*\?\s*GuideShotConnectivity\(',
        ).hasMatch(services),
        isTrue,
      );
      final main = File('lib/main.dart').readAsStringSync();
      expect(
        RegExp(
          r'if \(GuideShotFlags\.enabled\) \{\s*GuideShotHooks\.install\(',
        ).hasMatch(main),
        isTrue,
      );
    });

    test('every hook that acts checks the guard first', () {
      final src = File(
        'lib/ui/features/help/guide_shot_hooks.dart',
      ).readAsStringSync();
      for (final name in [
        'register',
        'openDialog',
        'discardOutbox',
        'rectOf',
        'countText',
        'settle',
        'install',
      ]) {
        final at = src.indexOf(RegExp('static [^\n]*\\b$name\\('));
        expect(at, greaterThan(0), reason: name);
        // The guard is the first statement: within the signature's reach.
        final head = src.substring(at, at + 400);
        final firstStatement = head.indexOf(';');
        expect(
          head.substring(0, firstStatement),
          contains('if (!enabled'),
          reason: name,
        );
      }
    });
  });

  group('in a demo build (switched on here in a debug test run)', () {
    setUp(() => GuideShotFlags.debugEnabled = true);

    testWidgets('?tab= opens the tab, and a request moves to another', (
      tester,
    ) async {
      await _pumpRecord(tester, '/invoices/1?tab=history');
      expect(_selected(tester), 'history');
      GuideShotFlags.requestTab('email_history');
      await tester.pumpAndSettle();
      expect(_selected(tester), 'email_history');
    });

    test('stay offline holds the app offline, and lifting it reports back '
        'online', () async {
      final inner = ConnectivityWatcher.fixed(online: true);
      final watcher = GuideShotConnectivity(inner, GuideShotFlags.stayOffline);
      expect(await watcher.isOnline, isTrue);
      final seen = <bool>[];
      final backOnline = <void>[];
      final s1 = watcher.isOnlineStream.listen(seen.add);
      final s2 = watcher.onOnline.listen(backOnline.add);
      GuideShotFlags.stayOffline.value = true;
      expect(await watcher.isOnline, isFalse);
      GuideShotFlags.stayOffline.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(seen, containsAllInOrder([false, true]));
      expect(backOnline, hasLength(1));
      await s1.cancel();
      await s2.cancel();
    });
  });
}

class _NoServices implements Services {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}

Future<void> _pumpRecord(WidgetTester tester, String location) async {
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/invoices/:id',
        builder: (_, _) => Scaffold(
          body: EntityDetailTabs(
            initialIndex: 0,
            tabs: [
              for (final id in const ['overview', 'history', 'email_history'])
                EntityDetailTab(
                  id: id,
                  label: id,
                  icon: Icons.tab,
                  bodyBuilder: (_) => Text('body $id'),
                ),
            ],
          ),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(
      theme: buildInTheme(InTheme.lightSand),
      routerConfig: router,
    ),
  );
  await tester.pumpAndSettle();
}

/// The tab whose body is on screen.
String _selected(WidgetTester tester) => const [
  'overview',
  'history',
  'email_history',
].firstWhere((id) => find.text('body $id').evaluate().isNotEmpty);
