import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/domain/tasks/weekly_copy.dart';
import 'package:admin/ui/features/tasks/view_models/task_filters_mixin.dart';
import 'package:admin/ui/features/tasks/widgets/weekly/weekly_merge.dart';
import 'package:admin/utils/date_ranges.dart';

/// What [TaskWeeklyViewModel.moveDay] did.
enum WeeklyDayMove { moved, dayHasTime, busy, refused }

/// Drives the weekly timesheet. Cell edits are buffered per task and flushed on
/// a debounce into a SINGLE `repo.save` (one outbox row), collapsing rapid
/// typing. The focused week is internal state, so scrubbing keeps this VM —
/// and its in-flight debounce — alive.
///
/// `_optimisticLog` holds the just-merged log for a task between the local save
/// and the Drift re-emission so the grid doesn't flicker; it's dropped once the
/// task is idle again (no pending edit, no in-flight flush) and Drift is truth.
class TaskWeeklyViewModel extends ChangeNotifier with TaskFiltersMixin {
  TaskWeeklyViewModel({
    required this.repo,
    required this.companyId,
    int firstDayOfWeek = 0,
    Date? focus,
    DateTime Function() now = DateTime.now,
    Duration flushDelay = const Duration(milliseconds: 1800),
    this.prefs,
    this.budgetLoader,
    this.canEdit,
  }) : _firstDayOfWeek = firstDayOfWeek,
       _now = now,
       _flushDelay = flushDelay,
       _focus = focus ?? Date.today() {
    _sub = repo.watchAllActive(companyId: companyId).listen(_onTasks);
    prefs?.addListener(_onPrefs);
    _onPrefs();
  }

  /// Where rows added without time, and the templates, are kept. Null keeps
  /// them in memory only (tests that don't care).
  final DevicePrefsStore? prefs;

  /// Whether this user may edit a task (`canEditRecord`); a copy leaves out
  /// what the server would refuse. Null allows all.
  final bool Function(Task task)? canEdit;

  /// Loads a project's budget inputs (`loadProjectBudget`); null draws no
  /// budget markers.
  final Future<ProjectBudgetInputs?> Function(String projectId)? budgetLoader;

  final Map<String, ProjectBudgetInputs?> _budgets = {};
  final Set<String> _budgetsLoading = {};

  /// [projectId]'s budget over the project's tasks as this sheet holds them
  /// (edits included), loading the project once. Null without a budget, or
  /// until it has loaded.
  ProjectBudgetInputs? projectBudget(String projectId) {
    if (projectId.isEmpty) return null;
    if (!_budgets.containsKey(projectId)) {
      final loader = budgetLoader;
      if (loader != null && _budgetsLoading.add(projectId)) {
        loader(projectId).then((inputs) {
          _budgetsLoading.remove(projectId);
          if (_disposed) return;
          _budgets[projectId] = inputs;
          notifyListeners();
        });
      }
      return null;
    }
    final inputs = _budgets[projectId];
    if (inputs == null) return null;
    return inputs.withTasks([
      for (final t in _tasksById.values)
        _optimisticLog[t.id] == null
            ? t
            : t.copyWith(timeLog: _optimisticLog[t.id]!),
    ]);
  }

  /// The task as the sheet shows it: its saved log, or the edit waiting to
  /// be saved.
  Task? taskWithEdits(String taskId) {
    final task = _tasksById[taskId];
    final log = _optimisticLog[taskId];
    return task == null || log == null ? task : task.copyWith(timeLog: log);
  }

  /// When the sheet is drawn.
  DateTime get now => _now();

  /// The alert thresholds the budget markers colour by.
  List<int> get budgetThresholds => BudgetAlertPrefs.decode(
    prefs?.read(DevicePrefKeys.budgetAlerts),
  ).thresholds;

  WeeklyAddedRows _added = WeeklyAddedRows();
  List<WeeklyTemplate> _allTemplates = const [];

  void _onPrefs() {
    final store = prefs;
    if (store == null) return;
    _added = WeeklyAddedRows.decode(store.read(DevicePrefKeys.weeklyAddedRows));
    _allTemplates = decodeWeeklyTemplates(
      store.read(DevicePrefKeys.weeklyTemplates),
    );
    if (!_disposed) notifyListeners();
  }

  Future<void> _writeAdded() async =>
      prefs?.write(DevicePrefKeys.weeklyAddedRows, _added.encode());

