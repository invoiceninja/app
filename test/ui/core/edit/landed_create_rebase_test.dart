import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/after_saving_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/print_after_saving_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/sync_event.dart';
import 'package:admin/ui/core/edit/carry_edit_entities.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';
import '../../../_support/device_prefs_test_support.dart';

/// invoiceninja/app#246: a new invoice saved with After Saving = Edit Record
/// opens in its editor under its `tmp_` id. When its create lands while the
/// user is still in the form (a field focused, or an edit typed), the editor
/// cannot move to the real id yet — and it kept the copy it opened on: no
/// number, and blank where the server filled the terms in. The next Save sent
/// that copy back (an update keeps what it is sent, so the terms were wiped),
/// and a PDF from the form asked for the `tmp_` id. From the landing on, the
/// form stands on the server's copy, carrying only what the user changed
/// (docs/after-saving.md).
class _FakeAuth implements AuthRepository {
  @override
  final ValueListenable<AuthSession?> session = ValueNotifier<AuthSession?>(
    const AuthSession(
      baseUrl: 'https://example.test',
      isHosted: false,
      accountId: 'acct',
      companies: [],
      currentCompanyId: 'co',
    ),
  );

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

final _landed = StreamController<LandedMutation>.broadcast();
final _events = StreamController<SyncEvent>.broadcast();

class _FakeSync implements SyncRepository {
  @override
  Stream<LandedMutation> get landed => _landed.stream;

  @override
  Stream<SyncEvent> get events => _events.stream;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.db);

  @override
  final AppDatabase db;
  @override
  final SyncRepository sync = _FakeSync();
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  Formatter? formatterIfReady(String companyId) => null;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// Records each draft it is asked to save.
class _Vm extends GenericEditViewModel<Invoice> {
  _Vm(Invoice existing)
    : super(initialDraft: existing, original: existing, companyId: 'co');

  final sent = <Invoice>[];

  void setPoNumber(String v) => updateDraft(draft.copyWith(poNumber: v));

  @override
  Future<SaveResult<Invoice>> performSave() async {
    sent.add(draft);
    return SaveResult(entity: draft, outboxRowId: 0);
  }
}

const _tmpId = 'tmp_00000000-0000-4000-8000-0000000000aa';

/// What the device wrote when the user saved the new invoice: the form's
/// draft, under its temp id — no number yet, and the terms left blank (the
/// create form showed the company's default in their place).
final _local = emptyInvoice().copyWith(
  id: _tmpId,
  clientId: 'c1',
  projectId: 'p1',
);

/// What the server made of it: a number, and the default terms filled in.
final _server = _local.copyWith(
  id: 'i9',
  number: '0042',
  terms: 'Payment due in 30 days',
);

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  late List<_Vm> built;
  late List<String> dispatched;

  /// What the editor reads for the record: the local copy, then — once the
  /// create landed — the server's.
  late Invoice stored;

