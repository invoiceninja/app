import 'package:drift/drift.dart';

import 'package:admin/data/db/dao/_page_rows.dart';
import 'package:admin/data/db/dao/_search_fold.dart';
import 'package:admin/data/db/dao/_distinct_stream.dart';

import 'package:admin/domain/entity_state.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/dao/entity_query_helpers.dart';
import 'package:admin/data/db/tables/tasks_table.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

part 'task_dao.g.dart';

/// Stable field-id constants used by the list ViewModel for column +
/// sort selection. Keep in sync with `TaskRepository.watchPage`.
class TaskFieldIds {
  static const String number = 'number';
  static const String description = 'description';
  static const String rate = 'rate';
  static const String clientId = 'client_id';
  static const String projectId = 'project_id';
  static const String taskStatusId = 'task_status_id';
  static const String statusOrder = 'status_order';
  static const String updatedAt = 'updated_at';
  static const String createdAt = 'created_at';
  static const String invoiceId = 'invoice_id';
  static const String isRunning = 'is_running';
  static const String custom1 = 'custom1';
  static const String custom2 = 'custom2';
  static const String custom3 = 'custom3';
  static const String custom4 = 'custom4';

  /// `invoice_id` is non-empty. Derived in SQL, so it sorts.
  static const String isInvoiced = 'is_invoiced';

  /// First time-log entry's start. Derived from the payload — display-only.
  static const String date = 'date';

  /// When the last time-log entry stopped (started, while it runs).
  static const String endDate = 'end_date';

  /// The day the work is promised for (`tasks.due_date`). Payload-only here —
  /// no Drift column — so display-only, like [date] and `duration`.
  static const String dueDate = 'due_date';

  /// Allocated time in seconds (`tasks.estimated_duration`). Payload-only,
  /// and null on every task created before the field existed, so ordering by
  /// it would move nothing visible on a page — display-only.
  static const String estimatedDuration = 'estimated_duration';

  /// Column id only — the `tasks` table has no `assigned_user_id` column (the
  /// value lives in the payload JSON), so this is never a valid *sort* field.
  /// See the `assigned_user` column in `task_columns.dart`.
  static const String assignedUserId = 'assigned_user_id';

  /// Local approximation of the server's `task_tag_ids|asc` sort — orders by
  /// the denormalized, comma-joined tag names (`tasks.tag_names`).
  static const String tagIds = 'task_tag_ids';

  // ── Standard record metadata ────────────────────────────────────────
  /// Real Drift column (`EntityTimestampColumns`) — sortable.
  static const String archivedAt = 'archived_at';

  /// Real Drift column (`EntityFlagColumns`) — sortable.
  static const String isDeleted = 'is_deleted';

  /// Derived from `archived_at` + `is_deleted`; no column to order by, so the
  /// column is display-only.
  static const String entityState = 'entity_state';

  /// Attachment count, read from the `documents` JSON column. Display-only.
  static const String documents = 'documents';

  /// Creator. Payload-only on every table — display-only.
  static const String userId = 'user_id';
}

@DriftAccessor(tables: [Tasks])
class TaskDao extends BaseEntityDao<$TasksTable, TaskRow> with _$TaskDaoMixin {
  TaskDao(super.db);

  @override
  $TasksTable get table => tasks;
  @override
  GeneratedColumn<String> get idColumn => tasks.id;
  @override
  GeneratedColumn<String> get companyIdColumn => tasks.companyId;
  @override
  GeneratedColumn<bool> get isDeletedColumn => tasks.isDeleted;
  @override
  GeneratedColumn<bool> get isDirtyColumn => tasks.isDirty;

  @override
  GeneratedColumn<int>? get archivedAtColumn => tasks.archivedAt;

  @override
  GeneratedColumn<int>? get updatedAtColumn => tasks.updatedAt;