  Future<void> _writeTemplates() async => prefs?.write(
    DevicePrefKeys.weeklyTemplates,
    encodeWeeklyTemplates(_allTemplates),
  );

  final TaskRepository repo;
  final String companyId;
  final DateTime Function() _now;

  /// Debounce window before a task's buffered cell edits flush to one
  /// `repo.save`. Injectable so tests can drive it without real time.
  final Duration _flushDelay;

  int _firstDayOfWeek;
  Date _focus;
  StreamSubscription<List<Task>>? _sub;

  // Stable per-task state (never rebuilt in build()).
  final Map<String, Timer> _flushTimers = {};
  final Set<String> _flushing = {};
  final Map<String, Map<String, CellEdit>> _pending = {};
  final Map<String, List<TimeEntry>> _optimisticLog = {};

  Map<String, Task> _tasksById = const {};
  bool _disposed = false;

  String? _lastError;
  TimeLogProblem? _lastProblem;
  int _errorNonce = 0;
  String? get lastError => _lastError;

  /// The rejected log's actual shape, when that is why the edit failed — so the
  /// screen can say which of the three things went wrong (and, for an overlap,
  /// name the window). Null when the failure was an unparseable duration.
  ///
  /// Reported instead of a message because building one needs a `BuildContext`
  /// and the company `Formatter` for 12- vs 24-hour, and this view model has
  /// neither. See `timeLogProblemMessage`.
  TimeLogProblem? get lastProblem => _lastProblem;

  /// Bumped on each error so the screen's listener fires the SnackBar once.
  int get errorNonce => _errorNonce;

  // ─── week geometry ───
  Date get weekStart => startOfWeek(_focus, _firstDayOfWeek);
  Date get weekEnd => weekStart.addDays(6);
  List<Date> get weekDays => [for (var i = 0; i < 7; i++) weekStart.addDays(i)];

  /// Current start-of-week, so the host can skip a redundant (and notifying)
  /// [setFirstDayOfWeek] — mirrors `TaskCalendarViewModel`.
  int get firstDayOfWeek => _firstDayOfWeek;

  void setFirstDayOfWeek(int value) {
    if (_firstDayOfWeek == value) return;
    _firstDayOfWeek = value;
    if (!_disposed) notifyListeners();
  }

  void prevWeek() => _setFocus(_focus.addDays(-7));
  void nextWeek() => _setFocus(_focus.addDays(7));
  void goToToday() => _setFocus(Date.today());

  void _setFocus(Date next) {
    if (next == _focus) return;
    _focus = next;
    if (!_disposed) notifyListeners();
  }

  // ─── reads ───
  List<TimeEntry> _logsFor(String taskId) =>
      _optimisticLog[taskId] ?? _tasksById[taskId]?.timeLog ?? const [];

  Iterable<Task> get _filtered => filtersActive
      ? _tasksById.values.where(matchesFilters)
      : _tasksById.values;

  /// Logged seconds for a cell (task × day). A pending duration edit wins;
  /// otherwise sum entries whose start's local date is [day] (running to now).
  int secondsFor(String taskId, Date day) {
    final pending = _pending[taskId]?[day.toIso()]?.duration;
    if (pending != null) {
      final s = durationStringToSeconds(pending);
      if (s != null) return s;
      // Unparseable mid-keystroke: keep showing the persisted value (the flush
      // will reject the input) rather than flashing 0.
    }
    final n = _now();
    final dueDate = _tasksById[taskId]?.dueDate;
    var total = 0;
    for (final e in _logsFor(taskId)) {
      // Bookings are excluded: this grid is a timesheet of time WORKED, and
      // `applyCellEditToLogs` now preserves a booking rather than collapsing
      // it — so counting both would leave a cell reading `5:00` right after
      // the user typed `3` into it.
      if (isTimeEntryBooking(e, now: n, dueDate: dueDate)) continue;
      if (timeEntryLocalDate(e) == day) {
        total += e.durationUpTo(n).inSeconds;
      }
    }
    return total;
  }

  /// Tasks with real or pending activity in the visible week, ordered by
  /// earliest start then id (stable as the user types).
  List<Task> get rows => _rowsFrom(_filtered);

