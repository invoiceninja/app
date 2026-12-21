import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimerCancelResult, TimerReopenResult, TimerStopResult;
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart'
    show kQuickStartMaxValidity, kTimerUndoWindow, kWristQuickStartMaxValidity;
import 'package:admin/domain/home_widgets/watch_state.dart';
import 'package:admin/domain/home_widgets/widget_command.dart';

final _log = Logger('HomeWidgetCommands');

/// What happened to one queued command — for the toast and the diagnostics
/// log.
enum WidgetCommandOutcome {
  /// The timer stopped, at the time of the tap.
  applied,

  /// Waiting for its company to be the active one; kept.
  deferred,

  /// The timer was stopped and restarted on another device since the tap, so
  /// stopping it now would stop the wrong session. The one outcome the user is
  /// told about.
  changedElsewhere,

  /// Nothing to do, and nothing worth saying: stopped already (a second tap,
  /// or a stop made in the app), the task is gone, this user may not edit it,
  /// or the command was applied before.
  skipped,

  /// Older than [kWidgetCommandMaxAge] — dropped, and the user told: the
  /// widget promised it would sync, and the timer is still running.
  expired,

  /// Not this user's, or unreadable — dropped.
  discarded,

  /// Applying it threw (a database error, say): kept for the next pass, so
  /// the "Stopped · syncs…" the widget showed still comes true.
  failed,

  /// A watch's start the phone never offered for that tap (not in what it
  /// sent, or tapped past its `wristUntil`): nothing written, and the watch
  /// reports the span (docs/watch-apps.md).
  refused,
}

/// Starts a booked task for a watch's answer ([WidgetCommand.answer]) at
/// [startAt]: `TaskActions.startInBackground(answer:)` in the app, which
/// claims only the booking that started at [bookedStart]. Throws
/// [WidgetSessionEndedException] like [StopTimer].
typedef AnswerStartTimer =
    Future<QuickStartResult> Function({
      required String companyId,
      required String taskId,
      required DateTime startAt,
      required String answer,
      required DateTime bookedStart,
      required bool Function() stillCurrent,
    });

/// Takes back a watch's start: `TaskRepository.cancelStartedTimer`.
typedef CancelStartTimer =
    Future<TimerCancelResult> Function({
      required String companyId,
      required String taskId,
      required DateTime runningSince,
      DateTime? bookedStart,
      DateTime? bookedEnd,
      DateTime? startedAt,
      DateTime? restoreStop,
      required bool Function(Task task) only,
    });

/// A task's last time entry, read around a watch's start: before it (a
/// stopped entry the start may resume) and after it (where it runs from).
typedef TaskLastEntry = ({DateTime? start, DateTime? stop});

/// How long after its start a watch's Cancel (or Wrong task?) may take it
/// back: the watch offers it 10 s, 30 s with a screen reader (D12), plus a
/// little for the two taps' own clocks.
const Duration kWatchCancelWindow = Duration(seconds: 35);

/// Stops a timer for a widget command. `TaskRepository.stopRunningTimer` in
/// the app; a fake in tests.
///
/// [stillCurrent] answers whether the session the command is being applied
/// under is still the active one — same user, same company. The app's stop
/// awaits a refresh of the task before it saves, and a sign-out landing in
/// that wait wipes the database: the refresh then writes the task back and the
/// save queues an outbox row for the outgoing user into the database the next
/// user signs into. The stop checks it just before saving and throws
/// [WidgetSessionEndedException] when it is false.
typedef StopTimer =
    Future<TimerStopResult> Function({
      required String companyId,
      required String taskId,
      required DateTime stopAt,
      required DateTime runningSince,
      required bool Function(Task task) only,
      required bool Function() stillCurrent,
    });

/// Thrown by a [StopTimer] whose session ended while it was being applied.
/// The command is kept ([WidgetCommandOutcome.failed]) for the next session:
/// the same user coming back after a 401 still gets the stop.
class WidgetSessionEndedException implements Exception {
  const WidgetSessionEndedException();

  @override
  String toString() => 'The session ended while the widget command applied';
}

/// What a quick start from outside the app came to.
enum QuickStartResult {
  /// Started, at the time of the tap.
  started,

  /// Running already — a second tap, or started in the app since. Nothing to
  /// say.
  running,

  /// No longer a plain start (a booking appeared, the task was invoiced, the
  /// user may not edit it): nothing written. The user is told, and opens the
  /// task to start it there.
  refused,
}

/// Starts a task in place for a quick start ([WidgetCommandKind.quickStart]),
/// at [startAt]: `TaskActions.startInBackground` in the app. Throws
/// [WidgetSessionEndedException] when [stillCurrent] turns false before it
/// saves, like [StopTimer].
typedef QuickStartTimer =
    Future<QuickStartResult> Function({
      required String companyId,
      required String taskId,
      required DateTime startAt,
      required bool Function() stillCurrent,
      required String pin,
    });

/// Reopens a stopped session for an Undo Stop:
/// `TaskRepository.reopenStoppedTimer` in the app.
typedef ReopenTimer =
    Future<TimerReopenResult> Function({
      required String companyId,
      required String taskId,
      required DateTime runningSince,
      required bool Function(Task task) only,
    });