  @override
  Expression<bool>? badgeModePredicate(
    String modeId, {
    required String companyId,
    required String currentUserId,
  }) => switch (modeId) {
    // Same predicate as `watchRunningCount` — work literally in progress.
    'running' => tasks.isRunning.equals(true),
    // Booked but not started (invoiceninja/app#149).
    // `invoice_id = ''` to match `watchBooked`: an invoiced task is
    // server-immutable, so Start is a no-op on it — listing one under a tab
    // whose whole point is "these are startable" is a dead row.
    kBadgeModeUpcoming =>
      tasks.isRunning.equals(false) &
          tasks.invoiceId.equals('') &
          _startsInTheFuture(),
    // Due before today and not yet billed. `due_date` has no column here,
    // so it is read out of the payload (`substr` to the day, so a
    // timestamp-shaped value still compares as one). "Today" is the
    // DEVICE's date — like every date-sensitive badge (see
    // `docs/entity-lists.md`) — which is why the tab stays local-only: the
    // server's `overdue=true` uses the company timezone's date, and a device
    // ahead of it would get a server page that is a subset of these rows.
    'overdue' =>
      tasks.invoiceId.equals('') &
          _dueDay.isNotValue('') &
          _dueDay.isSmallerThanValue(Date.today().toIso()),
    // Time logged but not yet billed: the backlog to invoice.
    'uninvoiced' => tasks.invoiceId.equals(''),
    // No `assigned_user_id` column on this table — read it out of the payload.
    kBadgeModeAssignedToMe => assignedToUserFilter(currentUserId),
    _ => null,
  };

  /// "The last time-log entry **starts** after now" — the SQL half of
  /// `taskScheduleState`'s `upcoming` arm, and the tab's whole meaning:
  /// *booked ahead*.
  ///
  /// Reads the START, not the stop. `stop > now` looks like the more complete
  /// test and is the one this shipped with — but it also matches every
  /// ordinary forward-looking entry: the weekly grid synthesizes each cell at
  /// local 09:00, so "8" typed into today's column is `09:00–17:00` and sat in
  /// this tab all afternoon. A start in the future is unambiguous — nobody
  /// works in the future — and needs no `due_date` anchor, unlike the
  /// straddling case `_isBooking` has to disambiguate in Dart.
  ///
  /// The accepted cost is that a job whose slot is live *right now* is not in
  /// this tab; it surfaces on its own row (`Now`, warning-toned) and on the
  /// shell's "Due now" pill instead.
  ///
  /// Reads the **last** entry because the log is sorted by start on every save
  /// (`TaskRepository::save` server-side, `TaskRepository.save` here), so
  /// `\$[#-1][0]` is the greatest start — a far weaker premise than the max-stop
  /// one this replaces, which `roundTimeLog` could violate.
  ///
  /// **The nested `CASE` is load-bearing.** `TaskTransformer` emits
  /// `time_log: ''` for a task with no entries, and SQLite does not guarantee
  /// short-circuit evaluation of scalar functions — so `json_valid(x) AND
  /// json_extract(x, …)` in one condition can still raise `malformed JSON` and
  /// abort the whole list query. Nesting makes the guard structural.
  ///
  /// `now` is baked in when the stream is built, the same staleness every
  /// date-sensitive badge mode carries (CLAUDE.md § Sidebar counters),
  /// truncated to the minute so the badge's stream and the list's — built at
  /// different moments — agree unless a booking begins between them.
  Expression<bool> _startsInTheFuture() => _lastEntryAfterNow(0);

  /// Some entry's **stop** is after now — every booking that has not yet
  /// ended, the one whose slot is live included. [watchBooked]'s SQL half: a
  /// superset of what `taskScheduleState` then picks from. It used
  /// [_startsInTheFuture], which by design leaves out exactly the live slot,
  /// so "Due now" never had a row to show; and the last entry by start is not
  /// enough either, because a block worked inside a longer booking sorts after
  /// it and has already ended.
  Expression<bool> _endsInTheFuture() {
    final nowSeconds = _nowMinuteSeconds();
    // Guarded like [_lastEntryAfterNow]: `json_each` on malformed JSON aborts
    // the whole query, not just the row.
    return CustomExpression<bool>(
      'CASE WHEN json_valid(payload) THEN '
      "CASE WHEN json_valid(json_extract(payload, '\$.time_log')) THEN "
      "EXISTS (SELECT 1 FROM json_each(json_extract(payload, '\$.time_log')) "
      "AS e WHERE CAST(json_extract(e.value, '\$[1]') AS INTEGER) "
      '> $nowSeconds) ELSE 0 END ELSE 0 END',
    );
  }