  /// True when the week *does* hold activity and only an active filter is
  /// hiding it — the one case where offering "Clear filters" is honest.
  ///
  /// [filtersActive] alone is not that case: a week with nothing logged is
  /// equally empty with a filter applied, and telling that user to clear a
  /// filter sends them somewhere that reveals nothing. The unfiltered pass runs
  /// only after [rows] has already come back empty, so the common path costs
  /// nothing.
  bool get hasFilteredOutRows =>
      filtersActive && rows.isEmpty && _rowsFrom(_tasksById.values).isNotEmpty;

  List<Task> _rowsFrom(Iterable<Task> tasks) {
    final list = <Task>[];
    final added = <Task>[];
    final addedIds = _added.rowsFor(companyId, weekStart);
    for (final t in tasks) {
      if (_hasTimeThisWeek(t.id)) {
        list.add(t);
      } else if (addedIds.contains(t.id) && !t.isInvoiced) {
        added.add(t);
      }
    }
    list.sort((a, b) {
      final sa = a.earliestStart;
      final sb = b.earliestStart;
      if (sa != null && sb != null) {
        final c = sa.compareTo(sb);
        if (c != 0) return c;
      } else if (sa == null && sb != null) {
        return 1;
      } else if (sa != null && sb == null) {
        return -1;
      }
      return a.id.compareTo(b.id);
    });
    // Rows added without time follow, in the order they were added.
    added.sort(
      (a, b) => addedIds.indexOf(a.id).compareTo(addedIds.indexOf(b.id)),
    );
    return [...list, ...added];
  }

  bool _hasTimeThisWeek(String taskId) {
    final keys = {for (final d in weekDays) d.toIso()};
    final hasReal = _logsFor(taskId).any((e) {
      final d = timeEntryLocalDate(e);
      return d != null && keys.contains(d.toIso());
    });
    return hasReal || (_pending[taskId] ?? const {}).keys.any(keys.contains);
  }

  // ─── rows added by hand, copying last week, templates ───

  /// A row kept only on this device: added to the week, with no time yet.
  bool isDeviceOnlyRow(String taskId) =>
      !_hasTimeThisWeek(taskId) &&
      _added.rowsFor(companyId, weekStart).contains(taskId);

  /// Adds [task] to the visible week as a row without time.
  Future<void> addRow(Task task) => addRows([task.id]);

  Future<void> addRows(Iterable<String> taskIds) async {
    _added.add(companyId, weekStart, taskIds);
    if (!_disposed) notifyListeners();
    await _writeAdded();
  }

  Future<void> removeAddedRow(String taskId) async {
    _added.remove(companyId, weekStart, taskId);
    if (!_disposed) notifyListeners();
    await _writeAdded();
  }

  /// What copying last week into the visible one would do: over the tasks the
  /// sheet's filters show and this user may edit, as the sheet holds them
  /// (an edit not yet saved included). Kept until the tasks or the week
  /// change, since the menu that shows it rebuilds with every keystroke.
  WeekCopyPlan planCopy({required bool withHours}) {
    final key = '${weekStart.toIso()}|$withHours|$_generation';
    final cached = _plans[key];
    if (cached != null) return cached;
    if (_plans.length > 8) _plans.clear();
    return _plans[key] = planCopyLastWeek(
      tasks: [
        for (final t in _filtered)
          if (canEdit?.call(t) ?? true) taskWithEdits(t.id) ?? t,
      ],
      weekStart: weekStart,
      now: _now(),
      withHours: withHours,
    );
  }

  final Map<String, WeekCopyPlan> _plans = {};

  /// Bumped whenever what a plan reads changes.
  int _generation = 0;

  @override
  void notifyListeners() {
    _generation++;
    super.notifyListeners();
  }

  /// Carries out [plan]: its tasks join the week, and each new log is saved
  /// (one save per task, through the outbox). A task whose log is no longer
  /// the one the plan was made from (an edit typed meanwhile, waiting or
  /// being saved, or a change synced in) is left alone, never written over.
  /// Returns how many tasks were left alone or failed.
  Future<int> applyCopy(WeekCopyPlan plan) async {
    final rowsWithoutHours = [
      for (final t in plan.copiedTasks)
        if (!plan.newLogs.containsKey(t.id)) t.id,
    ];
    if (rowsWithoutHours.isNotEmpty) await addRows(rowsWithoutHours);
    var failed = 0;
    for (final MapEntry(key: id, value: log) in plan.newLogs.entries) {
      final task = _tasksById[id];
      final planned = plan.rows.firstWhere((r) => r.task.id == id).task;
      final busy =
          (_pending[id] ?? const {}).isNotEmpty || _flushing.contains(id);
      if (task == null ||
          busy ||
          TimeEntry.encodeLog(_logsFor(id)) !=
              TimeEntry.encodeLog(planned.timeLog)) {
        failed++;
        continue;
      }
      _optimisticLog[id] = log;
      _flushing.add(id);
      if (!_disposed) notifyListeners();
      try {
        await repo.save(
          companyId: companyId,
          task: task.copyWith(timeLog: log),
        );
      } catch (_) {
        _optimisticLog.remove(id);
        failed++;
      } finally {
        _flushing.remove(id);
      }
    }
    if (!_disposed) notifyListeners();
    return failed;
  }

