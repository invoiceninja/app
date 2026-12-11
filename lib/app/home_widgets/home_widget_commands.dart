import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimerReopenResult, TimerStopResult;
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart'
    show kQuickStartMaxValidity, kTimerUndoWindow;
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
}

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

  /// Everything the commands asked for is on the server.
  bool get synced => signedIn && waiting == 0 && unsent == 0;

  Map<String, Object?> toJson() => {
    'signedIn': signedIn,
    'synced': synced,
    'waiting': waiting,
    'unsent': unsent,
    'notApplied': notApplied,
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
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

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

  Future<WidgetCommandOutcome> _apply(
    AuthSession s,
    WidgetCommand? command,
  ) async {
    if (command == null) return WidgetCommandOutcome.discarded;
    if (command.userId != s.userId) return WidgetCommandOutcome.discarded;
    final maxAge = switch (command.kind) {
      WidgetCommandKind.start => kWidgetStartMaxAge,
      // Its clock has run since the tap, but no longer than the snapshot it
      // came from promised: one that waited days for its company would start
      // a running entry days back.
      WidgetCommandKind.quickStart => kQuickStartMaxValidity,
      _ => kWidgetCommandMaxAge,
    };
    if (_now().difference(command.at) > maxAge) {
      return WidgetCommandOutcome.expired;
    }
    if (command.kind != WidgetCommandKind.stopAll &&
        !s.companies.any((c) => c.id == command.companyId)) {
      return WidgetCommandOutcome.discarded;
    }
    if (_applied.contains(command.id)) return WidgetCommandOutcome.skipped;
    // The outbox and the edit rule belong to the active company: a write for
    // another one waits until the user is in it. A start doesn't wait — the
    // user is opening the app on it, and its link switches company itself —
    // nor does a Keep going, which writes nothing to the server. A Stop all
    // decides per timer.
    final waits = switch (command.kind) {
      WidgetCommandKind.stop ||
      WidgetCommandKind.quickStart ||
      WidgetCommandKind.undoStop => true,
      _ => false,
    };
    if (waits && command.companyId != s.currentCompanyId) {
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
          stopAt: command.at,
          runningSince: command.runningSince!,
          only: canEdit,
          stillCurrent: stillCurrent,
        );
        _applied.add(command.id);
        if (result == TimerStopResult.stopped) {
          _touch(command.companyId, command.taskId);
        }
        return _stopOutcome(result);
      case WidgetCommandKind.stopAll:
        return _stopAll(s, command, canEdit, stillCurrent);
      case WidgetCommandKind.quickStart:
        final start = quickStart;
        if (start == null) return WidgetCommandOutcome.deferred;
        final result = await start(
          companyId: command.companyId,
          taskId: command.taskId,
          startAt: command.at,
          stillCurrent: stillCurrent,
        );
        _applied.add(command.id);
        switch (result) {
          case QuickStartResult.started:
            _touch(command.companyId, command.taskId);
            return WidgetCommandOutcome.applied;
          case QuickStartResult.running:
            return WidgetCommandOutcome.skipped;
          case QuickStartResult.refused:
            return WidgetCommandOutcome.changedElsewhere;
        }
      case WidgetCommandKind.undoStop:
        // Only from the stopped card, which lives as long as the window: one
        // tapped later would bill the time since the stop as worked.
        if (command.at.difference(command.stoppedAt!) > kTimerUndoWindow) {
          return WidgetCommandOutcome.discarded;
        }
        final reopen = reopenTimer;
        if (reopen == null) return WidgetCommandOutcome.deferred;
        final result = await reopen(
          companyId: command.companyId,
          taskId: command.taskId,
          runningSince: command.runningSince!,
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
    }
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
      final result = await stopTimer(
        companyId: t.companyId,
        taskId: t.taskId,
        stopAt: command.at,
        runningSince: t.runningSince,
        only: (task) => task.id != skip && canEdit(task),
        stillCurrent: stillCurrent,
      );
      _applied.add(key);
      switch (_stopOutcome(result)) {
        case WidgetCommandOutcome.applied:
          stopped = true;
          _touch(t.companyId, t.taskId);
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
    return CommandsDrainResult(
      signedIn: true,
      waiting: waiting,
      unsent: unsent,
      notApplied: notApplied,
    );
  }

  void dispose() {
    unawaited(_sub?.cancel());
    session.removeListener(_onSession);
  }
}