  /// Now, truncated to the minute — see [_startsInTheFuture].
  static int _nowMinuteSeconds() {
    final now = DateTime.now();
    return DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
          now.minute,
        ).millisecondsSinceEpoch ~/
        1000;
  }

  /// `time_log[-1][slot] > now` (0 = start, 1 = stop), guarded and truncated
  /// as [_startsInTheFuture] explains. Only the start is asked for now.
  Expression<bool> _lastEntryAfterNow(int slot) {
    final nowSeconds = _nowMinuteSeconds();
    // `\$` is an escaped dollar: these are SQLite JSON paths, not Dart
    // interpolation. `\$nowSeconds` alone is interpolated.
    return CustomExpression<bool>(
      'CASE WHEN json_valid(payload) THEN '
      "CASE WHEN json_valid(json_extract(payload, '\$.time_log')) THEN "
      "CAST(json_extract(json_extract(payload, '\$.time_log'), "
      "'\$[#-1][$slot]') AS INTEGER) END END > $nowSeconds",
    );
  }

  /// The task's `due_date` as `YYYY-MM-DD` (or `''`), from the payload.
  /// Guarded by `json_valid` like [_startsInTheFuture]: `json_extract` on a
  /// malformed payload aborts the whole query, not just the row.
  static const Expression<String> _dueDay = CustomExpression<String>(
    'CASE WHEN json_valid(payload) THEN '
    "substr(COALESCE(json_extract(payload, '\$.due_date'), ''), 1, 10) "
    "ELSE '' END",
  );

  /// When the first time entry started, in epoch seconds, or null with none —
  /// the Date column's value, for its sort (invoiceninja/app#229). The log
  /// is stored oldest first. Guarded as [_startsInTheFuture] explains.
  static const Expression<int> _firstStart = CustomExpression<int>(
    'CASE WHEN json_valid(payload) THEN '
    "CASE WHEN json_valid(json_extract(payload, '\$.time_log')) THEN "
    "CAST(json_extract(json_extract(payload, '\$.time_log'), "
    "'\$[0][0]') AS INTEGER) END END",
  );

  /// When the last time entry stopped, or while it runs started, in epoch
  /// seconds: the End Date column's value, for its sort (invoiceninja/app#233).
  /// Guarded as [_firstStart] is.
  static const Expression<int> _lastEnd = CustomExpression<int>(
    'CASE WHEN json_valid(payload) THEN '
    "CASE WHEN json_valid(json_extract(payload, '\$.time_log')) THEN "
    "COALESCE(NULLIF(CAST(json_extract(json_extract(payload, '\$.time_log'), "
    "'\$[#-1][1]') AS INTEGER), 0), "
    "CAST(json_extract(json_extract(payload, '\$.time_log'), "
    "'\$[#-1][0]') AS INTEGER)) END END",
  );

  /// Tasks for a client with time to bill, worked before [workedBefore] (epoch
  /// seconds), that are on no invoice and not running: how many, and the one's
  /// id where there is one.
  ///
  /// Only what would be billed for something: a rate of the task's own, or of
  /// its project, client or group, or ([companyRate]) the company's
  /// (`resolveTaskRate`). Where the device lacks one of those it can't tell,
  /// and counts it.
  Future<({int count, String? onlyId})> uninvoicedWork({
    required String companyId,
    required int workedBefore,
    bool companyRate = true,
  }) async {
    // What a client's or a group's settings set, 0 included; null for none.
    String own(String row) =>
        'CASE WHEN json_valid($row.payload) THEN CAST(NULLIF('
        "json_extract($row.payload, '\$.settings.default_task_rate'), '') "
        'AS REAL) END';
    final company = companyRate ? 1 : 0;
    final rated = CustomExpression<bool>(
      'CAST(tasks.rate AS REAL) > 0 '
      "OR (tasks.project_id <> '' AND NOT EXISTS ("
      'SELECT 1 FROM projects p WHERE p.company_id = tasks.company_id '
      'AND p.id = tasks.project_id AND CAST(p.task_rate AS REAL) <= 0)) '
      'OR NOT EXISTS (SELECT 1 FROM clients c '
      'WHERE c.company_id = tasks.company_id AND c.id = tasks.client_id '
      'AND COALESCE(${own('c')}, '
      "CASE WHEN COALESCE(c.group_settings_id, '') = '' THEN $company ELSE "
      'COALESCE((SELECT COALESCE(${own('g')}, $company) '
      'FROM group_settings g WHERE g.company_id = c.company_id '
      'AND g.id = c.group_settings_id), 1) END) <= 0)',
    );
    // As [_startsInTheFuture]: guarded, since one malformed log would abort
    // the query. An entry with no stop is running, one stopped later is
    // booked ahead, and one marked not billable is nobody's to pay for.
    final worked = CustomExpression<bool>(
      'CASE WHEN json_valid(payload) THEN '
      "CASE WHEN json_valid(json_extract(payload, '\$.time_log')) THEN "
      "EXISTS (SELECT 1 FROM json_each(json_extract(payload, '\$.time_log')) "
      "AS e WHERE CAST(json_extract(e.value, '\$[1]') AS INTEGER) "
      'BETWEEN 1 AND $workedBefore '
      "AND COALESCE(json_extract(e.value, '\$[3]'), 1) <> 0) "
      'ELSE 0 END ELSE 0 END',
    );
    final rows =
        await (selectOnly(tasks)
              ..addColumns([tasks.id])
              ..where(
                badgeBaseFilter(companyId) &
                    tasks.invoiceId.equals('') &
                    tasks.isRunning.equals(false) &
                    tasks.clientId.equals('').not() &
                    clientActiveFilter(
                      clientId: tasks.clientId,
                      companyId: companyId,
                    ) &
                    worked &
                    rated,
              ))
            .get();
    return (
      count: rows.length,
      onlyId: rows.length == 1 ? rows.single.read(tasks.id) : null,
    );
  }

  /// Active stopped tasks of a client that are on no invoice: where time to
  /// bill is looked for (the money brief). [limit] of them.
  Future<List<TaskRow>> uninvoiced({
    required String companyId,
    required int limit,
  }) =>
      (select(tasks)
            ..where(
              (t) =>
                  badgeBaseFilter(companyId) &
                  t.invoiceId.equals('') &
                  t.isRunning.equals(false) &
                  t.clientId.equals('').not(),
            )
            ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)])
            ..limit(limit))
          .get();

  Stream<List<TaskRow>> watchPage({
    required String companyId,
    required int offset,
    required int limit,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = TaskFieldIds.updatedAt,
    bool sortAscending = false,
    String? clientId,
    String? projectId,
    Set<String> clientIds = const {},
    Set<String> statusIds = const {},
    Set<String> projectIds = const {},
    Set<String> customValues1 = const {},
    Set<String> customValues2 = const {},
    Set<String> customValues3 = const {},
    Set<String> customValues4 = const {},
    String? badgeModeId,
    ({String start, String end})? dueDateWindow,
  }) {
    final q = select(tasks)..where((t) => t.companyId.equals(companyId));
    // Status-tab strip (#98): the SAME predicate the tab's count uses, so
    // the number above the list and the rows in it can't disagree. Applied
    // here (pre-LIMIT) rather than post-decode, so the Drift window stays
    // aligned with the page count.
    final badgeFilter = badgeModeListFilter(badgeModeId, companyId: companyId);
    if (badgeFilter != null) q.where((_) => badgeFilter);

    if (clientId != null && clientId.isNotEmpty) {
      q.where((t) => t.clientId.equals(clientId));
    }
    // `client_id` membership mirror — the standalone list's `client:` chips,
    // distinct from the single embedded [clientId] lock above. Without it the
    // chip narrows the server page but the local watch still returns every
    // cached row, so the list looks unfiltered.
    if (clientIds.isNotEmpty) {
      q.where((t) => t.clientId.isIn(clientIds.toList()));
    }
    // Workspace list: hide rows of soft-deleted clients (offline parity with
    // the server `without_deleted_clients` filter). Suppressed under an explicit
    // client scope; client-less tasks (empty client_id) are preserved.
    if (clientId == null || clientId.isEmpty) {
      q.where(
        (t) =>
            clientNotDeletedFilter(clientId: t.clientId, companyId: companyId),
      );
    }
    // Project-scoped embedded list (Project detail tab). Single FK equals,
    // in-memory only — not forwarded as a server filter.
    if (projectId != null && projectId.isNotEmpty) {
      q.where((t) => t.projectId.equals(projectId));
    }
    // `task_status` membership mirror. The server pairs this filter with
    // `whereNull(invoice_id)` (uninvoiced tasks only — TaskFilters::
    // task_status), so mirror that too or the local window diverges from the
    // server's filtered pages.
    if (statusIds.isNotEmpty) {
      q.where(
        (t) => t.taskStatusId.isIn(statusIds.toList()) & t.invoiceId.equals(''),
      );
    }
    // `project_tasks` membership mirror (the standalone list's `project:`
    // chips) — distinct from the single embedded [projectId] lock above.
    if (projectIds.isNotEmpty) {
      q.where((t) => t.projectId.isIn(projectIds.toList()));
    }
    // Custom-field filters mirror server `custom_value1..4` (exact-set local
    // predicate is source of truth — same idiom as ClientDao/InvoiceDao).
    if (customValues1.isNotEmpty) {
      q.where((t) => t.customValue1.isIn(customValues1.toList()));
    }
    if (customValues2.isNotEmpty) {
      q.where((t) => t.customValue2.isIn(customValues2.toList()));
    }
    if (customValues3.isNotEmpty) {
      q.where((t) => t.customValue3.isIn(customValues3.toList()));
    }
    if (customValues4.isNotEmpty) {
      q.where((t) => t.customValue4.isIn(customValues4.toList()));
    }
    // `due_date_range` mirror (`QueryFilters::due_date_range` — inclusive
    // BETWEEN on the DATE column). No `due_date` column here, so it is read
    // out of the payload; the first ten characters, so a timestamp-shaped
    // value still compares as its day. A task with no due date never matches.
    if (dueDateWindow != null) {
      q.where(
        (_) =>
            _dueDay.isNotValue('') &
            _dueDay.isBiggerOrEqualValue(dueDateWindow.start) &
            _dueDay.isSmallerOrEqualValue(dueDateWindow.end),
      );
    }

    if (states.isNotEmpty) {
      q.where(
        (t) => entityStateFilter(
          states: states,
          archivedAt: t.archivedAt,
          isDeleted: t.isDeleted,
        ),
      );
    }

    if (search != null && search.isNotEmpty) {
      // Mirror the server's `TaskFilters::filter` field set so API matches
      // aren't filtered back out by the local watch (number, description,
      // custom_value1-4, client name and contacts, project name). `time_log`
      // stays server-only.
      q.where(
        (t) => everyWordMatches(
          search,
          (word) =>
              searchLike(t.taskNumber, word) |
              searchLike(t.description, word) |
              searchLike(t.customValue1, word) |
              searchLike(t.customValue2, word) |
              searchLike(t.customValue3, word) |
              searchLike(t.customValue4, word) |
              clientNameMatchesFilter(
                clientId: t.clientId,
                companyId: companyId,
                search: word,
                includeContacts: true,
              ) |
              projectNameMatchesFilter(
                projectId: t.projectId,
                companyId: companyId,
                search: word,
              ),
        ),
      );
    }

    final mode = sortAscending ? OrderingMode.asc : OrderingMode.desc;
    q.orderBy([
      (t) =>
          OrderingTerm(expression: _sortExpression(t, sortField), mode: mode),
      // Two statuses can share a place: by name, as the board orders its
      // columns, and inside one status the last touched first.
      if (sortField == TaskFieldIds.taskStatusId) ...[
        (t) => OrderingTerm(
          expression: _statusColumn(t, taskStatuses.name.lower()),
          mode: mode,
        ),
        (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
      ],
      (t) => OrderingTerm(expression: t.id),
    ]);

    return pageRows(q, limit: limit, offset: offset);
  }

  $TaskStatusesTable get taskStatuses => attachedDatabase.taskStatuses;

  /// [column] of the status [t] is in, or null when it has none.
  Expression<T> _statusColumn<T extends Object>(
    Tasks t,
    Expression<T> column,
  ) => subqueryExpression<T>(
    selectOnly(taskStatuses)
      ..addColumns([column])
      ..where(
        taskStatuses.id.equalsExp(t.taskStatusId) &
            taskStatuses.companyId.equalsExp(t.companyId),
      ),
  );

  Expression _sortExpression(Tasks t, String field) {
    switch (field) {
      case TaskFieldIds.number:
        return t.taskNumber.lower();
      case TaskFieldIds.description:
        return t.description.lower();
      case TaskFieldIds.rate:
        return t.rate.cast<double>();
      case TaskFieldIds.clientId:
        return t.clientId;
      case TaskFieldIds.projectId:
        return t.projectId;
      // The order the company put its statuses in (the kanban columns), not
      // the status's id, which orders nothing anyone can see.
      case TaskFieldIds.taskStatusId:
        return _statusColumn(t, taskStatuses.statusOrder);
      case TaskFieldIds.statusOrder:
        return t.statusOrder;
      case TaskFieldIds.date:
        return _firstStart;
      case TaskFieldIds.endDate:
        return _lastEnd;
      case TaskFieldIds.dueDate:
        return _dueDay;
      case TaskFieldIds.tagIds:
        return t.tagNames;
      case TaskFieldIds.updatedAt:
        return t.updatedAt;
      case TaskFieldIds.createdAt:
        return t.createdAt;
      case TaskFieldIds.invoiceId:
        return t.invoiceId;
      // "Has an invoice", ordered as a boolean so the two buckets group.
      case TaskFieldIds.isInvoiced:
        return t.invoiceId.equals('').not();
      case TaskFieldIds.isRunning:
        return t.isRunning;
      case TaskFieldIds.custom1:
        return t.customValue1.lower();
      case TaskFieldIds.custom2:
        return t.customValue2.lower();
      case TaskFieldIds.custom3:
        return t.customValue3.lower();
      case TaskFieldIds.custom4:
        return t.customValue4.lower();
      case TaskFieldIds.archivedAt:
        return t.archivedAt;
      case TaskFieldIds.isDeleted:
        return t.isDeleted;
      default:
        // Silent fallback would mask real failures — see expense_dao.dart for
        // the rationale. It also blinded `sortable_columns_test`, which detects
        // an unmapped column by catching this throw: `duration` shipped with a
        // live sort arrow that quietly ordered by `updated_at`.
        throw ArgumentError(
          'Unknown sort field "$field" for Task — add a case in '
          '_sortExpression or stop exposing it as a sort option.',
        );
    }
  }

  /// Watch every active+non-deleted task for a company, sorted by
  /// `(status_order ASC, updated_at DESC)`. The repository groups by
  /// `task_status_id` in Dart for the kanban board.
  Stream<List<TaskRow>> watchAllForKanban({
    required String companyId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(tasks)..where((t) => t.companyId.equals(companyId));
    if (states.isNotEmpty) {
      q.where(
        (t) => entityStateFilter(
          states: states,
          archivedAt: t.archivedAt,
          isDeleted: t.isDeleted,
        ),
      );
    }
    q.orderBy([
      (t) => OrderingTerm(expression: t.statusOrder),
      (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
      (t) => OrderingTerm(expression: t.id),
    ]);
    return q.watch().distinctRows();
  }

  /// Watch the single most-recently-updated running task for the company.
  /// O(1) thanks to the denormalized `is_running` column. Backs the global
  /// running-timer pill.
  ///
  /// [exceptId] leaves one task out — the one whose edit screen is open, which
  /// carries its own timer (`RunningTimerPill.hiddenTaskId`).
  Stream<TaskRow?> watchRunning({required String companyId, String? exceptId}) {
    final q = select(tasks)
      ..where(
        (t) =>
            t.companyId.equals(companyId) &
            t.isRunning.equals(true) &
            t.isDeleted.equals(false) &
            (exceptId == null
                ? const Constant(true)
                : t.id.equals(exceptId).not()),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
      ])
      ..limit(1);
    return q.watchSingleOrNull();
  }

  /// Every running (non-deleted) task, most recently updated first, at most
  /// [limit] — the home-screen Timer widget's rows. [watchRunning] is its
  /// first row.
  Stream<List<TaskRow>> watchRunningList({
    required String companyId,
    required int limit,
  }) {
    final q = select(tasks)
      ..where(
        (t) =>
            t.companyId.equals(companyId) &
            t.isRunning.equals(true) &
            t.isDeleted.equals(false),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
        (t) => OrderingTerm(expression: t.id),
      ])
      ..limit(limit);
    return q.watch().distinctRows();
  }

  /// The most recently updated tasks a timer could be started on again: not
  /// running, not deleted or archived, not invoiced — the idle Timer widget's
  /// "resume" rows.
  Stream<List<TaskRow>> watchRecentlyWorked({
    required String companyId,
    required int limit,
  }) {
    final q = select(tasks)
      ..where(
        (t) =>
            t.companyId.equals(companyId) &
            t.isRunning.equals(false) &
            t.isDeleted.equals(false) &
            t.archivedAt.isNull() &
            t.invoiceId.equals(''),
      )
      ..orderBy([
        (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
        (t) => OrderingTerm(expression: t.id),
      ])
      ..limit(limit);
    return q.watch().distinctRows();
  }

  /// Every task changed at or after [since] (epoch seconds), archived and
  /// invoiced ones included, with any changed here and not yet sent: where all
  /// the time worked since then is. The menu bar's totals.
  ///
  /// Only [userId]'s own: assigned to them, or nobody's and made by them
  /// (`isOwnTimer`) — decoding a whole team's would cost on every change.
  Stream<List<TaskRow>> watchChangedSince({
    required String companyId,
    required int since,
    required String userId,
  }) {
    Expression<String> field(GeneratedColumn<String> payload, String name) =>
        FunctionCallExpression('coalesce', [
          FunctionCallExpression<String>('json_extract', [
            payload,
            Constant('\$.$name'),
          ]),
          const Constant(''),
        ]);
    final q = select(tasks)
      ..where(
        (t) =>
            t.companyId.equals(companyId) &
            t.isDeleted.equals(false) &
            (t.updatedAt.isBiggerOrEqualValue(since) | t.isDirty.equals(true)) &
            (field(t.payload, 'assigned_user_id').equals(userId) |
                (field(t.payload, 'assigned_user_id').equals('') &
                    field(t.payload, 'user_id').isIn([userId, '']))),
      );
    return q.watch().distinctRows();
  }

  /// The tasks changed since [since] that aren't [userId]'s own and can still
  /// hold time of theirs: those nobody has, and those of [ids], where time was
  /// logged on this device.
  Future<List<TaskRow>> othersChangedSince({
    required String companyId,
    required int since,
    required String userId,
    required Iterable<String> ids,
  }) {
    Expression<String> field(GeneratedColumn<String> payload, String name) =>
        FunctionCallExpression('coalesce', [
          FunctionCallExpression<String>('json_extract', [
            payload,
            Constant('\$.$name'),
          ]),
          const Constant(''),
        ]);
    return (select(tasks)..where((t) {
          final assigned = field(t.payload, 'assigned_user_id');
          return t.companyId.equals(companyId) &
              t.isDeleted.equals(false) &
              (t.updatedAt.isBiggerOrEqualValue(since) |
                  t.isDirty.equals(true)) &
              ((assigned.equals('') &
                      field(t.payload, 'user_id').isNotIn([userId, ''])) |
                  (assigned.isNotIn(['', userId]) & t.id.isIn(ids)));
        }))
        .get();
  }

  /// Active tasks holding an unfinished booking, with no timer running —
  /// the candidate set for the shell pill's "Due now".
  ///
  /// Returns the whole (small) set rather than the one row the pill shows,
  /// because "is the clock inside this block?" needs `taskScheduleState`, and
  /// that is Dart: the SQL half ([_endsInTheFuture]) can only answer "does a
  /// block end after now",
  /// which is also true of a job booked for next Tuesday. Capped so a company
  /// that books months ahead can't hand the shell a thousand rows to decode.
  Stream<List<TaskRow>> watchBooked({required String companyId}) {
    final q = select(tasks)
      ..where(
        (t) =>
            t.companyId.equals(companyId) &
            t.isRunning.equals(false) &
            t.isDeleted.equals(false) &
            t.archivedAt.isNull() &
            t.invoiceId.equals('') &
            _endsInTheFuture(),
      )
      // DESC: the cap keeps the 50 most recently touched booked tasks. Ascending
      // threw away the job the user had just booked, which is the one the pill
      // exists to surface.
      ..orderBy([
        (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
      ])
      ..limit(50);
    return q.watch().distinctRows();
  }

  /// Live count of running (non-deleted) timers for the company. Backs the
  /// global pill's "N running" affordance so concurrent timers stay visible
  /// even though [watchRunning] surfaces only the most-recent one.
  /// [exceptId] as in [watchRunning].
  Stream<int> watchRunningCount({required String companyId, String? exceptId}) {
    final count = tasks.id.count();
    final q = selectOnly(tasks)
      ..addColumns([count])
      ..where(
        tasks.companyId.equals(companyId) &
            tasks.isRunning.equals(true) &
            tasks.isDeleted.equals(false) &
            (exceptId == null
                ? const Constant(true)
                : tasks.id.equals(exceptId).not()),
      );
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  /// Ids of every running (non-deleted) timer for the company — backs the
  /// pill's "Stop all".
  Future<List<String>> runningTaskIds({required String companyId}) {
    final q = selectOnly(tasks)
      ..addColumns([tasks.id])
      ..where(
        tasks.companyId.equals(companyId) &
            tasks.isRunning.equals(true) &
            tasks.isDeleted.equals(false),
      );
    return q.map((row) => row.read(tasks.id)!).get();
  }

  /// Active, non-deleted tasks belonging to one project — what the project
  /// record screen adds its figures up from and plots (`RelatedRowsProof`
  /// decides when they are all of them). Excludes archived rows: the same
  /// rows the project's Tasks tab lists and its count is of, which is what
  /// lets one be checked against the other.
  ///
  /// Newest first, with an unsynced create (`created_at` 0 until the server
  /// stamps it) LEADING rather than sinking to the bottom: a task typed into
  /// the quick-add row has to appear at the top, not jump from last to first
  /// when it syncs. Same mapping as
  /// `InvoiceDao._tieBreakExpression`. Local creates order among themselves by
  /// `updated_at`, which the quick-add stamps.
  ///
  /// [activeClientsOnly] leaves out tasks whose client is archived or deleted
  /// — the rows the project's Tasks tab does not fetch and its count does not
  /// include (see [clientActiveFilter]).
  Stream<List<TaskRow>> watchForProject({
    required String companyId,
    required String projectId,
    bool activeClientsOnly = false,
    bool includeArchived = false,
  }) {
    final q = select(tasks)
      ..where(
        (t) =>
            t.companyId.equals(companyId) &
            t.projectId.equals(projectId) &
            t.isDeleted.equals(false) &
            (includeArchived ? const Constant(true) : t.archivedAt.isNull()) &
            (activeClientsOnly
                ? clientActiveFilter(clientId: t.clientId, companyId: companyId)
                : const Constant(true)),
      )
      ..orderBy([
        (t) => OrderingTerm(
          expression: const CustomExpression<int>(
            'CASE created_at WHEN 0 THEN 9223372036854775807 '
            'ELSE created_at END',
          ),
          mode: OrderingMode.desc,
        ),
        (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
        (t) => OrderingTerm(expression: t.id),
      ]);
    return q.watch().distinctRows();
  }
}