/// What a commands-only drain ([HomeWidgetCommands.drainCommandsOnly]) left
/// behind, for the native side's "Syncing" (D3).
class CommandsDrainResult {
  const CommandsDrainResult({
    required this.signedIn,
    this.waiting = 0,
    this.unsent = 0,
    this.notApplied = const [],
    this.results = const [],
  });

  final bool signedIn;

  /// Commands still queued: deferred to another company, or failed.
  final int waiting;

  /// Outbox rows for the tasks the pass touched that haven't reached the
  /// server (offline, a server error).
  final int unsent;

  /// The Stops (and Stop alls) this drain dropped without stopping anything,
  /// by command id: the timer changed on another device since the tap, or the
  /// tap was too old. Nothing of theirs is left to send, so the native card
  /// says it wasn't stopped instead of "synced" — a drain launch has no UI to
  /// toast it.
  final List<String> notApplied;

  /// The watch commands this drain handled, for the Wear relay to send back
  /// at once (a drain launch writes no snapshot).
  final List<WatchCommandResult> results;

  /// Everything the commands asked for is on the server.
  bool get synced => signedIn && waiting == 0 && unsent == 0;

  Map<String, Object?> toJson() => {
    'signedIn': signedIn,
    'synced': synced,
    'waiting': waiting,
    'unsent': unsent,
    'notApplied': notApplied,
    if (results.isNotEmpty)
      'results': [
        for (final r in results)
          r.toJson(saved: r.outcome == WatchOutcome.applied ? synced : null),
      ],
  };
}

/// How long a commands-only drain waits for the outbox: well inside an
/// Android `shortService`'s three minutes.
const Duration kCommandsDrainTimeout = Duration(seconds: 45);

/// Opens a task and starts its timer for a widget's Start — the app's deep
/// link choreography (held while locked, company switched behind its
/// guards), then the same start a tap in the app makes. Not awaited by the
/// pass: the switch may wait on a dialog.
typedef StartTask = Future<void> Function(WidgetCommand command);