  /// The open company's templates (one saved before templates named their
  /// company shows everywhere).
  List<WeeklyTemplate> get templates => [
    for (final t in _allTemplates)
      if (t.companyId.isEmpty || t.companyId == companyId) t,
  ];

  /// Saves [taskIds] as a template called [name].
  Future<void> saveTemplate(String name, List<String> taskIds) async {
    _allTemplates = [
      ..._allTemplates,
      WeeklyTemplate(
        id: '${_now().microsecondsSinceEpoch}',
        name: name.trim(),
        taskIds: taskIds,
        companyId: companyId,
      ),
    ];
    if (!_disposed) notifyListeners();
    await _writeTemplates();
  }

  Future<void> renameTemplate(String id, String name) async {
    _allTemplates = [
      for (final t in _allTemplates)
        t.id == id ? t.copyWith(name: name.trim()) : t,
    ];
    if (!_disposed) notifyListeners();
    await _writeTemplates();
  }

  Future<void> deleteTemplate(String id) async {
    _allTemplates = [
      for (final t in _allTemplates)
        if (t.id != id) t,
    ];
    if (!_disposed) notifyListeners();
    await _writeTemplates();
  }

  /// Adds [template]'s tasks to the visible week as rows, leaving out those
  /// already on it. Returns how many were added.
  Future<int> applyTemplate(WeeklyTemplate template) async {
    final onSheet = {for (final t in rows) t.id};
    final ids = [
      for (final t in templateRows(template, _tasksById))
        if (!onSheet.contains(t.id)) t.id,
    ];
    if (ids.isNotEmpty) await addRows(ids);
    return ids.length;
  }

  int weekTotalFor(String taskId) =>
      weekDays.fold(0, (sum, d) => sum + secondsFor(taskId, d));

  bool isReadOnly(String taskId) {
    final t = _tasksById[taskId];
    return t == null || t.isRunning || t.isInvoiced;
  }

  bool hasPending(String taskId, Date day) =>
      _pending[taskId]?[day.toIso()] != null;

  /// Effective description for a cell (pending wins, else first same-day
  /// entry).
  String cellDescription(String taskId, Date day) {
    final p = _pending[taskId]?[day.toIso()]?.description;
    if (p != null) return p;
    return _firstEntryOnDay(taskId, day)?.description ?? '';
  }

  /// Effective billable flag for a cell (pending wins, else first same-day
  /// entry, defaulting true).
  bool cellBillable(String taskId, Date day) {
    final p = _pending[taskId]?[day.toIso()]?.billable;
    if (p != null) return p;
    return _firstEntryOnDay(taskId, day)?.billable ?? true;
  }

  TimeEntry? _firstEntryOnDay(String taskId, Date day) {
    for (final e in _logsFor(taskId)) {
      if (timeEntryLocalDate(e) == day) return e;
    }
    return null;
  }

  // ─── editing (debounced, batched per task) ───
  void editCell(
    String taskId,
    Date day, {
    String? duration,
    String? description,
    bool? billable,
  }) {
    if (isReadOnly(taskId)) return;
    final forTask = _pending.putIfAbsent(taskId, () => {});
    final cell = forTask.putIfAbsent(day.toIso(), CellEdit.new);
    cell.merge(
      CellEdit(
        duration: duration,
        description: description,
        billable: billable,
      ),
    );
    _scheduleFlush(taskId);
    if (!_disposed) notifyListeners();
  }

  void _scheduleFlush(String taskId) {
    if (_disposed) return; // never arm a timer on a torn-down VM
    _flushTimers[taskId]?.cancel();
    _flushTimers[taskId] = Timer(_flushDelay, () => _flushTask(taskId));
  }

