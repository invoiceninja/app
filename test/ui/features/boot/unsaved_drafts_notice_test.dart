import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/boot/unsaved_drafts_notice.dart';

import '../../../_localization_helper.dart';

AuthSession _session(String companyId) => AuthSession(
  baseUrl: 'https://example.test',
  isHosted: false,
  accountId: 'acct',
  companies: const [],
  currentCompanyId: companyId,
  userId: 'u',
);

/// docs/unsaved-edit-drafts.md — the shell names the drafts nobody closed
/// once per company per launch, never over the lock, and leaves a draft to
/// the editor that is already open on it.
void main() {
  late AppDatabase db;
  late EditDraftRepository repo;
  late ToastController toasts;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = EditDraftRepository(db, launchId: 'now');
    toasts = ToastController();
  });
  tearDown(() async {
    toasts.clearAll();
    await db.close();
  });

  Future<int> orphan({
    String recordId = '',
    String label = 'Invoice 0042',
  }) async => (await repo.write(
    id: null,
    owner: 'earlier:0',
    generation: repo.dataGeneration,
    companyId: 'co',
    userId: 'u',
    entityType: 'invoice',
    recordId: recordId,
    route: '/invoices',
    baseJson: null,
    draftJson: '{}',
    label: label,
  ))!;

  Future<GoRouter> pump(
    WidgetTester tester, {
    required ValueNotifier<AuthSession?> session,
    required ValueNotifier<bool> hold,
  }) async {
    late final GoRouter router;
    router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (context, _) => UnsavedDraftsNotice(
            drafts: repo,
            session: session,
            holdWhile: hold,
            toasts: toasts,
            resolveTempId: (_) async => null,
            settle: Duration.zero,
          ),
        ),
        GoRoute(
          path: '/invoices/:id/edit',
          builder: (_, state) => Text('editor ${state.pathParameters['id']}'),
        ),
        GoRoute(path: '/invoices/new', builder: (_, _) => const Text('new')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('names the newest draft once, with Restore going to its editor', (
    tester,
  ) async {
    await orphan(label: 'Invoice 0041');
    await orphan(recordId: 'i42', label: 'Invoice 0042');
    final session = ValueNotifier<AuthSession?>(_session('co'));
    final router = await pump(
      tester,
      session: session,
      hold: ValueNotifier(false),
    );

    final toast = toasts.toasts.single;
    expect(toast.message, 'Unsaved changes were recovered');
    expect(toast.detail, 'Invoice 0042 and 1 more');
    expect(toast.untilDismissed, isTrue, reason: 'unasked, so it waits');

    // Once per launch: the same company again says nothing more.
    toasts.clearAll();
    session.value = _session('co');
    await tester.pumpAndSettle();
    expect(toasts.toasts, isEmpty);

    toast.action!.onPressed();
    await tester.pumpAndSettle();
    expect(
      router.routerDelegate.currentConfiguration.uri.toString(),
      '/invoices/i42/edit',
    );
  });

  testWidgets('waits out the lock', (tester) async {
    await orphan();
    final hold = ValueNotifier(true);
    await pump(
      tester,
      session: ValueNotifier<AuthSession?>(_session('co')),
      hold: hold,
    );
    expect(toasts.toasts, isEmpty);
    hold.value = false;
    await tester.pumpAndSettle();
    expect(toasts.toasts, hasLength(1));
  });

  testWidgets('says nothing of a draft an open editor offers itself', (
    tester,
  ) async {
    await orphan(recordId: 'i42');
    repo.openEditor(companyId: 'co', entityType: 'invoice', recordId: 'i42');
    await pump(
      tester,
      session: ValueNotifier<AuthSession?>(_session('co')),
      hold: ValueNotifier(false),
    );
    expect(toasts.toasts, isEmpty);
  });

  // The guide's phone run, 2026-12: a new client's recovered draft was named
  // over another client's editor, Email Settings and Group Localization —
  // the toast stayed up on every screen the user went on to. Mounted above
  // the router, as `main.dart` does.
  testWidgets('goes when the user moves to another screen, not before', (
    tester,
  ) async {
    await orphan(label: 'Client Maple Street Bakery');
    final navigatorKey = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: navigatorKey,
      initialLocation: '/dashboard',
      routes: [
        GoRoute(path: '/dashboard', builder: (_, _) => const Text('home')),
        GoRoute(
          path: '/clients/:id/edit',
          builder: (_, state) => Text('editor ${state.pathParameters['id']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    final session = ValueNotifier<AuthSession?>(_session('co'));
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
        builder: (context, child) => Stack(
          children: [
            ?child,
            UnsavedDraftsNotice(
              drafts: repo,
              session: session,
              holdWhile: ValueNotifier(false),
              toasts: toasts,
              resolveTempId: (_) async => null,
              contextOf: () => navigatorKey.currentContext,
              settle: Duration.zero,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(toasts.toasts.single.detail, 'Client Maple Street Bakery');

    // The same screen with another query is still where it was shown.
    router.go('/dashboard?tab=1');
    await tester.pumpAndSettle();
    expect(toasts.toasts, hasLength(1));

    router.go('/clients/pine/edit');
    await tester.pumpAndSettle();
    expect(
      toasts.toasts,
      isEmpty,
      reason: 'another editor does not hold the draft the toast names',
    );
  });
}
