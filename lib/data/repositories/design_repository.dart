import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:logging/logging.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/design_dao.dart';
import 'package:admin/data/models/api/design_api_model.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/services/designs_api.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/data/models/value/parsing.dart';

final _log = Logger('DesignRepository');

class DesignRepository extends BaseEntityRepository<Design, DesignApi> {
  DesignRepository({
    required super.db,
    required this.api,
    super.uuid,
    super.now,
    super.onEnqueued,
    this.pageSize = 50,
  }) : super(
         entityType: EntityType.design,
         requiresPasswordFor: const {MutationKind.delete, MutationKind.purge},
       );

  final DesignsApi api;
  final int pageSize;

  /// Whether the signed-in user may re-save [companyId]'s designs: the
  /// server's own gate for `PUT /designs/{id}` (`can('edit', $design)` and the
  /// API feature, i.e. a paid or trialing plan). Null, or false, and a design
  /// the server sent with an empty `blocks` list is left as it is. Set by
  /// `Services` after construction, like `activeCompanyId`.
  bool Function(String companyId)? mayHealDesigns;

  /// Designs already queued for a heal this session, so a failed save is not
  /// queued again on every refresh.
  final _healQueued = <String>{};

  @override
  String get entityTypeName => 'design';

  Stream<List<Design>> watchPage({
    required String companyId,
    int loadedPages = 1,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = DesignFieldIds.name,
    bool sortAscending = true,
  }) {
    return db.designDao
        .watchPage(
          companyId: companyId,
          offset: 0,
          limit: pageSize * loadedPages,
          search: search,
          states: states,
          sortField: sortField,
          sortAscending: sortAscending,
        )
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// Watch every active design. Used by the Invoice Design pickers (which
  /// filter by entity-type client-side) and the upcoming Custom Designs list.
  Stream<List<Design>> watchAll({required String companyId}) {
    return db.designDao
        .watchAll(companyId: companyId)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// Watch the archived designs. The login bundle never carries one (the
  /// server's relation leaves soft-deleted rows out), so a list showing these
  /// should [refreshAll] first — that sweep asks for every state.
  Stream<List<Design>> watchArchived({required String companyId}) {
    return db.designDao
        .watchArchived(companyId: companyId)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// Every design name this device knows of, archived and deleted included
  /// — see [DesignDao.allNames].
  Future<Set<String>> knownNames({required String companyId}) =>
      db.designDao.allNames(companyId: companyId);

  /// Fetch [ids] again and upsert them, keeping a row with unsynced edits.
  ///
  /// The builder asks for the one design it is about to open: designs arrive
  /// in the login bundle, and a *delta* refresh re-sends only what changed —
  /// so a row can be as old as the last full sync, and one written by an
  /// earlier build has none of the fields this build round-trips.
  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    final blank = <String>{};
    await refreshByIdsTemplate<DesignApi, DesignsCompanion>(
      companyId: companyId,
      ids: ids,
      fetch: (id) async => (await api.get(id)).data,
      idOf: (a) => a.id,
      toCompanion: (a) => _ingest(a, companyId, blank),
      upsert: (byId) => db.designDao.upsertAllPreservingDirty(
        companyId: companyId,
        byId: byId,
      ),
    );
    await _healEmptyBlocks(companyId, blank);
  }

  @override
  Stream<Design?> watchByRealId({
    required String companyId,
    required String id,
  }) => db.designDao
      .watchById(companyId: companyId, id: id)
      .map((row) => row == null ? null : _fromRow(row));

  /// Seed the local `designs` table from the `/refresh` envelope's bundled
  /// `data[N].company.designs` array. Mirrors
  /// [TaskStatusRepository.applyBundle] — upsert-only, never deletes, so
  /// rows with pending local edits (`is_dirty=true`) keep their
  /// outbox-bound payload. Sets the keyset cursor so a subsequent
  /// `ensurePageLoaded` treats the bundle as the freshest snapshot.
  Future<void> applyBundle({
    required String companyId,
    required List<DesignApi> bundle,
    bool fullSync = true,
  }) async {
    final blank = <String>{};
    await applyBundleUpsertOnly(
      companyId: companyId,
      bundle: bundle,
      wasFullSync: fullSync,
      idOf: (a) => a.id,
      updatedAtOf: (a) => a.updatedAt,
      toCompanion: (a) => _ingest(a, companyId, blank),
      upsert: (byId) => db.designDao.upsertAllPreservingDirty(
        companyId: companyId,
        byId: byId,
      ),
    );
    await _healEmptyBlocks(companyId, blank);
  }

  Future<bool> ensurePageLoaded({
    required String companyId,
    required int page,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Map<String, Set<String>> extraFilters = const {},
    bool ignoreCursor = false,
  }) async {
    final blank = <String>{};
    final more = await ensurePageLoadedTemplate(
      companyId: companyId,
      page: page,
      pageSize: pageSize,
      search: search,
      states: states,
      extraFilters: extraFilters,
      ignoreCursor: ignoreCursor,
      listCall: api.list,
      itemsOf: (l) => l.data,
      idOf: (a) => a.id,
      toCompanion: (a) => _ingest(a, companyId, blank),
      upsert: (byId) => db.designDao.upsertAllPreservingDirty(
        companyId: companyId,
        byId: byId,
      ),
    );
    await _healEmptyBlocks(companyId, blank);
    return more;
  }

  Future<void> refreshAll({required String companyId, bool full = false}) =>
      refreshAllTemplate(
        companyId: companyId,
        full: full,
        fetchPage: ensurePageLoaded,
        maxPages: 100,
      );

  Future<SaveResult<Design>> create({
    required String companyId,
    required Design draft,
    String? existingTempId,
  }) async {
    final tmpId = existingTempId ?? mintTempId();
    final stored = draft.copyWith(id: tmpId);
    final companion = _domainToCompanion(stored, companyId, isDirty: true);
    var rowId = 0;
    await db.transaction(() async {
      await db.designDao.upsert(companion);
      await dedupPendingMutations(
        companyId: companyId,
        entityId: tmpId,
        kind: MutationKind.create,
      );
      rowId = await enqueueMutation(
        companyId: companyId,
        entityId: tmpId,
        kind: MutationKind.create,
        payload: stored.toApiJson(),
      );
    });
    return SaveResult(entity: stored, outboxRowId: rowId);
  }

  Future<SaveResult<Design>> save({
    required String companyId,
    required Design design,
  }) async {
    var rowId = 0;
    await db.transaction(() async {
      // If this entity's offline create already drained while the edit
      // form was open, id_remap now points the tmp id at the real row (the
      // tmp row was deleted). Saving under the stale tmp id would resurrect
      // it as a ghost duplicate — and deleting that ghost would delete the
      // real entity via the remap. Rebind to the real id first — in the
      // transaction: the landing commits its remap in one, so it cannot
      // land between this read and the write.
      final resolvedId = await resolveId(design.id);
      if (resolvedId != design.id) design = design.copyWith(id: resolvedId);

      final companion = _domainToCompanion(design, companyId, isDirty: true);
      await db.designDao.upsert(companion);
      await dedupPendingMutations(
        companyId: companyId,
        entityId: design.id,
        kind: MutationKind.update,
      );
      rowId = await enqueueMutation(
        companyId: companyId,
        entityId: design.id,
        kind: MutationKind.update,
        payload: design.toApiJson(preserveTempId: true),
      );
    });
    return SaveResult(entity: design, outboxRowId: rowId);
  }

  /// This DAO doesn't extend `BaseEntityDao`, so the base's `localDao` hook is
  /// null and the discard-reconciliation clear would be a no-op. Combined with
  /// `upsertAllPreservingDirty` on every refresh path, that pinned a discarded
  /// edit permanently — see [designDao.clearDirtyById].
  @override
  Future<void> clearLocalDirty({
    required String companyId,
    required String id,
  }) => db.designDao.clearDirtyById(companyId: companyId, id: id);

  @override
  Future<void> deleteLocalById({
    required String companyId,
    required String id,
  }) => db.designDao.deleteById(companyId: companyId, id: id);

  @override
  Future<void> applyCreateResponse({
    required String companyId,
    required String tempId,
    required DesignApi serverResponse,
  }) => applyCreateResponseTemplate(
    companyId: companyId,
    tempId: tempId,
    realId: serverResponse.id,
    companion: _apiToCompanion(serverResponse, companyId),
    upsert: db.designDao.upsert,
    deleteById: (id) => db.designDao.deleteById(companyId: companyId, id: id),
  );

  @override
  Future<void> applyUpdateResponse({
    required String companyId,
    required DesignApi serverResponse,
  }) async {
    await applyEchoTemplate(
      companyId: companyId,
      id: serverResponse.id,
      write: () =>
          db.designDao.upsert(_apiToCompanion(serverResponse, companyId)),
    );
  }

  @override
  Future<void> applyDeleteResponse({
    required String companyId,
    required String id,
  }) async {
    final existing = await db.designDao
        .watchById(companyId: companyId, id: id)
        .first;
    if (existing == null) return;
    await db.designDao.upsert(
      existing
          .toCompanion(true)
          .copyWith(isDeleted: const Value(true), isDirty: const Value(false)),
    );
  }

  /// [_apiToCompanion], noting in [blank] a custom design the server sent
  /// with an empty `blocks` list ([DesignApi.sentEmptyBlocks]).
  DesignsCompanion _ingest(DesignApi a, String companyId, Set<String> blank) {
    if (a.sentEmptyBlocks && a.isCustom && !a.isDeleted) blank.add(a.id);
    return _apiToCompanion(a, companyId);
  }

  /// Re-save each of [ids] through the outbox, which sends it without the
  /// empty `blocks` key ([DesignTemplateWire.toWireJson]), so the server
  /// prints its HTML again. A row with unsynced edits is skipped: its queued
  /// save already omits the key. Never throws — a heal must not fail the
  /// refresh that found the design.
  Future<void> _healEmptyBlocks(String companyId, Set<String> ids) async {
    if (ids.isEmpty) return;
    if (!(mayHealDesigns?.call(companyId) ?? false)) return;
    for (final id in ids) {
      try {
        final row = await db.designDao
            .watchById(companyId: companyId, id: id)
            .first;
        if (row == null || row.isDirty || row.isDeleted) continue;
        final design = _fromRow(row);
        if (design.template.blocks.isNotEmpty) continue;
        if (!_healQueued.add('$companyId/$id')) continue;
        _log.info('design $id: re-saving without its empty blocks list');
        await save(companyId: companyId, design: design);
      } catch (e, st) {
        _log.warning('design $id: heal failed', e, st);
      }
    }
  }

  // -------------------- conversions --------------------

  DesignsCompanion _apiToCompanion(DesignApi a, String companyId) {
    return DesignsCompanion.insert(
      id: a.id,
      companyId: companyId,
      name: Value(a.name),
      isCustom: Value(a.isCustom),
      isActive: Value(a.isActive),
      isTemplate: Value(a.isTemplate),
      isFree: Value(a.isFree),
      entities: Value(a.entities),
      updatedAt: a.updatedAt,
      createdAt: Value(a.createdAt),
      archivedAt: a.archivedAt > 0 ? Value(a.archivedAt) : const Value(null),
      isDirty: const Value(false),
      isDeleted: Value(a.isDeleted),
      payload: jsonEncode(a.toJson()),
    );
  }

  DesignsCompanion _domainToCompanion(
    Design d,
    String companyId, {
    required bool isDirty,
  }) {
    return DesignsCompanion.insert(
      id: d.id,
      companyId: companyId,
      name: Value(d.name),
      isCustom: Value(d.isCustom),
      isActive: Value(d.isActive),
      isTemplate: Value(d.isTemplate),
      isFree: Value(d.isFree),
      entities: Value(d.entities.join(',')),
      updatedAt: _secs(d.updatedAt),
      createdAt: Value(_secs(d.createdAt)),
      archivedAt: d.archivedAt == null
          ? const Value.absent()
          : Value(_secs(d.archivedAt!)),
      isDirty: Value(isDirty),
      isDeleted: Value(d.isDeleted),
      payload: jsonEncode(_domainToApiJson(d)),
    );
  }

  /// Build the wire-shape JSON used in the local `payload` blob. The
  /// outbox payload uses [DesignPayload.toApiJson]; here we preserve the
  /// full DesignApi shape (incl. timestamps + flags the wire holds) so
  /// `_fromRow` can round-trip without losing data.
  Map<String, dynamic> _domainToApiJson(Design d) {
    return <String, dynamic>{
      'id': d.id,
      'name': d.name,
      'is_custom': d.isCustom,
      'is_active': d.isActive,
      'is_template': d.isTemplate,
      'is_free': d.isFree,
      'entities': d.entities.join(','),
      'design': d.template.toApi().toJson(),
      'created_at': _secs(d.createdAt),
      'updated_at': _secs(d.updatedAt),
      'archived_at': d.archivedAt == null ? 0 : _secs(d.archivedAt!),
      'is_deleted': d.isDeleted,
    };
  }

  Design _fromRow(DesignRow row) {
    final json = jsonDecode(row.payload) as Map<String, dynamic>;
    final api = DesignApi.fromJson(json);
    return Design.fromApi(api).copyWith(
      isDirty: row.isDirty,
      isDeleted: row.isDeleted,
      archivedAt: epochSecondsToUtcOrNull(row.archivedAt ?? 0),
    );
  }
}

int _secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