  Future<void> _flushTask(String taskId) async {
    // Already saving this task — re-arm and let the in-flight save finish so
    // we never issue two overlapping writes for one task.
    if (_flushing.contains(taskId)) {
      _scheduleFlush(taskId);
      return;
    }
    final pendingForTask = _pending[taskId];
    if (pendingForTask == null || pendingForTask.isEmpty) return;
    final task = _tasksById[taskId];
    if (task == null) return;
    if (task.isRunning || task.isInvoiced) {
      _emitError('stop_task_to_add_task_entry');
      _pending.remove(taskId);
      if (!_disposed) notifyListeners();
      return;
    }

    final snapshot = {
      for (final e in pendingForTask.entries) e.key: e.value.copy(),
    };

    var logs = _logsFor(taskId);
    var anyApplied = false;
    var anyFailed = false;
    TimeLogProblem? problem;
    for (final entry in snapshot.entries) {
      final day = Date.tryParse(entry.key);
      if (day == null) continue;
      final next = applyCellEditToLogs(
        logs,
        day,
        entry.value,
        _now(),
        dueDate: task.dueDate,
      );
      if (next.logs == null) {
        // One cell is refused — discard just that cell so it can't take valid
        // sibling edits (other days) down with it. The two refusals get
        // different messages: an unparseable duration is the user's typing, an
        // overlap is the log's shape, and telling someone to "enter a valid
        // duration" for a duration that parsed fine is the lie this splits.
        anyFailed = true;
        problem ??= next.problem;
        continue;
      }
      logs = next.logs!;
      anyApplied = true;
    }
    if (anyFailed) {
      // A refused log reports its own kind. This used to hard-code
      // `time_log_overlap` for every `TimeLogProblem`, but `timeLogProblem` also
      // returns `inverted` and `runningNotLast` — and `weekly_merge.dart`'s own
      // comment names the reachable one: `remaining.add` can leave a running
      // entry on another day no longer last. So typing into a cell while a timer
      // ran elsewhere in the week announced an overlap that did not exist, using
      // a template whose `:from` / `:to` were never filled in.
      if (problem == null) {
        _emitError('please_enter_a_valid_duration');
      } else {
        _emitProblem(problem);
      }
    }
    // Drop the whole snapshot: applied cells are now in `logs`, and the failed
    // cell reverts to its last-good value on the next emission (no re-arm loop).
    _dropSnapshot(taskId, snapshot);
    if (!anyApplied) {
      if (!_disposed) notifyListeners();
      return;
    }

    _optimisticLog[taskId] = logs;
    _flushing.add(taskId);
    if (!_disposed) notifyListeners();

    try {
      await repo.save(
        companyId: companyId,
        task: task.copyWith(timeLog: logs),
      );
    } catch (_) {
      _optimisticLog.remove(taskId);
      _emitError('an_error_occurred');
    } finally {
      _flushing.remove(taskId);
      if (!_disposed) {
        if ((_pending[taskId] ?? const {}).isNotEmpty) _scheduleFlush(taskId);
        notifyListeners();
      }
    }
  }

  /// Drop only the cells we snapshotted *if unchanged since* — keystrokes that
  /// arrived during the flush survive and re-arm.
  void _dropSnapshot(String taskId, Map<String, CellEdit> snap) {
    final forTask = _pending[taskId];
    if (forTask == null) return;
    for (final entry in snap.entries) {
      final cur = forTask[entry.key];
      if (cur != null && cur.sameValueAs(entry.value)) {
        forTask.remove(entry.key);
      }
    }
    if (forTask.isEmpty) _pending.remove(taskId);
  }

