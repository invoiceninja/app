import 'package:drift/drift.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/company_scoped_dao.dart';
import 'package:admin/data/db/tables/edit_drafts_table.dart';

part 'edit_drafts_dao.g.dart';

/// Reads and writes the unsaved edits of open editors ([EditDrafts],
/// docs/unsaved-edit-drafts.md). Every read a screen makes is scoped by
/// company and user; only the sign-out count spans them, because a sign-out
/// that destroys local data destroys every company's.
@DriftAccessor(tables: [EditDrafts])
class EditDraftsDao extends DatabaseAccessor<AppDatabase>
    with _$EditDraftsDaoMixin, CompanyScopedDao {
  EditDraftsDao(super.db);

  /// A new row for an editor's first write; its id.
  Future<int> insertDraft(EditDraftsCompanion row) =>
      into(editDrafts).insert(row);

  /// Rewrite [owner]'s row [id]. How many rows changed: 0 when the row is
  /// gone (a wipe, a discard elsewhere) or another editor took it over.
  Future<int> updateDraft({
    required int id,
    required String owner,
    required String recordId,
    required String? baseJson,
    required String draftJson,
    required String label,
    required int updatedAt,
  }) =>
      (update(
        editDrafts,
      )..where((d) => d.id.equals(id) & d.owner.equals(owner))).write(
        EditDraftsCompanion(
          recordId: Value(recordId),
          baseJson: Value(baseJson),
          draftJson: Value(draftJson),
          label: Value(label),
          updatedAt: Value(updatedAt),
        ),
      );

  /// Delete [owner]'s row [id] — its editor was left clean.
  Future<void> deleteOwned({required int id, required String owner}) => (delete(
    editDrafts,
  )..where((d) => d.id.equals(id) & d.owner.equals(owner))).go();

  /// Delete the rows [ids] of [companyId] — drafts the user discarded, or
  /// replaced by the one they restored.
  Future<void> deleteIds({
    required String companyId,
    required List<int> ids,
  }) async {
    if (ids.isEmpty) return;
    await (delete(
      editDrafts,
    )..where((d) => d.companyId.equals(companyId) & d.id.isIn(ids))).go();
  }

  /// The rows of [companyId] and [userId] that no editor in [liveOwners]
  /// holds — drafts nobody closed — newest first, optionally of one
  /// [entityType].
  Future<List<EditDraftRow>> orphans({
    required String companyId,
    required String userId,
    required Set<String> liveOwners,
    String? entityType,
  }) =>
      (select(editDrafts)
            ..where(
              (d) =>
                  d.companyId.equals(companyId) &
                  d.userId.equals(userId) &
                  d.owner.isNotIn(liveOwners) &
                  (entityType == null
                      ? const Constant(true)
                      : d.entityType.equals(entityType)),
            )
            ..orderBy([
              (d) => OrderingTerm.desc(d.updatedAt),
              (d) => OrderingTerm.desc(d.id),
            ]))
          .get();

  /// Every company's rows that no editor in [liveOwners] holds — what a
  /// sign-out that destroys local data would take with it.
  Future<int> countOrphansEverywhere({required Set<String> liveOwners}) async {
    final count = editDrafts.id.count();
    final row =
        await (selectOnly(editDrafts)
              ..addColumns([count])
              ..where(editDrafts.owner.isNotIn(liveOwners)))
            .getSingle();
    return row.read(count) ?? 0;
  }

  /// Hand row [id] of [companyId] to [owner] — a restored draft, which the
  /// editor it was restored into goes on writing. False when the row is gone
  /// or another live editor holds it ([liveOwners]).
  Future<bool> adopt({
    required String companyId,
    required int id,
    required String owner,
    required Set<String> liveOwners,
  }) async {
    final changed =
        await (update(editDrafts)..where(
              (d) =>
                  d.companyId.equals(companyId) &
                  d.id.equals(id) &
                  d.owner.isNotIn(liveOwners),
            ))
            .write(EditDraftsCompanion(owner: Value(owner)));
    return changed > 0;
  }
}
