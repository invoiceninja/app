import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/project_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart'
    show
        StillOnItAfter,
        keepGoingKey,
        kTimerUndoWindow,
        parseKeepGoing,
        recordKeepGoing;
import 'package:admin/domain/home_widgets/widget_snapshot_builder.dart'
    show widgetDoneToday, widgetTaskTitle;
import 'package:admin/domain/menu_bar/menu_bar_state.dart'
    show isOwnTimer, recentlyTimed;
import 'package:admin/domain/tasks/timer_panel_rules.dart';

final _log = Logger('TimerPanel');

/// How many of a company's newest running / recent tasks are read for the
/// user's own: the assignee lives in the payload, not in a column.
const int _kScan = 50;

/// One running timer the panel shows: the user's own, or one started on this
/// device ([isPanelTimer]), in any company the session lists.
@immutable
class PanelTimer {
  const PanelTimer({
    required this.companyId,
    required this.companyName,
    required this.activeCompany,
    required this.task,
    required this.since,
    required this.workedBefore,
    required this.canStop,
    required this.startedHere,
    this.client = '',
    this.project = '',
    this.inForm = false,
    this.stillOnItAt,
    this.projectBudget,
  });

  final String companyId;
  final String companyName;

  /// In the company that is open: a Stop goes through its outbox at once.
  /// Otherwise the Stop is queued ([QueuedTimerStop]).
  final bool activeCompany;
  final Task task;

  /// This session's start.
  final DateTime since;

  /// The task's worked time before this session (bookings left out).
  final Duration workedBefore;
  final bool canStop;

  /// This session was started on this device. Only then does the computer's
  /// own idle time say anything about it (docs/idle-detection.md).
  final bool startedHere;
  final String client;
  final String project;

  /// Open in its edit form, whose timer is a draft until Save: stopped there,
  /// never here (invoiceninja/app#204).
  final bool inForm;

  /// When "Still on it?" is asked; null for Never.
  final DateTime? stillOnItAt;

  /// What the task's project's budgets are measured against, when it has
  /// one; read at the panel's tick, so the running session counts.
  final ProjectBudgetInputs? projectBudget;

  String get title => widgetTaskTitle(task);
  String get taskId => task.id;
  Duration? get estimate => task.estimatedSeconds > 0
      ? Duration(seconds: task.estimatedSeconds)
      : null;
  String get key => timerStartKey(companyId, task.id, since);

  bool askingAt(DateTime now) {
    final at = stillOnItAt;
    return at != null && !now.isBefore(at);
  }
}

/// A timer stopped from the panel or its bar in this run of the app, offered
/// Undo Stop for [kTimerUndoWindow].
@immutable
class PanelStopped {
  const PanelStopped({
    required this.companyId,
    required this.companyName,
    required this.taskId,
    required this.title,
    required this.since,
    required this.stoppedAt,
  });

  final String companyId;
  final String companyName;
  final String taskId;
  final String title;
  final DateTime since;
  final DateTime stoppedAt;

  Duration get session => stoppedAt.difference(since);
  String get key => timerStartKey(companyId, taskId, since);
}

/// One task the panel offers to start: due now, or recently worked.
@immutable
class PanelStartable {
  const PanelStartable({required this.task, this.client = ''});

  final Task task;
  final String client;
  String get title => widgetTaskTitle(task);
}

/// The phone's running-timer panel, its docked bar and the wide shell's pill,
/// as one model (docs/mobile-timer-panel.md): the user's own running timers in
/// every company, newest first; what was just stopped; what to start next;
/// and today's worked time. Re-read from Drift whenever the tasks change.
///
/// A Stop for a company that isn't the active one is queued at the tap's time
/// and applied once that company is opened, because the outbox is bound to the
/// active company's token (docs/sync.md).
class TimerPanelController extends ChangeNotifier {
  /// The next panel to open focuses its quick entry field: the global
  /// shortcut's Log time (docs/global-hotkeys.md). Taken once.
  bool _focusEntry = false;

  void requestEntryFocus() => _focusEntry = true;

  bool takeEntryFocus() {
    final focus = _focusEntry;
    _focusEntry = false;
    return focus;
  }

