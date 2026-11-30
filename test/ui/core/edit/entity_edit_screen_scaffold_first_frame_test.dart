import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';

import '../../../_localization_helper.dart';
import '../../../_support/device_prefs_test_support.dart';

/// An editor opened from a list shows its form on the first frame, built from
/// the row the list already renders, instead of a spinner in front of the
/// stored read (and an invoice's lock check). The form takes no input until
/// that read answers, and a stored row that differs replaces it
/// (docs/edit-screen-first-frame.md).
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

class _FakeServices implements Services {
  _FakeServices(this.db)
    : confirmActions = ConfirmActionsController(
        prefs: prefsWith({DevicePrefKeys.confirmActions: false}),
      );

  @override
  final AppDatabase db;
  @override
  final ConfirmActionsController confirmActions;
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();

  /// The one-shot "Add to invoice" hand-off, as `Services` keeps it.
  String? stagedDraft;

  @override
  bool hasEditDraft(String basePath, String id) => stagedDraft != null;

  @override
  T? takeEditDraft<T>(String basePath, String id) {
    final draft = stagedDraft;
    stagedDraft = null;
    return draft as T?;
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Vm extends GenericEditViewModel<String> {
  /// An edit form: [draft] is the record as opened.
  _Vm(String draft) : super(initialDraft: draft, original: draft);

  @override
  Future<SaveResult<String>> performSave() async =>
      SaveResult(entity: draft, outboxRowId: 1);
}

void main() {
  late AppDatabase db;
  late Completer<String?> stored;
  late List<String?> built;
  late FocusNode field;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    built = [];
    field = FocusNode();
  });
  tearDown(() {
    field.dispose();
    return db.close();
  });

  /// What the record's actions dispatched (`onAfterSaveAction`).
  late List<String> dispatched;

