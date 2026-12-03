import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';

/// docs/unsaved-edit-drafts.md — an editor's unsaved changes kept on the
/// device: one row per open editor, and a row whose editor is not open in
/// this process is a draft nobody closed.
void main() {
  late AppDatabase db;
  late EditDraftRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = EditDraftRepository(db, launchId: 'now');
  });
  tearDown(() async => db.close());

  /// A draft written by [owner] — an editor of an earlier launch unless the
  /// owner came from [EditDraftRepository.openEditor].
  Future<int> write({
    String owner = 'earlier:0',
    String companyId = 'co',
    String userId = 'u',
    String entityType = 'invoice',
    String recordId = '',
    String draft = '{"public_notes":"Scope of work"}',
    int? id,
  }) async => (await repo.write(
    id: id,
    owner: owner,
    generation: repo.dataGeneration,
    companyId: companyId,
    userId: userId,
    entityType: entityType,
    recordId: recordId,
    route: '/invoices',
    baseJson: null,
    draftJson: draft,
    label: 'Invoice',
  ))!;

  test(
    'a row nobody holds is offered; an open editor\'s own row is not',
    () async {
      final orphan = await write();
      final owner = repo.openEditor(
        companyId: 'co',
        entityType: 'invoice',
        recordId: '',
      );
      await write(owner: owner);

      final offered = await repo.orphans(companyId: 'co', userId: 'u');
      expect(offered.map((r) => r.id), [orphan]);

      // Its editor goes without cleaning up — a dirty form torn down: from now
      // on its row is a draft nobody closed too.
      repo.closeEditor(owner);
      expect(await repo.orphans(companyId: 'co', userId: 'u'), hasLength(2));
    },
  );

  test('drafts are scoped by company and by user', () async {
    await write(companyId: 'co');
    await write(companyId: 'other');
    await write(userId: 'someone-else');

    expect(await repo.orphans(companyId: 'co', userId: 'u'), hasLength(1));
    expect(await repo.orphans(companyId: 'other', userId: 'u'), hasLength(1));
    expect(await repo.countOrphansEverywhere(), 3);
  });

  test(
    'a rewrite updates the editor\'s one row, and clear deletes it',
    () async {
      final owner = repo.openEditor(
        companyId: 'co',
        entityType: 'invoice',
        recordId: 'inv1',
      );
      final id = await write(owner: owner, recordId: 'inv1');
      final again = await write(
        owner: owner,
        recordId: 'inv1',
        id: id,
        draft: '{"public_notes":"Scope of work, v2"}',
      );
      expect(again, id);
      final rows = await db.select(db.editDrafts).get();
      expect(rows.single.draftJson, contains('v2'));

      await repo.clear(id: id, owner: owner);
      expect(await db.select(db.editDrafts).get(), isEmpty);
    },
  );

  test('a row another editor took over is not rewritten by its old owner, '
      'which writes a new one', () async {
    final orphan = await write();
    final owner = repo.openEditor(
      companyId: 'co',
      entityType: 'invoice',
      recordId: '',
    );
    expect(await repo.adopt(companyId: 'co', id: orphan, owner: owner), isTrue);
    // The adopted row is now the open editor's, not a draft nobody closed.
    expect(await repo.orphans(companyId: 'co', userId: 'u'), isEmpty);
    // The former owner can't write over it.
    final other = await write(owner: 'earlier:0', id: orphan);
    expect(other, isNot(orphan));
  });

  test('a write queued before a sign-out\'s wipe is dropped, never written '
      'into the wiped store', () async {
    final owner = repo.openEditor(
      companyId: 'co',
      entityType: 'invoice',
      recordId: '',
    );
    final generation = repo.dataGeneration;
    await write(owner: owner);

    await LocalDataDisposer(db).wipeAll(DisposalReason.sessionEnded);
    expect(await db.select(db.editDrafts).get(), isEmpty);

    final stale = await repo.write(
      id: null,
      owner: owner,
      generation: generation,
      companyId: 'co',
      userId: 'u',
      entityType: 'invoice',
      recordId: '',
      route: '/invoices',
      baseJson: null,
      draftJson: '{}',
      label: '',
    );
    expect(stale, isNull);
    expect(await db.select(db.editDrafts).get(), isEmpty);
  });

  test('a company wipe takes only that company\'s drafts', () async {
    await write(companyId: 'co');
    await write(companyId: 'other');
    await LocalDataDisposer(
      db,
    ).wipeCompany('co', DisposalReason.companyGoneOnServer);
    final left = await db.select(db.editDrafts).get();
    expect(left.single.companyId, 'other');
  });

  test('the shell names a company\'s drafts once per launch', () {
    expect(repo.announceOnce('co|u'), isTrue);
    expect(repo.announceOnce('co|u'), isFalse);
    expect(repo.announceOnce('other|u'), isTrue);
  });
}