  /// Moves — with [copy], copies — [taskId]'s entries that start on [from]
  /// to [to] at the same times: a filled cell dragged onto an empty day
  /// (docs/timeline-lane.md). A day that already has time on the task is
  /// refused, as is a task with a cell still being typed or saved.
  Future<WeeklyDayMove> moveDay(
    String taskId,
    Date from,
    Date to, {
    bool copy = false,
  }) async {
    final task = _tasksById[taskId];
    if (task == null || isReadOnly(taskId) || from == to) {
      return WeeklyDayMove.refused;
    }
    if (secondsFor(taskId, to) > 0) return WeeklyDayMove.dayHasTime;
    if (_flushing.contains(taskId) ||
        (_pending[taskId] ?? const {}).isNotEmpty) {
      return WeeklyDayMove.busy;
    }
    final edit = moveDayEntries(
      task.copyWith(timeLog: _logsFor(taskId)),
      from: from,
      to: to,
      copy: copy,
      now: _now(),
    );
    if (edit == null) return WeeklyDayMove.refused;
    if (edit.problem != null) {
      _emitProblem(edit.problem!);
      if (!_disposed) notifyListeners();
      return WeeklyDayMove.refused;
    }
    _optimisticLog[taskId] = edit.log;
    _flushing.add(taskId);
    if (!_disposed) notifyListeners();
    try {
      await repo.save(
        companyId: companyId,
        task: task.copyWith(timeLog: edit.log, dueDate: edit.dueDate),
      );
    } catch (_) {
      _optimisticLog.remove(taskId);
      _emitError('an_error_occurred');
      return WeeklyDayMove.refused;
    } finally {
      _flushing.remove(taskId);
      if (!_disposed) notifyListeners();
    }
    return WeeklyDayMove.moved;
  }

  void _emitError(String key) {
    _lastError = key;
    _lastProblem = null;
    _errorNonce++;
  }

  /// Report a refused time log by its shape rather than by a key, so the screen
  /// can render the right one of the three sentences with its parameters filled.
  void _emitProblem(TimeLogProblem problem) {
    _lastError = null;
    _lastProblem = problem;
    _errorNonce++;
  }

  void _onTasks(List<Task> tasks) {
    _tasksById = {for (final t in tasks) t.id: t};
    // Once a task is idle (no pending edit, no in-flight flush) Drift is the
    // truth — drop its optimistic override. After our own save the re-emission
    // carries the same log, so there's no flicker; a concurrent remote edit
    // (differs, no pending) correctly wins.
    for (final id in _optimisticLog.keys.toList()) {
      if (_flushing.contains(id)) continue;
      if ((_pending[id] ?? const {}).isNotEmpty) continue;
      _optimisticLog.remove(id);
    }
    _pending.removeWhere((id, _) => !_tasksById.containsKey(id));
    _optimisticLog.removeWhere((id, _) => !_tasksById.containsKey(id));
    if (!_disposed) notifyListeners();
    _healTempIds();
  }

  /// A row added for a task created offline names its `tmp_` id, which the
  /// create's landing replaces: follow it, in the added rows and the
  /// templates, or the row would vanish at the first sync.
  Future<void> _healTempIds() async {
    final stale = <String>{
      for (final id in _added.allTaskIds)
        if (id.startsWith('tmp_') && !_tasksById.containsKey(id)) id,
      for (final t in _allTemplates)
        for (final id in t.taskIds)
          if (id.startsWith('tmp_') && !_tasksById.containsKey(id)) id,
    };
    if (stale.isEmpty) return;
    var addedChanged = false;
    var templatesChanged = false;
    for (final tmp in stale) {
      final real = await repo.resolveId(tmp);
      if (_disposed || real == tmp) continue;
      if (_added.allTaskIds.contains(tmp)) {
        _added.remap(tmp, real);
        addedChanged = true;
      }
      if (_allTemplates.any((t) => t.taskIds.contains(tmp))) {
        _allTemplates = [
          for (final t in _allTemplates)
            t.copyWith(
              taskIds: [
                for (final id in t.taskIds)
                  if (id != tmp) id else if (!t.taskIds.contains(real)) real,
              ],
            ),
        ];
        templatesChanged = true;
      }
    }
    if (_disposed) return;
    if (addedChanged) await _writeAdded();
    if (templatesChanged) await _writeTemplates();
    if (addedChanged || templatesChanged) notifyListeners();
  }

  @override
  void dispose() {
    prefs?.removeListener(_onPrefs);
    _disposed = true;
    for (final timer in _flushTimers.values) {
      timer.cancel();
    }
    _flushTimers.clear();
    // Best-effort durable flush of any pending edits before teardown — the
    // save only enqueues to Drift + the outbox (no network), so it's safe and
    // never silently drops user data. Not awaited (dispose is sync); the
    // `_disposed` guards skip post-teardown notifies.
    for (final id in _pending.keys.toList()) {
      if (!_flushing.contains(id)) unawaited(_flushTask(id));
    }
    _sub?.cancel();
    super.dispose();
  }
}