  Future<void> mount(
    WidgetTester tester, {
    String? listRow,
    String? stagedDraft,
    bool autofocus = false,
  }) {
    dispatched = [];
    // Made in the test's own zone: one made in `setUp` completes on the real
    // event loop, which the test's fake clock never runs.
    stored = Completer<String?>();
    final nav = MasterDetailNavController()
      ..update(
        selectedId: 'r1',
        itemIds: listRow == null ? const [] : const ['r1'],
        items: listRow == null ? const [] : [listRow],
      );
    return tester.pumpWidget(
      Provider<Services>.value(
        value: _FakeServices(db)..stagedDraft = stagedDraft,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: MasterDetailNavScope(
            controller: nav,
            child: EntityEditScreenScaffold<String, _Vm>(
              existingId: 'r1',
              entityTypeName: 'client',
              basePath: '/clients',
              fetchExisting: (_, _, _, _) => stored.future,
              // As the invoice editor does: a staged hand-off wins over the
              // row, and is taken by the build that reads it.
              buildVm: (_, services, _, existing) {
                built.add(existing);
                final draft = services.takeEditDraft<String>('/clients', 'r1');
                return _Vm(draft ?? existing ?? '');
              },
              titleBuilder: (_, vm) => 'Edit',
              titleWhileLoading: (_) => 'Loading',
              bodyBuilder: (_, vm) => Column(
                children: [
                  Text('form:${vm.draft}'),
                  TextField(focusNode: field, autofocus: autofocus),
                ],
              ),
              resetToEmpty: (vm) {},
              entityIdOf: (d) => 'r1',
              onSaved: (_, _, _) {},
              actionsBuilder: (_, _, onTap, saveButton) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  saveButton,
                  TextButton(
                    onPressed: () => onTap('email'),
                    child: const Text('Email'),
                  ),
                ],
              ),
              onAfterSaveAction: (_, saved, action) async =>
                  dispatched.add('$action:$saved'),
            ),
          ),
        ),
      ),
    );
  }

  bool inert(WidgetTester tester, String text) => tester
      .widgetList<IgnorePointer>(
        find.ancestor(
          of: find.text(text),
          matching: find.byType(IgnorePointer),
        ),
      )
      .any((w) => w.ignoring);

  testWidgets('the form is on the first frame, inert until the stored read', (
    tester,
  ) async {
    await mount(tester, listRow: 'acme');
    expect(find.text('form:acme'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(inert(tester, 'form:acme'), isTrue);

    stored.complete('acme');
    await tester.pump();
    await tester.pump();
    expect(find.text('form:acme'), findsOneWidget);
    expect(inert(tester, 'form:acme'), isFalse);
    expect(built, ['acme'], reason: 'the seeded view model stands');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stored row that differs replaces the seeded form', (
    tester,
  ) async {
    await mount(tester, listRow: 'acme');
    expect(find.text('form:acme'), findsOneWidget);

    stored.complete('acme ltd');
    await tester.pump();
    await tester.pump();
    expect(find.text('form:acme'), findsNothing);
    expect(find.text('form:acme ltd'), findsOneWidget);
    expect(inert(tester, 'form:acme ltd'), isFalse);
    expect(built, ['acme', 'acme ltd']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('with no row to seed from, the spinner as before', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(built, isEmpty);

    stored.complete('acme');
    await tester.pump();
    await tester.pump();
    expect(find.text('form:acme'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a staged hand-off is not taken by a seeded build', (
    tester,
  ) async {
    // The list's row is older than the stored one, so a seeded form would
    // be rebuilt — and the build that stands would find the draft gone.
    await mount(tester, listRow: 'acme', stagedDraft: 'acme + 2 lines');
    expect(built, isEmpty, reason: 'no seeded build while a draft waits');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    stored.complete('acme ltd');
    await tester.pump();
    await tester.pump();
    expect(find.text('form:acme + 2 lines'), findsOneWidget);
    expect(built, ['acme ltd']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // The stored read can throw (an invoice's lock check reads the settings
  // cascade). The seeded form used to stay inert for good — no input, Save
  // off, nothing said — and with no seed the spinner never stopped.
  for (final seeded in [true, false]) {
    testWidgets('a stored read that fails offers Retry '
        '(${seeded ? 'seeded' : 'no seed'})', (tester) async {
      await mount(tester, listRow: seeded ? 'acme' : null);

      stored.completeError(StateError('disk I/O error'));
      await tester.pump();
      await tester.pump();
      expect(find.text('form:acme'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('An error occurred'), findsOneWidget);

      stored = Completer<String?>();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(find.text('An error occurred'), findsNothing);
      stored.complete('acme');
      await tester.pump();
      await tester.pump();
      expect(find.text('form:acme'), findsOneWidget);
      expect(inert(tester, 'form:acme'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  // The list's row may be older than the stored one: an action run on it
  // would email, or save, a copy the stored read is about to replace.
  testWidgets('while provisional the record\'s actions do nothing', (
    tester,
  ) async {
    await mount(tester, listRow: 'acme');
    await tester.tap(find.text('Email'));
    await tester.pump();
    expect(dispatched, isEmpty);

    stored.complete('acme ltd');
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Email'));
    await tester.pump();
    expect(dispatched, ['email:acme ltd']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // A field's autofocus is applied once, as it mounts — under the
  // provisional `ExcludeFocus`, where it cannot take focus.
  testWidgets('the autofocus field has the focus once the form is live', (
    tester,
  ) async {
    await mount(tester, listRow: 'acme', autofocus: true);
    await tester.pump();
    expect(field.hasFocus, isFalse);

    stored.complete('acme');
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(built, ['acme'], reason: 'the seeded form stands');
    expect(field.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('while provisional the header stays live, the form takes no '
      'focus and shows the busy cursor', (tester) async {
    await mount(tester, listRow: 'acme');
    expect(inert(tester, 'form:acme'), isTrue);
    expect(inert(tester, 'Edit'), isFalse, reason: 'Cancel / close stay live');

    final form = tester.element(find.text('form:acme'));
    MouseCursor cursor() => tester
        .widgetList<MouseRegion>(
          find.ancestor(
            of: find.text('form:acme'),
            matching: find.byType(MouseRegion),
          ),
        )
        .map((r) => r.cursor)
        .firstWhere(
          (c) => c != MouseCursor.defer,
          orElse: () => MouseCursor.defer,
        );
    expect(cursor(), SystemMouseCursors.progress);

    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isFalse, reason: 'Tab and clicks cannot reach it');

    stored.complete('acme');
    await tester.pump();
    await tester.pump();
    expect(
      tester.element(find.text('form:acme')),
      same(form),
      reason: 'the wrappers flip; the form is not remounted',
    );
    expect(cursor(), isNot(SystemMouseCursors.progress));
    field.requestFocus();
    await tester.pump();
    expect(field.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
