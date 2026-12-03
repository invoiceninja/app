import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/confirm_actions_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/ui/core/edit/carry_edit.dart';
import 'package:admin/ui/core/edit/edit_draft_codec.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

import '../../../_localization_helper.dart';
import '../../../_support/device_prefs_test_support.dart';

class _FakeAuth implements AuthRepository {
  @override
  final ValueListenable<AuthSession?> session = ValueNotifier<AuthSession?>(
    const AuthSession(
      baseUrl: 'https://example.test',
      isHosted: false,
      accountId: 'acct',
      companies: [],
      currentCompanyId: 'co',
      userId: 'u',
    ),
  );

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.db) : editDrafts = EditDraftRepository(db);

  @override
  final AppDatabase db;
  @override
  final EditDraftRepository editDrafts;
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  final ToastController toasts = ToastController();
  @override
  final ConfirmActionsController confirmActions = ConfirmActionsController(
    prefs: prefsWith({DevicePrefKeys.confirmActions: false}),
  );

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// A client's name as the whole record: a new record's form when
/// [original] is null.
class _Vm extends GenericEditViewModel<String> {
  _Vm({super.original}) : super(initialDraft: original ?? '');

  void type(String value) => updateDraft(value);

  @override
  bool draftIsNonEmpty() => draft.isNotEmpty;

  @override
  Future<SaveResult<String>> performSave() async =>
      SaveResult(entity: draft, outboxRowId: 1);
}

final _codec = EditDraftCodec<String>(
  toJson: (s) => {'name': s},
  fromJson: (json) => json['name'] as String,
);

/// What `carryChangedFields` does for a one-field record: the draft's value
/// when the user changed it, else the stored one.
CarriedEdit<String> _carry(String sent, String edited, String stored) =>
    CarriedEdit(edited == sent ? stored : edited);

/// docs/unsaved-edit-drafts.md — the editor keeps its unsaved changes on the
/// device, offers back the ones nobody closed, and a restore only fills the
/// form.
void main() {
  late AppDatabase db;
  late _FakeServices services;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    services = _FakeServices(db);
  });
  tearDown(() async => db.close());

  Future<int> orphan({
    String recordId = '',
    String draft = 'Scope of work',
    String? base,
    String userId = 'u',
  }) async => (await services.editDrafts.write(
    id: null,
    owner: 'earlier-launch:0',
    generation: db.dataGeneration,
    companyId: 'co',
    userId: userId,
    entityType: 'client',
    recordId: recordId,
    route: '/clients',
    baseJson: base == null ? null : jsonEncode({'name': base}),
    draftJson: jsonEncode({'name': draft}),
    label: 'Client',
  ))!;

  Future<void> pump(
    WidgetTester tester,
    _Vm vm, {
    String? existingId,
    String stored = 'x',
  }) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Widget scaffold(String? id) => EntityEditScreenScaffold<String, _Vm>(
      existingId: id,
      entityTypeName: 'client',
      basePath: '/clients',
      fetchExisting: (_, _, _, _) async => stored,
      buildVm: (_, _, _, _) => vm,
      titleBuilder: (_, _) => 'Client',
      titleWhileLoading: (_) => 'Client',
      bodyBuilder: (_, vm) => Text('form: ${vm.draft}'),
      resetToEmpty: (vm) => vm.reset(emptyDraft: ''),
      onSaved: (_, _, _) {},
      carryEdit: _carry,
      draftCodec: _codec,
      entityIdOf: (_) => existingId ?? '',
    );
    final router = GoRouter(
      initialLocation: existingId == null
          ? '/clients/new'
          : '/clients/$existingId/edit',
      routes: [
        GoRoute(path: '/clients/new', builder: (_, _) => scaffold(null)),
        GoRoute(
          path: '/clients/:id/edit',
          builder: (_, state) => scaffold(state.pathParameters['id']),
        ),
      ],
    );
    addTearDown(router.dispose);
    // The toasts a restore or a save raises time out on their own.
    addTearDown(services.toasts.clearAll);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<List<EditDraftRow>> rows() => db.select(db.editDrafts).get();

  final banner = find.byKey(const ValueKey('recovered-draft-banner'));

  testWidgets('a new record\'s draft nobody closed is offered, and Restore '
      'puts it in the form unsaved', (tester) async {
    final id = await orphan();
    final vm = _Vm();
    await pump(tester, vm);

    expect(banner, findsOneWidget);
    expect(find.text('form: '), findsOneWidget, reason: 'never on its own');
    expect(
      find.text('Unsaved changes from an earlier session were recovered.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('recovered-draft-restore')));
    await tester.pumpAndSettle();

    expect(find.text('form: Scope of work'), findsOneWidget);
    expect(vm.isDirty, isTrue, reason: 'restored, not saved');
    expect(banner, findsNothing);
    // The editor took the row over: it is no longer a draft nobody closed,
    // and the next change is written into it.
    final row = (await rows()).single;
    expect(row.id, id);
    expect(services.editDrafts.liveOwners, contains(row.owner));
  });

  testWidgets('Discard deletes the draft and leaves the form as it was', (
    tester,
  ) async {
    await orphan();
    final vm = _Vm();
    await pump(tester, vm);

    await tester.tap(find.byKey(const ValueKey('recovered-draft-discard')));
    await tester.pumpAndSettle();

    expect(banner, findsNothing);
    expect(find.text('form: '), findsOneWidget);
    expect(await rows(), isEmpty);
  });

  testWidgets('an existing record\'s draft is laid over the record as stored '
      'now, and says the record changed since', (tester) async {
    await orphan(recordId: 'c1', base: 'Acme', draft: 'Acme Ltd');
    final vm = _Vm(original: 'Acme Inc');
    await pump(tester, vm, existingId: 'c1', stored: 'Acme Inc');

    expect(banner, findsOneWidget);
    expect(
      find.textContaining('This record has changed since.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('recovered-draft-restore')));
    await tester.pumpAndSettle();
    expect(find.text('form: Acme Ltd'), findsOneWidget);
    expect(vm.original, 'Acme Inc', reason: 'nothing was saved');
  });

  testWidgets('another user\'s draft, or another record\'s, is not offered', (
    tester,
  ) async {
    await orphan(userId: 'someone-else');
    await orphan(recordId: 'c2');
    await pump(tester, _Vm());
    expect(banner, findsNothing);
  });

  testWidgets('typing is kept a moment later, and a save clears it', (
    tester,
  ) async {
    final vm = _Vm();
    await pump(tester, vm);
    vm.type('Scope of work');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(jsonDecode((await rows()).single.draftJson), {
      'name': 'Scope of work',
    });

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(vm.isDirty, isFalse);
    expect(await rows(), isEmpty);
  });

  testWidgets('a draft the shell\'s notice chose is restored as the editor '
      'opens, with no banner', (tester) async {
    final id = await orphan();
    EntityEditScreenScaffold.requestDraftRestore(
      companyId: 'co',
      route: '/clients',
      recordId: '',
      draftId: id,
    );
    final vm = _Vm();
    await pump(tester, vm);
    expect(banner, findsNothing);
    expect(find.text('form: Scope of work'), findsOneWidget);
  });
}
