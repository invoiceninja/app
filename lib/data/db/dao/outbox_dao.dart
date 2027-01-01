import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:admin/data/db/dao/_distinct_stream.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/tables/outbox_table.dart';

import 'package:admin/domain/sync/mutation.dart';

part 'outbox_dao.g.dart';

/// What a row a dead token killed says once it is brought back
/// ([OutboxDao.reviveDeadTokenRows]): the server refused the token before the
/// change reached any controller, so it was not sent. Rendered as the
/// translated `not_sent_session_ended` (`isDeadTokenNotSent`); kept in English
/// here for the Outbox's technical details.
const String kDeadTokenNotSentError =
    'Not sent: the session ended before the server saw this change';

/// Whether [lastError] is [kDeadTokenNotSentError].
bool isDeadTokenNotSent(String? lastError) =>
    lastError == kDeadTokenNotSentError;

/// What the drain wrote on a row whose `tmp_` parent's create died
/// (`SyncRepository`'s `_ParentGone.failed`, the same text since 5.1.32).
const String kParentFailedError = 'References a record that could not be saved';

/// `state` values: `pending | in_flight | unconfirmed | dead`.
///
/// `pending` and `in_flight` are **active**: the drain sends them on its own.
/// `unconfirmed` and `dead` **need the user**: `dead` was refused (or ran out
/// of retries); `unconfirmed` is a non-idempotent change whose attempt may
/// have reached the server — the connection dropped after sending, a 5xx, the
/// app died mid-request — so re-sending it could do it twice. It waits for
/// the user to check and then Send again or Discard, and meanwhile holds back
/// later changes to the same record ([hasEarlierActiveRowForEntity]).
enum OutboxState { pending, inFlight, unconfirmed, dead }

@DriftAccessor(tables: [Outbox])
class OutboxDao extends DatabaseAccessor<AppDatabase> with _$OutboxDaoMixin {
  OutboxDao(super.db);

  Future<int> enqueue(OutboxCompanion row) => into(outbox).insert(row);

  /// One-shot row fetch by id. Used by sync-bound UI (e.g. Danger Zone delete)
  /// to inspect a row's terminal state immediately after [drainOnce] returns.
  Future<OutboxRow?> byId(int id) =>
      (select(outbox)..where((o) => o.id.equals(id))).getSingleOrNull();

