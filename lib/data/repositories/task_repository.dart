import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value, BooleanExpressionOperators;
import 'package:flutter/foundation.dart' show listEquals;

import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart';
import 'package:admin/data/db/dao/task_dao.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/repositories/tag_denormalization.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/embedded_documents_owner.dart';
import 'package:admin/data/repositories/entity_comment_mutations.dart';
import 'package:admin/data/repositories/document_bearing_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/data/repositories/sync_repository.dart'
    show timeMoveBatchId;
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/domain/tasks/logged_here.dart' show LogSaved;
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/utils/notes_html.dart';

/// What [TaskRepository.stopRunningTimer] did.
enum TimerStopResult {
  stopped,

  /// No such task here (deleted, or never synced to this device).
  missing,

  /// Not running — stopped already, or a second tap on a widget's Stop.
  notRunning,

  /// The caller's edit rule refused it.
  refused,

  /// Running, but a different entry from the one the caller saw: stopped and
  /// restarted elsewhere since.
  changedElsewhere,
}

/// What [TaskRepository.reopenStoppedTimer] did — an Undo Stop from outside
/// the app (docs/timer-everywhere.md).
enum TimerReopenResult {
  reopened,

  /// No such task here.
  missing,

  /// Running again already (a second tap, or restarted in the app).
  running,

  /// The caller's edit rule refused it.
  refused,

  /// The stopped session is no longer the task's last entry, or isn't there:
  /// changed elsewhere since.
  changedElsewhere,
}

/// What [TaskRepository.replaceTimeLog] did.
enum TimeLogReplaceResult {
  saved,

  /// No such task here, or it is deleted.
  missing,

  /// Invoiced: its time can't change.
  refused,

  /// Its log is no longer the one the change was worked out from.
  changedElsewhere,

  /// The server would refuse the new log (`timeLogProblem`).
  invalid,
}

/// What [TaskRepository.cancelStartedTimer] did.
enum TimerCancelResult {
  cancelled,

  /// No such task here.
  missing,

  /// Nothing runs: stopped already, or the start never landed.
  notRunning,

  /// Invoiced, deleted, or the caller's edit rule refused it.
  refused,

  /// The running entry isn't the one that start made: changed elsewhere.
  changedElsewhere,
}

/// Whether [a] and [b] fall in the same whole second: the wire log holds
/// seconds, so a time the server echoed has lost its milliseconds.
bool _sameSecond(DateTime a, DateTime b) =>
    a.millisecondsSinceEpoch ~/ 1000 == b.millisecondsSinceEpoch ~/ 1000;

/// More tasks changed than `fetchWorkedSince` reads: asking again is no use.
class TooManyWorkedTasksException implements Exception {
  const TooManyWorkedTasksException(this.since);
  final DateTime since;
  @override
  String toString() => 'too many tasks changed since $since';
}

