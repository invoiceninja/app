import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import '../../../_localization_helper.dart';
import 'guide_shot_test_support.dart';

/// `switchCompany` the way the capture tool calls it: it goes through the
/// switcher's guards, and never waits on one of their questions — the
/// E-Invoicing shot left EN16931 unsaved, and the switch home hung on the
/// Discard dialog until the tool timed out (December 2026).
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() => GuideShotFlags.debugEnabled = false);

  Future<_Services> pump(WidgetTester tester, {int pending = 0}) async {
    final services = _Services(pending: pending);
    final navigatorKey = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: navigatorKey,
      initialLocation: '/settings/e_invoice',
      routes: [
        GoRoute(
          path: '/settings/e_invoice',
          builder: (_, _) => const Text('e-invoicing'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.lightSand),
          routerConfig: router,
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    GuideShotHooks.bind(
      router: router,
      services: services,
      contextOf: () => navigatorKey.currentContext,
    );
    return services;
  }

  testWidgets('an unsaved change answers at once, with no dialog left up', (
    tester,
  ) async {
    final services = await pump(tester);
    final edit = ValueNotifier<bool>(true);
    services.unsavedChangesGuard.register(
      isDirty: () => edit.value,
      source: edit,
      onDiscard: () => edit.value = false,
    );

    final result = await drive<Object?>(
      tester,
      GuideShotHooks.run('switchCompany', {'name': 'Home Co'}),
    );
    await tester.pumpAndSettle();
    expect((result! as Map)['ok'], isFalse);
    expect((result as Map)['why'], contains('unsaved changes'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(edit.value, isTrue, reason: 'nothing is discarded unasked');
    expect(services.auth.switches, isEmpty);
  });

  testWidgets('discard=true drops the change, as Discard does, and switches', (
    tester,
  ) async {
    final services = await pump(tester);
    final edit = ValueNotifier<bool>(true);
    services.unsavedChangesGuard.register(
      isDirty: () => edit.value,
      source: edit,
      onDiscard: () => edit.value = false,
    );

    final result = await drive<Object?>(
      tester,
      GuideShotHooks.run('switchCompany', {
        'name': 'Home Co',
        'discard': 'true',
      }),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true, 'companyId': 'home'});
    expect(edit.value, isFalse);
    expect(services.auth.switches, ['home']);
  });

  testWidgets('a guard dialog is dismissed and named, and nothing switches', (
    tester,
  ) async {
    final services = await pump(tester, pending: 2);

    final result = await drive<Object?>(
      tester,
      GuideShotHooks.run('switchCompany', {'id': 'home'}),
    );
    await tester.pumpAndSettle();
    expect((result! as Map)['ok'], isFalse);
    expect((result as Map)['why'], contains('Unsynced changes'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(services.auth.switches, isEmpty);
  });
}

class _Auth implements AuthRepository {
  final switches = <String>[];

  final _session = ValueNotifier<AuthSession?>(
    AuthSession(
      baseUrl: 'https://example.test',
      isHosted: false,
      accountId: 'acct',
      companies: const [
        AuthCompany(
          id: 'oak',
          name: 'Oakridge Europe BV',
          displayName: 'Oakridge Europe BV',
          permissions: '',
          isAdmin: true,
          isOwner: true,
        ),
        AuthCompany(
          id: 'home',
          name: 'Home Co',
          displayName: 'Home Co',
          permissions: '',
          isAdmin: true,
          isOwner: true,
        ),
      ],
      currentCompanyId: 'oak',
      userId: 'u',
    ),
  );

  @override
  ValueListenable<AuthSession?> get session => _session;

  @override
  Future<SwitchCompanyResult> switchCompany(String companyId) async {
    switches.add(companyId);
    return SwitchCompanyResult.ok;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}

class _Sync implements SyncRepository {
  _Sync(this.pending);
  final int pending;

  @override
  Future<int> pendingCountFor(String companyId) async => pending;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}

class _Services implements Services {
  _Services({required int pending}) : sync = _Sync(pending);

  @override
  final _Auth auth = _Auth();

  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();

  @override
  final _Sync sync;

  @override
  final ConnectivityWatcher connectivity = ConnectivityWatcher.fixed(
    online: false,
  );

  @override
  final EntityRegistry entityRegistry = EntityRegistry(const {});

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
