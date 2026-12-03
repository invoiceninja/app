import 'package:drift/drift.dart' show Value;
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import 'package:admin/data/db/app_database.dart';

final _log = Logger('EditDraftRepository');

/// Where an open editor is: the record it edits, for telling which drafts it
/// will offer itself.
typedef OpenEditorKey = ({
  String companyId,
  String entityType,
  String recordId,
});

/// The unsaved changes of open editors, kept on the device so a crash, a
/// force-quit, an OS kill or a power cut does not lose them
/// (docs/unsaved-edit-drafts.md). Encrypted at rest with the rest of the
/// store on native; web's store is unencrypted by a locked decision.
///
/// Each editor takes an owner token ([openEditor]) of this launch, writes its
/// one row under it while it holds changes and deletes it when it is left
/// clean. A row whose owner is not an editor open in this process
/// ([liveOwners]) was never closed — the app died with the editor open, or
/// the editor went without being saved or discarded — and is offered back.
///
/// Nothing here is ever sent: a restore only fills a form, and the user's
/// Save is what queues a change in the outbox.
class EditDraftRepository {
  EditDraftRepository(this._db, {DateTime Function()? now, String? launchId})
    : _now = now ?? DateTime.now,
      _launch = launchId ?? const Uuid().v4();

  final AppDatabase _db;
  final DateTime Function() _now;

  /// Distinguishes this process's owners from every earlier launch's.
  final String _launch;
  int _nextOwner = 0;

  final Map<String, OpenEditorKey> _open = {};

  /// The owners of the editors open in this process.
  Set<String> get liveOwners => Set.unmodifiable(_open.keys);

  /// A new owner token for an editor opening on [recordId] (`''` for a new
  /// record) of [entityType] in [companyId]. Hand it back with
  /// [closeEditor].
  String openEditor({
    required String companyId,
    required String entityType,
    required String recordId,
  }) {
    final owner = '$_launch:${_nextOwner++}';
    _open[owner] = (
      companyId: companyId,
      entityType: entityType,
      recordId: recordId,
    );
    return owner;
  }

  /// [owner]'s editor now edits [recordId] — a new record's form whose
  /// create was queued under a `tmp_` id.
  void retarget(String owner, String recordId) {
    final key = _open[owner];
    if (key == null) return;
    _open[owner] = (
      companyId: key.companyId,
      entityType: key.entityType,
      recordId: recordId,
    );
  }

  /// [owner]'s editor is gone. A row it left behind is from now on a draft
  /// nobody closed.
  void closeEditor(String owner) => _open.remove(owner);

  /// Whether an editor open in this process is on [recordId] of
  /// [entityType] — the editor that offers its drafts itself, so the shell
  /// need not.
  bool hasOpenEditor({
    required String companyId,
    required String entityType,
    required String recordId,
  }) => _open.values.any(
    (k) =>
        k.companyId == companyId &&
        k.entityType == entityType &&
        k.recordId == recordId,
  );

  final Set<String> _announced = {};

  /// True the first time [key] (a company and user) is asked about in this
  /// launch: the shell names the drafts nobody closed once per company, and
  /// this outlives any widget that asks.
  bool announceOnce(String key) => _announced.add(key);

  /// The store's data generation ([AppDatabase.dataGeneration]) — an editor
  /// reads it as it opens, and its writes are dropped once a wipe has moved
  /// it on, so a draft written by an editor torn down with the session can't
  /// outlive the sign-out that wiped the store.
  int get dataGeneration => _db.dataGeneration;

  /// Write [owner]'s draft: row [id] when it has one, else a new row. The id
  /// of the row now holding it, or null when nothing was written — the store
  /// was wiped since [generation].
  ///
  /// Durable ([AppDatabase.durably]): the point of the row is to outlive the
  /// process, power cuts included. One write per pause in typing.
  Future<int?> write({
    required int? id,
    required String owner,
    required int generation,
    required String companyId,
    required String userId,
    required String entityType,
    required String recordId,
    required String route,
    required String? baseJson,
    required String draftJson,
    required String label,
  }) async {
    if (_db.dataGeneration != generation) return null;
    final now = _now().millisecondsSinceEpoch;
    return _db.durably(() async {
      final dao = _db.editDraftsDao;
      if (id != null) {
        final changed = await dao.updateDraft(
          id: id,
          owner: owner,
          recordId: recordId,
          baseJson: baseJson,
          draftJson: draftJson,
          label: label,
          updatedAt: now,
        );
        if (changed > 0) return id;
      }
      if (_db.dataGeneration != generation) return null;
      return dao.insertDraft(
        EditDraftsCompanion.insert(
          companyId: companyId,
          userId: userId,
          entityType: entityType,
          recordId: recordId,
          route: route,
          owner: owner,
          baseJson: Value(baseJson),
          draftJson: draftJson,
          label: Value(label),
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
  }

  /// Delete [owner]'s row [id]: its editor was left clean.
  Future<void> clear({required int id, required String owner}) async {
    try {
      await _db.editDraftsDao.deleteOwned(id: id, owner: owner);
    } catch (e, st) {
      _log.warning('Clearing an unsaved draft failed', e, st);
    }
  }

  /// The drafts of [companyId] and [userId] nobody closed, newest first.
  Future<List<EditDraftRow>> orphans({
    required String companyId,
    required String userId,
    String? entityType,
  }) => _db.editDraftsDao.orphans(
    companyId: companyId,
    userId: userId,
    liveOwners: liveOwners,
    entityType: entityType,
  );

  /// How many drafts nobody closed the store holds, every company's and
  /// user's — what a sign-out that destroys local data would take.
  Future<int> countOrphansEverywhere() =>
      _db.editDraftsDao.countOrphansEverywhere(liveOwners: liveOwners);

  /// Hand draft [id] to [owner]'s editor, which restored it.
  Future<bool> adopt({
    required String companyId,
    required int id,
    required String owner,
  }) => _db.editDraftsDao.adopt(
    companyId: companyId,
    id: id,
    owner: owner,
    liveOwners: liveOwners,
  );

  /// Delete the drafts [ids] of [companyId], which the user discarded.
  Future<void> discard({required String companyId, required List<int> ids}) =>
      _db.editDraftsDao.deleteIds(companyId: companyId, ids: ids);
}
