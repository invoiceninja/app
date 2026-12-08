import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/utils/history_back.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_return.dart';
import 'package:admin/ui/features/shell/widgets/system_back_gate.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

AuthSession _session([String company = 'co1']) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: company,
  companies: [
    AuthCompany(
      id: company,
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: true,
      isOwner: false,
      assistant: const AssistantAvailability(
        available: true,
        consentVersion: 1,
        consentedVersion: 1,
        toolsHash: 'h',
        tools: ['find_setting'],
      ),
    ),
  ],
);

class _Router extends ChangeNotifier {
  String path = '';
  void go(String to) {
    path = to;
    notifyListeners();
  }
}

class _Assistant extends ChangeNotifier implements AssistantController {
  @override
  AssistantEntry entry = AssistantEntry.chat;
  @override
  bool isOpen = false;
  @override
  BuildContext? Function()? contextOf;
  void set({bool? open, AssistantEntry? to}) {
    isOpen = open ?? isOpen;
    entry = to ?? entry;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Auth implements AuthRepository {
  _Auth(this.session);
  @override
  final ValueNotifier<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Services implements Services {
  _Services(ValueNotifier<AuthSession?> session) : auth = _Auth(session);
  @override
  final AuthRepository auth;
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  Future<Formatter> formatterFor(String companyId) async => Formatter(
    settings: CompanyFormatSettings.fallback,
    currencies: const {},
    countries: const {},
    dateFormats: const {},
  );
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

/// The real pieces around stand-in pages: the back gate, the history, a
/// master-detail list, and the chat as a phone's page or a wide window's sheet.
class _App {
  _App({this.wide = false});

  final bool wide;
  final session = ValueNotifier<AuthSession?>(_session());
  late final services = _Services(session);

  late final AssistantController chat = AssistantController(
    session: session,
    prefs: DevicePrefsStore(null)
      ..write(DevicePrefKeys.assistantInstallConsent, '1'),
    api: ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(
          baseUrl: 'https://example.com',
          token: 't',
          companyId: 'co1',
        ),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((_) async => http.Response('', 500)),
    ),
    loadClients: (_, _) async => const {},
    saveAvailability: (_, _) async {},
    companyCurrencyId: (_) => '1',
    companyCurrencyCode: (_) => 'USD',
    locale: ValueNotifier(null),
  )..contextOf = (() => router.routerDelegate.navigatorKey.currentContext);

  late final history = NavHistoryController.fromRouter(
    router: router,
    session: session,
  );
  late final back = AssistantReturn(assistant: chat, history: history);

  static Widget _page(String name) => Scaffold(
    body: ListView(
      children: [
        Text(name),
        // The record's own leading arrow.
        Builder(
          builder: (context) =>
              MasterDetailPaneScope.paneLeadingOf(context) ?? const SizedBox(),
        ),
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              useSafeArea: true,
              builder: (_) =>
                  const SizedBox(height: 300, child: Text('a sheet')),
            ),
            child: const Text('filters'),
          ),
        ),
        const SizedBox(height: 3000),
      ],
    ),
  );