  Future<GoRouter> pump(WidgetTester tester) async {
    built = [];
    dispatched = [];
    stored = _local;
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Widget scaffold(String id) =>
        EntityEditScreenScaffold<Invoice, GenericEditViewModel<Invoice>>(
          existingId: id,
          entityTypeName: 'invoice',
          basePath: '/invoices',
          fetchExisting: (_, _, _, _) async => stored,
          buildVm: (_, _, _, existing) {
            final vm = _Vm(existing!);
            built.add(vm);
            return vm;
          },
          titleBuilder: (_, _) => 'Invoice',
          titleWhileLoading: (_) => 'Invoice',
          bodyBuilder: (_, vm) => Column(
            children: [
              const TextField(key: ValueKey('field')),
              Text('id ${vm.draft.id}'),
            ],
          ),
          resetToEmpty: (_) {},
          entityIdOf: (i) => i.id,
          carryEdit: carryInvoiceEdit,
          saveParamFor: (_) => null,
          onAfterSaveAction: (_, saved, action) async =>
              dispatched.add('$action:${saved.id}'),
          actionsBuilder: (_, _, onTap, saveButton) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              saveButton,
              TextButton(
                onPressed: () => onTap('pdf'),
                child: const Text('PDF'),
              ),
            ],
          ),
        );
    final router = GoRouter(
      initialLocation: '/invoices/$_tmpId/edit',
      routes: [
        GoRoute(
          path: '/invoices',
          builder: (_, _) => const Text('invoices'),
          routes: [
            // In a navigator of its own, as the app's shell has: a dialog
            // opens over the app, in the one around it.
            ShellRoute(
              builder: (_, _, child) => child,
              routes: [
                GoRoute(
                  path: ':id/edit',
                  builder: (_, state) => KeyedSubtree(
                    key: ValueKey('edit:${state.pathParameters['id']}'),
                    child: scaffold(state.pathParameters['id']!),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    final afterSaving = AfterSavingController(
      prefs: prefsWith({DevicePrefKeys.afterSaving: true}),
    );
    addTearDown(afterSaving.dispose);
    final printAfter = PrintAfterSavingController(
      prefs: prefsWith({DevicePrefKeys.printAfterSaving: false}),
    );
    addTearDown(printAfter.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: _FakeServices(db)),
          ChangeNotifierProvider<AfterSavingController>.value(
            value: afterSaving,
          ),
          ChangeNotifierProvider<PrintAfterSavingController>.value(
            value: printAfter,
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
    await tester.pumpAndSettle();
    return router;
  }

  String pathOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.uri.path;

  /// The create lands: the server's copy is stored under the real id.
  Future<void> land(WidgetTester tester) async {
    stored = _server;
    await db.idRemapDao.remember(
      entityType: 'invoice',
      tempId: _tmpId,
      realId: 'i9',
      now: 0,
    );
    _landed.add(
      LandedMutation(
        entityType: 'invoice',
        mutationKind: 'create',
        rowCreatedAt: DateTime.utc(2026),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// With the tree taken down while its timers can still run (the strip over
  /// an unsynced record watches the database).
  void testScreen(String description, WidgetTesterCallback body) =>
      testWidgets(description, (tester) async {
        await body(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      });

  testScreen('an edit typed while the create was out is saved over the '
      "server's copy, keeping the terms it filled in", (tester) async {
    final router = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();
    built.single.setPoNumber('PO-7');
    await tester.pump();

    await land(tester);
    // The user is still in the form: it does not move under their hands.
    expect(pathOf(router), '/invoices/$_tmpId/edit');

    await tester.tap(find.byKey(const ValueKey('entity_edit_save')));
    await tester.pumpAndSettle();

    final sent = built.first.sent.single;
    expect(sent.id, 'i9', reason: 'the record the server made');
    expect(sent.poNumber, 'PO-7', reason: "the user's edit");
    expect(
      sent.terms,
      'Payment due in 30 days',
      reason: 'blank in the copy the form opened on, filled in by the server',
    );
    expect(sent.number, '0042');
  });

  testScreen('a PDF from a form whose create landed is of the real record', (
    tester,
  ) async {
    final router = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();

    await land(tester);
    expect(pathOf(router), '/invoices/$_tmpId/edit');
    expect(built.single.isDirty, isFalse);

    await tester.tap(find.text('PDF'));
    await tester.pumpAndSettle();
    expect(dispatched, ['pdf:i9']);
  });

  testScreen('once focus leaves, a form with an edit still stands on the '
      "server's copy, dirty with the edit", (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();
    built.single.setPoNumber('PO-7');
    await tester.pump();

    await land(tester);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    final vm = built.last;
    expect(vm.isDirty, isTrue, reason: 'the edit is not saved yet');
    expect(vm.draft.id, 'i9');
    expect(vm.draft.poNumber, 'PO-7');
    expect(vm.draft.terms, 'Payment due in 30 days');
    expect(vm.original?.id, 'i9');
  });

  for (final (where, root) in [
    ('over the app', true),
    ('over its pane', false),
  ]) {
    testScreen('a dialog open over the form keeps the form until its answer is '
        'in (Sentry FLUTTER-ADMIN-2S), $where', (tester) async {
      final router = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('field')));
      await tester.pump();
      await land(tester);

      // Opening it takes the focus from the form.
      final vm = built.single;
      final context = tester.element(find.byKey(const ValueKey('field')));
      unawaited(
        showDialog<String>(
          context: context,
          useRootNavigator: root,
          builder: (_) => const AlertDialog(content: Text('calendar')),
        ).then((answer) async {
          // Worked on first, as Add Items reads the tasks' dates.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          vm.setPoNumber(answer!);
        }),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(pathOf(router), '/invoices/$_tmpId/edit');
      expect(built, hasLength(1));

      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context, rootNavigator: root).pop('PO-7');
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(built.last.draft.poNumber, 'PO-7');
      expect(built.last.draft.id, 'i9');
    });

    testScreen('a dialog closed with no answer lets the form move, $where', (
      tester,
    ) async {
      final router = await pump(tester);
      final context = tester.element(find.byKey(const ValueKey('field')));
      unawaited(
        showDialog<void>(
          context: context,
          useRootNavigator: root,
          builder: (_) => const AlertDialog(content: Text('calendar')),
        ),
      );
      await tester.pumpAndSettle();
      await land(tester);
      expect(pathOf(router), '/invoices/$_tmpId/edit');

      Navigator.of(context, rootNavigator: root).pop();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      // The focus is back in the form, so it waits as it would have before.
      expect(pathOf(router), '/invoices/$_tmpId/edit');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(pathOf(router), '/invoices/i9/edit');
    });
  }
}
