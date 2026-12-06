import 'package:drift/drift.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/tables/sync_state_table.dart';

part 'sync_state_dao.g.dart';

class SyncCursor {
  const SyncCursor({
    this.updatedAt,
    this.id,
    this.lastDeltaAt,
    this.lastFullAt,
  });

  final int? updatedAt;
  final String? id;
  final int? lastDeltaAt;
  final int? lastFullAt;

  bool get isEmpty => updatedAt == null && id == null;
}

@DriftAccessor(tables: [SyncStateRows])
class SyncStateDao extends DatabaseAccessor<AppDatabase>
    with _$SyncStateDaoMixin {
  SyncStateDao(super.db);

  Future<SyncCursor> read({
    required String companyId,
    required String entityType,
  }) async {
    final row =
        await (select(syncStateRows)
              ..where(
                (s) =>
                    s.companyId.equals(companyId) &
                    s.entityType.equals(entityType),
              )
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return const SyncCursor();
    return SyncCursor(
      updatedAt: row.lastUpdatedAt,
      id: row.lastUpdatedId,
      lastDeltaAt: row.lastDeltaSyncAt,
      lastFullAt: row.lastFullSyncAt,
    );
  }

  Future<void> writeCursor({
    required String companyId,
    required String entityType,
    required int updatedAt,
    required String id,
    required int now,
    bool wasFullSync = false,
  }) => into(syncStateRows).insertOnConflictUpdate(
    SyncStateRowsCompanion.insert(
      companyId: companyId,
      entityType: entityType,
      lastUpdatedAt: Value(updatedAt),
      lastUpdatedId: Value(id),
      lastDeltaSyncAt: Value(now),
      lastFullSyncAt: wasFullSync ? Value(now) : const Value.absent(),
    ),
  );

  /// Stamp `last_full_sync_at` on its own, leaving the keyset cursor alone.
  ///
  /// Called once by `refreshAllTemplate` when a full sweep has actually walked
  /// to the end, which is what the column is supposed to mean. It used to be a
  /// side effect of [writeCursor]`(wasFullSync: ignoreCursor)`, and `ignoreCursor`
  /// says "do not read the cursor" — true for page 1 of a real full sync, but
  /// also true of every page of the two single-page sweeps that now pass it (the
  /// dashboard's Billing Pipeline `All` tab and a saved-view apply). So the
  /// column recorded a full sync that had fetched fifty rows.
  ///
  /// `ListTotalsRepository` reads it back ([watchLastFullSyncAt]): a money
  /// list's local totals line is drawn only once this is set.
  Future<void> markFullSync({
    required String companyId,
    required String entityType,
    required int now,
  }) => into(syncStateRows).insertOnConflictUpdate(
    SyncStateRowsCompanion.insert(
      companyId: companyId,
      entityType: entityType,
      lastFullSyncAt: Value(now),
    ),
  );

  /// `last_full_sync_at` for [entityType] in [companyId] — when a Sync last
  /// walked that entity to the end ([markFullSync]) — and null until one has,
  /// or again once [reset] clears the row for the next full sweep.
  ///
  /// Read by `ListTotalsRepository`: a local sum of the rows Drift holds is a
  /// total only once this is set (docs/entity-lists.md § A money list's totals
  /// line).
  Stream<int?> watchLastFullSyncAt({
    required String companyId,
    required String entityType,
  }) =>
      (select(syncStateRows)
            ..where(
              (s) =>
                  s.companyId.equals(companyId) &
                  s.entityType.equals(entityType),
            )
            ..limit(1))
          .watchSingleOrNull()
          .map((row) => row?.lastFullSyncAt)
          .distinct();

  /// Whether a Sync has walked every one of [entityTypes] in [companyId] to
  /// the end ([watchLastFullSyncAt] set for each).
  Stream<bool> watchAllFullySynced({
    required String companyId,
    required Set<String> entityTypes,
  }) =>
      (select(syncStateRows)..where(
            (s) =>
                s.companyId.equals(companyId) &
                s.entityType.isIn(entityTypes) &
                s.lastFullSyncAt.isNotNull(),
          ))
          .watch()
          .map((rows) => rows.map((r) => r.entityType).toSet().length)
          .map((n) => n == entityTypes.length)
          .distinct();

  /// The entity types of [companyId] a Sync has walked to the end
  /// ([watchLastFullSyncAt] set).
  Future<Set<String>> fullySynced({required String companyId}) async => {
    for (final row
        in await (select(syncStateRows)..where(
              (s) =>
                  s.companyId.equals(companyId) & s.lastFullSyncAt.isNotNull(),
            ))
            .get())
      row.entityType,
  };

  /// Clear the cursor — used by "Force full sync".
  Future<void> reset({required String companyId, required String entityType}) =>
      (delete(syncStateRows)..where(
            (s) =>
                s.companyId.equals(companyId) & s.entityType.equals(entityType),
          ))
          .go();
}