/// Source of truth for Task data. Mirrors `ProductRepository`'s shape with
/// two task-specific additions:
///   * `watchAllForKanban` — un-paginated stream for the kanban board.
///   * `watchRunning` — the single most-recently-updated running task,
///     for the global running-timer pill.
///   * `reorder` — enqueues a `MutationKind.reorder` row carrying the
///     bulk kanban-sort payload.
class TaskRepository extends BaseEntityRepository<Task, TaskApi>
    with EntityCommentMutations<Task, TaskApi>, TagNameResolver
    implements PendingUploadsRepository, EmbeddedDocumentsOwner {
  TaskRepository({
    required super.db,
    required this.api,
    super.uuid,
    super.now,
    super.onEnqueued,
    this.pageSize = 50,
  }) : super(
         entityType: EntityType.task,
         requiresPasswordFor: const {
           MutationKind.purge,
           MutationKind.documentDelete,
         },
       );

  final TasksApi api;
  final int pageSize;

  /// Told of every session this device starts — a save that leaves a task
  /// running from a start it wasn't running from before. The phone's timer
  /// panel and the Lock Screen show such a timer even on a teammate's task
  /// until it stops (docs/mobile-timer-panel.md). Set by `Services`.
  void Function(String companyId, String taskId, DateTime since)?
  onTimerStartedHere;

  /// Told once a save here has changed the time of a task, or of several
  /// where it moved between them (`recordLoggedHere`). Set by `Services`.
  void Function(String companyId, List<LogSaved> saved)? onTimeLogged;

  Future<List<TimeEntry>> _logBefore(String companyId, String taskId) async =>
      (await getByIds(
        companyId: companyId,
        ids: [await resolveId(taskId)],
      )).firstOrNull?.timeLog ??
      const [];

  /// The running session's start in [task]'s log, or null.
  static DateTime? _runningSince(Task? task) {
    final last = task == null || task.timeLog.isEmpty
        ? null
        : task.timeLog.last;
    return last != null && last.isRunning ? last.start : null;
  }

  @override
  String get entityTypeName => 'task';

  /// The `due_date_range` chip as an ISO `(start, end)` window, its rolling
  /// bounds (`date:today`, This week) resolved — the shared parser, which this
  /// used to copy without the resolution.
  ({String start, String end})? _dueDateWindow(
    Map<String, Set<String>> extraFilters,
  ) {
    final w = parseDueDateRangeFilter(extraFilters, now: now());
    final start = w.start;
    final end = w.end;
    if (start == null || end == null) return null;
    return (start: start, end: end);
  }

  /// Paginated list view. The list screen calls this; the kanban board
  /// uses [watchAllForKanban] instead.
  ///
  /// [extraFilters] mirrors the server-bound filter dimensions locally
  /// (the UI renders from this watch, so a server-only filter would look
  /// like it did nothing — the billing_extra_filters gap): `client_id`,
  /// `task_status` and `project_tasks` become SQL predicates; `tag_ids` is a
  /// post-decode
  /// predicate (tag ids live only in the payload JSON — the denormalized
  /// `tag_names` column holds names, for sort). Completeness of the tag
  /// filter is bounded by the loaded pages; the list VM strips `tag_ids`
  /// from the server fetch and auto-chains page loads to converge.
  Stream<List<Task>> watchPage({
    required String companyId,
    int loadedPages = 1,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = TaskFieldIds.updatedAt,
    bool sortAscending = false,
    String? clientId,
    String? projectId,
    Map<String, Set<String>> extraFilters = const {},
    Map<int, Set<String>> customFilters = const {},
    // Status-tab filter — see `list_status_tabs.dart`.
    String? badgeModeId,
  }) {
    assert(
      loadedPages >= 1,
      'loadedPages is 1-based; pass 1 for the first page',
    );
    final tagIds = parseCsvFilter(extraFilters, 'tag_ids');
    return db.taskDao
        .watchPage(
          badgeModeId: badgeModeId,
          companyId: companyId,
          offset: 0,
          limit: pageSize * loadedPages,
          search: search,
          states: states,
          sortField: sortField,
          sortAscending: sortAscending,
          clientId: clientId,
          projectId: projectId,
          clientIds: parseClientIdFilter(extraFilters),
          statusIds: parseCsvFilter(extraFilters, 'task_status'),
          projectIds: parseCsvFilter(extraFilters, 'project_tasks'),
          customValues1: customFilters[1] ?? const {},
          customValues2: customFilters[2] ?? const {},
          customValues3: customFilters[3] ?? const {},
          customValues4: customFilters[4] ?? const {},
          dueDateWindow: _dueDateWindow(extraFilters),
        )
        .map((rows) {
          final items = rows.map(_fromRow);
          if (tagIds.isEmpty) return items.toList(growable: false);
          return items
              .where((t) => matchesTagIdFilter(t.tagIds, tagIds))
              .toList(growable: false);
        });
  }

  /// Stream of tasks grouped by `status_id` for the kanban board. Empty
  /// keys are included so newly-created statuses with no tasks still get
  /// a column (the kanban VM joins this with the watch-all status stream).
  Stream<Map<String, List<Task>>> watchAllByStatus({
    required String companyId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    return db.taskDao
        .watchAllForKanban(companyId: companyId, states: states)
        .map((rows) {
          final result = <String, List<Task>>{};
          for (final row in rows) {
            final task = _fromRow(row);
            // Invoiced tasks are server-immutable; React excludes them from
            // the board so they can't be dragged / re-ordered. They remain
            // visible in the flat list views.
            if (task.isInvoiced) continue;
            result.putIfAbsent(task.statusId, () => <Task>[]).add(task);
          }
          return result;
        });
  }

  /// Flat, unpaginated stream of every task for a company in the given
  /// [states]. Backs the calendar / daily / weekly views, which group by each
  /// task's day in Dart. Unlike [watchAllByStatus] this does NOT drop invoiced
  /// tasks — invoiced work still occupies calendar days and timesheet cells
  /// (rendered read-only). Reuses the kanban DAO query; the `status_order`
  /// sort is irrelevant here since the views re-sort by time-entry start.
  Stream<List<Task>> watchAllActive({
    required String companyId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    return db.taskDao
        .watchAllForKanban(companyId: companyId, states: states)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// The single most-recently-updated running task, or null. Backs the
  /// global running-timer pill (mounted in `AppShell`).
  ///
  /// [exceptTaskId] leaves out the task whose edit screen is open: its form
  /// carries its own timer, and a Stop there is a draft until Save
  /// (invoiceninja/app#204).
  Stream<Task?> watchRunning({
    required String companyId,
    String? exceptTaskId,
  }) {
    return db.taskDao
        .watchRunning(companyId: companyId, exceptId: exceptTaskId)
        .map((row) => row == null ? null : _fromRow(row));
  }

  /// Running tasks, most recently updated first, at most [limit] — the
  /// home-screen Timer widget.
  Stream<List<Task>> watchRunningList({
    required String companyId,
    required int limit,
  }) => db.taskDao
      .watchRunningList(companyId: companyId, limit: limit)
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  /// The most recently updated tasks a timer could be started on again — the
  /// idle Timer widget's "resume" rows.
  Stream<List<Task>> watchRecentlyWorked({
    required String companyId,
    required int limit,
  }) => db.taskDao
      .watchRecentlyWorked(companyId: companyId, limit: limit)
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  /// How much further back than asked the two below look: time can be entered
  /// ahead of the day it is for, and its task not touched again.
  static const _enteredAhead = Duration(days: 31);

  /// [userId]'s own tasks that can hold time worked since [since] — see
  /// [TaskDao.watchChangedSince]. [enteredAhead] is how much further back to
  /// look for time entered ahead of its day; a caller that only needs the
  /// days it shows (the device-calendar meetings) passes a small margin, so
  /// an old day doesn't watch every task changed since.
  Stream<List<Task>> watchWorkedSince({
    required String companyId,
    required DateTime since,
    required String userId,
    Duration enteredAhead = _enteredAhead,
  }) => db.taskDao
      .watchChangedSince(
        companyId: companyId,
        since: dateToEpochSeconds(since.subtract(enteredAhead)),
        userId: userId,
      )
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  /// `TaskDao.uninvoiced`.
  Future<List<Task>> uninvoiced({
    required String companyId,
    required int limit,
  }) async => [
    for (final row in await db.taskDao.uninvoiced(
      companyId: companyId,
      limit: limit,
    ))
      _fromRow(row),
  ];

  /// The tasks that aren't [userId]'s own and can still hold time of theirs
  /// worked since [since] — see [TaskDao.othersChangedSince].
  Future<List<Task>> othersWorkedSince({
    required String companyId,
    required DateTime since,
    required String userId,
    required Iterable<String> ids,
  }) async => [
    for (final row in await db.taskDao.othersChangedSince(
      companyId: companyId,
      since: dateToEpochSeconds(since.subtract(_enteredAhead)),
      userId: userId,
      ids: ids,
    ))
      _fromRow(row),
  ];

  /// Fetches every task that can hold time worked since [since], in any state,
  /// into the cache. Throws when it could not read to the end, for good with
  /// [TooManyWorkedTasksException].
  ///
  /// Leaves the list's sync cursor alone: these are not its pages, and moving
  /// it past changes nobody has read yet would lose them.
  Future<void> fetchWorkedSince({
    required String companyId,
    required DateTime since,
  }) async {
    const perPage = 100;
    void sameCompany() {
      if (companyStillActive(companyId)) return;
      throw CompanySwitchedException(
        expected: companyId,
        active: activeCompanyId?.call(),
        entityType: entityTypeName,
      );
    }

    for (var page = 1; page <= 50; page++) {
      // Before as well: a switch tells its listeners before the token changes,
      // and a request made in between brings the old company's tasks, which
      // the check after it would take for the new one's.
      sameCompany();
      final result = await api.list(
        page: page,
        perPage: perPage,
        sinceUpdatedAt: dateToEpochSeconds(since.subtract(_enteredAhead)),
        filters: const {'include': 'documents'},
      );
      sameCompany();
      final items = result.data.data;
      // Never over a newer copy, which a save may have written meanwhile.
      final stored = await db.taskDao.updatedAtAmong(
        companyId: companyId,
        ids: [for (final a in items) a.id],
      );
      await db.taskDao.upsertAllPreservingDirty(
        companyId: companyId,
        byId: {
          for (final a in items)
            if (a.updatedAt >= (stored[a.id] ?? 0))
              a.id: _apiToCompanion(a, companyId),
        },
      );
      if (items.length < perPage) return;
    }
    throw TooManyWorkedTasksException(since);
  }

  Stream<int> watchCount({required String companyId}) =>
      db.taskDao.watchCount(companyId: companyId);

  /// Live count behind this entity's sidebar counter badge. [modeId] is one of
  /// the entity's `SidebarBadgeMode` ids; [currentUserId] is read only by the
  /// `assigned_to_me` mode.
  Stream<int> watchBadgeCount({
    required String companyId,
    String modeId = kBadgeModeTotal,
    String currentUserId = '',
  }) => db.taskDao.watchBadgeCount(
    companyId: companyId,
    modeId: modeId,
    currentUserId: currentUserId,
  );

  /// Active, non-deleted tasks for a single project. Backs the "Tasks"
  /// card on the Project detail screen.
  ///
  /// [activeClientsOnly]: see `TaskDao.watchForProject`. [includeArchived]
  /// adds the archived tasks (not deleted), as the server's project hours do.
  Stream<List<Task>> watchForProject({
    required String companyId,
    required String projectId,
    bool activeClientsOnly = false,
    bool includeArchived = false,
  }) {
    if (projectId.isEmpty) {
      return Stream<List<Task>>.value(const <Task>[]);
    }
    return db.taskDao
        .watchForProject(
          companyId: companyId,
          projectId: projectId,
          activeClientsOnly: activeClientsOnly,
          includeArchived: includeArchived,
        )
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// One-shot batch read by id — one query instead of N `watchByRealId`
  /// subscriptions. Backs the "which projects does this invoice already
  /// show?" lookup behind the Add-to-invoice paths. Ids the cache doesn't
  /// hold are simply absent from the result.
  Future<List<Task>> getByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    final rows = await db.taskDao.getByIds(companyId: companyId, ids: ids);
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Stream<Task?> watchByRealId({
    required String companyId,
    required String id,
  }) => db.taskDao
      .watchById(companyId: companyId, id: id)
      .map((row) => row == null ? null : _fromRow(row));

  Future<bool> ensurePageLoaded({
    required String companyId,
    required int page,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Map<String, Set<String>> extraFilters = const {},
    bool ignoreCursor = false,
    // Off only for the Task Items report: the server's task report keeps the
    // tasks of a deleted client, and a report built on the device must not
    // lose that time.
    bool excludeDeletedClients = true,
  }) => ensurePageLoadedTemplate(
    companyId: companyId,
    page: page,
    pageSize: pageSize,
    search: search,
    states: states,
    extraFilters: extraFilters,
    ignoreCursor: ignoreCursor,
    excludeDeletedClients: excludeDeletedClients,
    // `?include=documents` — same rationale as Project/Client/Expense.
    staticFilters: const {'include': 'documents'},
    listCall: api.list,
    itemsOf: (l) => l.data,
    idOf: (a) => a.id,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) =>
        db.taskDao.upsertAllPreservingDirty(companyId: companyId, byId: byId),
  );

  Future<void> refreshAll({required String companyId, bool full = false}) =>
      refreshAllTemplate(
        companyId: companyId,
        full: full,
        fetchPage: ensurePageLoaded,
      );

  Future<SaveResult<Task>> create({
    required String companyId,
    required Task draft,
    String? existingTempId,
  }) async {
    final tmpId = existingTempId ?? mintTempId();
    // An inline-created tag whose create round-tripped while this form was open
    // has had its tmp row deleted, so the draft's id names nothing. Rebind it
    // through `id_remap` before anything reads it — see `canonicalizeTagIds`.
    final stored = draft.copyWith(
      id: tmpId,
      tagIds: await canonicalizeTagIds(draft.tagIds),
      // See `save` — one sorted list feeds both `is_running` and `payload`.
      timeLog: sortTimeLog(draft.timeLog),
    );
    // Resolved OUTSIDE the transaction — see TagNameResolver.
    final tagNames = await resolveTagNames(companyId, stored.tagIds);

    final since = _runningSince(stored);
    if (since != null) onTimerStartedHere?.call(companyId, tmpId, since);
    var rowId = 0;
    await db.transaction(() async {
      final companion = _domainToCompanion(
        stored,
        companyId,
        isDirty: true,
        tagNames: tagNames,
      );
      await db.taskDao.upsert(companion);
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
    onTimeLogged?.call(companyId, [
      (taskId: tmpId, before: const [], after: stored.timeLog),
    ]);
    return SaveResult(entity: stored, outboxRowId: rowId);
  }

  Future<SaveResult<Task>> save({
    required String companyId,
    required Task task,
  }) async {
    // The rebind the record's id gets below, for the tags it references —
    // see `canonicalizeTagIds`. Unconditional: a `!=` here would be List
    // *identity*, correct only by an invariant nothing enforces, and the copy
    // is free when nothing changed.
    task = task.copyWith(tagIds: await canonicalizeTagIds(task.tagIds));

    // Normalize the log ONCE, here at the domain boundary — never inside
    // `TimeEntry.encodeLog`. `_domainToCompanion` writes the `is_running`
    // COLUMN from `t.isRunning` (this list's `.last`) and the `payload` from
    // `toApiJson`, and `_fromRow` rebuilds the domain out of that payload. Sort
    // in the encoder and the two disagree the moment an unsorted list is
    // saved: `watchRunning` / `watchRunningCount` / `runningTaskIds` read the
    // column and say "running" while `RunningTimerPill` and
    // [stopRunningTimer] read the payload and say "not" — so the badge counts
    // a timer that no surface can stop. `weekly_merge.applyCellEditToLogs`
    // and `TaskEditViewModel.addEntry` can both produce such a list.
    task = task.copyWith(timeLog: sortTimeLog(task.timeLog));

    // Resolved OUTSIDE the transaction — see TagNameResolver.
    final tagNames = await resolveTagNames(companyId, task.tagIds);
    // A session this save starts — read only when it leaves one running.
    final runningSince = _runningSince(task);
    final wasRunningSince = runningSince == null || onTimerStartedHere == null
        ? null
        : _runningSince(
            (await db.taskDao.getByIds(
              companyId: companyId,
              ids: [await resolveId(task.id)],
            )).map(_fromRow).firstOrNull,
          );
    // Told before the write, so whoever the write wakes already knows.
    if (runningSince != null &&
        (wasRunningSince == null ||
            !wasRunningSince.isAtSameMomentAs(runningSince))) {
      onTimerStartedHere?.call(
        companyId,
        await resolveId(task.id),
        runningSince,
      );
    }
    final before = onTimeLogged == null
        ? const <TimeEntry>[]
        : await _logBefore(companyId, task.id);
    late SaveResult<Task> result;
    await db.transaction(() async {
      result = await _write(companyId, task, tagNames);
    });
    onTimeLogged?.call(companyId, [
      (taskId: result.entity.id, before: before, after: result.entity.timeLog),
    ]);
    return result;
  }

  /// Saves [tasks] in order as one outbox batch (`docs/sync.md` § A change
  /// queued in a batch waits for the batch's earlier rows): each goes only
  /// once those before it have landed, and dies if one of them failed. Moving
  /// time between tasks offline (`docs/entry-bulk-edit.md`) queues the task
  /// that gains it first, so the one that loses it is never emptied before
  /// the time is safe elsewhere. A task gaining a running timer here is not
  /// announced as started (no batch starts one).
  Future<List<SaveResult<Task>>> saveInOrder({
    required String companyId,
    required List<Task> tasks,
  }) async {
    final ready = <(Task, String)>[];
    for (var task in tasks) {
      task = task.copyWith(
        tagIds: await canonicalizeTagIds(task.tagIds),
        timeLog: sortTimeLog(task.timeLog),
      );
      ready.add((task, await resolveTagNames(companyId, task.tagIds)));
    }
    final batchId = timeMoveBatchId(uuid.v4(), gainsId: tasks.first.id);
    final results = <SaveResult<Task>>[];
    final before = await _logsBefore(companyId, ready);
    await db.transaction(() async {
      for (final (task, tagNames) in ready) {
        results.add(await _write(companyId, task, tagNames, batchId: batchId));
      }
    });
    _tellLogged(companyId, before, [for (final r in results) r.entity]);
    return results;
  }

  /// Merges offline (docs/entry-bulk-edit.md): [keep] saved with all the
  /// time, then each of [others] emptied and archived, as one outbox batch in
  /// that order. Each later row waits for those before it and dies if one
  /// fails, so the others are never emptied unless the kept task took the
  /// time. Not deleted, which asks for a password; emptied, or a report
  /// would count the time twice.
  Future<void> queueMerge({
    required String companyId,
    required Task keep,
    required List<Task> others,
  }) async {
    final ready = <(Task, String)>[];
    for (var task in [
      keep,
      for (final o in others) o.copyWith(timeLog: const []),
    ]) {
      task = task.copyWith(
        tagIds: await canonicalizeTagIds(task.tagIds),
        timeLog: sortTimeLog(task.timeLog),
      );
      ready.add((task, await resolveTagNames(companyId, task.tagIds)));
    }
    final batchId = timeMoveBatchId(uuid.v4(), gainsId: keep.id);
    final before = await _logsBefore(companyId, ready);
    final written = <Task>[];
    await db.transaction(() async {
      for (final (task, tagNames) in ready) {
        written.add(
          (await _write(companyId, task, tagNames, batchId: batchId)).entity,
        );
      }
      for (final o in others) {
        if (o.archivedAt != null) continue;
        await db.taskDao.setArchived(
          companyId: companyId,
          id: o.id,
          atEpochSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        );
        await enqueueMutation(
          companyId: companyId,
          entityId: o.id,
          kind: MutationKind.archive,
          payload: {'id': o.id},
          batchId: batchId,
        );
      }
    });
    _tellLogged(companyId, before, written);
  }

  Future<List<List<TimeEntry>>> _logsBefore(
    String companyId,
    List<(Task, String)> tasks,
  ) async => [
    if (onTimeLogged != null)
      for (final (task, _) in tasks) await _logBefore(companyId, task.id),
  ];

  void _tellLogged(
    String companyId,
    List<List<TimeEntry>> before,
    List<Task> written,
  ) {
    if (before.length != written.length) return;
    onTimeLogged?.call(companyId, [
      for (final (i, t) in written.indexed)
        (taskId: t.id, before: before[i], after: t.timeLog),
    ]);
  }

  /// The write of a [save], inside its transaction.
  Future<SaveResult<Task>> _write(
    String companyId,
    Task task,
    String tagNames, {
    String? batchId,
  }) async {
    {
      // If this entity's offline create already drained while the edit
      // form was open, id_remap now points the tmp id at the real row (the
      // tmp row was deleted). Saving under the stale tmp id would resurrect
      // it as a ghost duplicate — and deleting that ghost would delete the
      // real entity via the remap. Rebind to the real id first — in the
      // transaction: the landing commits its remap in one, so it cannot
      // land between this read and the write. (The tags above stay outside:
      // see TagNameResolver.)
      final resolvedId = await resolveId(task.id);
      if (resolvedId != task.id) {
        // The create landed while the form was open: keep the number it
        // got (docs/after-saving.md).
        task = task.copyWith(
          id: resolvedId,
          number: await numberKeptOnRebind(
            draftNumber: task.number,
            storedNumber: () async => (await db.taskDao.getByIds(
              companyId: companyId,
              ids: [resolvedId],
            )).map(_fromRow).firstOrNull?.number,
          ),
        );
      }
      final companion = _domainToCompanion(
        task,
        companyId,
        isDirty: true,
        tagNames: tagNames,
      );
      await db.taskDao.upsert(companion);
      if (batchId == null) {
        // A change of this task still queued in a batch (time moved or
        // merged offline) takes this save's body where it stands: same row,
        // same place, same batch. Replacing it with a new row would leave
        // the batch — the side losing the time would then go without waiting
        // for the side gaining it, or the gaining side would go after it
        // (docs/entry-bulk-edit.md).
        final batched = (await db.outboxDao.pendingRowsForEntity(
          companyId: companyId,
          entityType: entityTypeName,
          entityId: task.id,
          mutationKind: MutationKind.update.wireName,
        )).where((r) => r.batchId != null).lastOrNull;
        if (batched != null &&
            await db.outboxDao.updatePayload(
              id: batched.id,
              payload: jsonEncode(_updateBody(task)),
            )) {
          return SaveResult(entity: task, outboxRowId: batched.id);
        }
      }
      await dedupPendingMutations(
        companyId: companyId,
        entityId: task.id,
        kind: MutationKind.update,
      );
      final rowId = await enqueueMutation(
        companyId: companyId,
        entityId: task.id,
        kind: MutationKind.update,
        payload: _updateBody(task),
        batchId: batchId,
      );
      return SaveResult(entity: task, outboxRowId: rowId);
    }
  }

  /// What a save sends: never `invoice_id`, which only the invoice's own save
  /// sets. The server accepts one only with the invoice's own client
  /// (`Request::invoice_id`), so a task with no client, or another one, could
  /// save nothing at all; and a blank one, from a device that has not heard
  /// that the task was invoiced, takes it off its invoice, to be billed again.
  static Map<String, dynamic> _updateBody(Task task) =>
      task.toApiJson(preserveTempId: true)..remove('invoice_id');

  /// Mass-update one whitelisted column on [task] — the `bulk_update` bulk
  /// action, fired once per selected task by the list view model. Writes the
  /// patched row to Drift (`is_dirty=true`) so the change shows at once, then
  /// queues a per-id `MutationKind.bulkUpdate` row carrying `column` +
  /// `new_value`. See `ClientRepository.bulkUpdate`, which this mirrors —
  /// including not deduplicating, since two bulk updates may set different
  /// columns.
  ///
  /// An invoiced task is left alone: `TaskRepository::bulkUpdate` filters to
  /// `invoice_id IS NULL`, so a local patch would show a change the server
  /// never makes. [projectClientId] is the picked project's client, which the
  /// server moves the task onto with it.
  Future<void> bulkUpdate({
    required String companyId,
    required Task task,
    required String column,
    required String newValue,
    String? projectClientId,
  }) async {
    if (task.invoiceId.isNotEmpty) return;
    final patched = taskWithBulkUpdate(
      task,
      column,
      newValue,
      projectClientId: projectClientId,
    );
    await db.transaction(() async {
      await db.taskDao.upsert(
        _domainToCompanion(patched, companyId, isDirty: true),
      );
      await enqueueMutation(
        companyId: companyId,
        entityId: task.id,
        kind: MutationKind.bulkUpdate,
        payload: {'id': task.id, 'column': column, 'new_value': newValue},
      );
    });
  }

  /// Surgical "stop the running entry, save through the outbox" — used by
  /// the global running-timer pill, where building the modified `Task`
  /// inline in the widget would duplicate the read-modify-write the repo
  /// already understands. The outbox payload is still the full task (via
  /// the standard `save` path); a future v2 optimization can swap to a
  /// targeted `MutationKind.stopTimer` that ships only `time_log`, but
  /// today this centralizes the logic in one place.
  ///
  /// [only], when given, leaves a task it refuses running — the pill's
  /// "Stop all" passes the user's edit rule, since the server refuses (401)
  /// the save of a task they may not edit.
  ///
  /// [stopAt] is when the stop was asked for, for a stop that reaches the app
  /// later than it was made — a home-screen widget's Stop is applied when the
  /// app next runs, and stamping `now` would bill the hours in between. It is
  /// clamped to the entry: never before its start, never in the future.
  /// [runningSince], when given, is the running entry's start as the caller
  /// saw it; a task whose running entry starts elsewhere — stopped and
  /// restarted on another device since — is left alone.
  ///
  /// Returns what happened — a widget's queued Stop tells the user only when
  /// the timer was changed elsewhere ([TimerStopResult.changedElsewhere]).
  Future<TimerStopResult> stopRunningTimer({
    required String companyId,
    required String taskId,
    bool Function(Task task)? only,
    DateTime? stopAt,
    DateTime? runningSince,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: taskId)
        .first;
    if (row == null) return TimerStopResult.missing;
    final task = _fromRow(row);
    if (task.timeLog.isEmpty || !task.timeLog.last.isRunning) {
      return TimerStopResult.notRunning;
    }
    if (only != null && !only(task)) return TimerStopResult.refused;
    final start = task.timeLog.last.start;
    // To the second: the wire log holds whole seconds, so a start the server
    // has echoed has lost the milliseconds a watch's own tap time still has.
    if (runningSince != null &&
        (start == null || !_sameSecond(start, runningSince))) {
      return TimerStopResult.changedElsewhere;
    }
    final now = DateTime.now();
    var stop = stopAt ?? now;
    if (stop.isAfter(now)) stop = now;
    if (start != null && stop.isBefore(start)) stop = start;
    final entries = <TimeEntry>[...task.timeLog];
    entries[entries.length - 1] = entries.last.copyWith(stop: stop);
    await save(
      companyId: companyId,
      task: task.copyWith(timeLog: entries),
    );
    return TimerStopResult.stopped;
  }

  /// Start [taskId]'s timer through the outbox, consuming a booking rather
  /// than adding a second entry beside it.
  ///
  /// Every start path funnels here (the inline toggles, the bulk toolbar, and
  /// the ⋮ menu via `TaskActions`), because appending blindly is not merely
  /// untidy: `Request::checkTimeLog` rejects a running entry that precedes
  /// anything, so a plain append on a task with a future booking is a
  /// guaranteed 422 and a dead outbox row — and once that booking's window has
  /// passed the append *succeeds* and silently bills hours nobody worked.
  /// [planTaskStart] owns the decision; this owns the write.
  ///
  /// [confirmClaim] is the caller's answer to
  /// [TaskStartResult.needsConfirmation]: without it, a booking on another day
  /// or one that has already passed writes **nothing**, so the bulk toolbar —
  /// which cannot prompt — can never eat a booking. [startStatusId] is applied
  /// to any start this call writes, and [claimStatusId] only when a booking is
  /// actually claimed; both are resolved by the caller because
  /// `builtInTaskStatusKey` lives in `lib/ui` and `layering_test` forbids
  /// reaching it from here. The bulk toolbar passes neither, so a bulk start
  /// never moves a status.
  ///
  /// [roundUpSeconds] is the server's round-up interval for this task's client
  /// (`taskRoundUpSeconds`), resolved by the caller from the rows it already
  /// watches: with it, a Start inside the rounded tail of the entry just
  /// stopped continues that entry ([TaskStartResult.resumed]) instead of being
  /// blocked as an overlap (invoiceninja/app#220). The default, 1, never
  /// resumes.
  ///
  /// [startAt] is when the start was asked for, for one that reaches the app
  /// later than it was made — a quick start from the Lock Screen or a Control,
  /// whose clock has been running there since the tap. The plan is made as of
  /// that moment (never later than now), and anything but a plain start —
  /// a booking to claim, an entry logged since — is [TaskStartResult.blocked]
  /// with nothing written.
  ///
  /// [claimFrom] is the answer to a live booking (the phone's booking prompt,
  /// or an answer the watch was offered): [TaskClaimFrom.booking] keeps the
  /// booked start. With [startAt], a claim is allowed only when the caller
  /// names the booking it was offered ([bookedStart], whole seconds) and the
  /// plan as of [startAt] claims exactly that booking, the same day; anything
  /// else is [TaskStartResult.blocked] with nothing written.
  Future<TaskStartResult> startTimer({
    required String companyId,
    required String taskId,
    bool confirmClaim = false,
    String? claimStatusId,
    String? startStatusId,
    int roundUpSeconds = 1,
    DateTime? startAt,
    TaskClaimFrom claimFrom = TaskClaimFrom.now,
    DateTime? bookedStart,
    String? description,
    bool? billable,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: taskId)
        .first;
    if (row == null) return TaskStartResult.noop;
    final task = _fromRow(row);
    // Refuse invoiced (server-immutable), already-running, and soft-deleted
    // tasks — no path should re-arm a timer on a deleted row.
    if (task.isInvoiced || task.isRunning || task.isDeleted) {
      return TaskStartResult.noop;
    }

    final plan = planTaskStart(
      task.timeLog,
      // The repository's injectable clock, not `DateTime.now()`: this decision
      // turns on the calendar day (claim vs. claimOtherDay), so a test that
      // cannot stub it cannot cover a midnight boundary — and two of them were
      // wall-clock flaky against a real one.
      now: startAt == null || startAt.isAfter(now()) ? now() : startAt,
      dueDate: task.dueDate,
      estimatedSeconds: task.estimatedSeconds,
      roundUpSeconds: roundUpSeconds,
      claimFrom: claimFrom,
    );
    if (plan.outcome == TaskStartOutcome.blocked) {
      return TaskStartResult.blocked;
    }
    // A start made earlier is a plain one, or the claim of the very booking
    // it was offered: as of a past moment, an entry logged since reads as a
    // booking, and claiming that would turn worked time into the running
    // entry.
    if (startAt != null) {
      final claimedStart = plan.claimed?.start;
      final ok = bookedStart == null
          ? plan.outcome == TaskStartOutcome.append ||
                plan.outcome == TaskStartOutcome.resume
          // An answer to a booking claims that booking or nothing: a plain
          // start in its place would bill something the user didn't pick.
          : plan.outcome == TaskStartOutcome.claim &&
                claimedStart != null &&
                _sameSecond(claimedStart, bookedStart);
      if (!ok) return TaskStartResult.blocked;
    }
    final needsConfirm =
        plan.outcome == TaskStartOutcome.claimOtherDay ||
        plan.outcome == TaskStartOutcome.claimLate;
    if (needsConfirm && !confirmClaim) return TaskStartResult.needsConfirmation;

    var entries = plan.entries;
    // A pinned timer's own description and Billable, on a new session only:
    // a claimed booking keeps the note it was booked with, and a resume the
    // entry it continues (docs/pinned-timers.md).
    if (plan.outcome == TaskStartOutcome.append &&
        entries.isNotEmpty &&
        (description != null || billable != null)) {
      entries = [
        ...entries.take(entries.length - 1),
        entries.last.copyWith(
          description: description ?? entries.last.description,
          billable: billable ?? entries.last.billable,
        ),
      ];
    }
    var next = task.copyWith(timeLog: entries);
    if (startStatusId != null && startStatusId.isNotEmpty) {
      next = next.copyWith(statusId: startStatusId);
    } else if (plan.claimed != null &&
        claimStatusId != null &&
        claimStatusId.isNotEmpty) {
      next = next.copyWith(statusId: claimStatusId);
    }
    await save(companyId: companyId, task: next);
    if (plan.outcome == TaskStartOutcome.resume) return TaskStartResult.resumed;
    return plan.claimed == null
        ? TaskStartResult.started
        : TaskStartResult.claimed;
  }

  /// The task the user is due on site for right now: a booking whose window
  /// contains `now`, with nothing running. Null when there is none.
  ///
  /// The shell pill is the app's only always-present task control and it
  /// renders nothing unless a timer is going — which is exactly backwards for
  /// someone standing outside a customer's house with one hand free. Ordered
  /// by the booking's start so the pill names the job that began soonest, not
  /// whichever row was touched last.
  ///
  /// [exceptTaskId] as in [watchRunning].
  Stream<Task?> watchDueNow({
    required String companyId,
    String? exceptTaskId,
  }) => db.taskDao.watchBooked(companyId: companyId).map((rows) {
    final asOf = DateTime.now();
    final due = <Task>[];
    for (final row in rows) {
      if (row.id == exceptTaskId) continue;
      final task = _fromRow(row);
      if (task.scheduleStateAt(asOf) == TaskScheduleState.dueNow) {
        due.add(task);
      }
    }
    if (due.isEmpty) return null;
    // By the BOOKING's start, not `timeLog.first` — the earliest entry is
    // often a worked block hours before it, so the pill named whichever job
    // had the oldest history rather than the one the user is due at.
    DateTime bookedStart(Task t) => t.timeLog
        .where((e) => !e.isRunning && e.stop!.isAfter(asOf))
        .map((e) => e.start!)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    due.sort((a, b) => bookedStart(a).compareTo(bookedStart(b)));
    return due.first;
  });

  /// Every task with a booking that hasn't ended (the SQL superset
  /// [watchDueNow] picks from): what the watch offers as booked jobs
  /// (docs/watch-apps.md), even when nothing touched them lately.
  Stream<List<Task>> watchBookedTasks({required String companyId}) => db.taskDao
      .watchBooked(companyId: companyId)
      .map((rows) => [for (final row in rows) _fromRow(row)]);

  /// Undo a Stop made outside the app: run the session that started at
  /// [runningSince] again, from its own start, so the time since the stop is
  /// billed as worked. Only while that session is still the task's last entry
  /// and the task isn't running — a timer started or edited since is left
  /// alone. Through the outbox, like every timer write.
  Future<TimerReopenResult> reopenStoppedTimer({
    required String companyId,
    required String taskId,
    required DateTime runningSince,
    bool Function(Task task)? only,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: taskId)
        .first;
    if (row == null) return TimerReopenResult.missing;
    final task = _fromRow(row);
    if (task.isRunning) return TimerReopenResult.running;
    if (task.isInvoiced || task.isDeleted) return TimerReopenResult.refused;
    if (only != null && !only(task)) return TimerReopenResult.refused;
    final log = sortTimeLog(task.timeLog);
    final last = log.lastOrNull;
    // Second resolution: the wire log holds whole seconds.
    int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    if (last == null ||
        last.start == null ||
        last.stop == null ||
        secs(last.start!) != secs(runningSince)) {
      return TimerReopenResult.changedElsewhere;
    }
    final entries = [...log]..[log.length - 1] = last.copyWith(stop: null);
    if (timeLogProblem(entries) != null) {
      return TimerReopenResult.changedElsewhere;
    }
    await save(
      companyId: companyId,
      task: task.copyWith(timeLog: entries),
    );
    return TimerReopenResult.reopened;
  }

  /// Take back a start made outside the app — a watch's Cancel or Wrong
  /// task? (docs/watch-apps.md): the running entry that start made goes,
  /// only while it is still the task's last entry, running, and begun at
  /// [runningSince] (to the second). A start that claimed a booking puts the
  /// booking back instead ([bookedStart]–[bookedEnd]), so nothing booked is
  /// lost. Through the outbox, like every timer write.
  ///
  /// [startedAt] is when the start being taken back began (its tap, or the
  /// booked start it kept). A running entry that began before it was not
  /// made by that start: it is a rounded entry the start resumed
  /// (docs/task-scheduling.md § A Start inside the rounding tail), holding
  /// work from before. Removing it would delete that work, so it is put back
  /// as it was, stopped at [restoreStop] (its stop before the resume), or,
  /// with no [restoreStop], left alone ([TimerCancelResult.changedElsewhere]).
  Future<TimerCancelResult> cancelStartedTimer({
    required String companyId,
    required String taskId,
    required DateTime runningSince,
    DateTime? bookedStart,
    DateTime? bookedEnd,
    DateTime? startedAt,
    DateTime? restoreStop,
    bool Function(Task task)? only,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: taskId)
        .first;
    if (row == null) return TimerCancelResult.missing;
    final task = _fromRow(row);
    final log = sortTimeLog(task.timeLog);
    final last = log.lastOrNull;
    if (last == null || !last.isRunning) return TimerCancelResult.notRunning;
    if (task.isInvoiced || task.isDeleted) return TimerCancelResult.refused;
    if (only != null && !only(task)) return TimerCancelResult.refused;
    if (last.start == null || !_sameSecond(last.start!, runningSince)) {
      return TimerCancelResult.changedElsewhere;
    }
    int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    final resumed = startedAt != null && secs(last.start!) < secs(startedAt);
    final TimeEntry? restore;
    if (resumed) {
      // Work from before this start: stopped where it was, never removed.
      if (restoreStop == null || restoreStop.isBefore(last.start!)) {
        return TimerCancelResult.changedElsewhere;
      }
      restore = last.copyWith(stop: restoreStop);
    } else {
      restore = bookedStart != null && bookedEnd != null
          ? last.copyWith(start: bookedStart, stop: bookedEnd)
          : null;
    }
    final entries = [...log]..removeLast();
    if (restore != null) entries.add(restore);
    final next = sortTimeLog(entries);
    if (timeLogProblem(next) != null) return TimerCancelResult.changedElsewhere;
    await save(
      companyId: companyId,
      task: task.copyWith(timeLog: next),
    );
    return TimerCancelResult.cancelled;
  }

  /// Put a task's `time_log` and status back — the inverse of a claim, for the
  /// Undo on its toast.
  ///
  /// Re-reads the row and restores **only** those two fields. Handing `save` a
  /// whole `Task` captured before the claim would also rewrite the
  /// description, rate, tags, client, assignee and custom fields to their
  /// values at that moment — and PUT them — so a sync landing inside the
  /// toast's few seconds would be silently reverted.
  Future<void> restoreTimeLog({
    required String companyId,
    required String taskId,
    required List<TimeEntry> timeLog,
    required String statusId,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: taskId)
        .first;
    if (row == null) return;
    final task = _fromRow(row);
    await save(
      companyId: companyId,
      task: task.copyWith(timeLog: timeLog, statusId: statusId),
    );
  }

  /// Save [next] as the task's log, only if its log is still [expected] — the
  /// one a timeline drag, or its Undo, was worked out from
  /// (docs/timeline-lane.md). Re-reads the row and changes only the log, and
  /// the due date when [dueDate] is given ([setDueDate]), so a sync landing
  /// mid-drag is never written over: the lane redraws from it instead.
  Future<TimeLogReplaceResult> replaceTimeLog({
    required String companyId,
    required String taskId,
    required List<TimeEntry> expected,
    required List<TimeEntry> next,
    bool setDueDate = false,
    Date? dueDate,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: await resolveId(taskId))
        .first;
    if (row == null) return TimeLogReplaceResult.missing;
    final task = _fromRow(row);
    if (task.isDeleted) return TimeLogReplaceResult.missing;
    if (task.isInvoiced) return TimeLogReplaceResult.refused;
    if (!listEquals(sortTimeLog(task.timeLog), sortTimeLog(expected))) {
      return TimeLogReplaceResult.changedElsewhere;
    }
    if (timeLogProblem(next) != null) return TimeLogReplaceResult.invalid;
    await save(
      companyId: companyId,
      task: task.copyWith(
        timeLog: next,
        dueDate: setDueDate ? dueDate : task.dueDate,
      ),
    );
    return TimeLogReplaceResult.saved;
  }

  /// Live count of running timers for the company (backs the global pill's
  /// concurrent-timer badge — `watchRunning` only surfaces one).
  /// [exceptTaskId] as in [watchRunning].
  Stream<int> watchRunningCount({
    required String companyId,
    String? exceptTaskId,
  }) => db.taskDao.watchRunningCount(
    companyId: companyId,
    exceptId: exceptTaskId,
  );

  /// Stop every running timer for the company (the pill's "Stop all") —
  /// every one [only] admits, when given (see [stopRunningTimer]).
  /// Sequential so each stop lands as its own outbox row.
  Future<void> stopAllRunning({
    required String companyId,
    bool Function(Task task)? only,
  }) async {
    final ids = await db.taskDao.runningTaskIds(companyId: companyId);
    for (final id in ids) {
      await stopRunningTimer(companyId: companyId, taskId: id, only: only);
    }
  }

  /// Move one task to [statusId] — the list row's Change Status. Reads the
  /// task afresh, so a row tapped a moment ago cannot write back anything
  /// else. False when there is nothing to change, or the server will not edit
  /// the task: a deleted one, or an invoiced one while the company locks them.
  Future<bool> setStatus({
    required String companyId,
    required String taskId,
    required String statusId,
  }) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: taskId)
        .first;
    if (row == null) return false;
    final task = _fromRow(row);
    if (task.isDeleted || task.statusId == statusId) return false;
    if (task.isInvoiced &&
        ((await db.companiesDao.byId(companyId))?.invoiceTaskLock ?? true)) {
      return false;
    }
    await save(
      companyId: companyId,
      task: task.copyWith(statusId: statusId),
    );
    return true;
  }

  /// Apply a kanban reorder optimistically + queue the server batch.
  ///
  /// [orderedByStatus] is the new layout: `{ statusId: [taskId, ...], ... }`
  /// with each list in the order the user just dropped them. Local rows
  /// get the new `status_id` + `status_order` written transactionally;
  /// one `MutationKind.reorder` row hits the outbox carrying the same
  /// payload the server expects on `/tasks/sort`.
  Future<void> reorder({
    required String companyId,
    required List<String> statusIds,
    required Map<String, List<String>> orderedByStatus,
  }) async {
    final flatUpdates = <({String taskId, String statusId, int order})>[];
    for (final statusId in statusIds) {
      final ids = orderedByStatus[statusId] ?? const <String>[];
      for (var i = 0; i < ids.length; i++) {
        flatUpdates.add((taskId: ids[i], statusId: statusId, order: i));
      }
    }

    await db.transaction(() async {
      // Preload every affected row in a single SELECT so we don't pay
      // for one watch-subscription per task. The companions we write
      // back also batch into a single `upsertAll` — Drift collapses the
      // statements internally, which matters when the user just dropped
      // a card that triggered a 50-task re-shuffle.
      final touchedIds = flatUpdates.map((u) => u.taskId);
      final rows = await db.taskDao.getByIds(
        companyId: companyId,
        ids: touchedIds,
      );
      final byId = {for (final r in rows) r.id: r};
      final companions = <TasksCompanion>[];
      for (final u in flatUpdates) {
        final existing = byId[u.taskId];
        if (existing == null) continue;
        // Rewrite the task row's denormalized status_id + status_order +
        // mark is_dirty so an inbound delta sync that brings down old
        // server ordering can't clobber the optimistic state.
        final domain = _fromRow(
          existing,
        ).copyWith(statusId: u.statusId, statusOrder: u.order);
        companions.add(_domainToCompanion(domain, companyId, isDirty: true));
      }
      await db.taskDao.upsertAll(companions);
      await enqueueMutation(
        companyId: companyId,
        entityId: kReorderEntityId,
        kind: MutationKind.reorder,
        payload: {'status_ids': statusIds, 'task_ids': orderedByStatus},
      );
    });
  }

  /// Clear the `is_dirty` flag on every task touched by a successful
  /// reorder POST. Called from the `MutationKind.reorder` custom-action
  /// handler in `services.dart`. Without this, the optimistic
  /// `is_dirty = true` set by [reorder] would survive forever — blocking
  /// inbound deltas from refreshing the rows.
  Future<void> clearDirtyForReorder({
    required String companyId,
    required Iterable<String> taskIds,
  }) async {
    await db.transaction(() async {
      final rows = await db.taskDao.getByIds(
        companyId: companyId,
        ids: taskIds,
      );
      if (rows.isEmpty) return;
      final companions = [
        for (final r in rows)
          r.toCompanion(true).copyWith(isDirty: const Value(false)),
      ];
      await db.taskDao.upsertAll(companions);
    });
  }

  @override
  Future<void> deleteLocalById({
    required String companyId,
    required String id,
  }) => db.taskDao.deleteById(companyId: companyId, id: id);

  @override
  BaseEntityDao<dynamic, dynamic> get localDao => db.taskDao;

  @override
  Future<void> applyCreateResponse({
    required String companyId,
    required String tempId,
    required TaskApi serverResponse,
  }) => applyCreateResponseTemplate(
    companyId: companyId,
    tempId: tempId,
    realId: serverResponse.id,
    companion: _apiToCompanion(serverResponse, companyId),
    upsert: db.taskDao.upsert,
    deleteById: (id) => db.taskDao.deleteById(companyId: companyId, id: id),
  );

  @override
  Future<void> applyUpdateResponse({
    required String companyId,
    required TaskApi serverResponse,
  }) async {
    await applyEchoTemplate(
      companyId: companyId,
      id: serverResponse.id,
      write: () =>
          db.taskDao.upsert(_apiToCompanion(serverResponse, companyId)),
    );
  }

  /// Force-refetch tasks by id (e.g. after an invoice billed/un-billed them —
  /// the server sets/clears their `invoice_id`). See [refreshByIdsTemplate].
  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    await refreshByIdsTemplate<TaskApi, TasksCompanion>(
      companyId: companyId,
      ids: ids,
      fetch: (id) async => (await api.get(id)).data,
      idOf: (a) => a.id,
      toCompanion: (a) => _apiToCompanion(a, companyId),
      upsert: (byId) =>
          db.taskDao.upsertAllPreservingDirty(companyId: companyId, byId: byId),
    );
  }

  @override
  Future<void> applyDeleteResponse({
    required String companyId,
    required String id,
  }) async {
    final existing = await db.taskDao
        .watchById(companyId: companyId, id: id)
        .first;
    if (existing == null) return;
    await db.taskDao.upsert(
      existing
          .toCompanion(true)
          .copyWith(isDeleted: const Value(true), isDirty: const Value(false)),
    );
  }

  /// Queue a document upload. Mirrors `ExpenseRepository.uploadDocument` —
  /// the dispatcher's `MutationKind.documentUpload` handler streams the
  /// local file via multipart upload.
  @override
  Future<void> uploadDocument({
    required String companyId,
    required String entityId,
    required UploadSource source,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentUpload,
      payload: {'entity_id': entityId, ...source.toPayload()},
    );
  }

  @override
  Future<void> deleteDocument({
    required String companyId,
    required String entityId,
    required String documentId,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentDelete,
      payload: {'entity_id': entityId, 'document_id': documentId},
    );
  }

  @override
  Future<void> setDocumentVisibility({
    required String companyId,
    required String entityId,
    required String documentId,
    required bool isPublic,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentVisibility,
      payload: {
        'entity_id': entityId,
        'document_id': documentId,
        'is_public': isPublic,
      },
    );
  }

  /// Drop a document from the task's local `documents` JSON column. Mirror
  /// of `ExpenseRepository.applyDocumentDeleted`.
  @override
  Future<void> applyDocumentDeleted({
    required String companyId,
    required String entityId,
    required String documentId,
  }) => applyDocumentDeletedTemplate(
    documentId: documentId,
    readDocuments: () => _readDocuments(companyId, entityId),
    writeDocuments: (json) => _writeDocuments(companyId, entityId, json),
  );

  /// Replace (or insert) one document in the task's local `documents` JSON
  /// column. Mirror of `ExpenseRepository.applyDocumentChanged`.
  @override
  Future<void> applyDocumentChanged({
    required String companyId,
    required String entityId,
    required DocumentApi document,
  }) => applyDocumentChangedTemplate(
    document: document,
    readDocuments: () => _readDocuments(companyId, entityId),
    writeDocuments: (json) => _writeDocuments(companyId, entityId, json),
  );

  // -------------------- conversions --------------------

  /// Apply this entity's slice of a `/refresh` DELTA envelope.
  ///
  /// A top-up, not a bundle: tasks still load page-by-page through
  /// `BaseEntityApi`. Upsert-only and dirty-preserving, the cursor is never
  /// marked full, and a row older than the one already stored is dropped —
  /// see `BaseEntityRepository.applyRefreshDeltaTemplate` and `docs/sync.md`
  /// § The refresh delta tops up the browsable tables.
  Future<void> applyRefreshDelta({
    required String companyId,
    required List<TaskApi> bundle,
  }) => applyRefreshDeltaTemplate<TaskApi, TasksCompanion>(
    companyId: companyId,
    bundle: bundle,
    idOf: (a) => a.id,
    updatedAtOf: (a) => a.updatedAt,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) =>
        db.taskDao.upsertAllPreservingDirty(companyId: companyId, byId: byId),
    storedUpdatedAt: db.taskDao.updatedAtAmong,
  );
  TasksCompanion _apiToCompanion(TaskApi a, String companyId) {
    // Sorted, because `_fromRow` rebuilds the domain through `Task.fromApi`,
    // which sorts — so deriving the COLUMN from the raw order would let the
    // two disagree for any server row whose log isn't already ordered. That is
    // the same desync `save` guards against, one mapper over.
    final entries = sortTimeLog(TimeEntry.parseLog(a.timeLog));
    final isRunning = entries.isNotEmpty && entries.last.isRunning;
    return TasksCompanion.insert(
      id: a.id,
      companyId: companyId,
      taskNumber: Value(a.number),
      description: Value(plainTextFromOwnParagraphs(a.description)),
      rate: Value(moneyString(a.rate)),
      clientId: Value(a.clientId),
      projectId: Value(a.projectId),
      invoiceId: Value(a.invoiceId),
      taskStatusId: Value(a.statusId),
      statusOrder: Value(a.statusOrder ?? 0),
      isRunning: Value(isRunning),
      updatedAt: a.updatedAt,
      createdAt: Value(a.createdAt),
      archivedAt: a.archivedAt > 0 ? Value(a.archivedAt) : const Value(null),
      customValue1: Value(a.customValue1),
      customValue2: Value(a.customValue2),
      customValue3: Value(a.customValue3),
      customValue4: Value(a.customValue4),
      isDirty: const Value(false),
      isDeleted: Value(a.isDeleted),
      documents: a.documents == null
          ? const Value.absent()
          : Value(jsonEncode(a.documents!.map((d) => d.toJson()).toList())),
      // Network response carries tag names — denormalize for local sort.
      tagNames: Value(joinTagNames(a.tags.map((t) => t.name))),
      payload: jsonEncode(a.toJson()),
    );
  }

  /// [tagNames] — pre-resolved denormalized sort key (see [_resolveTagNames]).
  /// Absent keeps the row's previous value on conflict-update; save/create
  /// pass it so a local tag edit doesn't leave the sort-by-tags column stale
  /// until the server echo (offline rows are dirty, so refreshes skip them).
  TasksCompanion _domainToCompanion(
    Task t,
    String companyId, {
    required bool isDirty,
    String? tagNames,
  }) {
    return TasksCompanion.insert(
      id: t.id,
      companyId: companyId,
      taskNumber: Value(t.number),
      description: Value(t.description),
      rate: Value(t.rate.toString()),
      clientId: Value(t.clientId),
      projectId: Value(t.projectId),
      invoiceId: Value(t.invoiceId),
      taskStatusId: Value(t.statusId),
      statusOrder: Value(t.statusOrder),
      isRunning: Value(t.isRunning),
      updatedAt: dateToEpochSeconds(t.updatedAt),
      createdAt: Value(dateToEpochSeconds(t.createdAt)),
      archivedAt: t.archivedAt == null
          ? const Value.absent()
          : Value(dateToEpochSeconds(t.archivedAt!)),
      customValue1: Value(t.customValue1),
      customValue2: Value(t.customValue2),
      customValue3: Value(t.customValue3),
      customValue4: Value(t.customValue4),
      isDirty: Value(isDirty),
      isDeleted: Value(t.isDeleted),
      documents: Value(
        jsonEncode(t.documents.map((d) => d.toApi().toJson()).toList()),
      ),
      tagNames: tagNames == null ? const Value.absent() : Value(tagNames),
      payload: jsonEncode(t.toApiJson(preserveTempId: true)),
    );
  }

  /// Decoded once per distinct row — see [decodeRow].
  Task _fromRow(TaskRow row) =>
      decodeRow('${row.companyId}/${row.id}', row, _decode);

  Task _decode(TaskRow row) {
    final json = jsonDecode(row.payload) as Map<String, dynamic>;
    final api = TaskApi.fromJson(json);
    // is_dirty / is_deleted are local-authoritative columns; documents live
    // in their own column. Overlay all onto the API-derived domain so the UI
    // sees current state. `is_deleted` matters because an optimistic delete
    // (`markDeletedDirty`) flips only the column, not the payload JSON — so
    // without this overlay `task.isDeleted` would stay false until a server
    // refresh, silently defeating every `isDeleted` gate (timer toggles,
    // restore/delete menu items).
    return Task.fromApi(api).copyWith(
      isDirty: row.isDirty,
      isDeleted: row.isDeleted,
      archivedAt: epochSecondsToUtcOrNull(row.archivedAt ?? 0),
      // The local save path writes `payload` from `toApiJson`, which
      // deliberately omits the server-assigned timestamps — so a dirty row's
      // decoded `created_at` / `updated_at` fall back to the DTO default of 0
      // and `epochSecondsToUtc` (no zero guard) turns that into 1970. Read
      // them from the authoritative columns instead, exactly as
      // `TagRepository._fromRow` does.
      createdAt: epochSecondsToUtc(row.createdAt),
      updatedAt: epochSecondsToUtc(row.updatedAt),
      documents: decodeDocumentsColumn(row.documents),
    );
  }

  /// Lazily hydrate one task by id when it isn't in the local cache —
  /// a deep-linked record the recipient has never browsed to, a restored
  /// route, or a cross-entity reference off the prefetched page. Cache-gated,
  /// coalesced, and negative-cached; see [ensureLoadedTemplate].
  Future<EnsureLoadedOutcome> ensureLoaded({
    required String companyId,
    required String id,
  }) => ensureLoadedTemplate(
    companyId: companyId,
    id: id,
    fetch: (id) async => (await api.get(id)).data,
    idOf: (a) => a.id,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) =>
        db.taskDao.upsertAllPreservingDirty(companyId: companyId, byId: byId),
  );

  /// The row's `documents` column decoded, or null when the row isn't cached
  /// locally, which skips the write. Write-avoidance, not correctness — see
  /// [applyDocumentChangedTemplate].
  Future<List<DocumentApi>?> _readDocuments(
    String companyId,
    String entityId,
  ) async {
    final row = await db.taskDao
        .watchById(companyId: companyId, id: entityId)
        .first;
    return row == null ? null : decodeRawDocumentsColumn(row.documents);
  }

  Future<void> _writeDocuments(
    String companyId,
    String entityId,
    String json,
  ) =>
      (db.update(db.tasks)..where(
            (e) => e.companyId.equals(companyId) & e.id.equals(entityId),
          ))
          .write(TasksCompanion(documents: Value(json)));
}