  TimerPanelController({
    required this.tasks,
    required this.clients,
    required this.projects,
    required this.session,
    required this.startedHere,
    required this.queuedStops,
    required this.keepGoing,
    required this.stillOnItAfter,
    required this.taskInForm,
    required Stream<void> taskChanges,
    DateTime Function()? now,
    this.budgetLoader,
  }) : _now = now ?? DateTime.now {
    _changes = taskChanges.listen((_) => refresh());
    for (final l in _listenables) {
      l.addListener(_onInput);
    }
    session.addListener(_onSession);
    _onSession();
  }

  final TaskRepository tasks;
  final ClientRepository clients;

  /// Loads a project's budget inputs (`loadProjectBudget`); null leaves the
  /// cards without a project budget line.
  final Future<ProjectBudgetInputs?> Function(
    String companyId,
    String projectId,
  )?
  budgetLoader;
  final ProjectRepository? projects;
  final ValueListenable<AuthSession?> session;
  final DevicePref<String> startedHere;
  final DevicePref<String> queuedStops;
  final DevicePref<String> keepGoing;
  final DevicePref<String> stillOnItAfter;
  final ValueListenable<String?> taskInForm;
  final DateTime Function() _now;

  late final StreamSubscription<void> _changes;
  List<Listenable> get _listenables => [
    startedHere,
    queuedStops,
    keepGoing,
    stillOnItAfter,
    taskInForm,
  ];

  /// Whether the panel is on screen — the wide pill steps aside under a
  /// landscape phone's sheet.
  final ValueNotifier<bool> shown = ValueNotifier(false);

  DateTime now() => _now();

  String? _activeCompanyId;
  String? get activeCompanyId => _activeCompanyId;

  bool _ready = false;

  /// False until the first read has answered: the bar draws nothing before.
  bool get ready => _ready;

  List<PanelTimer> _running = const [];

  /// Newest first, every company.
  List<PanelTimer> get running => _running;
  List<PanelTimer> get activeRunning => [
    for (final t in _running)
      if (t.activeCompany) t,
  ];
  List<PanelTimer> get otherRunning => [
    for (final t in _running)
      if (!t.activeCompany) t,
  ];

  final List<PanelStopped> _stopped = [];

  /// Each card's place in the order the cards were made: a read that began
  /// after a card was made, and found its task running, drops it.
  final Map<String, int> _stoppedSeq = {};
  int _seq = 0;

  void _addStopped(PanelStopped stopped) {
    _stopped
      ..removeWhere((s) => s.key == stopped.key)
      ..add(stopped)
      // Newest stop last, as `stoppedAt` reads them reversed.
      ..sort((a, b) => a.stoppedAt.compareTo(b.stoppedAt));
    _stoppedSeq[stopped.key] = ++_seq;
  }

  /// Stopped here within [kTimerUndoWindow], newest first.
  List<PanelStopped> stoppedAt(DateTime now) => [
    for (final s in _stopped.reversed)
      if (now.difference(s.stoppedAt) <= kTimerUndoWindow) s,
  ];

  PanelStartable? _due;

  /// A booking of the user's own whose window is open, in the active company.
  PanelStartable? get due => _due;
  List<PanelStartable> _recent = const [];

  /// The active company's recently worked tasks of the user's own that aren't
  /// running, newest work first (`recentlyTimed`), the due one left out.
  List<PanelStartable> get recent => _recent;

  Duration _todayDone = Duration.zero;
  DateTime? _todayOf;

  /// Today's worked time across the user's own tasks the app holds, running
  /// sessions included; null when unknown (a new day since the last read, or
  /// nothing at all — never a zero).
  Duration? todayAt(DateTime now) {
    final of = _todayOf;
    if (of == null) return null;
    final local = now.toLocal();
    final midnight = DateTime(local.year, local.month, local.day);
    if (of.toLocal().isBefore(midnight)) return null;
    var total = _todayDone;
    for (final t in _running) {
      final from = t.since.isAfter(midnight) ? t.since : midnight;
      if (now.isAfter(from)) total += now.difference(from);
    }
    return total > Duration.zero ? total : null;
  }

  /// The Stops waiting for their company.
  List<QueuedTimerStop> get queued => parseQueuedStops(queuedStops.value);

  bool isQueued(PanelStopped s) => queued.any((q) => q.key == s.key);

  AuthCompany? _company(String id) =>
      session.value?.companies.where((c) => c.id == id).firstOrNull;

  String companyName(String id) {
    final c = _company(id);
    if (c == null) return '';
    return c.displayName.isNotEmpty ? c.displayName : c.name;
  }

