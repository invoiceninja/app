import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/project_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/menu_bar_bridge.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/domain/menu_bar/time_totals.dart';
import 'package:admin/domain/tasks/activity_recording.dart';

final _log = Logger('MenuBarTimer');

/// How many of the company's newest running / recent tasks are scanned for
/// the user's own: the assignee lives in the payload, not in a column.
const int _kScan = 50;

/// The running task timer in the Mac's menu bar (docs/menu-bar-timer.md):
/// tells the native icon what to show, and carries out what is chosen there.
///
/// The native side counts the time itself, so nothing is sent while a timer
/// merely runs — only when the tasks, the session, the lock or a setting
/// change. Every choice names the company and, for a stop, the running entry
/// it was made about, because the menu on screen can be older than the data.
class MenuBarTimer {
  MenuBarTimer({
    required this.bridge,
    required this.tasks,
    required this.clients,
    required this.projects,
    required this.session,
    required this.locked,
    required this.enabled,
    required this.animated,
    required this.usedOn,
    required this.totals,
    required this.setTotals,
    required this.totalsFetch,
    required this.setTotalsFetch,
    required this.firstDayOfWeek,
    required this.setEnabled,
    required this.setUsedOn,
    required this.military,
    required this.start,
    required this.openTask,
    required this.autoStarts,
    required this.create,
    required this.rename,
    required this.newTask,
    required this.openSettings,
    required this.refresh,
    this.pins,
    this.readPins,
    this.resumeShortcut,
    this.recording,
    this.onRecording,
    this.leftToday,
    this.onReviewToday,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Changes when the pinned timers do; [readPins] reads them
  /// (docs/pinned-timers.md).
  final Listenable? pins;
  final PinnedTimers Function()? readPins;

  /// Automatic timesheets' recording (docs/automatic-timesheets.md § The
  /// recording indicator): while it is on, the icon shows, whatever the timer
  /// setting says, and can't be dragged off.
  final ValueListenable<RecordingStatus>? recording;

  /// A pause chosen in the menu, or null for Resume.
  final Future<void> Function(RecordingPause? pause)? onRecording;

  /// What today has left to review, and showing it.
  final ValueListenable<Duration>? leftToday;
  final VoidCallback? onReviewToday;

  /// The Start or stop the timer shortcut while it is registered, else blank.
  final ValueListenable<String>? resumeShortcut;

  final MenuBarBridge bridge;
  final TaskRepository tasks;
  final ClientRepository clients;
  final ProjectRepository projects;
  final ValueListenable<AuthSession?> session;
  final ValueListenable<bool> locked;
  final ValueListenable<bool> enabled;
  final ValueListenable<bool> animated;

  /// The ISO day a timer last ran here, or blank.
  final ValueListenable<String> usedOn;

  /// Which time totals are shown ([TimeTotalsChoice.stored]).
  final ValueListenable<String> totals;
  final Future<void> Function(String stored) setTotals;

  /// What a company's totals were last read from, if they have been.
  final TimeTotalsFetch? Function(String companyId) totalsFetch;
  final Future<void> Function(String companyId, TimeTotalsFetch fetch)
  setTotalsFetch;

  /// The company's first day of the week, 0 for Sunday.
  final Future<int> Function(String companyId) firstDayOfWeek;
  final Future<void> Function(bool value) setEnabled;
  final Future<void> Function(String isoDay) setUsedOn;
  final bool Function(String companyId) military;

  /// Starts a task with nothing on screen. False when it needs the user — a
  /// booking to ask about, a task that can no longer be started.
  final Future<bool> Function(
    String companyId,
    String taskId, {
    String? description,
    bool? billable,
  })
  start;

  /// Opens a task's record. With [andStart] it is started there too, questions
  /// and all, and [andStart] runs once that has been answered either way; a
  /// pin's [description] and [billable] go on that start.
  final void Function(
    String companyId,
    String taskId, {
    Future<void> Function()? andStart,
    String? description,
    bool? billable,
  })
  openTask;

  /// The company's Auto Start Tasks.
  final Future<bool> Function(String companyId) autoStarts;

  /// Makes a running task called [name], with nothing on screen, and returns
  /// its id; null when it could not be saved.
  final Future<String?> Function(String companyId, String name) create;
  final Future<void> Function(String companyId, String taskId, String name)
  rename;
  final VoidCallback openSettings;

  /// Opens the new task form.
  final VoidCallback newTask;

  /// Asks the server for what changed — a timer started on the phone.
  final VoidCallback refresh;
  final DateTime Function() _now;

  String Function(String key, [Map<String, String>? params])? _tr;
  String _localeTag = '';
  bool _rtl = false;
  String? _editingTaskId;

  String? _companyId;
  StreamSubscription<List<Task>>? _runningSub;
  StreamSubscription<List<Task>>? _recentSub;
  StreamSubscription<Task?>? _dueSub;
  StreamSubscription<List<Task>>? _totalsSub;

  /// Null until the first answer, so a launch never hides the icon a beat
  /// before showing it.
  List<Task>? _running;
  List<Task> _recent = const [];
  Task? _due;

  /// The tasks behind the totals: all those changed since [_totalsReach].
  /// Null until they have been.
  List<Task>? _totalsTasks;
  DateTime? _totalsReach;
  bool _fetchingTotals = false;

  /// Whether they have been read since this company was opened. A launch's
  /// full `/refresh` carries no tasks, so what an earlier run read is stale.
  bool _totalsRead = false;
  DateTime? _totalsTriedAt;

  /// A read older than this is made again, whatever it reached.
  static const _totalsMaxAge = Duration(hours: 6);
  static const _totalsRetryAfter = Duration(minutes: 5);

  bool _attached = false;
  bool _disposed = false;
  bool _publishing = false;
  bool _again = false;
  String? _sent;
  DateTime? _refreshedAt;

  void attach() {
    if (_attached) return;
    _attached = true;
    bridge.listen(_onChoice);
    for (final l in _listenables) {
      l.addListener(_changed);
    }
    _changed();
  }

  List<Listenable> get _listenables => [
    session,
    locked,
    enabled,
    animated,
    usedOn,
    totals,
    if (pins != null) pins!,
    if (resumeShortcut != null) resumeShortcut!,
    if (recording != null) recording!,
    if (leftToday != null) leftToday!,
  ];

  /// The task Resume names (the most recently worked of the user's own,
  /// not the one open in its form): the Start or stop the timer shortcut
  /// starts the same one, so the chord drawn beside it tells the truth.
  /// The task open in its edit form, whose timer only the form may change
  /// (invoiceninja/app#204).
  String? get editingTaskId => _editingTaskId;

  String? get resumeTaskId => _recent
      .where((t) => t.id != _editingTaskId && !t.isRunning)
      .firstOrNull
      ?.id;

  /// The company's pins whose tasks a click may start: the user's own,
  /// synced, not invoiced, deleted or running.
  Future<List<({PinnedTimer pin, Task task})>> _pinned(String companyId) async {
    final read = readPins;
    if (read == null || locked.value) return const [];
    final mine = read().forCompany(companyId);
    if (mine.isEmpty) return const [];
    final byId = {
      for (final t in await tasks.getByIds(
        companyId: companyId,
        ids: [for (final p in mine) p.taskId],
      ))
        t.id: t,
    };
    return [
      for (final p in mine)
        if (byId[p.taskId] case final t?
            when !t.isInvoiced &&
                !t.isDeleted &&
                !t.isRunning &&
                !t.id.startsWith('tmp_') &&
                _isMine(t) &&
                _canEdit(t))
          (pin: p, task: t),
    ];
  }

  void setLocalization(
    String Function(String key, [Map<String, String>? params]) tr, {
    required String localeTag,
    required bool rtl,
  }) {
    _tr = tr;
    _localeTag = localeTag;
    _rtl = rtl;
    if (_attached) _changed();
  }

  /// The task whose edit form is open: its timer is a draft until Save, so it
  /// is stopped there and nowhere else (invoiceninja/app#204).
  void setEditingTask(String? id) {
    if (id == _editingTaskId) return;
    _editingTaskId = id;
    if (_attached) _changed();
  }

  AuthCompany? get _company {
    final company = session.value?.currentCompany;
    if (company == null || !enabled.value) return null;
    if (!company.moduleEnabled(EntityType.task)) return null;
    return company.can('view_task') ? company : null;
  }

  bool get _shown =>
      (_running?.isNotEmpty ?? false) ||
      keepsIdleIcon(usedOn.value, today: _today);

  Date get _today {
    final now = _now().toLocal();
    return Date(now.year, now.month, now.day);
  }

  void _changed() {
    if (_disposed) return;
    final company = _company;
    if (company?.id != _companyId) {
      _closeStreams();
      _companyId = company?.id;
      if (company != null) _openRunning(company.id);
    }
    // Read only for someone who uses timers.
    if (_companyId != null && _shown && _recentSub == null) {
      _openRest(_companyId!);
    }
    if (_companyId != null && _shown) unawaited(_openTotals(_companyId!));
    unawaited(_publish());
  }

  void _openRunning(String companyId) {
    _runningSub = tasks
        .watchRunningList(companyId: companyId, limit: _kScan)
        .listen((all) {
          _running = [
            for (final t in all)
              if (_isMine(t) && t.isRunning && t.timeLog.last.start != null) t,
          ];
          if (_running!.isNotEmpty) {
            final today = _today.toIso();
            if (usedOn.value != today) unawaited(setUsedOn(today));
          }
          _changed();
        }, onError: _onError);
  }

  void _openRest(String companyId) {
    _recentSub = tasks
        .watchRecentlyWorked(companyId: companyId, limit: _kScan)
        .listen((all) {
          _recent = recentlyTimed([
            for (final t in all)
              if (_isMine(t) && _canEdit(t) && !t.id.startsWith('tmp_')) t,
          ]);
          _changed();
        }, onError: _onError);
    _openDue(companyId);
  }

  /// "Due now" is asked of the clock only when the stream emits, so it is
  /// opened again each time the menu has been.
  void _openDue(String companyId) {
    unawaited(_dueSub?.cancel());
    _dueSub = tasks.watchDueNow(companyId: companyId).listen((task) {
      _due = task != null && _isMine(task) && _canEdit(task) ? task : null;
      _changed();
    }, onError: _onError);
  }

  /// Keeps the totals' tasks watched, and read from the server as far back as
  /// the totals shown need.
  Future<void> _openTotals(String companyId) async {
    try {
      final weekday = await firstDayOfWeek(companyId);
      if (_disposed || companyId != _companyId) return;
      final now = _now().toLocal();
      final reach = reachOf(
        TimeTotalsChoice.parse(totals.value),
        now: now,
        firstDayOfWeek: weekday,
      );
      if (reach == null) return;
      final watched = _totalsReach;
      if (watched == null || reach.isBefore(watched)) {
        _totalsReach = reach;
        unawaited(_totalsSub?.cancel());
        _totalsSub = tasks
            .watchWorkedSince(
              companyId: companyId,
              since: reach,
              userId: session.value?.userId ?? '',
            )
            .listen((all) {
              _totalsTasks = [
                for (final t in all)
                  if (_isMine(t)) t,
              ];
              unawaited(_publish());
            }, onError: _onError);
      }
      await _fetchTotals(companyId, reach, now);
    } catch (e, st) {
      _onError(e, st);
    }
  }

  Future<void> _fetchTotals(
    String companyId,
    DateTime reach,
    DateTime now,
  ) async {
    final last = totalsFetch(companyId);
    if (_totalsRead &&
        last != null &&
        last.knows(reach, from: DateTime(now.year, now.month, now.day)) &&
        now.difference(last.at) < _totalsMaxAge) {
      return;
    }
    final tried = _totalsTriedAt;
    if (_fetchingTotals ||
        (tried != null && now.difference(tried) < _totalsRetryAfter)) {
      return;
    }
    _fetchingTotals = true;
    final watched = _totalsReach;
    _totalsTriedAt = now;
    try {
      await tasks.fetchWorkedSince(companyId: companyId, since: reach);
      await setTotalsFetch(companyId, TimeTotalsFetch(reach: reach, at: now));
      if (companyId == _companyId) _totalsRead = true;
      // Only a failure waits before it is tried again.
      _totalsTriedAt = null;
      if (companyId == _companyId) unawaited(_publish());
    } catch (e) {
      // Offline, or a company switch under it: a total that isn't known says
      // so, and the next look at the menu tries again.
      _log.fine('menu bar totals not read: $e');
    } finally {
      _fetchingTotals = false;
      // A reach widened meanwhile is read next.
      final wanted = _totalsReach;
      if (!_disposed &&
          companyId == _companyId &&
          watched != null &&
          wanted != null &&
          wanted.isBefore(watched)) {
        _totalsTriedAt = null;
        unawaited(_openTotals(companyId));
      }
    }
  }

  void _onError(Object e, StackTrace st) =>
      _log.warning('menu bar timer feed failed', e, st);

  void _closeStreams() {
    unawaited(_runningSub?.cancel());
    unawaited(_recentSub?.cancel());
    unawaited(_dueSub?.cancel());
    _runningSub = null;
    _recentSub = null;
    _dueSub = null;
    unawaited(_totalsSub?.cancel());
    _totalsSub = null;
    _totalsTasks = null;
    _totalsReach = null;
    _totalsTriedAt = null;
    _totalsRead = false;
    _running = null;
    _recent = const [];
    _due = null;
  }

  bool _isMine(Task t) => isOwnTimer(t, session.value?.userId ?? '');

  bool _canEdit(Task t) =>
      session.value?.canEditRecord(
        'task',
        createdBy: t.userId,
        assignedTo: t.assignedUserId,
        recordId: t.id,
      ) ??
      false;

  Future<void> _publish() async {
    if (_publishing) {
      _again = true;
      return;
    }
    _publishing = true;
    try {
      do {
        _again = false;
        final drawn = await _state();
        if (drawn == null || _again || _disposed) continue;
        // What a global shortcut just did, at the top of the menu for a few
        // seconds (docs/global-hotkeys.md).
        final notice = _notice;
        final state = notice == null || drawn['visible'] == false
            ? drawn
            : {...drawn, 'notice': notice};
        final key = jsonEncode(state);
        if (key == _sent) continue;
        _sent = key;
        await bridge.update(state);
      } while (_again && !_disposed);
    } catch (e, st) {
      _sent = null;
      _log.warning('menu bar timer update failed', e, st);
    } finally {
      _publishing = false;
    }
  }

  /// What to draw now, or null while that is not known yet.
  Future<Map<String, Object?>?> _state() async {
    final companyId = _companyId;
    final tr = _tr;
    final rec = recording == null || tr == null
        ? null
        : menuBarRecording(
            recording!.value,
            tr: tr,
            military: companyId != null && military(companyId),
            today: leftToday?.value ?? Duration.zero,
            locked: locked.value,
          );
    // Recording alone keeps the icon: no company, or the timer's setting off.
    final hidden = rec == null
        ? const <String, Object?>{'visible': false}
        : <String, Object?>{
            'visible': true,
            'companyId': '',
            'locked': locked.value,
            'animated': animated.value,
            'rtl': _rtl,
            'locale': _localeTag,
            'recording': rec,
            'strings': {
              'open': tr!('open_invoice_ninja'),
              'unlock': tr('unlock_invoice_ninja'),
              'quit': tr('quit_invoice_ninja'),
            },
          };
    if (companyId == null) return hidden;
    if (tr == null || _running == null) return null;
    if (!_shown) return hidden;

    final running = _running!;
    final recent = [
      for (final t in _recent)
        if (t.id != _editingTaskId) t,
    ];
    final pinned = await _pinned(companyId);
    final named = [
      ...running,
      ...recent.take(kMenuBarRecentTasks),
      for (final p in pinned) p.task,
    ];
    Set<String> ids(String Function(Task) of) => {
      for (final t in named)
        if (of(t).isNotEmpty) of(t),
    };
    final clientNames = locked.value
        ? const <String, String>{}
        : {
            for (final c in await clients.getByIds(
              companyId: companyId,
              ids: ids((t) => t.clientId),
            ))
              c.id: c.displayName,
          };
    final projectNames = locked.value
        ? const <String, String>{}
        : {
            for (final p in await projects.getByIds(
              companyId: companyId,
              ids: ids((t) => t.projectId),
            ))
              p.id: p.name,
          };
    final weekday = await firstDayOfWeek(companyId);
    // The company went, or was switched, while the names were read.
    if (companyId != _companyId) {
      _again = true;
      return null;
    }
    final choice = TimeTotalsChoice.parse(totals.value);
    final now = _now().toLocal();
    final drawn = buildMenuBarState(
      companyId: companyId,
      running: running,
      recent: recent,
      pins: pinned,
      resumeShortcut: resumeShortcut?.value ?? '',
      due: running.isEmpty ? _due : null,
      clientNames: clientNames,
      projectNames: projectNames,
      canEdit: _canEdit,
      editingTaskId: _editingTaskId,
      canCreate: _company?.can('create_task') ?? false,
      locked: locked.value,
      animated: animated.value,
      military: military(companyId),
      rtl: _rtl,
      localeTag: _localeTag,
      totals: buildTimeTotals(
        choice: choice,
        tasks: _totalsTasks,
        fetch: totalsFetch(companyId),
        now: now,
        firstDayOfWeek: weekday,
        tr: tr,
      ),
      totalsChoice: choice,
      tr: tr,
    );
    return rec == null ? drawn : {...drawn, 'recording': rec};
  }

  Future<Object?> _onChoice(String method, Map<String, Object?> args) async {
    try {
      switch (method) {
        case 'refresh':
          _onRefresh();
          return null;
        case 'removed':
          // Dragged off the menu bar: the Mac's own way to say no.
          await setEnabled(false);
          return null;
        // Automatic timesheets' pause: any company's menu, or none.
        case 'recordingPause':
          final pause = RecordingPause.fromMinutes(args['minutes']);
          if (pause != null) await onRecording?.call(pause);
          return null;
        case 'recordingResume':
          await onRecording?.call(null);
          return null;
        case 'recordingReview':
          onReviewToday?.call();
          return null;
      }
      final companyId = args['companyId'] as String? ?? '';
      final id = args['id'] as String? ?? '';
      // Chosen from a menu drawn for another company, or another sign-in.
      if (companyId.isEmpty || companyId != _companyId) return null;
      switch (method) {
        case 'stop':
          await _stop(companyId, id, since: args['since'], at: args['at']);
        case 'stopAll':
          await tasks.stopAllRunning(
            companyId: companyId,
            only: (t) => _isMine(t) && _mayStop(t),
          );
        case 'start' when !locked.value:
          await _start(companyId, id, args);
        case 'view':
          openTask(companyId, id);
        case 'beginTask' when !locked.value:
          return await _begin(companyId, args);
        case 'nameTask' when !locked.value:
          final name = args['name'] as String? ?? '';
          if (name.isNotEmpty) await rename(companyId, id, name);
        case 'toggleTotal' when !locked.value:
          await setTotals(
            TimeTotalsChoice.parse(totals.value).toggled(id).stored,
          );
        case 'settings' when !locked.value:
          openSettings();
        case 'newTask' when !locked.value:
          await _create(companyId, args);
      }
    } catch (e, st) {
      _log.warning('menu bar timer "$method" failed', e, st);
    }
    return null;
  }

  /// Starts [id], then stops the timer it was switched from — only once the
  /// new one runs, so a switch that fails loses no time.
  Future<void> _start(
    String companyId,
    String id,
    Map<String, Object?> args,
  ) async {
    // Its open form would save over the time log this writes.
    if (id == _editingTaskId) return bridge.showWindow();
    // A pin's click: its description and Billable go on the new session.
    final pinId = args['pin'] as String? ?? '';
    final pin = pinId.isEmpty
        ? null
        : readPins?.call().all.where((p) => p.id == pinId).firstOrNull;
    final started = pin == null
        ? await start(companyId, id)
        : await start(
            companyId,
            id,
            description: pin.description,
            billable: pin.billable,
          );
    if (started) return _stopOld(companyId, args);
    await bridge.showWindow();
    openTask(
      companyId,
      id,
      description: pin?.description,
      billable: pin?.billable,
      andStart: () async {
        final task = await tasks.watch(companyId: companyId, id: id).first;
        if (task?.isRunning ?? false) await _stopOld(companyId, args);
      },
    );
  }

  /// New Task was clicked: where the company starts new tasks by itself, one is
  /// running before its name is asked for. Returns its id, or null to ask
  /// first.
  Future<String?> _begin(String companyId, Map<String, Object?> args) async {
    if (!(_company?.can('create_task') ?? false)) return null;
    if (!await autoStarts(companyId)) return null;
    final id = await create(companyId, '');
    if (id != null) await _stopOld(companyId, args);
    return id;
  }

  /// [_start], for a task that doesn't exist yet.
  Future<void> _create(String companyId, Map<String, Object?> args) async {
    if (!(_company?.can('create_task') ?? false)) return;
    final name = args['name'] as String? ?? '';
    if (await create(companyId, name) != null) {
      return _stopOld(companyId, args);
    }
    await bridge.showWindow();
    newTask();
  }

  Future<void> _stopOld(String companyId, Map<String, Object?> args) async {
    final old = args['stopId'] as String? ?? '';
    if (old.isEmpty) return;
    await _stop(companyId, old, since: args['since']);
  }

  bool _mayStop(Task t) => t.id != _editingTaskId && _canEdit(t);

  Future<void> _stop(
    String companyId,
    String id, {
    Object? since,
    Object? at,
  }) async {
    DateTime? time(Object? ms) =>
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    await tasks.stopRunningTimer(
      companyId: companyId,
      taskId: id,
      only: _mayStop,
      runningSince: time(since),
      stopAt: time(at),
    );
  }

  void _onRefresh() {
    final companyId = _companyId;
    if (companyId == null) return;
    if (_recentSub != null) _openDue(companyId);
    unawaited(_openTotals(companyId));
    unawaited(_publish());
    final now = _now();
    final last = _refreshedAt;
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    _refreshedAt = now;
    refresh();
  }

  /// The app's idle prompt answered a sleep: the menu stops offering it.
  Future<void> clearSleep() => bridge.clearSleep();

  String? _notice;
  Timer? _noticeTimer;

  /// Shows [text] at the top of the menu for five seconds: what a global
  /// shortcut did while the app was behind.
  void showNotice(String text) {
    _notice = text;
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 5), () {
      _notice = null;
      unawaited(_publish());
    });
    unawaited(_publish());
  }

  /// Brings the window forward.
  Future<void> showWindow() => bridge.showWindow();

  void dispose() {
    _noticeTimer?.cancel();
    _disposed = true;
    _closeStreams();
    if (!_attached) return;
    bridge.listen(null);
    for (final l in _listenables) {
      l.removeListener(_changed);
    }
  }
}
