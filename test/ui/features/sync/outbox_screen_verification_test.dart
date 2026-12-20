import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/confirm_actions_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_dispatcher.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/sync/views/outbox_screen.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';

import '../../../_localization_helper.dart';
import '../../../_support/device_prefs_test_support.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueListenable<AuthSession?> _session;
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeSync implements SyncRepository {
  _FakeSync(this.db);

  @override
  final AppDatabase db;
  final List<int> rechecked = [];
  final List<int> resent = [];

  @override
  Future<void> recheck(OutboxRow row) async => rechecked.add(row.id);

  @override
  Future<bool> resendUnconfirmed(int id) async {
    resent.add(id);
    return db.outboxDao.resendUnconfirmed(id: id, now: 0);
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _NoopDispatcher implements SyncDispatcher {
  @override
  Future<void> dispatch({
    required OutboxRow row,
    required MutationKind kind,
  }) async {}

  @override
  Future<void> deleteLocalRecord({
    required String companyId,
    required String id,
  }) async {}

  @override
  Future<void> clearLocalDirty({
    required String companyId,
    required String id,
  }) async {}
}

class _FakeServices implements Services {
  _FakeServices({required this.auth, required this.db, required this.sync})
    : confirmActions = ConfirmActionsController(
        prefs: prefsWith({DevicePrefKeys.confirmActions: false}),
      );

  @override
  final AuthRepository auth;
  @override
  final AppDatabase db;
  @override
  final SyncRepository sync;
  @override
  final ConfirmActionsController confirmActions;

  @override
  final EntityRegistry entityRegistry = EntityRegistry({
    EntityType.client: EntityHandlers(
      type: EntityType.client,
      wireName: 'client',
      apiPath: '/api/v1/clients',
      routePath: '/clients',
      icon: Icons.people,
      dispatcher: _NoopDispatcher(),
    ),
  });

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// A new hosted account's email is refused until the account is verified
/// (`SendEmailRequest`). Its Outbox row says what the server wants and offers
/// the action that does it, in place of "The given data was invalid.", and
/// the row itself stays failed until the user retries or discards it.
void main() {
  late AppDatabase db;
  late ToastController toasts;
  late ValueNotifier<AuthSession?> session;
  late _FakeSync sync;

  AuthSession hosted({bool? emailVerified, bool? smsVerified}) => AuthSession(
    baseUrl: 'https://invoicing.co',
    isHosted: true,
    accountId: 'acct',
    companies: const [
      AuthCompany(
        id: 'co',
        name: 'Test',
        displayName: 'Test',
        permissions: '',
        isAdmin: true,
        isOwner: true,
      ),
    ],
    currentCompanyId: 'co',
    userEmailVerified: emailVerified,
    accountSmsVerified: smsVerified,
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    toasts = ToastController();
    session = ValueNotifier<AuthSession?>(
      hosted(emailVerified: true, smsVerified: false),
    );
    sync = _FakeSync(db);
  });

  tearDown(() async {
    session.dispose();
    toasts.dispose();
    await db.close();
  });

  Future<int> seedRefused({
    String message = 'The given data was invalid.',
    Map<String, List<String>> fieldErrors = const {
      'error': ['Please verify your account to send emails.'],
    },
  }) => db.outboxDao.enqueue(
    OutboxCompanion.insert(
      companyId: 'co',
      entityType: 'client',
      entityId: 'c1',
      mutationKind: 'email_entity',
      payload: jsonEncode({'id': 'c1', 'template': 'invoice'}),
      idempotencyKey: 'k-email',
      nextAttemptAt: 0,
      createdAt: 0,
      state: const Value('dead'),
      lastError: Value(message),
      lastStatusCode: const Value(422),
      fieldErrorsJson: Value(jsonEncode(fieldErrors)),
    ),
  );

  Widget host() => MultiProvider(
    providers: [
      Provider<Services>.value(
        value: _FakeServices(auth: _FakeAuth(session), db: db, sync: sync),
      ),
      ChangeNotifierProvider<ToastController>.value(value: toasts),
    ],
    child: MaterialApp.router(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      routerConfig: GoRouter(
        initialLocation: '/sync/outbox',
        routes: [
          GoRoute(
            path: '/sync/outbox',
            builder: (_, _) => const OutboxScreen(),
          ),
        ],
      ),
    ),
  );

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 10));
  }

  testWidgets('a send refused until the phone is verified offers Verify Phone '
      'Number, which opens the dialog', (tester) async {
    await seedRefused();
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(
      find.text('Please verify your phone number to send emails'),
      findsOneWidget,
    );
    expect(find.text('The given data was invalid.'), findsNothing);
    expect(
      find.textContaining(
        'Please verify your account to send emails',
        findRichText: true,
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('outbox-verify-phone')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('verify-phone-number')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Verified (here or on the web): the row says it can go again.
    session.value = hosted(emailVerified: true, smsVerified: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outbox-verify-phone')), findsNothing);
    expect(find.text('Verified. Retry to send it now.'), findsOneWidget);
    expect(
      (await db.select(db.outbox).get()).single.state,
      'dead',
      reason: 'nothing re-sends it on its own (docs/sync.md)',
    );
    await teardownTree(tester);
  });

  testWidgets('a meeting\'s task the server refused as a duplicate reads '
      'Already logged, with the note in place of the error and no Retry', (
    tester,
  ) async {
    await db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: 'task',
        entityId: 'tmp_1',
        mutationKind: 'create',
        payload: jsonEncode({'description': 'Acme kickoff'}),
        idempotencyKey: 'k-task',
        nextAttemptAt: 0,
        createdAt: 0,
        state: const Value('dead'),
        lastError: const Value('The given data was invalid.'),
        lastStatusCode: const Value(422),
        fieldErrorsJson: Value(
          jsonEncode({
            'meta.calendar_event_id': [
              'A task already exists for this calendar event.',
            ],
          }),
        ),
      ),
    );
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.text('Already logged'), findsOneWidget);
    expect(find.text('Sync failed'), findsNothing);
    expect(find.textContaining('already logged on a task'), findsOneWidget);
    expect(find.text('The given data was invalid.'), findsNothing);
    await tester.tap(find.byIcon(Icons.more_vert).first);
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Discard'), findsWidgets);
    await teardownTree(tester);
  });

  testWidgets('a send refused until the email is confirmed offers Resend '
      'Email', (tester) async {
    session.value = hosted(emailVerified: false, smsVerified: false);
    await seedRefused(
      fieldErrors: const {
        'error': [
          'Please visit the link in the account confirmation email to verify '
              'your email address.',
          'Please verify your account to send emails.',
        ],
      },
    );
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Please visit the link in the account confirmation email to verify '
        'your email address.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('outbox-verify-email')), findsOneWidget);
    expect(find.text('Resend Email'), findsOneWidget);
    await teardownTree(tester);
  });

  testWidgets('any other refusal reads as it did', (tester) async {
    session.value = hosted(emailVerified: true, smsVerified: true);
    await seedRefused(
      fieldErrors: const {
        'error': ['Account email quota exceeded.'],
      },
    );
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(find.text('The given data was invalid.'), findsOneWidget);
    expect(
      find.textContaining('Account email quota exceeded.', findRichText: true),
      findsOne,
    );
    expect(find.byKey(const ValueKey('outbox-verify-phone')), findsNothing);
    await teardownTree(tester);
  });
}