/// What [TaskRepository.startTimer] did — or why it declined.
///
/// Deliberately a return value rather than a thrown error: three of the five
/// outcomes are ordinary product states a caller must render differently, and
/// only one of them is a failure.
enum TaskStartResult {
  /// A fresh running entry was appended — the long-standing behaviour, and
  /// still what happens on a task with nothing booked.
  started,

  /// A booking became the running entry. The caller should offer Undo.
  claimed,

  /// The last entry, whose end the server had rounded up past now, runs
  /// again ([TaskStartOutcome.resume]). The caller should offer Undo.
  resumed,

  /// A booking sits on another calendar day, or has already passed unworked.
  /// **Nothing was written.** Ask, then call again with `confirmClaim: true`.
  needsConfirmation,

  /// Two or more unfinished bookings: no legal `time_log` exists in either
  /// direction. Send the user to the time log.
  blocked,

  /// Nothing to do — missing, invoiced, deleted, or already running.
  noop,
}

/// [t] with a `bulk_update` [column] applied the way the server applies it
/// (`TaskRepository::bulkUpdate`): a new client drops the project, and a
/// project brings its client ([projectClientId], when known).
Task taskWithBulkUpdate(
  Task t,
  String column,
  String newValue, {
  String? projectClientId,
}) {
  switch (column) {
    case 'status_id':
      return t.copyWith(statusId: newValue);
    case 'assigned_user_id':
      return t.copyWith(assignedUserId: newValue);
    case 'client_id':
      return t.copyWith(clientId: newValue, projectId: '');
    case 'project_id':
      return t.copyWith(
        projectId: newValue,
        clientId: projectClientId ?? t.clientId,
      );
    default:
      throw ArgumentError('Unsupported task bulk_update column: $column');
  }
}
