import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/guide_shot_connectivity.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/ui/core/detail/entity_detail_tabs.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import 'guide_shot_test_support.dart';

/// The user guide's screenshot hooks exist in the capture build only
/// (`--dart-define=GUIDE_SHOTS=true`). Outside it — every store, release and
/// demo build, an ordinary debug run, and this test run — each one is inert,
/// and compiled out, because its guard is a constant.
void main() {
  tearDown(() {
    GuideShotFlags.debugEnabled = false;
    GuideShotFlags.stayOffline.value = false;
  });

  group('outside a capture build every hook is inert', () {
    test('the guard is the GUIDE_SHOTS define, a constant', () {
      expect(GuideShotFlags.defined, isFalse);
      expect(GuideShotFlags.enabled, isFalse);
      expect(GuideShotHooks.enabled, isFalse);
      final flags = File('lib/app/guide_shot_flags.dart').readAsStringSync();
      expect(
        flags,
        contains(
          "static const bool defined = bool.fromEnvironment('GUIDE_SHOTS');",
        ),
      );
      // Constant-false in release: the only other way on is a debug-only
      // test switch.
      expect(
        flags,
        contains(
          'static bool get enabled => defined || (kDebugMode && _debugEnabled);',
        ),
      );
    });

    test('?tab=, a tab strip, a command, an extension, a dialog by name, the '
        'outbox, a control\'s rect', () async {
      expect(
        GuideShotFlags.tabFromQuery(Uri.parse('/invoices/1?tab=history')),
        isNull,
      );
      final strip = _Strip();
      GuideShotFlags.addTabStrip(strip);
      expect(GuideShotFlags.tabStrips, isEmpty);
      expect(GuideShotHooks.openable, isEmpty);
      expect(GuideShotHooks.commandNames, isEmpty);
      expect(
        () => GuideShotHooks.run('selectTab', {'tab': 'history'}),
        throwsStateError,
      );
      final response = await GuideShotHooks.handleExtension(
        'ext.guideShots.selectTab',
        {'tab': 'history'},
      );
      expect(response.result, isNull);
      expect(response.errorDetail, contains('off in this build'));
      expect(await GuideShotHooks.selectTab('history'), {'ok': false});
      expect(strip.selected, isNull);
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
      expect(GuideShotFlags.tabStrips, isEmpty);
    });
  });

  group('a release build carries none of it', () {
    final libFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

    test('no bridge: nothing in the app names __guideShots', () {
      for (final dir in ['lib', 'web']) {
        for (final f in Directory(dir).listSync(recursive: true)) {
          if (f is! File) continue;
          if (!RegExp(r'\.(dart|js|html|json)$').hasMatch(f.path)) continue;
          // Code only: a doc comment may say where the bridge lives.
          final code = f
              .readAsLinesSync()
              .where((l) => !l.trimLeft().startsWith('//'))
              .join('\n');
          expect(
            code.contains('__guideShots'),
            isFalse,
            reason: '${f.path} names the capture bridge',
          );
        }
      }
    });

    test('no build passes the define: GUIDE_SHOTS is set nowhere in the repo '
        'but its one reader', () {
      final hits = <String>[];
      // The define itself, not a longer name that starts with it.
      final define = RegExp(r'\bGUIDE_SHOTS\b');
      // In the app, only the flag reads it.
      for (final f in libFiles) {
        if (f.readAsStringSync().contains("fromEnvironment('GUIDE_SHOTS')")) {
          hits.add(f.path);
        }
      }
      // Nothing that builds the app sets it.
      for (final dir in [
        '.github',
        'tools',
        'web',
        'ios',
        'android',
        'macos',
        'windows',
        'linux',
        'packages',
        'benchmark',
        'integration_test',
      ]) {
        final d = Directory(dir);
        if (!d.existsSync()) continue;
        for (final f in d.listSync(recursive: true, followLinks: false)) {
          if (f is! File || f.path.contains('/build/')) continue;
          // The capture tool itself (untracked) is the one build that
          // passes it.
          if (f.path.startsWith('tools/guide_shots/')) continue;
          final String text;
          try {
            text = f.readAsStringSync();
          } on FileSystemException {
            continue; // Binary.
          }
          if (define.hasMatch(text)) hits.add(f.path);
        }
      }
      for (final f in Directory('.').listSync()) {
        if (f is File &&
            RegExp(r'\.(sh|ya?ml|json)$').hasMatch(f.path) &&
            define.hasMatch(f.readAsStringSync())) {
          hits.add(f.path);
        }
      }
      expect(hits, ['lib/app/guide_shot_flags.dart']);
    });

    test('only main.dart reaches the hooks, behind the constant guard', () {
      bool hookFile(String path) =>
          path.startsWith('lib/ui/features/help/guide_shot_');
      final importers = [
        for (final f in libFiles)
          if (!hookFile(f.path) &&
              RegExp(
                r"import 'package:admin/ui/features/help/guide_shot_\w+\.dart'",
              ).hasMatch(f.readAsStringSync()))
            f.path,
      ];
      expect(importers, ['lib/main.dart']);
      final main = File('lib/main.dart').readAsStringSync();
      final uses = RegExp(r'GuideShotHooks\.\w+').allMatches(main).toList();
      expect(uses, hasLength(1));
      expect(
        RegExp(
          r'if \(GuideShotFlags\.enabled\) \{\s*GuideShotHooks\.install\(',
        ).hasMatch(main),
        isTrue,
      );
      final services = File('lib/app/services.dart').readAsStringSync();
      expect(
        RegExp(
          r'GuideShotFlags\.enabled\s*\?\s*GuideShotConnectivity\(',
        ).hasMatch(services),
        isTrue,
      );
    });

    test('the VM-service extensions are registered only by install, after '
        'its guard', () {
      for (final f in libFiles) {
        final text = f.readAsStringSync();
        if (!text.contains("'ext.guideShots")) continue;
        expect(f.path, 'lib/ui/features/help/guide_shot_hooks.dart');
        final guard = text.indexOf('if (!enabled || _installed) return false;');
        final register = text.indexOf('developer.registerExtension(');
        expect(guard, greaterThan(0));
        expect(register, greaterThan(guard));
      }
    });

    test('every hook that acts checks the guard first', () {
      final src = File(
        'lib/ui/features/help/guide_shot_hooks.dart',
      ).readAsStringSync();
      for (final name in [
        'bind',
        'run',
        'setScheme',
        'selectTab',
        'register',
        'openDialog',
        'discardOutbox',
        'rectOf',
        'countText',
        'settle',
        'install',
        'handleExtension',
        'openDialogFor',
        'dismiss',
        'openMenu',
        'openSearch',
        'selectRows',
        'listOnScreen',
        'state',
        'signIn',
        'findText',
        'scrollTo',
        'fillForm',
        'switchCompany',
        'setOffline',
        'confirmPassword',
      ]) {
        final at = src.indexOf(RegExp('static [^\n]*\\b$name\\('));
        expect(at, greaterThan(0), reason: name);
        // The guard is the body's first statement.
        final head = src.substring(at, at + 600);
        final open = RegExp(r'\)( async)? \{\n').firstMatch(head)!;
        final body = head.substring(open.end);
        expect(
          body.substring(0, body.indexOf(';')),
          contains('!enabled'),
          reason: name,
        );
      }
    });
  });

  group('in a capture build (switched on here in a debug test run)', () {
    setUp(() => GuideShotFlags.debugEnabled = true);

    testWidgets('?tab= opens the tab, and selectTab moves to another the way '
        'the tool asks', (tester) async {
      await _pumpRecord(tester, '/invoices/1?tab=history');
      expect(_selected(tester), 'history');
      expect(GuideShotFlags.tabStrips, hasLength(1));

      // The web bridge forwards to `run`.
      Object? result = await drive<Object?>(
        tester,
        GuideShotHooks.run('selectTab', {'tab': 'email_history'}),
      );
      await tester.pumpAndSettle();
      expect(result, {
        'ok': true,
        'via': 'record',
        'tabs': ['overview', 'history', 'email_history'],
      });
      expect(_selected(tester), 'email_history');

      // The iOS Simulator calls `ext.guideShots.selectTab`.
      final response = await drive(
        tester,
        GuideShotHooks.handleExtension('ext.guideShots.selectTab', {
          'tab': 'overview',
        }),
      );
      final answer = jsonDecode(response.result!) as Map<String, Object?>;
      await tester.pumpAndSettle();
      expect((answer['result']! as Map)['ok'], isTrue);
      expect(_selected(tester), 'overview');

      // A tab the record does not have: nothing moves, and the answer says
      // what it has.
      result = await drive<Object?>(
        tester,
        GuideShotHooks.run('selectTab', {'tab': 'ledger'}),
      );
      expect((result! as Map)['ok'], isFalse);
      expect(
        (result as Map)['tabs'],
        containsAll(['overview', 'history', 'email_history']),
      );
      expect(_selected(tester), 'overview');

      await tester.pumpWidget(const SizedBox());
      expect(GuideShotFlags.tabStrips, isEmpty);
    });

    testWidgets('an editor\'s tab bar is chosen by its label', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DefaultTabController(
            length: 3,
            child: Scaffold(
              appBar: AppBar(
                bottom: const TabBar(
                  tabs: [
                    Tab(text: 'Settings'),
                    Tab(text: 'Limits/Fees'),
                    Tab(text: 'Required Fields'),
                  ],
                ),
              ),
              body: const TabBarView(
                children: [
                  Text('body settings'),
                  Text('body limits'),
                  Text('body required'),
                ],
              ),
            ),
          ),
        ),
      );
      Object? result = await drive<Object?>(
        tester,
        GuideShotHooks.run('selectTab', {'tab': 'required_fields'}),
      );
      await tester.pumpAndSettle();
      expect((result! as Map)['ok'], isTrue);
      expect((result as Map)['via'], 'tab_bar');
      expect(find.text('body required'), findsOneWidget);

      result = await drive<Object?>(
        tester,
        GuideShotHooks.run('selectTab', {'tab': 'limits/fees'}),
      );
      await tester.pumpAndSettle();
      expect(find.text('body limits'), findsOneWidget);
    });

    test(
      'an unknown command is refused, and the list says what there is',
      () async {
        expect(() => GuideShotHooks.run('saveAll', {}), throwsArgumentError);
        final names = await GuideShotHooks.run('commands', {});
        expect(names, containsAll(['go', 'selectTab', 'openDialog', 'rectOf']));
      },
    );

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

class _Strip implements GuideTabStrip {
  String? selected;

  @override
  List<String?> get tabIds => const ['overview', 'history'];

  @override
  bool selectTabById(String id) {
    selected = id;
    return true;
  }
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