  /// One-shot count of active (`pending` / `in_flight`) rows for
  /// [companyId] — what "Sync first" can send. The picker uses this to decide
  /// whether a company switch needs a "you have unsaved changes"
  /// confirmation; the streaming variant below feeds badges that refresh
  /// continuously.
  ///
  /// Counts `in_flight` alongside `pending`: a row mid-attempt at the moment
  /// a logout/switch guard reads this is still the user's unsynced work — if
  /// the attempt fails it re-parks as pending, and a guard that saw 0 would
  /// already have wiped it. (Badges use [watchPendingCount], unaffected.)
  /// `unconfirmed` is left out with `dead`: no drain sends it, so counting it
  /// here would leave "Sync first" waiting forever. [attentionCountAll]
  /// counts both. A row that only re-sends what the device re-derives
  /// ([isDeviceDerivedSettingsRow]) is no change of the user's, so it is not
  /// counted, here or in any guard below.
  Future<int> pendingCountForCompany(String companyId) async {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.state.isIn(const ['pending', 'in_flight']) &
            _isDeviceDerivedSettings(outbox).not(),
      );
    final row = await q.getSingle();
    return row.read(count) ?? 0;
  }

  /// How many of [companyId]'s `pending` rows the drain parked with one of
  /// [errors] as their `last_error` — rows that wait on another change rather
  /// than on the network, so a drain can't send them.
  Future<int> countPendingParkedWith({
    required String companyId,
    required List<String> errors,
  }) async {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.state.equals('pending') &
            outbox.lastError.isIn(errors),
      );
    final row = await q.getSingle();
    return row.read(count) ?? 0;
  }

  /// Distinct company ids, in order, holding a row that waits on the user —
  /// `dead` or `unconfirmed`: what the sign-out review counts everywhere.
  Future<List<String>> companiesWithAttentionRows() async {
    final q = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.companyId])
      ..where(
        outbox.state.isIn(const ['dead', 'unconfirmed']) &
            _isDeviceDerivedSettings(outbox).not(),
      )
      ..orderBy([OrderingTerm(expression: outbox.companyId)]);
    final rows = await q.get();
    return [for (final r in rows) r.read(outbox.companyId)!];
  }

  /// Distinct company ids holding any active (`pending` / `in_flight`)
  /// outbox row. The full-logout / idle-timeout guards read this instead of
  /// `session.companies`: the wipe destroys EVERY company's rows, and the
  /// outbox is the ground truth for unsynced work — a company that vanished
  /// from the session envelope (e.g. one tolerantly-skipped malformed row on
  /// refresh) still counts here.
  Future<List<String>> companiesWithActiveRows() async {
    final q = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.companyId])
      ..where(
        outbox.state.isIn(const ['pending', 'in_flight']) &
            _isDeviceDerivedSettings(outbox).not(),
      );
    final rows = await q.get();
    return [
      for (final row in rows)
        if (row.read(outbox.companyId) case final String id) id,
    ];
  }

  /// Distinct company ids holding outbox rows in ANY state — `dead` included.
  ///
  /// The question a destructive logout has to ask. [companiesWithActiveRows]
  /// leaves `dead` out because the sign-out prompt's "Sync first" can't send
  /// them, but a full logout wipes them all the same — together with the
  /// dirty local rows that hold the user's rejected edit, which the edit form
  /// reopens onto for a fix-and-retry. A failed change is still the user's
  /// unsynced work.
  Future<List<String>> companiesWithUnsyncedRows() async {
    final q = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.companyId])
      ..where(_isDeviceDerivedSettings(outbox).not());
    final rows = await q.get();
    return [
      for (final row in rows)
        if (row.read(outbox.companyId) case final String id) id,
    ];
  }

  /// One-shot count of rows that need the user — `dead` and `unconfirmed` —
  /// across every company: what a full logout would delete that the sign-out
  /// prompt's pending count doesn't show.
  Future<int> attentionCountAll() async {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(
        outbox.state.isIn(const ['dead', 'unconfirmed']) &
            _isDeviceDerivedSettings(outbox).not(),
      );
    final row = await q.getSingle();
    return row.read(count) ?? 0;
  }

  /// True when the outbox holds any row at all, in any state, for any
  /// company. The cheapest "is there unsynced work anywhere" probe, for
  /// callers that hold only the database (`AuthRepository.restore`).
  Future<bool> hasAnyRows() async {
    final q = selectOnly(outbox)
      ..addColumns([outbox.id])
      ..limit(1);
    return (await q.getSingleOrNull()) != null;
  }

  /// The `local_path` of every document upload still in the outbox, in ANY
  /// state, across companies — the files `SharedIntakeFiles.sweep` must keep.
  /// Dead and unconfirmed rows count: the user can still Resend one, and it
  /// needs its file. Read-only; a malformed payload is skipped.
  Future<Set<String>> referencedLocalPaths() async =>
      (await uploadLocalPaths()).toSet();

  /// [referencedLocalPaths] once per upload: a path is here twice when two
  /// uploads send the same file, as the parts of a split receipt do.
  Future<List<String>> uploadLocalPaths() async {
    final rows =
        await (select(outbox)..where(
              (o) => _isDocumentUpload(o) & o.payload.contains('local_path'),
            ))
            .get();
    final paths = <String>[];
    for (final row in rows) {
      try {
        final path = (jsonDecode(row.payload) as Map)['local_path'];
        if (path is String && path.isNotEmpty) paths.add(path);
      } catch (_) {}
    }
    return paths;
  }

  /// The record's document uploads that were never sent — `pending` or
  /// `dead`, oldest first. A re-sent create of a `tmp_` record moves these
  /// behind itself (`BaseEntityRepository.requeueUnsentDocumentUploads`).
  /// `in_flight` / `unconfirmed` are left out: those may have reached the
  /// server. (Neither can exist for an unresolved temp id — the drain never
  /// dispatches one — but the query must not be the thing that decides that.)
  Future<List<OutboxRow>> unsentUploadsForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.entityId.equals(entityId) &
                  _isDocumentUpload(o) &
                  o.state.isIn(const ['pending', 'dead']),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.id)]))
          .get();

  /// The records of [entityType] with a document upload still on its way —
  /// queued, in flight, waiting to be checked, or failed (still unsynced
  /// work): the review inbox counts such an expense as holding a receipt
  /// (docs/expense-review-inbox.md § The matcher). A watch twin of
  /// [unsentUploadsForEntity], across the company.
  Stream<Set<String>> watchUploadingEntityIds({
    required String companyId,
    required String entityType,
  }) {
    final q = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.entityId])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.entityType.equals(entityType) &
            _isDocumentUpload(outbox),
      );
    return q
        .watch()
        .map(
          (rows) => {
            for (final r in rows)
              if (r.read(outbox.entityId) case final id?) id,
          },
        )
        .distinct(_sameIds);
  }

  static bool _sameIds(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  /// Every row of [batchId] queued after row [afterId], whatever its state
  /// or kind.
  Future<List<OutboxRow>> batchRowsAfter({
    required String companyId,
    required String batchId,
    required int afterId,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.batchId.equals(batchId) &
                  o.id.isBiggerThanValue(afterId),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// The records of [entityType] with a change of their own still on its
  /// way or failed (`dead` is still unsynced work) — a document upload aside,
  /// which writes no field. The review inbox offers no amount change and no
  /// Undo after landing over such an expense: its change would be lost or
  /// overwritten (docs/expense-review-inbox.md § Confirm, use bank amount).
  Expression<bool> _changesRecord($OutboxTable o) =>
      o.state.isIn(const ['pending', 'in_flight', 'unconfirmed', 'dead']) &
      _isDocumentUpload(o).not();

  Stream<Set<String>> watchEntityIdsWithChanges({
    required String companyId,
    required String entityType,
  }) {
    final q = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.entityId])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.entityType.equals(entityType) &
            _changesRecord(outbox),
      );
    return q
        .watch()
        .map(
          (rows) => {
            for (final r in rows)
              if (r.read(outbox.entityId) case final id?) id,
          },
        )
        .distinct(_sameIds);
  }

  /// [watchEntityIdsWithChanges] for one record, once.
  Future<bool> hasChangesForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) async =>
      (await (select(outbox)
                ..where(
                  (o) =>
                      o.companyId.equals(companyId) &
                      o.entityType.equals(entityType) &
                      o.entityId.equals(entityId) &
                      _changesRecord(o),
                )
                ..limit(1))
              .get())
          .isNotEmpty;

  /// Takes back row [rowId] and the rows its batch queued after it — an Undo
  /// before anything was sent (the review inbox's Confirm,
  /// docs/expense-review-inbox.md § Confirm and its Undo). Only a row never
  /// tried: `pending`, no attempt, no error — an `in_flight` one may have
  /// landed, and so may a `pending` one put back in line after an attempt. A
  /// later row of its batch waits for it, so it was never sent either. In one
  /// transaction, so the drain can't pick the row between the check and the
  /// delete. The rows taken back, or null when [rowId] can no longer be — nor
  /// when a row of the batch carries a save the user merged into it
  /// ([batchCarriesMergedSave]).
  ///
  /// Called only by `SyncRepository.takeBackUnsent`: outbox deletes belong
  /// to the sync engine (test/lint/local_data_disposal_test.dart).
  Future<List<OutboxRow>?> takeBackUnsentBatch({
    required String companyId,
    required int rowId,
  }) => transaction(() async {
    final row = await byId(rowId);
    if (row == null ||
        row.companyId != companyId ||
        row.state != 'pending' ||
        row.attempts != 0 ||
        row.lastError != null) {
      return null;
    }
    final batchId = row.batchId;
    final later = batchId == null
        ? const <OutboxRow>[]
        : await (select(outbox)
                ..where(
                  (o) =>
                      o.companyId.equals(companyId) &
                      o.batchId.equals(batchId) &
                      o.id.isBiggerThanValue(rowId),
                )
                ..orderBy([(o) => OrderingTerm(expression: o.id)]))
              .get();
    final taken = [row, ...later];
    // A form save the user made since was merged into the batch's update
    // (`ExpenseRepository.save`): taking it back would delete their edit.
    if (taken.any((r) => carriesMergedSave(r.payload))) return null;
    await (delete(
      outbox,
    )..where((o) => o.id.isIn([for (final r in taken) r.id]))).go();
    return taken;
  });

  /// Whether row [rowId] or a later row of its batch carries a form save the
  /// user merged into the batch ([kMergedSavePayloadKey]): what an Undo that
  /// [takeBackUnsentBatch] refused says.
  Future<bool> batchCarriesMergedSave({
    required String companyId,
    required int rowId,
  }) async {
    final row = await byId(rowId);
    if (row == null || row.companyId != companyId) return false;
    final batchId = row.batchId;
    if (batchId == null) return carriesMergedSave(row.payload);
    final rows = await batchRowsAfter(
      companyId: companyId,
      batchId: batchId,
      afterId: rowId - 1,
    );
    return rows.any((r) => carriesMergedSave(r.payload));
  }

  /// True when a `create` outbox row for [entityId] exists in ANY state —
  /// pending, in_flight, or dead. The tmp-ref defer branch uses this to
  /// distinguish "parent create still around (recoverable — keep deferring)"
  /// from "parent create discarded (the reference can never heal — dead-end
  /// the dependent)". Any-state is load-bearing: a dead-but-retryable create
  /// must keep its dependents alive.
  Future<bool> hasCreateRowFor({
    required String companyId,
    required String entityId,
  }) async {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityId.equals(entityId) &
            o.mutationKind.equals(MutationKind.create.wireName),
      )
      ..limit(1);
    return (await q.get()).isNotEmpty;
  }

  /// The `create` row of record [entityId] still on its way — the one on the
  /// wire, else the newest `pending` — or null when its create is `dead` or
  /// `unconfirmed` (waiting on the user), has landed, or never was.
  /// `SyncRepository.awaitRow` uses it to tell a save that sends once its
  /// parent lands from one that waits on the user first. The one on the wire
  /// wins: the record lands with it, whatever a newer attempt queued behind
  /// it refers to.
  Future<OutboxRow?> liveCreateRowFor({
    required String companyId,
    required String entityId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityId.equals(entityId) &
            o.mutationKind.equals(MutationKind.create.wireName) &
            o.state.isIn(const ['pending', 'in_flight']),
      )
      ..orderBy([
        (o) => OrderingTerm(
          expression: o.state.equals('in_flight'),
          mode: OrderingMode.desc,
        ),
        (o) => OrderingTerm(expression: o.id, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Delete every `pending` row for [companyId] in one statement. The
  /// "Discard" flows now route through [pendingRowsForCompany] +
  /// `SyncRepository.discardOutboxRow` (so ghost creates also drop their
  /// local record); this stays as the equivalent bulk primitive.
  Future<int> deletePendingForCompany(String companyId) =>
      (delete(outbox)..where(
            (o) => o.companyId.equals(companyId) & o.state.equals('pending'),
          ))
          .go();

  Stream<int> watchPendingCount({required String companyId}) {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(
        outbox.companyId.equals(companyId) & outbox.state.equals('pending'),
      );
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  /// Rows still on their way to the server — queued or being sent.
  ///
  /// Unlike [watchPendingCount] this does not drop when a row merely starts
  /// sending, so a **decrease** means a change has actually left the queue:
  /// delivered, or failed into the needs-attention set. A surface showing
  /// server-computed data (the dashboard) uses that edge to know when a
  /// refetch can see the change.
  Stream<int> watchActiveCount({required String companyId}) {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.state.isIn(const ['pending', 'in_flight']),
      );
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  /// Live counts of the [entityType] rows for [companyId] still on their way
  /// to the server (`pending` / `in_flight`) that change how many records the
  /// server holds: creates (one more each) and purges and merges (one fewer
  /// each; the server force-deletes the purged or merged-away record). The
  /// Free plan client gate adds the difference to the server's own total
  /// (`ClientUsage`), and either count falling is the cue to ask the server
  /// again (docs/free-plan-limits.md).
  Stream<({int creates, int removals})> watchQueuedCountChanges({
    required String companyId,
    required String entityType,
  }) {
    return customSelect(
      'SELECT '
      "COALESCE(SUM(CASE WHEN mutation_kind = 'create' THEN 1 ELSE 0 END), 0) "
      'AS creates, '
      "COALESCE(SUM(CASE WHEN mutation_kind IN ('purge', 'merge') "
      'THEN 1 ELSE 0 END), 0) AS removals '
      'FROM outbox WHERE company_id = ?1 AND entity_type = ?2 '
      "AND state IN ('pending', 'in_flight')",
      variables: [
        Variable.withString(companyId),
        Variable.withString(entityType),
      ],
      readsFrom: {outbox},
    ).watchSingle().map(
      (row) => (
        creates: row.read<int>('creates'),
        removals: row.read<int>('removals'),
      ),
    );
  }

  Stream<int> watchDeadCount({required String companyId}) {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(outbox.companyId.equals(companyId) & outbox.state.equals('dead'));
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  /// Live count of rows that need the user — `dead` and `unconfirmed` — for
  /// [companyId]. The sidebar's Outbox badge adds it to [watchPendingCount].
  Stream<int> watchAttentionCount({required String companyId}) {
    final count = outbox.id.count();
    final q = selectOnly(outbox)
      ..addColumns([count])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.state.isIn(const ['dead', 'unconfirmed']),
      );
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  Future<List<OutboxRow>> nextReady({
    required String companyId,
    required int now,
    int limit = 50,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.state.equals('pending') &
            o.nextAttemptAt.isSmallerOrEqualValue(now),
      )
      ..orderBy([(o) => OrderingTerm(expression: o.id)])
      ..limit(limit);
    return q.get();
  }

  /// Every `pending` row of [companyId] due by [until], soonest first — what
  /// `SyncRepository` reads after a pass to know when the next one is worth
  /// making.
  Future<List<OutboxRow>> pendingDueBy({
    required String companyId,
    required int until,
    int limit = 200,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.state.equals('pending') &
            o.nextAttemptAt.isSmallerOrEqualValue(until),
      )
      ..orderBy([
        (o) => OrderingTerm(expression: o.nextAttemptAt),
        (o) => OrderingTerm(expression: o.id),
      ])
      ..limit(limit);
    return q.get();
  }

  /// [isDocumentUploadRow], in SQL — keep the two in step.
  Expression<bool> _isDocumentUpload($OutboxTable o) =>
      o.mutationKind.equals(MutationKind.documentUpload.wireName) |
      (o.mutationKind.equals(MutationKind.update.wireName) &
          o.payload.contains(kUploadDocumentActionJson));

  /// [isDeviceDerivedSettingsRow], in SQL — keep the two in step. A settings
  /// row that only re-sends what the device re-derives (the appearance): no
  /// unsynced work of the user's, so no prompt or wipe guard counts it.
  Expression<bool> _isDeviceDerivedSettings($OutboxTable o) =>
      o.entityType.equals(kUserSettingsEntityType) &
      o.payload.contains(kDeviceDerivedSettingsJson);

  /// [writesNoRecordField], in SQL — keep the two in step. A document upload
  /// or an activity note: neither changes a field of its record.
  Expression<bool> _writesNoRecordField($OutboxTable o) =>
      o.mutationKind.equals(MutationKind.addComment.wireName) |
      _isDocumentUpload(o);

  /// Whether an EARLIER row for the same record is still going to be sent.
  ///
  /// The outbox has no per-entity ordering guarantee: `nextReady` is id-ordered
  /// but only returns rows that are due, so a row re-parked into the future
  /// drops out of the snapshot while a *later* row for the same record stays in
  /// it. That let mutation N+1 be applied before N, and N then overwrote it on
  /// its retry — the classic lost update:
  ///
  ///   save v1 -> row1 hangs, the form times out and pops "saving in
  ///   background" -> user saves v2 (dedup leaves the in_flight row1 alone) ->
  ///   row1 fails and re-parks -> row2 succeeds -> row1 retries and PUTs v1
  ///   over it, on the server and locally. No dead row, no toast, no event.
  ///
  /// "Still going to be sent" deliberately EXCLUDES a row parked beyond
  /// [parkedHorizon]: a 409 conflict and the entity-missing 400 both re-park a
  /// row `pending` at `now + 365 days` while it waits for the user to resolve
  /// it. Blocking on those would starve the record for a year — far worse than
  /// the reordering. Same horizon [staleRowsForCompany] uses to call a row
  /// parked.
  ///
  /// An `unconfirmed` row DOES block, parked or not: the user's Send again
  /// puts it back in line, and a later full-record PUT sent ahead of it would
  /// then be overwritten by the older one — the same lost update. The save
  /// held behind it says why ([unconfirmedRowAhead]).
  ///
  /// A document upload or a comment never blocks ([writesNoRecordField]): it
  /// writes no field of the record, so it can cause no lost update. It still
  /// waits *behind* an earlier save — the exemption is for what it holds, not
  /// for what holds it.
  ///
  /// A `dead` row of a batch DOES block (docs/sync.md § A change queued in a
  /// batch waits for the batch's earlier rows): it died because a change it
  /// depended on failed (time moved offline whose gaining task was refused),
  /// and the record's local copy still holds the result of the change that
  /// never went. A later save would send it anyway. Retry or Discard in the
  /// Outbox releases it.
  ///
  /// [onlyCreates] counts earlier creates alone — for the create of a record
  /// that has never reached the server, whose every other earlier change
  /// waits for a create of it to land and so can never go first.
  Future<bool> hasEarlierActiveRowForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    required int beforeId,
    required int now,
    Duration parkedHorizon = const Duration(days: 1),
    bool onlyCreates = false,
  }) async {
    final horizon = now + parkedHorizon.inMilliseconds;
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.id.isSmallerThanValue(beforeId) &
            _writesNoRecordField(o).not() &
            (onlyCreates
                ? o.mutationKind.equals(MutationKind.create.wireName)
                : const Constant(true)) &
            (o.state.isIn(const ['in_flight', 'unconfirmed']) |
                (o.state.equals('pending') &
                    o.nextAttemptAt.isSmallerOrEqualValue(horizon)) |
                // A batch row that died holds the record's later changes
                // until it is retried or discarded: time moved offline whose
                // gaining side failed would otherwise be taken off this
                // record by its next save (docs/entry-bulk-edit.md).
                (o.state.equals('dead') & o.batchId.isNotNull())),
      )
      ..limit(1);
    return (await q.getSingleOrNull()) != null;
  }

  /// The earliest `dead` batch row of one record queued before [beforeId]: the
  /// change a later save of the record is held behind
  /// ([hasEarlierActiveRowForEntity]).
  Future<OutboxRow?> deadBatchRowAhead({
    required String companyId,
    required String entityType,
    required String entityId,
    required int beforeId,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.entityId.equals(entityId) &
                  o.id.isSmallerThanValue(beforeId) &
                  _writesNoRecordField(o).not() &
                  o.state.equals('dead') &
                  o.batchId.isNotNull(),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)])
            ..limit(1))
          .getSingleOrNull();

  /// The rows of [batchId] queued before row [beforeId], oldest first, in any
  /// state: what a row of the batch that writes its record waits for (`docs/
  /// sync.md` § A change queued in a batch waits for the batch's earlier
  /// rows). A row that landed is gone, so an empty list means every one of
  /// them did — or was discarded, which [laterRowsOfBatch] answers for.
  Future<List<OutboxRow>> earlierRowsOfBatch({
    required String companyId,
    required String batchId,
    required int beforeId,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.batchId.equals(batchId) &
                  o.id.isSmallerThanValue(beforeId),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// The `pending` rows of [batchId] queued after row [afterId] that write
  /// their record ([writesNoRecordField] false) — the ones that wait for it,
  /// and so may not go once it is discarded. [andDead] takes the ones that
  /// failed too.
  Future<List<OutboxRow>> laterRowsOfBatch({
    required String companyId,
    required String batchId,
    required int afterId,
    bool andDead = false,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.batchId.equals(batchId) &
                  o.id.isBiggerThanValue(afterId) &
                  o.state.isIn(['pending', if (andDead) 'dead']) &
                  _writesNoRecordField(o).not(),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// Make due now — error cleared — the `pending` rows of one record newer than
  /// [afterId] that the drain parked behind an `unconfirmed` row with
  /// [heldError], once that row is resent or discarded: they wait on nothing
  /// else. Matched by the error so a row in its own backoff keeps it.
  Future<int> rearmHeldBehind({
    required String companyId,
    required String entityType,
    required String entityId,
    required int afterId,
    required String heldError,
    required int now,
  }) =>
      (update(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.entityType.equals(entityType) &
                o.entityId.equals(entityId) &
                o.id.isBiggerThanValue(afterId) &
                o.state.equals('pending') &
                o.lastError.equals(heldError),
          ))
          .write(
            OutboxCompanion(
              nextAttemptAt: Value(now),
              lastError: const Value(null),
            ),
          );

  /// The rows [rearmHeldBehind] would release: `pending` rows of the record
  /// after [afterId] that the drain parked with [heldError].
  Future<List<OutboxRow>> heldBehind({
    required String companyId,
    required String entityType,
    required String entityId,
    required int afterId,
    required String heldError,
  }) =>
      (select(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.entityType.equals(entityType) &
                o.entityId.equals(entityId) &
                o.id.isBiggerThanValue(afterId) &
                o.state.equals('pending') &
                o.lastError.equals(heldError),
          ))
          .get();

  /// The newest `unconfirmed` row for the same record that is older than row
  /// [beforeId] — the one holding that row back
  /// ([hasEarlierActiveRowForEntity]). Null when nothing is.
  Future<OutboxRow?> unconfirmedRowAhead({
    required String companyId,
    required String entityType,
    required String entityId,
    required int beforeId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.id.isSmallerThanValue(beforeId) &
            o.state.equals('unconfirmed') &
            _writesNoRecordField(o).not(),
      )
      ..orderBy([
        (o) => OrderingTerm(expression: o.id, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Find an existing `pending` row for [companyId] + [entityType] so the
  /// caller can collapse rapid edits of an idempotent mutation (e.g. user
  /// settings) into one outbox row instead of N.
  Future<OutboxRow?> findPending({
    required String companyId,
    required String entityType,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.state.equals('pending'),
      )
      ..orderBy([(o) => OrderingTerm(expression: o.id)])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Per-entity variant of [findPending]. Use when the caller needs to
  /// collapse rapid edits of *one* row instead of any pending row of the
  /// same type — e.g. the User Management edit screen saving user X
  /// shouldn't collapse a pending edit to user Y.
  Future<OutboxRow?> findPendingByEntityId({
    required String companyId,
    required String entityType,
    required String entityId,
    String mutationKind = 'update',
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.mutationKind.equals(mutationKind) &
            o.state.equals('pending'),
      )
      ..orderBy([(o) => OrderingTerm(expression: o.id)])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Overwrite the payload of a `pending` outbox row (idempotency key stays
  /// the same — server treats a retry with a fresher payload as equivalent
  /// to the original), and with [requiresPassword] its password flag.
  /// Returns whether the row was still `pending` to change: one the drain
  /// has claimed is being sent with the body it read, so a collapse into it
  /// would be lost — the caller queues a new row instead.
  Future<bool> updatePayload({
    required int id,
    required String payload,
    bool? requiresPassword,
  }) async =>
      await (update(
        outbox,
      )..where((o) => o.id.equals(id) & o.state.equals('pending'))).write(
        OutboxCompanion(
          payload: Value(payload),
          requiresPassword: requiresPassword == null
              ? const Value.absent()
              : Value(requiresPassword),
        ),
      ) ==
      1;

  /// Replace a `dead` row's payload, its state, error and scheduling as they
  /// are — for a device-only note of what its death already settled (a
  /// payment's projection, `PaymentRepository.onOutboxRowReleased`).
  Future<void> replaceDeadPayload({required int id, required String payload}) =>
      (update(outbox)..where((o) => o.id.equals(id) & o.state.equals('dead')))
          .write(OutboxCompanion(payload: Value(payload)));

  /// Replace a `pending` row's payload and make it due now, its error and
  /// status cleared — for a row whose wait has just ended with the reference
  /// it was parked on stripped out. The same re-arm [rewriteTempIdInPayloads]
  /// gives a row whose reference resolved.
  Future<void> replacePayloadAndRearm({
    required int id,
    required String payload,
  }) =>
      (update(
        outbox,
      )..where((o) => o.id.equals(id) & o.state.equals('pending'))).write(
        OutboxCompanion(
          payload: Value(payload),
          nextAttemptAt: const Value(0),
          lastError: const Value(null),
          lastStatusCode: const Value(null),
        ),
      );

  /// Claim `pending` row [id] for dispatch. Whether it was still pending —
  /// a Discard, or a save that replaced it, can land between the drain's
  /// re-read and this write, and a row that is gone or no longer pending must
  /// not be sent.
  Future<bool> markInFlight(int id) async =>
      await (update(outbox)
            ..where((o) => o.id.equals(id) & o.state.equals('pending')))
          .write(const OutboxCompanion(state: Value('in_flight'))) ==
      1;

  /// Re-arm rows orphaned in `in_flight` — left there when a drain was
  /// interrupted (process death) between [markInFlight] and the catch handler
  /// that would have rescheduled or killed them. Sets them back to `pending`
  /// so [nextReady] sees them again. `SyncRepository` calls this at the top of
  /// each drain pass; safe because `drainOnce` is single-flight per company, so
  /// at drain-start no `in_flight` row for [companyId] is a live request.
  /// Returns the number of rows recovered.
  /// Rows left `in_flight` for [companyId] — at drain start these are
  /// orphans of an interrupted pass (`SyncRepository._recoverOrphanedInFlight`).
  Future<List<OutboxRow>> inFlightRowsForCompany(String companyId) =>
      (select(outbox)..where(
            (o) => o.companyId.equals(companyId) & o.state.equals('in_flight'),
          ))
          .get();

  /// Re-arm exactly [ids] (those still `in_flight`) back to `pending`. The
  /// drain settles the orphans it READ at pass start rather than every
  /// `in_flight` row at the moment of the write — see
  /// `SyncRepository._recoverOrphanedInFlight`.
  Future<int> resetInFlightRows(List<int> ids) {
    if (ids.isEmpty) return Future.value(0);
    return (update(outbox)
          ..where((o) => o.id.isIn(ids) & o.state.equals('in_flight')))
        .write(const OutboxCompanion(state: Value('pending')));
  }

  Future<int> resetInFlightForCompany(String companyId) =>
      (update(outbox)..where(
            (o) => o.companyId.equals(companyId) & o.state.equals('in_flight'),
          ))
          .write(const OutboxCompanion(state: Value('pending')));

  Future<void> deleteRow(int id) =>
      (delete(outbox)..where((o) => o.id.equals(id))).go();

  /// Every outbox row (any state) for one entity, in id order — what
  /// [deleteAllForEntity] would remove.
  Future<List<OutboxRow>> rowsForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.entityId.equals(entityId),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// Delete every outbox row (any state) for one entity. Used when a
  /// never-synced offline `create` is discarded: queued follow-up
  /// update/delete/action rows against the same `tmp_` id are meaningless
  /// once the entity is gone, so they go with it.
  Future<int> deleteAllForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) =>
      (delete(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.entityType.equals(entityType) &
                o.entityId.equals(entityId),
          ))
          .go();

  /// Drop only `pending` rows for the given tuple. Used by repo `create` /
  /// `save` to suppress duplicates when the user retries from a synchronous-
  /// when-online inline error: a previously-enqueued pending row would still
  /// be queued (and for CREATE would cause a server-side duplicate when both
  /// rows eventually drain). `in_flight` rows are left alone — their HTTP
  /// request may already be landing, so deleting them would race the
  /// dispatcher's `applyCreateResponse`. `dead` rows are left alone too:
  /// `BaseEntityRepository.dedupPendingMutations` deletes the failed updates
  /// a save replaces itself, one by one, after carrying their action.
  Future<int> deletePendingForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    required String mutationKind,
  }) =>
      (delete(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.entityType.equals(entityType) &
                o.entityId.equals(entityId) &
                o.mutationKind.equals(mutationKind) &
                o.state.equals('pending'),
          ))
          .go();

  /// The `pending` rows [deletePendingForEntity] would remove, in id order.
  ///
  /// Exists so a caller can salvage anything the superseding row would
  /// otherwise destroy — specifically a SAVE-PARAM action folded into an
  /// earlier save's payload (`__save_query`), which the dedup predicate can't
  /// see because it keys only on `(company, type, id, kind)`.
  Future<List<OutboxRow>> pendingRowsForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    required String mutationKind,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.entityId.equals(entityId) &
                  o.mutationKind.equals(mutationKind) &
                  o.state.equals('pending'),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.id)]))
          .get();

  /// True when a lifecycle row (archive / restore / delete / purge) for
  /// [entityId] newer than row [afterRowId] exists in any state. An Undo
  /// takes an unsent archive back only when nothing of the kind follows it:
  /// a delete queued after the archive would still land, deleting the record
  /// the Undo just showed as active (`BaseEntityRepository.restore`).
  Future<bool> hasLifecycleRowAfter({
    required String companyId,
    required String entityType,
    required String entityId,
    required int afterRowId,
  }) async {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.mutationKind.isIn([
              MutationKind.archive.wireName,
              MutationKind.restore.wireName,
              MutationKind.delete.wireName,
              MutationKind.purge.wireName,
            ]) &
            o.id.isBiggerThanValue(afterRowId),
      )
      ..limit(1);
    return (await q.getSingleOrNull()) != null;
  }

  /// True when a `create` or `update` row for [entityId] exists in **any**
  /// state — including `dead`.
  ///
  /// A dead edit is still the user's unsaved work: the edit screen re-opens
  /// onto the local row with a `SaveFailedBanner` + Retry, so its `is_dirty`
  /// flag must keep protecting it from the next refresh. [hasActiveRowsForEntity]
  /// can't answer this — it matches only `pending` / `in_flight`.
  ///
  /// [afterRowId] narrows it to rows NEWER than that one — what a server copy
  /// applied while dispatching row [afterRowId] must not overwrite
  /// (`BaseEntityRepository.hasNewerLocalEdit`).
  ///
  /// A document upload is no edit ([isDocumentUploadRow]): the company's is an
  /// `update` row, and counting it kept every refresh of the company — Check's
  /// included — from landing while an upload waited.
  Future<bool> hasEditRowForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    int? afterRowId,
  }) async {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.mutationKind.isIn([
              MutationKind.create.wireName,
              MutationKind.update.wireName,
            ]) &
            _isDocumentUpload(o).not() &
            (afterRowId == null
                ? const Constant(true)
                : o.id.isBiggerThanValue(afterRowId)),
      )
      ..limit(1);
    return (await q.getSingleOrNull()) != null;
  }

  /// The rows of a [kLocallyProjectedKinds] kind for [entityId] still waiting
  /// to land (`pending`, `in_flight` or `unconfirmed`), oldest first — and,
  /// with [afterRowId], only those newer than it. Their result is already in
  /// the local row, so a server copy written under them has it re-applied
  /// (`BaseEntityRepository.reapplyQueuedProjections`). Never a dead one: its
  /// flag was released and the record re-fetched.
  Future<List<OutboxRow>> activeProjectedRowsForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    int? afterRowId,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.entityId.equals(entityId) &
                  o.mutationKind.isIn([
                    for (final k in kLocallyProjectedKinds) k.wireName,
                  ]) &
                  o.state.isIn(const ['pending', 'in_flight', 'unconfirmed']) &
                  (afterRowId == null
                      ? const Constant(true)
                      : o.id.isBiggerThanValue(afterRowId)),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.id)]))
          .get();

  /// Snapshot of `pending` rows for [companyId] (excludes `dead` and
  /// `in_flight`) — same predicate as [deletePendingForCompany], but
  /// returns the rows so a caller can apply per-row discard logic. Used by
  /// `SyncRepository.discardPendingFor`.
  /// True when any non-terminal (`pending`, `in_flight` or `unconfirmed`)
  /// row exists for [companyId] + [entityType]. `in_flight` matters: a
  /// refresh that lands while the row's HTTP attempt is mid-send must still
  /// treat the local edit as in charge — the attempt may fail and re-park as
  /// pending. `unconfirmed` for the same reason: the user may send it again.
  /// A document upload is no local edit of the table's columns
  /// ([writesNoRecordField]) — counting one withheld the company's columns
  /// from `/refresh` for as long as an upload waited. Nor is a comment.
  Future<bool> hasActiveRowsFor({
    required String companyId,
    required String entityType,
  }) async {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.state.isIn(const ['pending', 'in_flight', 'unconfirmed']) &
            _writesNoRecordField(o).not(),
      )
      ..limit(1);
    return (await q.getSingleOrNull()) != null;
  }

  /// The non-terminal rows [hasActiveRowsFor] asks about, in queue order —
  /// for a caller that replays what they carry (`applyServerSettings`).
  Future<List<OutboxRow>> activeRowsFor({
    required String companyId,
    required String entityType,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.state.isIn(const ['pending', 'in_flight', 'unconfirmed']),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// [activeRowsFor] as a stream: the bank link claims
  /// (`bankLinkClaimsOf`) the Transactions panel, Move receipt and the review
  /// inbox watch.
  Stream<List<OutboxRow>> watchActiveRowsFor({
    required String companyId,
    required String entityType,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.state.isIn(const ['pending', 'in_flight', 'unconfirmed']),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .watch();

  /// The emails of [companyId]'s documents that have not left this device for
  /// certain — queued, being sent, unconfirmed or failed — oldest first.
  Future<List<OutboxRow>> unsentEmails({required String companyId}) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.mutationKind.equals(MutationKind.emailEntity.wireName),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// Which of [ids] (records of [entityType]) have a change on this device
  /// the server hasn't confirmed — pending, in flight, unconfirmed, or
  /// failed (`dead` is still unsynced work) — or are named in the payload of
  /// such a change to a record of another type ([_touchedBy]): a queued
  /// payment names the invoices it pays, a queued invoice the tasks and
  /// expenses it bills. The AI assistant leaves these alone, so it never races
  /// a change the user made.
  Future<Set<String>> unsyncedIdsAmong({
    required String companyId,
    required String entityType,
    required Iterable<String> ids,
  }) async {
    final touching = _touchedBy[entityType] ?? const <String>{};
    final wanted = ids.toSet();
    if (wanted.isEmpty) return const {};
    final rows =
        await (select(outbox)..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.state.isIn(const [
                    'pending',
                    'in_flight',
                    'unconfirmed',
                    'dead',
                  ]) &
                  _writesNoRecordField(o).not() &
                  ((o.entityType.equals(entityType) & o.entityId.isIn(wanted)) |
                      o.entityType.isIn(touching)),
            ))
            .get();
    final found = <String>{};
    for (final row in rows) {
      if (row.entityType == entityType && wanted.contains(row.entityId)) {
        found.add(row.entityId);
      } else {
        // Only where the payload names one of this type: ids are hashed with
        // one salt across tables, so a payment's client_id can equal an
        // invoice's id.
        found.addAll(
          _idsIn(row.payload, '${entityType}_id').intersection(wanted),
        );
      }
    }
    return found;
  }

  /// The types whose changes also change a record of each type: an invoice is
  /// paid by a payment or a credit, and bills its lines' tasks and expenses.
  static const Map<String, Set<String>> _touchedBy = {
    'invoice': {'payment', 'credit'},
    'task': {'invoice'},
    'expense': {'invoice'},
  };

  /// Every value of [name] in [payload] (a payment's `invoices[]`, an
  /// invoice's `line_items`), at any depth.
  static Set<String> _idsIn(String payload, String name) {
    final out = <String>{};
    void walk(Object? v) {
      switch (v) {
        case Map():
          for (final MapEntry(:key, :value) in v.entries) {
            if (key == name && value is String) out.add(value);
            walk(value);
          }
        case List():
          v.forEach(walk);
      }
    }

    try {
      walk(jsonDecode(payload));
    } on FormatException {
      // Unreadable: it names nothing.
    }
    return out;
  }

  /// Like [hasActiveRowsFor] but scoped to a single [entityId]. The discard
  /// reconciliation uses it to decide whether clearing a local record's
  /// `is_dirty` is safe — only when NO other pending/in_flight outbox row
  /// for that exact record remains (else clearing would un-protect a still-
  /// queued edit from the next server refresh). An `unconfirmed` row counts:
  /// the user may still send it again. A document upload or a comment does not
  /// ([writesNoRecordField]): it writes nothing locally and sets no flag, so
  /// it has none to protect — and an unconfirmed one waits on the user, which
  /// kept a discarded edit's flag, and its stale value, indefinitely.
  /// [exceptRowId] leaves out the row being dispatched, itself `in_flight`.
  Future<bool> hasActiveRowsForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    int? exceptRowId,
  }) async {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.state.isIn(const ['pending', 'in_flight', 'unconfirmed']) &
            _writesNoRecordField(o).not() &
            (exceptRowId == null
                ? const Constant(true)
                : o.id.equals(exceptRowId).not()),
      )
      ..limit(1);
    return (await q.getSingleOrNull()) != null;
  }

  /// The states of [entityId]'s rows that change its fields, in any state,
  /// `dead` included. A document upload or a comment is left out
  /// ([writesNoRecordField]): it never makes the server's copy of the record
  /// differ from this device's. Empty when the server's copy is this one.
  /// Run Template asks it before the server renders the record
  /// (`runTemplateHold`).
  Future<Set<String>> recordFieldRowStates({
    required String companyId,
    required String entityType,
    required String entityId,
  }) async {
    final q = selectOnly(outbox, distinct: true)
      ..addColumns([outbox.state])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.entityType.equals(entityType) &
            outbox.entityId.equals(entityId) &
            _writesNoRecordField(outbox).not(),
      );
    return {for (final r in await q.get()) r.read(outbox.state)!};
  }

  /// Emits whether [entityId] still has a change of its fields the server has
  /// not accepted: a row in ANY state, `dead` included — a rejected edit
  /// leaves its value in the local row, so the local copy is not the server's
  /// until the row is resolved. A document upload or a comment does not count
  /// ([writesNoRecordField]). The Client Portal settings withhold the portal
  /// URL's QR code on it: a printed code must not carry a subdomain the
  /// server may still refuse.
  Stream<bool> watchHasUnacceptedRecordEdit({
    required String companyId,
    required String entityType,
    required String entityId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            _writesNoRecordField(o).not(),
      )
      ..limit(1);
    return q.watch().map((rows) => rows.isNotEmpty).distinct();
  }

  /// Ids of the documents some outbox row still speaks for, in any state: a
  /// Documents-list row (`entity_type = 'document'`), or a record tab's
  /// delete / visibility change, which is queued against the PARENT and
  /// names the document only in its payload.
  ///
  /// What `DocumentRepository` checks before it removes a cached document row
  /// the server no longer reported — a row with unsynced work behind it is
  /// never one to drop. Every state counts, `dead` included: a failed change
  /// is still unsynced work (`docs/sync.md` § A failed change is still
  /// unsynced work).
  Future<Set<String>> documentIdsInOutbox({required String companyId}) async {
    final rows = await customSelect(
      'SELECT entity_id AS id FROM outbox WHERE company_id = ?1 '
      "AND entity_type = 'document' "
      "UNION SELECT json_extract(payload, '\$.document_id') AS id FROM outbox "
      'WHERE company_id = ?1 '
      "AND mutation_kind IN ('document_delete', 'document_visibility') "
      'AND json_valid(payload)',
      variables: [Variable.withString(companyId)],
      readsFrom: {outbox},
    ).get();
    return {
      for (final r in rows)
        if (r.data['id'] case final String id when id.isNotEmpty) id,
    };
  }

  /// Pending rows whose payload embeds [needle] — the ghost-discard path
  /// uses this to find dependents that reference a discarded tmp_ entity.
  Future<List<OutboxRow>> pendingRowsReferencing({
    required String companyId,
    required String needle,
  }) =>
      (select(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.state.equals('pending') &
                o.payload.contains(needle),
          ))
          .get();

  /// [pendingRowsReferencing] for `unconfirmed` rows — what a discarded
  /// parent's cascade also has to settle (`SyncRepository._failTmpDependents`).
  Future<List<OutboxRow>> unconfirmedRowsReferencing({
    required String companyId,
    required String needle,
  }) =>
      (select(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.state.equals('unconfirmed') &
                o.payload.contains(needle),
          ))
          .get();

  Future<List<OutboxRow>> pendingRowsForCompany(String companyId) =>
      (select(outbox)..where(
            (o) => o.companyId.equals(companyId) & o.state.equals('pending'),
          ))
          .get();

  Future<void> scheduleRetry({
    required int id,
    required int attempts,
    required int nextAttemptAt,
    required String error,
    int? statusCode,
  }) => (update(outbox)..where((o) => o.id.equals(id))).write(
    OutboxCompanion(
      state: const Value('pending'),
      nextAttemptAt: Value(nextAttemptAt),
      attempts: Value(attempts),
      lastError: Value(error),
      lastStatusCode: Value(statusCode),
    ),
  );

  /// Flip an outbox row's `requires_password` flag. The drain loop calls this
  /// when the server answers a no-password mutation with 412, so the
  /// post-prompt retry attaches `X-API-PASSWORD-BASE64` (the dispatcher
  /// forwards `row.requiresPassword`).
  Future<void> updateRequiresPassword({required int id, required bool value}) =>
      (update(outbox)..where((o) => o.id.equals(id))).write(
        OutboxCompanion(requiresPassword: Value(value)),
      );

  /// Re-arm every password-required row for a company so the next [nextReady]
  /// returns it immediately. Called right after the user enters their password
  /// (cache now warm) — without it the rows sit on their park until an
  /// unrelated drain trigger fires.
  ///
  /// Covers two states:
  ///  * `pending` — just un-park it. `attempts` is deliberately PRESERVED so a
  ///    repeatedly-wrong password still walks the backoff and eventually dies
  ///    instead of looping forever.
  ///  * `dead` **with a 412** — a password-gated row that exhausted its
  ///    attempts while the user was away. Resurrect it with a fresh budget:
  ///    the user has just supplied a password, which is exactly the input that
  ///    was missing. Without this branch the terminal state is a trap — the
  ///    row can only be revived by hunting down the Outbox screen's Retry.
  ///    Scoped to 412 so an unrelated dead row (422, 5xx) stays dead.
  Future<void> readyPasswordRows({
    required String companyId,
    required int now,
  }) async {
    await (update(outbox)..where(
          (o) =>
              o.companyId.equals(companyId) &
              o.state.equals('pending') &
              o.requiresPassword.equals(true),
        ))
        .write(OutboxCompanion(nextAttemptAt: Value(now)));
    await (update(outbox)..where(
          (o) =>
              o.companyId.equals(companyId) &
              o.state.equals('dead') &
              o.requiresPassword.equals(true) &
              o.lastStatusCode.equals(412),
        ))
        .write(
          OutboxCompanion(
            state: const Value('pending'),
            attempts: const Value(0),
            nextAttemptAt: Value(now),
          ),
        );
  }

  /// The document deletes of [companyId] the server wants a password for:
  /// what a cancelled prompt drops.
  Future<List<OutboxRow>> refusedDocumentDeletes({required String companyId}) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.state.equals('pending') &
                  o.mutationKind.equals(MutationKind.documentDelete.wireName) &
                  o.lastStatusCode.equals(412),
            )
            ..orderBy([(o) => OrderingTerm(expression: o.id)]))
          .get();

  /// Make due now the [companyId] rows a not-sent failure parked for a short
  /// wait — pending, with no status (nothing answered), due within [window]
  /// — after whatever held them has cleared: a passed Cloudflare check
  /// (docs/cloudflare-challenge.md). A row parked for a conflict or a 429
  /// carries a status, and one parked for a year is past [window].
  Future<int> readyNotSentRows({
    required String companyId,
    required int now,
    required Duration window,
  }) =>
      (update(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.state.equals('pending') &
                o.lastStatusCode.isNull() &
                o.nextAttemptAt.isBiggerThanValue(now) &
                o.nextAttemptAt.isSmallerOrEqualValue(
                  now + window.inMilliseconds,
                ),
          ))
          .write(OutboxCompanion(nextAttemptAt: Value(now)));

  /// Make due now what a server error (5xx) parked, within [window]: the
  /// user pressed Sync, and a wait they can see is one they need not sit out.
  /// Never a 429 or a conflict, whose waits mean something.
  Future<int> readyServerErrorRows({
    required String companyId,
    required int now,
    required Duration window,
  }) =>
      (update(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.state.equals('pending') &
                o.lastStatusCode.isBiggerOrEqualValue(500) &
                o.nextAttemptAt.isBiggerThanValue(now) &
                o.nextAttemptAt.isSmallerOrEqualValue(
                  now + window.inMilliseconds,
                ),
          ))
          .write(OutboxCompanion(nextAttemptAt: Value(now)));

  /// Where the create of [entityId] (a `tmp_` id) stands, or null once there
  /// is none: the strip over an unsynced record (`SyncFirstBanner`).
  Stream<({String state, int nextAttemptAt})?> watchCreate(String entityId) {
    final q = selectOnly(outbox)
      ..addColumns([outbox.state, outbox.nextAttemptAt])
      ..where(
        outbox.entityId.equals(entityId) &
            outbox.mutationKind.equals(MutationKind.create.wireName),
      )
      ..orderBy([OrderingTerm(expression: outbox.id, mode: OrderingMode.desc)])
      ..limit(1);
    return q
        .map(
          (row) => (
            state: row.read(outbox.state)!,
            nextAttemptAt: row.read(outbox.nextAttemptAt)!,
          ),
        )
        .watchSingleOrNull()
        .distinct();
  }

  /// Park row [id] as `unconfirmed`: its attempt may have reached the server
  /// and a re-send could do it twice, so no drain sends it until the user
  /// chooses ([resendUnconfirmed], or a discard). [OutboxState] has the rest.
  Future<void> markUnconfirmed({
    required int id,
    required String error,
    int? statusCode,
  }) => (update(outbox)..where((o) => o.id.equals(id))).write(
    OutboxCompanion(
      state: const Value('unconfirmed'),
      lastError: Value(error),
      lastStatusCode: Value(statusCode),
    ),
  );

  /// The user checked row [id] and chose to send it again: back in line with
  /// a fresh budget, keeping its payload and idempotency key. Only an
  /// `unconfirmed` row moves; returns whether one did.
  Future<bool> resendUnconfirmed({required int id, required int now}) async {
    final moved =
        await (update(
          outbox,
        )..where((o) => o.id.equals(id) & o.state.equals('unconfirmed'))).write(
          OutboxCompanion(
            state: const Value('pending'),
            attempts: const Value(0),
            nextAttemptAt: Value(now),
          ),
        );
    return moved > 0;
  }

  Future<void> markDead({
    required int id,
    required String error,
    int? statusCode,
    String? fieldErrorsJson,
  }) => (update(outbox)..where((o) => o.id.equals(id))).write(
    OutboxCompanion(
      state: const Value('dead'),
      lastError: Value(error),
      lastStatusCode: Value(statusCode),
      fieldErrorsJson: Value(fieldErrorsJson),
    ),
  );

  /// Stream of non-`dead` rows for one specific entity. Drives the
  /// optimistic "syncing…" entries in the client Activity tab; can be
  /// scoped to a single [kind] (e.g. only `addComment` rows) when the
  /// caller only cares about a particular flavor of mutation.
  ///
  /// Includes `pending` and `in_flight` rows so a row that's mid-send still
  /// shows up; excludes `dead` rows so a 422-failed comment doesn't linger
  /// in the tab (the user will see it on the Outbox screen instead).
  ///
  /// That trade was made when the only consumer was the 14th of 14 tabs. It is
  /// louder now: a rejected comment also leaves the Comments card high on the
  /// detail body, and if it was the only one the card collapses — so the user
  /// sees their note appear and then vanish, with the `DeadEvent` toast as the
  /// only signal. Accepted for now (the text survives on the Outbox screen);
  /// the fix is a `watchDeadForEntity` sibling feeding a Retry/Discard row.
  Stream<List<OutboxRow>> watchPendingForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    MutationKind? kind,
  }) {
    final wireKind = kind?.wireName;
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.state.isNotValue('dead') &
            (wireKind == null
                ? const Constant(true)
                : o.mutationKind.equals(wireKind)),
      )
      ..orderBy([(o) => OrderingTerm(expression: o.id)]);
    return q.watch().distinctRows();
  }

  /// The `upload_logo` rows queued for [companyId]'s own record, as `(id,
  /// state)` pairs, oldest first — the setup checklist's "Uploading…" /
  /// Retry (docs/first-run-welcome.md). Selects two columns, never the
  /// payload: a logo's bytes ride in it as base64, and this stream lives as
  /// long as the dashboard does.
  Stream<List<({int id, String state})>> watchLogoUploads({
    required String companyId,
    required String companyWireName,
  }) {
    final q = selectOnly(outbox)
      ..addColumns([outbox.id, outbox.state])
      ..where(
        outbox.companyId.equals(companyId) &
            outbox.entityType.equals(companyWireName) &
            outbox.entityId.equals(companyId) &
            outbox.payload.like('%"upload_logo"%'),
      )
      ..orderBy([OrderingTerm(expression: outbox.id)]);
    return q
        .map((r) => (id: r.read(outbox.id)!, state: r.read(outbox.state)!))
        .watch();
  }

  /// Stream of every outbox row for [companyId], newest first. Drives the
  /// Outbox screen. Includes `pending`, `in_flight`, and `dead` rows so the
  /// user sees the full mutation queue, not just the failures.
  Stream<List<OutboxRow>> watchAll(String companyId) {
    final q = select(outbox)
      ..where((o) => o.companyId.equals(companyId))
      ..orderBy([
        (o) => OrderingTerm(expression: o.createdAt, mode: OrderingMode.desc),
      ]);
    return q.watch().distinctRows();
  }

  /// Newest `unconfirmed` row for the given entity (if any), any mutation
  /// kind. The edit form calls this on open: a save of the record queues
  /// behind it ([hasEarlierActiveRowForEntity]), so the form says so up
  /// front instead of letting the next save wait on it silently.
  Future<OutboxRow?> findUnconfirmedForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.state.equals('unconfirmed') &
            // Holds nothing back, so the form has nothing to wait on.
            _writesNoRecordField(o).not(),
      )
      ..orderBy([
        (o) => OrderingTerm(expression: o.id, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Newest `dead` save of the given entity — its own `create` / `update` —
  /// if any. The edit form calls this on open so it can replay 422 field
  /// errors against the form, and after a successful re-save to drop the
  /// failed attempt it replaced (`SyncRepository.supersedeDeadSave`).
  ///
  /// Saves only. Any failed row for the record used to match — a rejected
  /// email or payment on the same invoice included — so the form opened on
  /// that row's error as if the save had failed, and the next successful
  /// save deleted it: unrelated user work, gone without a word.
  Future<OutboxRow?> findDeadSaveForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.state.equals('dead') &
            // Not a batch change: that one holds later saves, and only the
            // user's Retry or Discard ends it.
            o.batchId.isNull() &
            o.mutationKind.isIn([
              MutationKind.create.wireName,
              MutationKind.update.wireName,
            ]),
      )
      ..orderBy([
        (o) => OrderingTerm(expression: o.id, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Newest `create` row of the given record, in any state, if any.
  Future<OutboxRow?> findNewestCreateForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.mutationKind.equals(MutationKind.create.wireName),
      )
      ..orderBy([
        (o) => OrderingTerm(expression: o.id, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Newest row for the given entity that a "Discard failed save" tap may
  /// legitimately abandon: the entity's own `create` / `update`, in state
  /// `dead`, `unconfirmed` **or** `pending`.
  ///
  /// [findDeadSaveForEntity] is not enough for that surface. `SaveFailedBanner`
  /// renders off `submitError`, and only a **422** kills the row — a 5xx or a
  /// lost connection leaves it `pending` with backoff, so the banner is up
  /// while no dead row exists. Falling back to the dead-only query there
  /// found nothing, `clearFailedSync()` ran alone, the banner vanished and the
  /// queued row went on to apply the write the user had just discarded.
  ///
  /// Two exclusions are load-bearing:
  ///
  ///  * **`in_flight` is excluded.** `SyncRepository.discardOutboxRow` deletes
  ///    an in-flight row while leaving its request on the wire — right for the
  ///    Outbox screen's explicit Discard, and exactly the lie this surface
  ///    exists to avoid. The banner outlives the attempt either way: the row
  ///    re-parks as `pending` on failure, or succeeds and clears the form.
  ///  * **Only `create` / `update` kinds.** A discard abandons the ROW, not the
  ///    ENTITY (CLAUDE.md § Sync). A queued `add_comment`, `email` or
  ///    `mark_sent` on the same record is unrelated user work and must survive
  ///    a discard of the save — the same distinction `hasEditRowForEntity`
  ///    draws for the dirty-flag reconcile.
  Future<OutboxRow?> findDiscardableForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
  }) {
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            o.entityType.equals(entityType) &
            o.entityId.equals(entityId) &
            o.state.isIn(const ['dead', 'unconfirmed', 'pending']) &
            o.mutationKind.isIn([
              MutationKind.create.wireName,
              MutationKind.update.wireName,
            ]),
      )
      ..orderBy([
        (o) => OrderingTerm(expression: o.id, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Re-arm a `dead` row for immediate retry. Resets `attempts` and
  /// `nextAttemptAt` so the next [drainOnce] picks it up; preserves
  /// `idempotency_key`, `payload`, and `field_errors_json` so the server
  /// sees the same request and the UI can still surface the prior errors
  /// if the retry fails again.
  ///
  /// Only a `dead` row, or a `pending` one waiting out its backoff: the
  /// Outbox menu that asked can be stale, and a row that went `unconfirmed`
  /// meanwhile may already have reached the server — only Resend, which asks
  /// first, may send it again. Returns whether a row was re-armed.
  Future<bool> retryDead({required int id, required int now}) async =>
      await (update(outbox)..where(
            (o) => o.id.equals(id) & o.state.isIn(const ['dead', 'pending']),
          ))
          .write(
            OutboxCompanion(
              state: const Value('pending'),
              attempts: const Value(0),
              nextAttemptAt: Value(now),
            ),
          ) >
      0;

  /// Bring back every `dead` row a 403 "Invalid token" killed (any case — the
  /// hosted server says "Invalid Token"), across companies, and return them as
  /// they are now. That 403 refused the token before any controller ran, so
  /// nothing was sent: builds before 5.1.33 marked such a row dead instead of
  /// parking it for after the sign-in (`AuthRepository._reviveRowsKilledByDeadToken`).
  /// Keeps the payload and idempotency key, like [retryDead], and rewrites
  /// `last_error` to [kDeadTokenNotSentError], so the Outbox and the edit
  /// banner say it was not sent.
  ///
  /// Only a comment or a document upload goes back to `pending`
  /// ([_writesNoRecordField]: it overwrites nothing, and it still waits behind
  /// an earlier save of its record). Everything else — a create included —
  /// goes `unconfirmed`, for the user's Check / Resend / Discard. The token was
  /// rotated because the user signed in somewhere else, likely redoing the
  /// same work there: a dead row held nothing back and nothing compares
  /// `updated_at`, so an old update re-sent on its own would overwrite newer
  /// edits, and an old create would make a second invoice or payment (and
  /// email its receipt again).
  Future<List<OutboxRow>> reviveDeadTokenRows({required int now}) =>
      transaction(() async {
        final rows =
            await (select(outbox)..where(
                  (o) =>
                      o.state.equals('dead') &
                      o.lastStatusCode.equals(403) &
                      o.lastError.trim().lower().equals('invalid token'),
                ))
                .get();
        return _revive(rows, now: now, pendingWhen: _writesNoRecordField);
      });

  /// The dead rows of [companyId] that 5.1.32 failed because the `tmp_`
  /// create [parentTmpId] died ([kParentFailedError], found as the drain found
  /// them: the id in the payload, or the record itself), brought back in
  /// [parentState] — so none is ever sent before its parent: `unconfirmed`
  /// waits for the user like the parent. Returns them as they are now.
  Future<List<OutboxRow>> reviveDependentsOfDeadTokenCreate({
    required String companyId,
    required String parentTmpId,
    required String parentState,
    required int now,
  }) => transaction(() async {
    final rows =
        await (select(outbox)..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.state.equals('dead') &
                  o.lastError.equals(kParentFailedError) &
                  (o.payload.contains(parentTmpId) |
                      o.entityId.equals(parentTmpId)),
            ))
            .get();
    return _revive(
      rows,
      now: now,
      pendingWhen: (_) => Constant(parentState == 'pending'),
    );
  });

  Future<List<OutboxRow>> _revive(
    List<OutboxRow> rows, {
    required int now,
    required Expression<bool> Function($OutboxTable o) pendingWhen,
  }) async {
    if (rows.isEmpty) return rows;
    final ids = [for (final r in rows) r.id];
    for (final pending in [true, false]) {
      await (update(outbox)..where(
            (o) =>
                o.id.isIn(ids) &
                o.state.equals('dead') &
                (pending ? pendingWhen(o) : pendingWhen(o).not()),
          ))
          .write(
            OutboxCompanion(
              state: Value(pending ? 'pending' : 'unconfirmed'),
              attempts: const Value(0),
              nextAttemptAt: Value(now),
              lastError: const Value(kDeadTokenNotSentError),
            ),
          );
    }
    return (select(outbox)
          ..where((o) => o.id.isIn(ids))
          ..orderBy([(o) => OrderingTerm(expression: o.id)]))
        .get();
  }

  /// [retryDead] for every dead document upload of one record — the uploads a
  /// rejected create of a `tmp_` record took down with it, when that create is
  /// retried from the Outbox (`OutboxViewModel.retry`). Returns how many.
  Future<int> retryDeadUploadsFor({
    required String companyId,
    required String entityType,
    required String entityId,
    required int now,
  }) =>
      (update(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.entityType.equals(entityType) &
                o.entityId.equals(entityId) &
                _isDocumentUpload(o) &
                o.state.equals('dead'),
          ))
          .write(
            OutboxCompanion(
              state: const Value('pending'),
              attempts: const Value(0),
              nextAttemptAt: Value(now),
            ),
          );

  /// Delete `dead` rows whose `created_at` is older than [olderThanMs].
  /// Returns the number of rows removed.
  ///
  /// Dead rows hold the full mutation payload (PII, sometimes payment / tax
  /// fields) and are otherwise never cleaned up — the user has to discard
  /// them one by one from the Outbox UI. Auto-pruning bounds how long the
  /// data sits on disk in the (currently unencrypted) Drift DB.
  /// The dead rows [SyncRepository.pruneDeadRows] is about to delete, so it can
  /// reconcile each one's `is_dirty` flag before the row that explains it is
  /// gone. Read-only; the delete is still [pruneDead].
  Future<List<OutboxRow>> deadRowsOlderThan({
    required int olderThanMs,
    String? companyId,
  }) =>
      (select(outbox)..where(
            (o) =>
                o.state.equals('dead') &
                o.createdAt.isSmallerThanValue(olderThanMs) &
                (companyId == null
                    ? const Constant(true)
                    : o.companyId.equals(companyId)),
          ))
          .get();

  Future<int> pruneDead({required int olderThanMs, String? companyId}) =>
      (delete(outbox)..where(
            (o) =>
                o.state.equals('dead') &
                o.createdAt.isSmallerThanValue(olderThanMs) &
                (companyId == null
                    ? const Constant(true)
                    : o.companyId.equals(companyId)),
          ))
          .go();

  /// Snapshot of rows that aren't on the happy path: `dead`, `unconfirmed`,
  /// `in_flight`, or `pending` whose `next_attempt_at` is parked more than
  /// 24 h out (the 409 / password-required / 1-year-park cases in
  /// [SyncRepository]).
  ///
  /// Used by the debug-only diagnostics log on the System Logs screen. The
  /// drain-loop path keeps using [nextReady]; this query is read-only.
  Future<List<OutboxRow>> staleRowsForCompany({
    required String companyId,
    required int now,
  }) {
    final parkedThreshold = now + Duration.millisecondsPerDay;
    final q = select(outbox)
      ..where(
        (o) =>
            o.companyId.equals(companyId) &
            (o.state.isIn(const ['dead', 'unconfirmed', 'in_flight']) |
                (o.state.equals('pending') &
                    o.nextAttemptAt.isBiggerThanValue(parkedThreshold))),
      )
      ..orderBy([(o) => OrderingTerm(expression: o.id)]);
    return q.get();
  }

  /// Delete the record's failed saves older than [beforeId]: its `dead`
  /// `update` rows, and its `dead` `create` rows too when [includeCreates] —
  /// never a document upload, which writes no field. A save that replaced
  /// them, or a discard of that save, leaves them stale.
  Future<int> deleteOlderDeadSaves({
    required String companyId,
    required String entityType,
    required String entityId,
    required int beforeId,
    required bool includeCreates,
  }) =>
      (delete(outbox)..where(
            (o) =>
                o.companyId.equals(companyId) &
                o.entityType.equals(entityType) &
                o.entityId.equals(entityId) &
                o.mutationKind.isIn([
                  MutationKind.update.wireName,
                  if (includeCreates) MutationKind.create.wireName,
                ]) &
                _isDocumentUpload(o).not() &
                o.state.equals('dead') &
                o.batchId.isNull() &
                o.id.isSmallerThanValue(beforeId),
          ))
          .go();

  /// The failed saves [deleteOlderDeadSaves] would remove with
  /// `includeCreates: true` once a create of the record lands, in id order —
  /// so the create can salvage the SAVE-PARAM action one of them carried
  /// (`BaseEntityRepository.dedupPendingMutations`). With [includeCreates]
  /// false, only the failed updates: what a new update of the record
  /// replaces.
  Future<List<OutboxRow>> deadSavesForEntity({
    required String companyId,
    required String entityType,
    required String entityId,
    bool includeCreates = true,
  }) =>
      (select(outbox)
            ..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityType) &
                  o.entityId.equals(entityId) &
                  o.mutationKind.isIn([
                    MutationKind.update.wireName,
                    if (includeCreates) MutationKind.create.wireName,
                  ]) &
                  _isDocumentUpload(o).not() &
                  o.state.equals('dead'),
            )
            ..orderBy([(o) => OrderingTerm.asc(o.id)]))
          .get();

  /// Rewrite tmp ids inside payloads of pending, unconfirmed AND dead rows
  /// once a `create` lands and produces a real id. The repository / sync engine
  /// calls this in the same transaction as inserting into `id_remap`.
  ///
  /// Dead rows are included so a dependent mutation that died while the
  /// parent create was still unsynced (e.g. an invoice create whose
  /// `client_id: tmp_x` 422'd) heals once the parent finally lands —
  /// otherwise the Outbox screen's Retry re-sends the stale tmp_ id and
  /// fails identically forever. `in_flight` rows stay untouched: their
  /// network attempt may be landing concurrently (TOCTOU).
  /// An update queued before its record's create landed carries the blank
  /// number the create was sent with. Sent as is, the server stores the blank
  /// and then takes the NEXT number from the counter (`ApplyNumber::run`), so
  /// the number the create just got is skipped. Without the key the server
  /// keeps it (docs/after-saving.md). Only a blank one goes: a number the
  /// user typed is theirs to send.
  static String _withoutBlankNumber(String payload) {
    final Object? decoded;
    try {
      decoded = jsonDecode(payload);
    } on FormatException {
      return payload;
    }
    if (decoded is! Map<String, dynamic> || !decoded.containsKey('number')) {
      return payload;
    }
    final number = decoded['number'];
    if (number != null && (number is! String || number.trim().isNotEmpty)) {
      return payload;
    }
    return jsonEncode(decoded..remove('number'));
  }

  Future<void> rewriteTempIdInPayloads({
    required String companyId,
    required String entityType,
    required String tempId,
    required String realId,
  }) async {
    final rows =
        await (select(outbox)..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.state.isIn(const ['pending', 'unconfirmed', 'dead']) &
                  (o.payload.contains(tempId) | o.entityId.equals(tempId)),
            ))
            .get();
    for (final row in rows) {
      var newPayload = row.payload.replaceAll(tempId, realId);
      final newEntityId = row.entityId == tempId ? realId : row.entityId;
      if (row.entityId == tempId &&
          row.mutationKind == MutationKind.update.wireName) {
        newPayload = _withoutBlankNumber(newPayload);
      }
      // A PENDING row that was deferred by the drain's tmp_-dependency guard
      // (nextAttemptAt parked +60s, lastError set) is now healed — make it
      // immediately eligible so the very next `nextReady` picks it up,
      // instead of waiting out the stale defer. Without this, a "Sync first"
      // logout drains the parent, heals the dependent, but the dependent
      // stays parked and `pendingCountFor` still counts it → logout cancels
      // on a chain that's actually fine. `attempts` is deliberately NOT
      // reset (a row failing for a real reason must still exhaust its retry
      // budget). DEAD and UNCONFIRMED rows keep their state and scheduling
      // untouched — they heal their payload for the user's Retry / Send
      // again but must not start sending on their own (see the dead-row
      // test in outbox_dao_test).
      final reArm = row.state == 'pending';
      await (update(outbox)..where((o) => o.id.equals(row.id))).write(
        OutboxCompanion(
          payload: Value(newPayload),
          entityId: Value(newEntityId),
          nextAttemptAt: reArm ? const Value(0) : const Value.absent(),
          lastError: reArm ? const Value(null) : const Value.absent(),
          lastStatusCode: reArm ? const Value(null) : const Value.absent(),
        ),
      );
    }
  }
}
