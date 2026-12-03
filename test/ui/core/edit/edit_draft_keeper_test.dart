import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/ui/core/edit/edit_draft_codec.dart';
import 'package:admin/ui/core/edit/edit_draft_keeper.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';

/// A form over a plain string: a new record's form when [original] is null.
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

const _debounce = Duration(milliseconds: 20);

/// docs/unsaved-edit-drafts.md — an editor's unsaved changes are written a
/// moment after the last change and go when the form is clean again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late EditDraftRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = EditDraftRepository(db, launchId: 'now');
  });
  tearDown(() async => db.close());

  EditDraftKeeper<String> keeper({String recordId = ''}) => EditDraftKeeper(
    repository: repo,
    codec: _codec,
    companyId: 'co',
    userId: 'u',
    entityType: 'invoice',
    recordId: recordId,
    route: '/invoices',
    labelOf: (json) => 'Invoice ${json['name']}',
    debounce: _debounce,
  );

  Future<List<EditDraftRow>> rows() => db.select(db.editDrafts).get();

  Future<void> settle(EditDraftKeeper<String> k) async {
    await Future<void>.delayed(_debounce * 3);
    await k.flush();
  }

  test(
    'a change is written once typing pauses, as the save would send it',
    () async {
      final vm = _Vm();
      final k = keeper()..attach(vm);
      vm.type('Scope of work');
      expect(await rows(), isEmpty, reason: 'not before the pause');
      await settle(k);

      final row = (await rows()).single;
      expect(jsonDecode(row.draftJson), {'name': 'Scope of work'});
      expect(row.baseJson, isNull, reason: 'a new record has no base');
      expect(row.recordId, '');
      expect(row.label, 'Invoice Scope of work');
      expect(row.owner, k.owner);

      vm.type('Scope of work, phase 2');
      await settle(k);
      expect(jsonDecode((await rows()).single.draftJson), {
        'name': 'Scope of work, phase 2',
      }, reason: 'the one row is rewritten');
      await k.close();
    },
  );

  test(
    'an existing record keeps the record it opened on beside the draft',
    () async {
      final vm = _Vm(original: 'stored');
      final k = keeper(recordId: 'inv1')..attach(vm);
      vm.type('edited');
      await settle(k);
      final row = (await rows()).single;
      expect(row.recordId, 'inv1');
      expect(jsonDecode(row.baseJson!), {'name': 'stored'});
      await k.close();
    },
  );

  test('a save clears the row', () async {
    final vm = _Vm();
    final k = keeper()..attach(vm);
    vm.type('Scope of work');
    await settle(k);
    expect(await rows(), hasLength(1));

    expect(await vm.save(), 'Scope of work');
    await k.flush();
    expect(await rows(), isEmpty);
    await k.close();
  });

  test('a discard clears the row', () async {
    final vm = _Vm();
    final k = keeper()..attach(vm);
    vm.type('Scope of work');
    await settle(k);

    vm.reset(emptyDraft: '');
    await k.flush();
    expect(await rows(), isEmpty);
    await k.close();
  });

  test('an edit typed back to the record clears the row', () async {
    final vm = _Vm(original: 'stored');
    final k = keeper(recordId: 'inv1')..attach(vm);
    vm.type('edited');
    await settle(k);
    vm.type('stored');
    await k.flush();
    expect(await rows(), isEmpty);
    await k.close();
  });

  test('an editor closed clean leaves nothing; one closed holding changes '
      'leaves its latest as a draft nobody closed', () async {
    final clean = _Vm();
    await (keeper()..attach(clean)).close();
    expect(await rows(), isEmpty);

    final dirty = _Vm();
    final k = keeper()..attach(dirty);
    dirty.type('Scope of work');
    // Closed inside the debounce: the last change is written on the way out.
    await k.close();
    final offered = await repo.orphans(companyId: 'co', userId: 'u');
    expect(jsonDecode(offered.single.draftJson), {'name': 'Scope of work'});
  });

  test('the app going to the background writes at once, without waiting for '
      'the pause', () async {
    final vm = _Vm();
    final k = EditDraftKeeper<String>(
      repository: repo,
      codec: _codec,
      companyId: 'co',
      userId: 'u',
      entityType: 'invoice',
      recordId: '',
      route: '/invoices',
      labelOf: (_) => '',
      debounce: const Duration(hours: 1),
    )..attach(vm);
    vm.type('Scope of work');
    k.didChangeAppLifecycleState(AppLifecycleState.paused);
    await k.flush();
    expect(await rows(), hasLength(1));
    await k.close();
  });

  test('a new record\'s form whose create was queued files the draft under '
      'the create\'s temp id', () async {
    final vm = _TempIdVm();
    final k = keeper()..attach(vm);
    vm.type('Scope of work');
    // A save that fails after queueing its create: the form stays dirty.
    await vm.save();
    vm.type('Scope of work, fixed');
    await settle(k);
    expect((await rows()).single.recordId, 'tmp_1');
    await k.close();
  });
}

/// A new record whose save queues its create under a temp id, then fails.
class _TempIdVm extends _Vm {
  @override
  Future<SaveResult<String>> performSave() async {
    rememberCreateTempId('tmp_1');
    throw StateError('down');
  }
}