/// Applies the commands the home-screen widgets queued (Stop and Start) —
/// see `docs/home-screen-widgets.md` § The only write is a queued command.
///
/// Runs when started (by `HomeWidgetsHost`, once the app's strings exist for
/// the toast), on every resume, when the native side says one was just
/// queued, and when the active company changes. A command is applied through
/// the outbox, so it works offline, and its file is deleted only once it has
/// been handled. Each id is applied once per run of the app, so a delete that
/// failed can't stop a timer twice.
class HomeWidgetCommands {
  HomeWidgetCommands({
    required this.bridge,
    required this.session,
    required this.stopTimer,
    this.startTask,
    this.quickStart,
    this.reopenTimer,
    this.keepGoing,
    this.inForm,
    this.syncOutbox,
    this.unsentFor,
    this.onOutcome,
    this.onHandled,
    this.answerStart,
    this.cancelStart,
    this.lastEntry,
    this.watchOffers,
    this.watchResults,
    this.recordWatchResults,
    this.onStopped,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Each timer a `stop` or `stopAll` stopped, at the tap's time: the panel
  /// lists it under Just stopped (`TimerPanelController.noteStopped`).
  final void Function({
    required String companyId,
    required String taskId,
    required DateTime since,
    required DateTime stoppedAt,
  })?
  onStopped;

  /// A watch's answer to a booking; null keeps it waiting.
  final AnswerStartTimer? answerStart;

  /// A watch's Cancel (and Wrong task?'s first half); null keeps it waiting.
  final CancelStartTimer? cancelStart;

  /// The task's last entry, read before and after a watch's start: a resume
  /// of a rounded entry starts earlier than the tap (the watch's later
  /// commands about that timer still carry the tap), and a Cancel of it puts
  /// back the stop it had.
  final Future<TaskLastEntry?> Function(String companyId, String taskId)?
  lastEntry;

  /// Every start the phone offered the wrist, kept to check a watch's start
  /// against (`DevicePrefKeys.timerWatchOffers`). Null checks nothing (a
  /// test harness); the app always sets it.
  final Map<String, WatchOffer> Function()? watchOffers;

  /// The results already relayed (`DevicePrefKeys.timerWatchResults`): where
  /// a watch's start landed, for its later commands.
  final List<WatchCommandResult> Function()? watchResults;

  /// Records the results of the watch commands a pass handled, for the
  /// projection the watch reads.
  final Future<void> Function(List<WatchCommandResult> results)?
  recordWatchResults;

  /// After a pass that removed any command — the publisher redraws the Timer
  /// widget, whose "Stopped" label came from a command file.
  final Future<void> Function()? onHandled;

  final HomeWidgetBridge bridge;
  final ValueListenable<AuthSession?> session;
  final StopTimer stopTimer;

  /// Set by `main.dart` once the router exists — a start needs navigation and
  /// a `BuildContext`, which `Services` doesn't have. Null until then (and in
  /// a test harness): a start waits in its file for the next pass.
  StartTask? startTask;

  /// A quick start from outside the app; null keeps it waiting in its file.
  final QuickStartTimer? quickStart;

  /// An Undo Stop; null keeps it waiting.
  final ReopenTimer? reopenTimer;

  /// Records a Keep going (`DevicePrefKeys.timerKeepGoing`), which moves the
  /// session's "Still on it?" on; null keeps it waiting.
  final Future<void> Function(WidgetCommand command)? keepGoing;

  /// The active company's task open in its edit form: Stop all leaves it
  /// running, since the form holds its timer as a draft until Save (D8).
  final String? Function()? inForm;

  /// Sends the active company's outbox now — `SyncRepository.flushNow` — for
  /// a commands-only drain. Null sends nothing.
  final Future<void> Function(String companyId)? syncOutbox;

  /// How many outbox rows for [taskIds] are still unsent.
  final Future<int> Function(String companyId, Set<String> taskIds)? unsentFor;

  /// Told of every command handled — the app toasts [changedElsewhere],
  /// [expired], and (once per command per run) [deferred].
  final void Function(WidgetCommand command, WidgetCommandOutcome outcome)?
  onOutcome;
  final DateTime Function() _now;

  final Set<String> _applied = {};

  /// The tasks a command wrote to, per company, since the last drain.
  final Map<String, Set<String>> _touched = {};
  StreamSubscription<void>? _sub;
  Future<void>? _running;
  bool _again = false;
  String? _companyId;

  void start() {
    if (!bridge.supported || _sub != null) return;
    _sub = bridge.commandsQueued.listen((_) => unawaited(run()));
    session.addListener(_onSession);
    _onSession();
  }

  void _onSession() {
    final company = session.value?.currentCompanyId;
    if (company == _companyId) return;
    _companyId = company;
    if (company != null) unawaited(run());
  }

  /// Applies every command waiting. One pass at a time; a call during a pass
  /// runs one more after it. Never throws.
  Future<void> run() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final pass = _pass()
        .catchError((Object e, StackTrace st) {
          _log.warning('Widget commands pass failed', e, st);
        })
        .whenComplete(() {
          _running = null;
          if (_again) {
            _again = false;
            unawaited(run());
          }
        });
    _running = pass;
    return pass;
  }

  Future<void> _pass() async {
    final first = session.value;
    if (first == null) return;
    var handled = false;
    try {
      handled = await _applyAll(first);
    } finally {
      // The watch hears what became of its commands: in the projection the
      // publisher writes next, and an Android drain's reply.
      if (_tileResults.isNotEmpty) {
        _drainResults.addAll(_tileResults);
        _tileResults.clear();
        if (_drainResults.length > kWatchResultsKept) {
          _drainResults.removeRange(
            0,
            _drainResults.length - kWatchResultsKept,
          );
        }
      }
      if (_passResults.isNotEmpty) {
        final results = [..._passResults];
        _passResults.clear();
        _drainResults.addAll(results);
        // Only a drain (Android) takes them: elsewhere the newest few wait.
        if (_drainResults.length > kWatchResultsKept) {
          _drainResults.removeRange(
            0,
            _drainResults.length - kWatchResultsKept,
          );
        }
        try {
          await recordWatchResults?.call(results);
        } catch (e, st) {
          _log.warning('Watch results not recorded', e, st);
        }
      }
      if (handled) await onHandled?.call();
    }
  }

  /// Stops dropped unapplied since the last drain asked
  /// ([CommandsDrainResult.notApplied]).
  final Set<String> _notApplied = {};

  /// One pass over the waiting commands; whether it removed any.
  Future<bool> _applyAll(AuthSession first) async {
    var handled = false;
    for (final (:fileId, :command) in await bridge.takeCommands()) {
      // Re-read for every command: a sign-out or a company switch during the
      // pass must not have a stop written under the session it ended — after
      // `onBeforeLogout`, into a database about to be wiped.
      final s = session.value;
      if (s == null ||
          s.userId != first.userId ||
          s.currentCompanyId != first.currentCompanyId) {
        return handled;
      }
      WidgetCommandOutcome outcome;
      try {
        outcome = await _apply(s, command);
      } catch (e, st) {
        _log.warning('Widget command not applied', e, st);
        outcome = WidgetCommandOutcome.failed;
      }
      if (outcome != WidgetCommandOutcome.deferred &&
          outcome != WidgetCommandOutcome.failed) {
        await bridge.deleteCommand(fileId);
        handled = true;
      }
      if (command != null &&
          (command.kind == WidgetCommandKind.stop ||
              command.kind == WidgetCommandKind.stopAll) &&
          (outcome == WidgetCommandOutcome.changedElsewhere ||
              outcome == WidgetCommandOutcome.expired)) {
        _notApplied.add(command.id);
      }
      if (command != null) {
        _log.info('Widget command ${command.kind.wire}: ${outcome.name}');
        onOutcome?.call(command, outcome);
      }
    }
    return handled;
  }

  /// The watch results this pass and the last few produced, not yet given
  /// to a drain ([CommandsDrainResult.results]).
  final List<WatchCommandResult> _drainResults = [];

  /// The watch results of the pass running, recorded at its end.
  final List<WatchCommandResult> _passResults = [];

  /// The Quick Settings tile's results of the pass running: given to the
  /// next drain ([CommandsDrainResult.results]), never to the watch.
  final List<WatchCommandResult> _tileResults = [];

  /// Why the command being applied was refused, and the start it wrote —
  /// set by [_applyOne] for the watch's result. Passes run one at a time.
  WatchRefusal? _reason;
  DateTime? _started;
  DateTime? _priorStop;

  /// Where a quick start from Siri or the Task Timer Control really began,
  /// by `company|task|tap seconds`, when it resumed a rounded entry and so
  /// runs from that entry's start, not the tap: the iPhone named the session
  /// by its tap, and a Stop (all) queued after it must still find it
  /// ([_session]). Kept for this run of the app, the newest
  /// [_intentStartsKept].
  final Map<String, DateTime> _intentStarts = {};
  static const int _intentStartsKept = 20;

  static String _sessionKey(String companyId, String taskId, DateTime tap) =>
      '$companyId|$taskId|${tap.millisecondsSinceEpoch ~/ 1000}';

  /// Set when [_applyOne] skipped a command it applied earlier this run: no
  /// result is reported over the one it already has.
  bool _repeat = false;

  Future<WidgetCommandOutcome> _apply(
    AuthSession s,
    WidgetCommand? command,
  ) async {
    if (command == null) return WidgetCommandOutcome.discarded;
    if (command.kind != WidgetCommandKind.batch) {
      return _applyReported(s, command);
    }
    if (command.userId != s.userId) return WidgetCommandOutcome.discarded;
    if (_applied.contains(command.id)) return WidgetCommandOutcome.skipped;
    // In order, each on its own guards: Wrong task?'s start still runs when
    // its cancel found nothing to take back, and Change end time's stop is a
    // quiet no-op when its Undo was refused.
    final outcomes = <WidgetCommandOutcome>[];
    for (final member in command.commands) {
      outcomes.add(await _applyReported(s, member));
    }
    if (outcomes.contains(WidgetCommandOutcome.deferred)) {
      return WidgetCommandOutcome.deferred;
    }
    _applied.add(command.id);
    if (outcomes.contains(WidgetCommandOutcome.applied)) {
      return WidgetCommandOutcome.applied;
    }
    return outcomes.firstWhere(
      (o) => o != WidgetCommandOutcome.skipped,
      orElse: () => WidgetCommandOutcome.skipped,
    );
  }

  /// [_applyOne], and for a watch's command its result for the watch.
  Future<WidgetCommandOutcome> _applyReported(
    AuthSession s,
    WidgetCommand command,
  ) async {
    _reason = null;
    _started = null;
    _priorStop = null;
    _repeat = false;
    final outcome = await _applyOne(s, command);
    if (command.fromWatch && !_repeat) {
      final result = _watchResult(command, outcome);
      if (result != null) _passResults.add(result);
    }
    // The tile's, for a drain's reply only (never the watch's projection):
    // where its start really began, or that it didn't.
    if (command.fromTile && !_repeat) {
      final result = _watchResult(command, outcome);
      if (result != null) _tileResults.add(result);
    }
    return outcome;
  }

  /// The watch's result for [command], or null for a failure (kept and
  /// tried again) or a command that isn't this user's.
  WatchCommandResult? _watchResult(
    WidgetCommand command,
    WidgetCommandOutcome outcome,
  ) {
    final WatchOutcome kind;
    WatchRefusal? reason;
    switch (outcome) {
      case WidgetCommandOutcome.applied:
        kind = WatchOutcome.applied;
      case WidgetCommandOutcome.deferred:
        kind = WatchOutcome.waiting;
      case WidgetCommandOutcome.skipped:
        kind = WatchOutcome.skipped;
      case WidgetCommandOutcome.failed:
        return null;
      case WidgetCommandOutcome.discarded:
        if (command.userId != session.value?.userId) return null;
        kind = WatchOutcome.refused;
        reason = _reason ?? WatchRefusal.missing;
      case WidgetCommandOutcome.changedElsewhere:
        kind = WatchOutcome.refused;
        reason = _reason ?? WatchRefusal.changed;
      case WidgetCommandOutcome.expired:
        kind = WatchOutcome.refused;
        reason = WatchRefusal.expired;
      case WidgetCommandOutcome.refused:
        kind = WatchOutcome.refused;
        reason = _reason ?? WatchRefusal.booking;
    }
    final isStart =
        command.kind == WidgetCommandKind.quickStart ||
        command.kind == WidgetCommandKind.switchTo;
    final startFrom = command.answer == 'booking'
        ? command.bookedStart
        : command.startsAt;
    DateTime? from;
    DateTime? to;
    if (kind == WatchOutcome.refused) {
      switch (command.kind) {
        case WidgetCommandKind.quickStart || WidgetCommandKind.switchTo:
          // The span from the start; the watch ends it at its own stop.
          from = startFrom;
        case WidgetCommandKind.stop:
          from = command.runningSince;
          to = command.stopAt ?? command.at;
        case WidgetCommandKind.undoStop:
          // The time since the stop, which the Undo would have billed.
          from = command.stoppedAt;
        case _:
          break;
      }
    }
    return WatchCommandResult(
      id: command.id,
      kind: command.kind == WidgetCommandKind.unreadable
          ? command.sentKind
          : command.kind.wire,
      outcome: kind,
      reason: reason,
      at: command.at,
      companyId: command.companyId,
      taskId: command.taskId,
      from: isStart && kind == WatchOutcome.applied ? startFrom : from,
      to: to,
      runningSince: isStart && kind == WatchOutcome.applied ? _started : null,
      priorStop: isStart && kind == WatchOutcome.applied ? _priorStop : null,
      handledAt: _now(),
    );
  }

  /// [since] as the phone wrote it: a watch's start, or Siri's or the
  /// Control's, that resumed a rounded entry runs from that entry's start,
  /// not the tap the watch or the iPhone still holds. Any stop of such a
  /// session finds it (the Live Activity's Stop of a start Siri made too).
  DateTime _session(
    WidgetCommand command,
    String companyId,
    String taskId,
    DateTime since,
  ) {
    final resumed = _intentStarts[_sessionKey(companyId, taskId, since)];
    if (resumed != null) return resumed;
    if (!command.fromWatch) return since;
    int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    for (final r in [..._passResults, ...?watchResults?.call()]) {
      final began = r.runningSince;
      final tapped = r.from;
      if (began == null || tapped == null) continue;
      if (r.companyId == companyId &&
          r.taskId == taskId &&
          secs(tapped) == secs(since)) {
        return began;
      }
    }
    return since;
  }

  /// The results of this watch's starts of [command]'s task that began at its
  /// `runningSince` (the tap, or a kept booked start), newest first.
  Iterable<WatchCommandResult> _startsOf(WidgetCommand command) {
    final since = command.runningSince;
    if (since == null) return const [];
    int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
    return [..._passResults.reversed, ...?watchResults?.call()].where(
      (r) =>
          (r.kind == WidgetCommandKind.quickStart.wire ||
              r.kind == WidgetCommandKind.switchTo.wire) &&
          r.companyId == command.companyId &&
          r.taskId == command.taskId &&
          r.from != null &&
          secs(r.from!) == secs(since),
    );
  }

  /// The applied start [command] (a cancelStart) takes back, or null.
  WatchCommandResult? _watchStart(WidgetCommand command) => _startsOf(
    command,
  ).where((r) => r.outcome == WatchOutcome.applied).firstOrNull;

  bool _watchStartRefused(WidgetCommand command) =>
      _startsOf(command).any((r) => r.outcome == WatchOutcome.refused);

  Future<WidgetCommandOutcome> _applyOne(
    AuthSession s,
    WidgetCommand command,
  ) async {
    if (command.userId != s.userId) return WidgetCommandOutcome.discarded;
    if (command.kind == WidgetCommandKind.unreadable) {
      _reason = WatchRefusal.unreadable;
      return WidgetCommandOutcome.discarded;
    }
    final maxAge = switch (command.kind) {
      WidgetCommandKind.start => kWidgetStartMaxAge,
      // Its clock has run since the tap, but no longer than the snapshot it
      // came from promised: one that waited days for its company would start
      // a running entry days back. The wrist's promise is longer (D15).
      // Siri's and the Control's wait for the app as long as a stop: the
      // iPhone showed them running from the tap.
      WidgetCommandKind.quickStart when command.fromIntent =>
        kWidgetCommandMaxAge,
      WidgetCommandKind.quickStart || WidgetCommandKind.switchTo =>
        command.fromWatch || command.fromTile
            ? kWristQuickStartMaxValidity
            : kQuickStartMaxValidity,
      _ => kWidgetCommandMaxAge,
    };
    if (_now().difference(command.at) > maxAge) {
      return WidgetCommandOutcome.expired;
    }
    if (command.kind != WidgetCommandKind.stopAll &&
        !s.companies.any((c) => c.id == command.companyId)) {
      _reason = WatchRefusal.missing;
      return WidgetCommandOutcome.discarded;
    }
    if (_applied.contains(command.id)) {
      _repeat = true;
      return WidgetCommandOutcome.skipped;
    }
    // The outbox and the edit rule belong to the active company: a write for
    // another one waits until the user is in it. A start doesn't wait — the
    // user is opening the app on it, and its link switches company itself —
    // nor does a Keep going, which writes nothing to the server. A Stop all
    // decides per timer.
    final waits = switch (command.kind) {
      WidgetCommandKind.stop ||
      WidgetCommandKind.quickStart ||
      WidgetCommandKind.undoStop ||
      WidgetCommandKind.switchTo ||
      WidgetCommandKind.cancelStart => true,
      _ => false,
    };
    // A switch whose start ran waits only for its old timer's company.
    final startDone =
        command.kind == WidgetCommandKind.switchTo &&
        _applied.contains('${command.id}/to');
    if (waits && !startDone && command.companyId != s.currentCompanyId) {
      return WidgetCommandOutcome.deferred;
    }
    bool stillCurrent() {
      final now = session.value;
      return now != null &&
          now.userId == s.userId &&
          now.currentCompanyId == s.currentCompanyId;
    }

    bool canEdit(Task task) => s.canEditRecord(
      'task',
      createdBy: task.userId,
      assignedTo: task.assignedUserId,
      recordId: task.id,
    );
    DateTime since(DateTime at) =>
        _session(command, command.companyId, command.taskId, at);
    switch (command.kind) {
      case WidgetCommandKind.start:
        final start = startTask;
        if (start == null) return WidgetCommandOutcome.deferred;
        _applied.add(command.id);
        // Handed over, not awaited: the link may wait on the lock screen or
        // a company-switch dialog, and the file must not be applied twice
        // meanwhile. The start itself decides (running already, no right to
        // edit, a booking to claim) and says so in the app.
        unawaited(
          start(command).catchError((Object e, StackTrace st) {
            _log.warning('Widget start not applied', e, st);
          }),
        );
        return WidgetCommandOutcome.applied;
      case WidgetCommandKind.stop:
        final result = await stopTimer(
          companyId: command.companyId,
          taskId: command.taskId,
          stopAt: command.stopAt ?? command.at,
          runningSince: since(command.runningSince!),
          only: canEdit,
          stillCurrent: stillCurrent,
        );
        _applied.add(command.id);
        if (result == TimerStopResult.stopped) {
          _touch(command.companyId, command.taskId);
          onStopped?.call(
            companyId: command.companyId,
            taskId: command.taskId,
            since: since(command.runningSince!),
            stoppedAt: command.stopAt ?? command.at,
          );
        }
        if (result == TimerStopResult.refused) {
          _reason = WatchRefusal.notAllowed;
        }
        return _stopOutcome(result);
      case WidgetCommandKind.stopAll:
        return _stopAll(s, command, canEdit, stillCurrent);
      case WidgetCommandKind.quickStart:
        return _start(command, stillCurrent);
      case WidgetCommandKind.switchTo:
        return _switch(s, command, canEdit, stillCurrent);
      case WidgetCommandKind.undoStop:
        // Only from the stopped card, which lives as long as the window: one
        // tapped later would bill the time since the stop as worked.
        // A watch's is also refused when applied later than that, since one
        // waiting days for its company would reopen a session days back and
        // the watch shows the refusal. Never a Lock Screen or widget Undo:
        // iOS applies those only when the app next runs, and the Live
        // Activity already showed the timer running again.
        if (command.at.difference(command.stoppedAt!) > kTimerUndoWindow ||
            (command.fromWatch &&
                _now().difference(command.stoppedAt!) > kTimerUndoWindow)) {
          _reason = WatchRefusal.expired;
          return WidgetCommandOutcome.discarded;
        }
        final reopen = reopenTimer;
        if (reopen == null) return WidgetCommandOutcome.deferred;
        final result = await reopen(
          companyId: command.companyId,
          taskId: command.taskId,
          runningSince: since(command.runningSince!),
          only: canEdit,
        );
        _applied.add(command.id);
        switch (result) {
          case TimerReopenResult.reopened:
            _touch(command.companyId, command.taskId);
            return WidgetCommandOutcome.applied;
          case TimerReopenResult.changedElsewhere:
            return WidgetCommandOutcome.changedElsewhere;
          case TimerReopenResult.running ||
              TimerReopenResult.missing ||
              TimerReopenResult.refused:
            return WidgetCommandOutcome.skipped;
        }
      case WidgetCommandKind.keepGoing:
        final record = keepGoing;
        if (record == null) return WidgetCommandOutcome.deferred;
        await record(command);
        _applied.add(command.id);
        return WidgetCommandOutcome.applied;
      case WidgetCommandKind.cancelStart:
        // Only the watch's, only for a start this watch made (its applied
        // result), and only in the seconds after it: a Cancel is "nothing
        // is logged", never a way to delete a timer.
        if (!command.fromWatch) return WidgetCommandOutcome.discarded;
        final made = _watchStart(command);
        if (made == null) {
          _applied.add(command.id);
          // Its start was refused: nothing to take back, and that refusal
          // is already reported.
          if (_watchStartRefused(command)) return WidgetCommandOutcome.skipped;
          _reason = WatchRefusal.changed;
          return WidgetCommandOutcome.refused;
        }
        if (command.at.difference(made.at) > kWatchCancelWindow) {
          _applied.add(command.id);
          _reason = WatchRefusal.expired;
          return WidgetCommandOutcome.refused;
        }
        final cancel = cancelStart;
        if (cancel == null) return WidgetCommandOutcome.deferred;
        final result = await cancel(
          companyId: command.companyId,
          taskId: command.taskId,
          runningSince: made.runningSince ?? since(command.runningSince!),
          bookedStart: command.bookedStart,
          bookedEnd: command.bookedEnd,
          // A start that resumed a rounded entry: that entry stops where it
          // was, never removed.
          startedAt: command.runningSince,
          restoreStop: made.priorStop,
          only: canEdit,
        );
        _applied.add(command.id);
        switch (result) {
          case TimerCancelResult.cancelled:
            _touch(command.companyId, command.taskId);
            return WidgetCommandOutcome.applied;
          case TimerCancelResult.changedElsewhere:
            return WidgetCommandOutcome.changedElsewhere;
          case TimerCancelResult.refused:
            _reason = WatchRefusal.notAllowed;
            return WidgetCommandOutcome.changedElsewhere;
          // The start never landed (refused, or not applied yet in a batch
          // that cancels it): nothing to take back.
          case TimerCancelResult.notRunning || TimerCancelResult.missing:
            return WidgetCommandOutcome.skipped;
        }
      case WidgetCommandKind.batch || WidgetCommandKind.unreadable:
        // Nested batches are refused by the parser; an unreadable command
        // was answered above.
        return WidgetCommandOutcome.discarded;
    }
  }

  /// A quick start, plain or a watch's answer to a booking. A watch's must
  /// be a start the phone offered for that tap (`checkWatchStart`).
  Future<WidgetCommandOutcome> _start(
    WidgetCommand command,
    bool Function() stillCurrent,
  ) async {
    if (command.fromWatch) {
      final offers = watchOffers?.call();
      final refusal = offers == null ? null : checkWatchStart(command, offers);
      if (refusal != null) {
        _reason = refusal;
        _applied.add(command.id);
        return WidgetCommandOutcome.refused;
      }
    }
    // The entry a start may resume, read first: a Cancel puts its stop back,
    // and the tile counts its length once.
    final before = command.fromWatch || command.fromTile
        ? await lastEntry?.call(command.companyId, command.taskId)
        : null;
    final QuickStartResult result;
    final answer = command.answer;
    if (answer != null) {
      final start = answerStart;
      if (start == null) return WidgetCommandOutcome.deferred;
      result = await start(
        companyId: command.companyId,
        taskId: command.taskId,
        startAt: command.startsAt,
        answer: answer,
        bookedStart: command.bookedStart!,
        stillCurrent: stillCurrent,
      );
    } else {
      final start = quickStart;
      if (start == null) return WidgetCommandOutcome.deferred;
      result = await start(
        companyId: command.companyId,
        taskId: command.taskId,
        startAt: command.startsAt,
        stillCurrent: stillCurrent,
        pin: command.pin,
      );
    }
    _applied.add(command.id);
    switch (result) {
      case QuickStartResult.started:
        _touch(command.companyId, command.taskId);
        if (command.fromIntent || command.fromTile) {
          final began = (await lastEntry?.call(
            command.companyId,
            command.taskId,
          ))?.start;
          int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
          if (began != null && secs(began) < secs(command.startsAt)) {
            _intentStarts[_sessionKey(
                  command.companyId,
                  command.taskId,
                  command.startsAt,
                )] =
                began;
            while (_intentStarts.length > _intentStartsKept) {
              _intentStarts.remove(_intentStarts.keys.first);
            }
          }
        }
        if (command.fromWatch || command.fromTile) {
          final after = await lastEntry?.call(
            command.companyId,
            command.taskId,
          );
          _started = after?.start;
          final began = after?.start;
          final was = before?.start;
          int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
          // Resumed: it runs from the earlier entry's start, not the tap.
          if (began != null &&
              was != null &&
              secs(began) == secs(was) &&
              secs(began) < secs(command.startsAt)) {
            _priorStop = before?.stop;
          }
        }
        return WidgetCommandOutcome.applied;
      case QuickStartResult.running:
        return WidgetCommandOutcome.skipped;
      case QuickStartResult.refused:
        _reason = answer != null ? WatchRefusal.booking : WatchRefusal.changed;
        return WidgetCommandOutcome.changedElsewhere;
    }
  }

  /// A watch's Switch: the start first, then the stop of [WidgetCommand.from]
  /// at the same moment, only if the start ran — a refused switch writes
  /// nothing and the old timer runs on. A `from` in another company keeps
  /// the command for its stop, its start done (as a Stop all keeps its other
  /// company's timers).
  Future<WidgetCommandOutcome> _switch(
    AuthSession s,
    WidgetCommand command,
    bool Function(Task task) canEdit,
    bool Function() stillCurrent,
  ) async {
    final startKey = '${command.id}/to';
    var startOutcome = WidgetCommandOutcome.applied;
    if (!_applied.contains(startKey)) {
      startOutcome = await _start(command, stillCurrent);
      // [_start] marked the whole id applied; only the start is, so far.
      _applied.remove(command.id);
      if (startOutcome == WidgetCommandOutcome.deferred) return startOutcome;
      if (startOutcome != WidgetCommandOutcome.applied &&
          startOutcome != WidgetCommandOutcome.skipped) {
        _applied.add(command.id);
        return startOutcome;
      }
      _applied.add(startKey);
    }
    final from = command.from!;
    if (!s.companies.any((c) => c.id == from.companyId)) {
      _applied.add(command.id);
      return startOutcome;
    }
    if (from.companyId != s.currentCompanyId) {
      return WidgetCommandOutcome.deferred;
    }
    final stopped = await stopTimer(
      companyId: from.companyId,
      taskId: from.taskId,
      stopAt: command.startsAt,
      runningSince: _session(
        command,
        from.companyId,
        from.taskId,
        from.runningSince,
      ),
      only: canEdit,
      stillCurrent: stillCurrent,
    );
    _applied.add(command.id);
    if (stopped == TimerStopResult.stopped) _touch(from.companyId, from.taskId);
    return startOutcome;
  }

  /// A Stop all: each timer stopped as its own stop would be — at the tap,
  /// guarded by the start the native side showed — except one open in its
  /// edit form. A timer of another company waits for it, and keeps the
  /// command; the ones handled already this run are skipped when it comes
  /// round again (and after a restart, a second stop of a stopped timer is a
  /// quiet `notRunning`).
  Future<WidgetCommandOutcome> _stopAll(
    AuthSession s,
    WidgetCommand command,
    bool Function(Task task) canEdit,
    bool Function() stillCurrent,
  ) async {
    var deferred = false;
    var stopped = false;
    var changed = false;
    final skip = inForm?.call();
    for (final t in command.timers) {
      if (!s.companies.any((c) => c.id == t.companyId)) continue;
      // Handled in an earlier pass of this run, in its own company.
      final key = '${command.id}/${t.companyId}/${t.taskId}';
      if (_applied.contains(key)) continue;
      if (t.companyId != s.currentCompanyId) {
        deferred = true;
        continue;
      }
      final runningSince = _session(
        command,
        t.companyId,
        t.taskId,
        t.runningSince,
      );
      final result = await stopTimer(
        companyId: t.companyId,
        taskId: t.taskId,
        stopAt: command.stopAt ?? command.at,
        runningSince: runningSince,
        only: (task) => task.id != skip && canEdit(task),
        stillCurrent: stillCurrent,
      );
      _applied.add(key);
      switch (_stopOutcome(result)) {
        case WidgetCommandOutcome.applied:
          stopped = true;
          _touch(t.companyId, t.taskId);
          onStopped?.call(
            companyId: t.companyId,
            taskId: t.taskId,
            since: runningSince,
            stoppedAt: command.stopAt ?? command.at,
          );
        case WidgetCommandOutcome.changedElsewhere:
          changed = true;
        case _:
          break;
      }
    }
    if (deferred) return WidgetCommandOutcome.deferred;
    _applied.add(command.id);
    if (changed) return WidgetCommandOutcome.changedElsewhere;
    return stopped
        ? WidgetCommandOutcome.applied
        : WidgetCommandOutcome.skipped;
  }

  static WidgetCommandOutcome _stopOutcome(TimerStopResult result) =>
      switch (result) {
        TimerStopResult.stopped => WidgetCommandOutcome.applied,
        TimerStopResult.changedElsewhere =>
          WidgetCommandOutcome.changedElsewhere,
        TimerStopResult.missing ||
        TimerStopResult.notRunning ||
        TimerStopResult.refused => WidgetCommandOutcome.skipped,
      };

  void _touch(String companyId, String taskId) =>
      (_touched[companyId] ??= {}).add(taskId);

  /// Answers the native side's `drainCommands` from now on — D3's
  /// commands-only path (an Android Stop from the notification or the wrist,
  /// run by a short service on the app's one engine). Set by `main.dart` once
  /// the session is restored.
  void listenForDrain() {
    bridge.onDrainCommands = () async => (await drainCommandsOnly()).toJson();
  }

  /// Applies every queued command, then sends the active company's outbox and
  /// says what is left: no UI, no sync beyond these commands' own rows and
  /// whatever the outbox's strict order queued ahead of them. Never throws.
  Future<CommandsDrainResult> drainCommandsOnly({
    Duration timeout = kCommandsDrainTimeout,
  }) async {
    await run();
    // A pass already running when this was asked returns before the pass
    // that includes the command just queued.
    while (_running != null) {
      await _running;
    }
    final s = session.value;
    if (s == null) return const CommandsDrainResult(signedIn: false);
    final companyId = s.currentCompanyId;
    final touched = _touched.remove(companyId) ?? const <String>{};
    try {
      if (touched.isNotEmpty) {
        await syncOutbox?.call(companyId).timeout(timeout);
      }
    } catch (e) {
      // Offline or a server error: the rows stay queued and go with the next
      // drain; the native side says "Syncs when online".
      _log.fine('Commands drain left rows unsent: $e');
    }
    var unsent = 0;
    try {
      if (touched.isNotEmpty) {
        unsent = await unsentFor?.call(companyId, touched) ?? 0;
      }
    } catch (_) {}
    var waiting = 0;
    try {
      waiting = (await bridge.takeCommands()).length;
    } catch (_) {}
    final notApplied = [..._notApplied];
    _notApplied.clear();
    final results = [..._drainResults];
    _drainResults.clear();
    return CommandsDrainResult(
      signedIn: true,
      waiting: waiting,
      unsent: unsent,
      notApplied: notApplied,
      results: results,
    );
  }

  void dispose() {
    unawaited(_sub?.cancel());
    session.removeListener(_onSession);
  }
}