  late final GoRouter router = GoRouter(
    initialLocation: '/dashboard',
    routes: [
      // As the app's: a part of it left stays as it was.
      StatefulShellRoute.indexedStack(
        builder: (context, _, child) => SystemBackGate(
          child: AssistantReturnScope(
            child: Stack(
              children: [
                child,
                const PositionedDirectional(
                  start: 16,
                  bottom: 16,
                  child: AssistantReturnButton(),
                ),
                if (wide)
                  ListenableBuilder(
                    listenable: chat,
                    builder: (_, _) => chat.isOpen
                        ? PositionedDirectional(
                            end: 0,
                            top: 0,
                            bottom: 0,
                            width: 400,
                            child: AssistantPanelHost(
                              controller: chat,
                              mode: AssistantPanelMode.sheet,
                            ),
                          )
                        : const SizedBox(),
                  ),
              ],
            ),
          ),
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/dashboard',
                pageBuilder: (_, _) =>
                    NoTransitionPage(child: _page('the dashboard')),
              ),
            ],
          ),
          StatefulShellBranch(
            preload: false,
            routes: [
              GoRoute(
                path: '/clients/:id',
                builder: (_, _) => _page('the client'),
              ),
            ],
            initialLocation: '/clients/1',
          ),
          StatefulShellBranch(
            routes: [
              ShellRoute(
                pageBuilder: (context, state, child) => NoTransitionPage<void>(
                  key: const ValueKey('invoices'),
                  child: MasterDetailLayout(
                    basePath: '/invoices',
                    list: Scaffold(
                      drawer: const AssistantReturnCover(
                        child: Drawer(child: Text('the drawer')),
                      ),
                      body: _page('the invoices'),
                    ),
                    rightPane: child,
                    hasPane: state.matchedLocation != '/invoices',
                    viewMode: state.uri.queryParameters['view'],
                  ),
                ),
                routes: [
                  GoRoute(
                    path: '/invoices',
                    builder: (_, _) => const SizedBox.shrink(),
                  ),
                  GoRoute(
                    path: '/invoices/new',
                    onExit: (context, _) =>
                        services.unsavedChangesGuard.confirmIfDirty(context),
                    builder: (_, _) => _page('a new invoice'),
                  ),
                  GoRoute(
                    path: '/invoices/:id',
                    builder: (_, state) =>
                        _page('invoice ${state.pathParameters['id']}'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );

  String get location => router.routerDelegate.currentConfiguration.uri.path;

  Future<void> pump(WidgetTester tester) async {
    tester.view
      ..physicalSize = wide ? const Size(1200, 800) : const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(router.dispose);
    addTearDown(history.dispose);
    addTearDown(back.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<NavHistoryController>.value(value: history),
          ChangeNotifierProvider<AssistantController>.value(value: chat),
          ChangeNotifierProvider<AssistantReturn>.value(value: back),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // In the history, as at launch.
    if (history.location.isEmpty) router.refresh();
    router.go('/invoices');
    await tester.pumpAndSettle();
    router.go('/dashboard');
    await tester.pumpAndSettle();
    if (wide) {
      chat.open();
    } else {
      unawaited(
        AssistantPhonePage.open(
          router.routerDelegate.navigatorKey.currentContext!,
          chat,
        ),
      );
    }
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPanel), findsOneWidget);
    expect(_button, findsNothing);
  }

  /// Taps an invoice in the chat's answer.
  Future<void> openInvoice(WidgetTester tester, [String id = 'A1']) async {
    tester
        .widget<AssistantPanel>(find.byType(AssistantPanel))
        .onOpenRecord('invoices', id);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPanel), findsNothing);
    expect(location, '/invoices/$id');
  }
}

final _button = find.descendant(
  of: find.byType(AssistantReturnButton),
  matching: find.byIcon(Icons.auto_awesome_outlined),
);

final _words = find.descendant(
  of: find.byType(AssistantReturnButton),
  matching: find.text('AI assistant'),
);

Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMessageCodec().encodeMessage({'method': 'popRoute'}),
    (_) {},
  );
  await tester.pumpAndSettle();
}

Future<void> _swipe(WidgetTester tester) async {
  final gesture = await tester.startGesture(const Offset(5, 400));
  for (var i = 1; i <= 10; i++) {
    await gesture.moveBy(
      const Offset(30, 0),
      timeStamp: Duration(milliseconds: 16 * i),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up(timeStamp: const Duration(milliseconds: 176));
  await tester.pumpAndSettle();
}

void main() {
  group('the way back', () {
    late _Router router;
    late ValueNotifier<AuthSession?> session;
    late _Assistant chat;
    late NavHistoryController history;
    late AssistantReturn back;

    setUp(() {
      router = _Router();
      session = ValueNotifier(_session());
      chat = _Assistant()..isOpen = true;
      history = NavHistoryController(
        changes: router,
        currentPath: () => router.path,
        navigate: router.go,
        session: session,
      );
      back = AssistantReturn(assistant: chat, history: history);
      router
        ..go('/clients')
        ..go('/dashboard');
    });

    tearDown(() {
      back.dispose();
      history.dispose();
    });

    void leaveFor(String route) {
      back.leaving(route);
      chat.set(open: false);
      router.go(route);
    }

    test('is there once the chat has opened something, and not before', () {
      expect(back.isOffered, isFalse);
      back.leaving('/invoices/A1');
      chat.set(open: false);
      expect(back.isOffered, isFalse);
      router.go('/invoices/A1');
      expect(back.isOffered, isTrue);
    });

    test('and where what it opened is already on screen', () {
      back.leaving('/dashboard');
      chat.set(open: false);
      expect(back.isOffered, isTrue);
    });

    test('a page the router sends on is the page', () {
      back.leaving('/settings/company_details');
      chat.set(open: false);
      router.go('/settings/company_details/defaults');
      expect(back.isOffered, isTrue);
    });

    test('closing the chat with nothing opened leaves none', () {
      chat.set(open: false);
      router.go('/invoices/A1');
      expect(back.isOffered, isFalse);
    });

    test('goes once the chat is open again, however that was done', () {
      leaveFor('/invoices/A1');
      chat.set(open: true);
      expect(back.isOffered, isFalse);
      chat.set(open: false);
      expect(back.isOffered, isFalse);
    });

    test('goes going back past what the chat opened', () {
      leaveFor('/invoices/A1');
      history.back();
      expect(router.path, '/dashboard');
      expect(back.isOffered, isFalse);
    });

    for (final (route, stays) in [
      ('/invoices/A1/edit', true),
      ('/invoices', true),
      ('/invoices/A2', true),
      ('/clients/c1', true),
      ('/payments/new?invoice_id=A1', true),
      ('/clients', false),
      ('/reports/invoice', false),
      ('/settings/company_details', false),
    ]) {
      test('${stays ? 'stays' : 'goes'} at $route', () {
        leaveFor('/invoices/A1');
        router.go(route);
        expect(back.isOffered, stays);
        // Gone for good, or still there.
        router.go('/invoices/A1');
        expect(back.isOffered, stays);
      });
    }

    test('goes after a few more places, however near', () {
      leaveFor('/invoices/A1');
      for (var i = 0; i < AssistantReturn.places; i++) {
        router.go('/clients/c$i');
        expect(back.isOffered, isTrue);
        // Going back is not going on.
        history.back();
        expect(back.isOffered, isTrue);
      }
      router.go('/clients/more');
      expect(back.isOffered, isFalse);
    });

    test('goes with the company', () {
      leaveFor('/invoices/A1');
      session.value = _session('co2');
      expect(back.isOffered, isFalse);
    });

    test('goes when the assistant is turned off, and stays gone', () {
      leaveFor('/invoices/A1');
      chat.set(to: AssistantEntry.consent);
      expect(back.isOffered, isFalse);
      chat.set(to: AssistantEntry.chat);
      expect(back.isOffered, isFalse);
    });
  });

  const phones = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  group('a phone', () {
    /// Every back a phone has.
    final backs = <String, Future<void> Function(WidgetTester, _App)>{
      'the system\'s': (tester, _) => _systemBack(tester),
      'the sidebar\'s': (tester, app) async {
        app.history.back();
        await tester.pumpAndSettle();
      },
      'the record\'s own': (tester, _) async {
        await tester.tap(find.byIcon(Icons.arrow_back).hitTestable());
        await tester.pumpAndSettle();
      },
    };

    for (final MapEntry(key: name, value: goBack) in backs.entries) {
      testWidgets(
        '$name back from a record brings the chat back, over where it '
        'was',
        variant: phones,
        (tester) async {
          final app = _App();
          await app.pump(tester);
          for (final id in ['A1', 'A2']) {
            await app.openInvoice(tester, id);
            expect(find.text('invoice $id'), findsOneWidget);
            await goBack(tester, app);
            expect(find.byType(AssistantPanel), findsOneWidget);
            expect(app.location, '/dashboard');
          }
          // Back from the chat is out of it.
          await _systemBack(tester);
          expect(find.byType(AssistantPanel), findsNothing);
          expect(app.location, '/dashboard');
          expect(app.chat.isOpen, isFalse);
          expect(_button, findsNothing);
        },
      );
    }

    testWidgets('a record the user opened goes up to its list, as ever', (
      tester,
    ) async {
      final app = _App();
      await app.pump(tester);
      await _systemBack(tester);
      app.router.go('/invoices/A1');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.arrow_back).hitTestable());
      await tester.pumpAndSettle();
      expect(app.location, '/invoices');
      expect(find.byType(AssistantPanel), findsNothing);
    }, variant: phones);

    testWidgets('the swipe back on an iPhone', (tester) async {
      final app = _App();
      await app.pump(tester);
      await app.openInvoice(tester);
      final gesture = await tester.startGesture(const Offset(5, 400));
      for (var i = 1; i <= 10; i++) {
        await gesture.moveBy(
          const Offset(30, 0),
          timeStamp: Duration(milliseconds: 16 * i),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up(timeStamp: const Duration(milliseconds: 176));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantPanel), findsOneWidget);
      expect(app.location, '/dashboard');
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

    testWidgets('unsaved changes are asked about first, and kept', (
      tester,
    ) async {
      final app = _App();
      await app.pump(tester);
      app.back.leaving('/invoices/new');
      app.router.routerDelegate.navigatorKey.currentState!.pop();
      app.router.go('/invoices/new');
      await tester.pumpAndSettle();
      var dirty = true;
      app.services.unsavedChangesGuard.register(
        isDirty: () => dirty,
        source: ValueNotifier(0),
        onDiscard: () => dirty = false,
      );
      for (final goBack in [
        _systemBack,
        (WidgetTester t) => backs.values.last(t, app),
      ]) {
        await goBack(tester);
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tapAt(const Offset(5, 5)); // away
        await tester.pumpAndSettle();
        expect(app.location, '/invoices/new');
        expect(find.byType(AssistantPanel), findsNothing);
      }
      await _systemBack(tester);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(app.location, '/dashboard');
      expect(find.byType(AssistantPanel), findsOneWidget);
    }, variant: phones);

    testWidgets('the button opens the chat over the record, once', (
      tester,
    ) async {
      final app = _App();
      await app.pump(tester);
      await app.openInvoice(tester);
      expect(_button, findsOneWidget);
      expect(_words, findsOneWidget);
      expect(
        tester.getSize(
          find.descendant(
            of: find.byType(AssistantReturnButton),
            matching: find.byType(Material),
          ),
        ),
        predicate<Size>((s) => s.height >= 44 && s.width >= 44),
      );
      await tester.tap(_button);
      await tester.pumpAndSettle();
      expect(find.byType(AssistantPanel), findsOneWidget);
      expect(app.location, '/invoices/A1');
      await _systemBack(tester);
      expect(find.byType(AssistantPanel), findsNothing);
      expect(find.text('invoice A1'), findsOneWidget);
      expect(_button, findsNothing);
      // And the record's back is its own again.
      await _systemBack(tester);
      expect(app.location, '/dashboard');
      expect(find.byType(AssistantPanel), findsNothing);
    }, variant: phones);

    testWidgets('the chat is where it was scrolled to', (tester) async {
      final app = _App();
      await app.pump(tester);
      final vm = app.chat.conversation;
      for (var i = 0; i < 12; i++) {
        unawaited(vm.send('question $i'));
        for (var n = 0; n < 50 && vm.isWorking; n++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      await tester.pumpAndSettle();
      final transcript = find.byWidgetPredicate(
        (w) => w is ListView && w.reverse,
      );
      await tester.drag(transcript, const Offset(0, 300));
      await tester.pumpAndSettle();
      double offset() => tester
          .state<ScrollableState>(
            find.descendant(of: transcript, matching: find.byType(Scrollable)),
          )
          .position
          .pixels;
      final at = offset();
      expect(at, greaterThan(100));
      expect(find.byTooltip('Jump to latest'), findsOneWidget);

      for (final goBack in [
        backs.values.first,
        (WidgetTester t, _App _) async {
          await t.tap(_button);
          await t.pumpAndSettle();
        },
      ]) {
        await app.openInvoice(tester);
        await goBack(tester, app);
        expect(offset(), at);
        expect(find.byTooltip('Jump to latest'), findsOneWidget);
      }
    }, variant: phones);

    testWidgets('it is its icon alone while the user reads on', (tester) async {
      final app = _App();
      await app.pump(tester);
      await app.openInvoice(tester);
      await tester.drag(find.text('invoice A1'), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(_button, findsOneWidget);
      expect(_words, findsNothing);
      await tester.dragFrom(const Offset(200, 400), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(_words, findsOneWidget);
    }, variant: phones);

    testWidgets('never over a sheet, the drawer or the keyboard', (
      tester,
    ) async {
      final app = _App();
      await app.pump(tester);
      await app.openInvoice(tester);

      await tester.tap(find.text('filters').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('a sheet'), findsOneWidget);
      expect(_button, findsNothing);
      await tester.tapAt(const Offset(200, 100));
      await tester.pumpAndSettle();
      expect(_button, findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(_button, findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(_button, findsOneWidget);

      app.router.go('/invoices');
      await tester.pumpAndSettle();
      expect(_button, findsOneWidget);
      final scaffold = tester.state<ScaffoldState>(
        find
            .ancestor(
              of: find.text('the invoices'),
              matching: find.byType(Scaffold),
            )
            .at(1),
      );
      scaffold.openDrawer();
      await tester.pumpAndSettle();
      expect(find.text('the drawer'), findsOneWidget);
      expect(_button, findsNothing);
      scaffold.closeDrawer();
      await tester.pumpAndSettle();
      expect(_button, findsOneWidget);
    }, variant: phones);

    testWidgets('a screen reader hears its name', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = _App();
      await app.pump(tester);
      await app.openInvoice(tester);
      expect(find.bySemanticsLabel('AI assistant'), findsOneWidget);
      semantics.dispose();
    }, variant: phones);
  });

  testWidgets('the sheet is one colour, under the status bar too', (
    tester,
  ) async {
    final app = _App(wide: true);
    await app.pump(tester);
    tester.view.padding = FakeViewPadding(
      top: 24 * tester.view.devicePixelRatio,
      bottom: 20 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetPadding);
    app.chat.open();
    await tester.pumpAndSettle();
    final frame = find.descendant(
      of: find.byType(AssistantPanelHost),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color ==
                InTheme.light.assistantPage &&
            (w.decoration as BoxDecoration).boxShadow != null,
      ),
    );
    expect(
      tester.getRect(frame),
      tester.getRect(find.byType(AssistantPanelHost)),
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('a laptop: the button opens the sheet again, and Back is only '
      'Back', (tester) async {
    final app = _App(wide: true);
    await app.pump(tester);
    await app.openInvoice(tester);
    expect(_words, findsOneWidget);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.byType(AssistantPanel), findsOneWidget);
    expect(app.location, '/invoices/A1');
    expect(_button, findsNothing);

    await app.openInvoice(tester, 'A2');
    app.history.back();
    await tester.pumpAndSettle();
    expect(app.location, '/invoices/A1');
    expect(find.byType(AssistantPanel), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  group('a swipe back to the chat leaves the records as they were', () {
    const iPhone = TargetPlatformVariant({TargetPlatform.iOS});

    testWidgets('the same one opens again', (tester) async {
      final app = _App();
      await app.pump(tester);
      await app.openInvoice(tester);
      await _swipe(tester);
      expect(find.byType(AssistantPanel), findsOneWidget);
      expect(app.location, '/dashboard');
      await app.openInvoice(tester);
      expect(find.text('the invoices').hitTestable(), findsNothing);
      expect(find.text('invoice A1').hitTestable(), findsOneWidget);
    }, variant: iPhone);

    testWidgets('the one it was over is there', (tester) async {
      final app = _App();
      await app.pump(tester);
      await _systemBack(tester);
      app.router.go('/invoices/B');
      await tester.pumpAndSettle();
      unawaited(
        AssistantPhonePage.open(
          app.router.routerDelegate.navigatorKey.currentContext!,
          app.chat,
        ),
      );
      await tester.pumpAndSettle();
      await app.openInvoice(tester);
      await _swipe(tester);
      expect(app.location, '/invoices/B');
      await _systemBack(tester);
      expect(find.byType(AssistantPanel), findsNothing);
      expect(find.text('invoice B').hitTestable(), findsOneWidget);
    }, variant: iPhone);
  });

  group('over an editor with unsaved changes', () {
    late bool dirty;
    Future<_App> editing(WidgetTester tester, {bool opened = false}) async {
      dirty = true;
      final app = _App();
      await app.pump(tester);
      if (opened) app.back.leaving('/invoices/new');
      await _systemBack(tester);
      app.router.go('/invoices/new');
      await tester.pumpAndSettle();
      app.services.unsavedChangesGuard.register(
        isDirty: () => dirty,
        source: ValueNotifier(0),
        onDiscard: () => dirty = false,
      );
      return app;
    }

    testWidgets('a record not gone to leaves the chat open, and no way back', (
      tester,
    ) async {
      final app = await editing(tester);
      unawaited(
        AssistantPhonePage.open(
          app.router.routerDelegate.navigatorKey.currentContext!,
          app.chat,
        ),
      );
      await tester.pumpAndSettle();
      tester
          .widget<AssistantPanel>(find.byType(AssistantPanel))
          .onOpenRecord('invoices', 'A1');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(AssistantPanel), findsOneWidget);
      expect(app.location, '/invoices/new');
      await _systemBack(tester);
      dirty = false;
      app.router.go('/invoices/saved');
      await tester.pumpAndSettle();
      expect(app.back.isOffered, isFalse);
    }, variant: phones);

    testWidgets('a mouse\'s back asks before the chat comes back', (
      tester,
    ) async {
      final app = await editing(tester, opened: true);
      expect(app.history.backReopens, isTrue);
      historyBack(tester.element(find.text('a new invoice')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog).hitTestable(), findsOneWidget);
      expect(find.byType(AssistantPanel), findsNothing);
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
  });

  group('once the history is full', () {
    late _Router router;
    late AssistantReturn back;
    late NavHistoryController history;
    setUp(() {
      router = _Router();
      final chat = _Assistant()..isOpen = true;
      history = NavHistoryController(
        changes: router,
        currentPath: () => router.path,
        navigate: router.go,
        session: ValueNotifier(_session()),
      );
      back = AssistantReturn(assistant: chat, history: history);
      for (var i = 0; i < 60; i++) {
        router.go('/invoices/x$i');
      }
      back.leaving('/invoices/A1');
      chat.set(open: false);
      router.go('/invoices/A1');
      expect(back.isOffered, isTrue);
    });
    tearDown(() {
      back.dispose();
      history.dispose();
    });

    test('another place is not what the chat opened', () {
      final opened = history.place;
      router.go('/clients/c1');
      expect(history.place, opened + 1);
      history.back();
      expect(history.place, opened);
      expect(back.isOffered, isTrue);
    });

    test('the way back still goes after a few places', () {
      for (var i = 0; i <= AssistantReturn.places; i++) {
        expect(back.isOffered, isTrue);
        router.go('/clients/c$i');
      }
      expect(back.isOffered, isFalse);
    });
  });
}