  void _onInput() => refresh();

  void _onSession() {
    final id = session.value?.currentCompanyId;
    if (session.value == null) {
      _stopped.clear();
      _stoppedSeq.clear();
    }
    if (id != _activeCompanyId) {
      _activeCompanyId = id;
      if (id != null) unawaited(_applyQueued(id));
    }
    refresh();
  }

  bool _reading = false;
  bool _again = false;
  bool _disposed = false;
  Timer? _askTimer;

  /// Reads everything again; calls made while a read runs fold into one more.
  Future<void> refresh() async {
    if (_disposed) return;
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      do {
        _again = false;
        await _read();
      } while (_again && !_disposed);
    } catch (e, st) {
      _log.warning('timer panel read failed', e, st);
    } finally {
      _reading = false;
    }
  }

  bool _canEdit(AuthSession s, AuthCompany company, Task t) =>
      company.id == s.currentCompanyId
      ? s.canEditRecord(
          'task',
          createdBy: t.userId,
          assignedTo: t.assignedUserId,
          recordId: t.id,
        )
      // Checked again when the queued Stop is applied, in its own company.
      : company.can('edit_task') ||
            t.userId == s.userId ||
            t.assignedUserId == s.userId;

  bool _timeable(Task t) =>
      !t.isInvoiced && !t.isDeleted && !t.id.startsWith('tmp_');

  /// The real ids of tasks started here before their create had synced.
  final Map<String, String> _realIds = {};

  /// The sessions started on this device, under the ids their tasks have now:
  /// a task made with its timer running is recorded under its `tmp_` id.
  Future<Set<String>> _startedHere() async {
    final started = <String>{};
    for (final key in parseTimerStarts(startedHere.value)) {
      started.add(key);
      final parts = key.split('|');
      if (parts.length != 3 || !parts[1].startsWith('tmp_')) continue;
      final real = _realIds[parts[1]] ?? await tasks.resolveId(parts[1]);
      if (real == parts[1]) continue;
      _realIds[parts[1]] = real;
      started.add('${parts[0]}|$real|${parts[2]}');
    }
    return started;
  }

  Future<void> _read() async {
    final s = session.value;
    if (s == null) {
      _running = const [];
      _due = null;
      _recent = const [];
      _todayOf = null;
      _ready = true;
      if (!_disposed) notifyListeners();
      return;
    }
    final now = _now();
    // Only cards made before this read began can be judged by it: one made
    // while it ran may be a Stop it read before the Stop saved.
    final readSeq = _seq;
    final userId = s.userId;
    final started = await _startedHere();
    final queuedKeys = {for (final q in queued) q.key};
    final keep = parseKeepGoing(keepGoing.value);
    final after = StillOnItAfter.parse(stillOnItAfter.value).after;
    final inForm = taskInForm.value;

    final running = <PanelTimer>[];
    final everyOwn = <Task>[];
    PanelStartable? due;
    var recent = <PanelStartable>[];

    for (final company in s.companies) {
      if (!company.moduleEnabled(EntityType.task) ||
          !company.can('view_task')) {
        continue;
      }
      final id = company.id;
      final active = id == s.currentCompanyId;
      final runningRows = await tasks
          .watchRunningList(companyId: id, limit: _kScan)
          .first;
      final mine = [
        for (final t in runningRows)
          if (t.isRunning &&
              t.timeLog.last.start != null &&
              isPanelTimer(
                t,
                companyId: id,
                userId: userId,
                startedHere: started,
              ) &&
              !queuedKeys.contains(
                timerStartKey(id, t.id, t.timeLog.last.start!),
              ))
            t,
      ];
      final recentRows = await tasks
          .watchRecentlyWorked(companyId: id, limit: _kScan)
          .first;
      final ownRecent = [
        for (final t in recentRows)
          if (isOwnTimer(t, userId) && !t.isRunning) t,
      ];
      everyOwn
        ..addAll(mine)
        ..addAll(ownRecent);

      Task? dueTask;
      if (active && mine.isEmpty) {
        final d = await tasks.watchDueNow(companyId: id).first;
        if (d != null &&
            isOwnTimer(d, userId) &&
            _canEdit(s, company, d) &&
            _timeable(d)) {
          dueTask = d;
        }
      }
      final startable = active
          ? [
              for (final t in recentlyTimed(ownRecent))
                if (_timeable(t) &&
                    _canEdit(s, company, t) &&
                    t.id != dueTask?.id)
                  t,
            ].take(6).toList()
          : const <Task>[];

      final named = [...mine, ...startable, ?dueTask];
      final clientNames = await _clientNames(id, named);
      final projectNames = await _projectNames(id, mine);
      final budgets = <String, ProjectBudgetInputs?>{};
      final loader = budgetLoader;
      if (loader != null) {
        for (final t in mine) {
          if (t.projectId.isEmpty || budgets.containsKey(t.projectId)) continue;
          budgets[t.projectId] = await loader(id, t.projectId);
        }
      }
      final name = company.displayName.isNotEmpty
          ? company.displayName
          : company.name;
      for (final t in mine) {
        final since = t.timeLog.last.start!;
        final asked = keep[keepGoingKey(id, t.id, since)];
        running.add(
          PanelTimer(
            companyId: id,
            companyName: name,
            activeCompany: active,
            task: t,
            since: since,
            workedBefore: t.workedTime(since),
            canStop: _canEdit(s, company, t) && _timeable(t),
            startedHere: started.contains(timerStartKey(id, t.id, since)),
            client: clientNames[t.clientId] ?? '',
            project: projectNames[t.projectId] ?? '',
            inForm: active && t.id == inForm,
            projectBudget: budgets[t.projectId],
            stillOnItAt: after == null
                ? null
                : (asked != null && asked.isAfter(since) ? asked : since).add(
                    after,
                  ),
          ),
        );
      }
      if (active) {
        if (dueTask != null) {
          due = PanelStartable(
            task: dueTask,
            client: clientNames[dueTask.clientId] ?? '',
          );
        }
        recent = [
          for (final t in startable)
            PanelStartable(task: t, client: clientNames[t.clientId] ?? ''),
        ];
      }
      // A company switch or a sign-out while this read ran: read again.
      if (session.value != s) {
        _again = true;
        return;
      }
    }
    running.sort((a, b) => b.since.compareTo(a.since));
    // A stopped task running again — resumed here or from Siri, its stop
    // undone on the Lock Screen, the Live Activity or the watch, a start that
    // resumed its rounded entry, another device: its Undo Stop could only
    // fail, and the card would sit beside the running timer.
    _stopped.removeWhere(
      (s) =>
          (_stoppedSeq[s.key] ?? 0) <= readSeq &&
          running.any(
            (t) => t.companyId == s.companyId && t.taskId == s.taskId,
          ),
    );
    _stoppedSeq.removeWhere((k, _) => !_stopped.any((s) => s.key == k));
    _running = running;
    _due = running.isEmpty ? due : null;
    _recent = recent;
    _todayDone = widgetDoneToday(everyOwn, now: now);
    _todayOf = now;
    _ready = true;
    _scheduleAsk(now);
    if (!_disposed) notifyListeners();
  }

  Future<Map<String, String>> _clientNames(String id, List<Task> named) async {
    final ids = {
      for (final t in named)
        if (t.clientId.isNotEmpty) t.clientId,
    };
    if (ids.isEmpty) return const {};
    return {
      for (final c in await clients.getByIds(companyId: id, ids: ids))
        c.id: c.displayName,
    };
  }

  Future<Map<String, String>> _projectNames(String id, List<Task> named) async {
    final repo = projects;
    final ids = {
      for (final t in named)
        if (t.projectId.isNotEmpty) t.projectId,
    };
    if (ids.isEmpty || repo == null) return const {};
    return {
      for (final p in await repo.getByIds(companyId: id, ids: ids))
        p.id: p.name,
    };
  }

  /// Redraws when the next "Still on it?" comes due while the app is open.
  void _scheduleAsk(DateTime now) {
    _askTimer?.cancel();
    DateTime? next;
    for (final t in _running) {
      final at = t.stillOnItAt;
      if (at == null || !at.isAfter(now)) continue;
      if (next == null || at.isBefore(next)) next = at;
    }
    if (next == null) return;
    _askTimer = Timer(next.difference(now), () {
      if (!_disposed) notifyListeners();
    });
  }

  /// Stops [timer] at [at] (now when null): through the outbox in the active
  /// company, queued for another. Recorded for Undo Stop either way.
  Future<void> stop(PanelTimer timer, {DateTime? at}) async {
    if (!timer.canStop || timer.inForm) return;
    final stopAt = at ?? _now();
    if (timer.activeCompany) {
      final result = await tasks.stopRunningTimer(
        companyId: timer.companyId,
        taskId: timer.taskId,
        runningSince: timer.since,
        stopAt: stopAt,
      );
      if (result != TimerStopResult.stopped) {
        await refresh();
        return;
      }
    } else {
      await queuedStops.set(
        encodeQueuedStops([
          ...queued.where((q) => q.key != timer.key),
          QueuedTimerStop(
            companyId: timer.companyId,
            taskId: timer.taskId,
            runningSince: timer.since,
            at: stopAt,
          ),
        ]),
      );
    }
    _addStopped(
      PanelStopped(
        companyId: timer.companyId,
        companyName: timer.companyName,
        taskId: timer.taskId,
        title: timer.title,
        since: timer.since,
        stoppedAt: stopAt,
      ),
    );
    notifyListeners();
  }

  /// A Stop made outside the panel — Siri, the Control, the Live Activity, a
  /// widget, the watch, the notification — applied by the app: listed under
  /// Just stopped like one made here, with Undo Stop and Resume for the rest
  /// of [kTimerUndoWindow] from the tap's [stoppedAt].
  Future<void> noteStopped({
    required String companyId,
    required String taskId,
    required DateTime since,
    required DateTime stoppedAt,
  }) async {
    final s = session.value;
    if (s == null || !s.companies.any((c) => c.id == companyId)) return;
    final String id;
    final Task? task;
    try {
      id = await tasks.resolveId(taskId);
      task = (await tasks.getByIds(
        companyId: companyId,
        ids: [id],
      )).firstOrNull;
    } catch (e, st) {
      _log.warning('timer panel could not list a stop', e, st);
      return;
    }
    final after = session.value;
    // A sign-out or another user meanwhile; a refreshed session of the same
    // user and company is still the one the stop was made in.
    if (_disposed ||
        task == null ||
        after == null ||
        after.userId != s.userId ||
        after.currentCompanyId != s.currentCompanyId) {
      return;
    }
    final key = timerStartKey(companyId, id, since);
    // The card says what the task says now, whatever order the notes for one
    // session land in (a watch's Stop at 10:30, then its Change end time's
    // Stop at 10:00, replayed or applied in one pass): listed only while the
    // task's last entry is still this session, stopped and not running again
    // (no new session started since, from Siri or elsewhere), from the stop
    // it holds. Compared to the second, as the time log stores them.
    final before = _stopped.length;
    _stopped.removeWhere((p) => p.key == key);
    final last = task.timeLog.isEmpty ? null : task.timeLog.last;
    final stop = last?.stop;
    final stillThisStop =
        !task.isRunning &&
        last?.start != null &&
        stop != null &&
        _sameSecond(last!.start!, since);
    // The earlier of the two: the server's echo may have rounded the entry's
    // stop up (`task_round_up`, `task_round_to_nearest`) — an hour's rounding
    // makes a 10:05 stop 11:00, and a card from it would last until 11:15 and
    // its Undo bill the break. The earlier also keeps a Change end time's
    // 10:00 over the 10:30 it replaced, whichever note lands first.
    final shown = stop == null
        ? null
        : (stoppedAt.isBefore(stop) ? stoppedAt : stop);
    if (!stillThisStop ||
        shown == null ||
        _now().difference(shown) > kTimerUndoWindow) {
      if (_stopped.length != before) notifyListeners();
      return;
    }
    _addStopped(
      PanelStopped(
        companyId: companyId,
        companyName: companyName(companyId),
        taskId: id,
        title: widgetTaskTitle(task),
        since: last.start!,
        stoppedAt: shown,
      ),
    );
    notifyListeners();
  }

  static bool _sameSecond(DateTime a, DateTime b) =>
      a.millisecondsSinceEpoch ~/ 1000 == b.millisecondsSinceEpoch ~/ 1000;

  /// The card of a stop that was resumed: its task runs again, so Undo Stop
  /// could only say it wasn't applied.
  void forget(PanelStopped stopped) {
    final before = _stopped.length;
    _stopped.removeWhere((s) => s.key == stopped.key);
    if (_stopped.length != before) notifyListeners();
  }

  /// Stop all: every timer shown that this user may stop, at one moment —
  /// never the one open in its edit form.
  Future<void> stopAll() async {
    final at = _now();
    for (final t in [..._running]) {
      if (t.canStop && !t.inForm) await stop(t, at: at);
    }
  }

  /// Undo Stop: the same session again, from its own start, so the time since
  /// the stop is billed. A queued Stop is simply taken back. False when the
  /// timer changed since (started again, edited) and nothing was written.
  Future<bool> undo(PanelStopped stopped) async {
    final waiting = queued;
    if (waiting.any((q) => q.key == stopped.key)) {
      await queuedStops.set(
        encodeQueuedStops(waiting.where((q) => q.key != stopped.key)),
      );
      _stopped.removeWhere((s) => s.key == stopped.key);
      notifyListeners();
      return true;
    }
    if (stopped.companyId != session.value?.currentCompanyId) return false;
    final id = await tasks.resolveId(stopped.taskId);
    final result = await tasks.reopenStoppedTimer(
      companyId: stopped.companyId,
      taskId: id,
      runningSince: stopped.since,
    );
    _stopped.removeWhere((s) => s.key == stopped.key);
    notifyListeners();
    return result == TimerReopenResult.reopened;
  }

  /// "Still on it?" answered Keep going: asked again a threshold from now.
  Future<void> keepGoingOn(PanelTimer timer) => keepGoing.set(
    recordKeepGoing(
      parseKeepGoing(keepGoing.value),
      keepGoingKey(timer.companyId, timer.taskId, timer.since),
      _now(),
    ),
  );

  /// The user's own tasks in the active company matching every word of
  /// [query], from the cache (so offline too), that a timer can start on.
  Future<List<PanelStartable>> search(String query) async {
    final s = session.value;
    final company = s?.currentCompany;
    final words = query.trim();
    if (s == null || company == null || words.isEmpty) return const [];
    final rows = await tasks
        .watchPage(companyId: company.id, search: words)
        .first;
    final found = [
      for (final t in rows)
        if (isOwnTimer(t, s.userId) &&
            !t.isRunning &&
            _timeable(t) &&
            _canEdit(s, company, t))
          t,
    ].take(kTimerPanelMatches).toList();
    final names = await _clientNames(company.id, found);
    return [
      for (final t in found)
        PanelStartable(task: t, client: names[t.clientId] ?? ''),
    ];
  }

  /// Applies the Stops queued for [companyId], now that it is the active one,
  /// each at its tap's time, and forgets them. One that can't apply (restarted
  /// elsewhere, gone) is dropped; one older than [kQueuedTimerStopMaxAge] too.
  Future<void> _applyQueued(String companyId) async {
    final all = queued;
    if (all.isEmpty) return;
    final now = _now();
    final mine = [
      for (final q in all)
        if (q.companyId == companyId) q,
    ];
    final stale = [
      for (final q in all)
        if (now.difference(q.at) > kQueuedTimerStopMaxAge) q,
    ];
    if (mine.isEmpty && stale.isEmpty) return;
    final done = <String>{for (final q in stale) q.key};
    for (final q in mine) {
      if (done.contains(q.key)) continue;
      try {
        final id = await tasks.resolveId(q.taskId);
        // The server's copy first: stopped or restarted on another device,
        // the `runningSince` guard should see it. Bounded, and skipped offline.
        try {
          await tasks
              .refreshByIds(companyId: companyId, ids: [id])
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
        if (session.value?.currentCompanyId != companyId) return;
        final s = session.value!;
        await tasks.stopRunningTimer(
          companyId: companyId,
          taskId: id,
          stopAt: q.at,
          runningSince: q.runningSince,
          only: (t) => s.canEditRecord(
            'task',
            createdBy: t.userId,
            assignedTo: t.assignedUserId,
            recordId: t.id,
          ),
        );
        done.add(q.key);
      } catch (e, st) {
        // Kept for the next time the company is opened.
        _log.warning('queued timer stop not applied', e, st);
      }
    }
    await queuedStops.set(
      encodeQueuedStops(queued.where((q) => !done.contains(q.key))),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _askTimer?.cancel();
    unawaited(_changes.cancel());
    for (final l in _listenables) {
      l.removeListener(_onInput);
    }
    session.removeListener(_onSession);
    shown.dispose();
    super.dispose();
  }
}
