import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/utils/history_back.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_routes.dart';
import 'package:admin/ui/features/shell/widgets/nav_history_buttons.dart';

import '../../../_localization_helper.dart';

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
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

/// A page that can't be left (an import sending its files): the history
/// arrows, a mouse's back and a plain `go()` are all refused, and the
/// history's cursor stays where it was.
void main() {
  late ValueNotifier<AuthSession?> session;
  late _Services services;
  late GoRouter router;
  late NavHistoryController history;
  late ValueNotifier<bool> sending;

  String location() => router.routerDelegate.currentConfiguration.uri.path;

  Future<BuildContext> start(WidgetTester tester) async {
    session = ValueNotifier(
      const AuthSession(
        baseUrl: 'https://in.example.com',
        isHosted: false,
        accountId: 'acct',
        currentCompanyId: 'co',
        userId: 'u',
        plan: '',
        planExpires: '',
        hostedClientCount: 5,
        hostedCompanyCount: 10,
        companies: [],
      ),
    );
    services = _Services(session);
    sending = ValueNotifier(false);
    services.unsavedChangesGuard.register(
      isDirty: () => sending.value,
      source: sending,
      blockedMessage: (_) => 'Sending.',
    );
    router = GoRouter(
      initialLocation: '/one',
      routes: [
        GoRoute(path: '/one', builder: (_, _) => const Text('one')),
        GoRoute(
          path: '/switch',
          onExit: confirmLeaveSwitchImport,
          builder: (_, _) => const Text('switch'),
        ),
      ],
    );
    history =
        NavHistoryController(
            changes: router.routerDelegate,
            currentPath: location,
            navigate: router.go,
            session: session,
          )
          ..refuses = () => services.unsavedChangesGuard.refuseToLeave(
            router.routerDelegate.navigatorKey.currentContext,
          );
    addTearDown(() {
      history.dispose();
      router.dispose();
    });
    // Shown once the router has its first location, which it reports while
    // building.
    final arrows = ValueNotifier(false);
    addTearDown(arrows.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<NavHistoryController>.value(value: history),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          routerConfig: router,
          // Above the Navigator, as the title bar's arrows are.
          builder: (_, child) => Column(
            children: [
              ValueListenableBuilder(
                valueListenable: arrows,
                builder: (_, shown, _) => shown
                    ? const NavHistoryButtons(tooltips: false)
                    : const SizedBox.shrink(),
              ),
              Expanded(child: child!),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    arrows.value = true;
    router.go('/switch');
    await tester.pumpAndSettle();
    expect(location(), '/switch');
    expect(history.canGoBack, isTrue);
    sending.value = true;
    return tester.element(find.text('switch'));
  }

  Future<void> refused(WidgetTester tester) async {
    await tester.pumpAndSettle();
    expect(find.text('Sending.'), findsOneWidget);
    await tester.tap(find.byType(PrimaryDialogAction));
    await tester.pumpAndSettle();
    expect(location(), '/switch');
    expect(find.text('switch'), findsOneWidget);
  }

  testWidgets('the back arrow, then a mouse back: refused, the history kept', (
    tester,
  ) async {
    final page = await start(tester);
    unawaited(historyBackGuarded(page));
    await refused(tester);
    historyBack(page);
    await refused(tester);
    // Above the dialog's barrier, so pressed twice: one dialog.
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_back));
    await refused(tester);
    expect(find.text('Sending.'), findsNothing);
    expect(history.canGoBack, isTrue);
    expect(history.canGoForward, isFalse);

    sending.value = false;
    historyBack(page);
    await tester.pumpAndSettle();
    expect(location(), '/one');
  });

  test('main.dart wires the refusal to the history it builds', () {
    expect(
      File('lib/main.dart').readAsStringSync().replaceAll(RegExp(r'\s+'), ''),
      contains(
        '_navHistory.refuses=()=>widget.services.unsavedChangesGuard'
        '.refuseToLeave(',
      ),
    );
  });

  testWidgets('forward is refused too', (tester) async {
    await start(tester);
    sending.value = false;
    router.go('/one');
    await tester.pumpAndSettle();
    history.back();
    await tester.pumpAndSettle();
    expect(location(), '/switch');
    sending.value = true;
    await tester.tap(find.byIcon(Icons.arrow_forward));
    await refused(tester);
    expect(history.canGoForward, isTrue);
    sending.value = false;
    history.forward();
    await tester.pumpAndSettle();
    expect(location(), '/one');
  });

  testWidgets('a go() that asked nobody is refused by the route', (
    tester,
  ) async {
    await start(tester);
    router.go('/one');
    await refused(tester);
  });

  testWidgets('a session that ended leaves at once', (tester) async {
    await start(tester);
    session.value = null;
    router.go('/one');
    await tester.pumpAndSettle();
    expect(find.text('Sending.'), findsNothing);
    expect(location(), '/one');
  });
}
