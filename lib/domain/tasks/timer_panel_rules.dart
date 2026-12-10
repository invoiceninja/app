/// The rules behind the phone's running-timer panel (docs/mobile-timer-panel.md):
/// whose timers it shows, how the Undo Stop on its bar is timed, and what a
/// Stop for another company leaves queued. Pure, so each rule is testable
/// without a widget tree.
library;

import 'dart:convert';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart' show isOwnTimer;

/// How long the bar offers Undo Stop after its own Stop ended the last timer.
/// The panel's Just stopped keeps it for the rest of `kTimerUndoWindow`.
const Duration kTimerBarUndoTime = Duration(seconds: 8);

/// How many recent tasks the panel offers under the running timers: fewer with
/// two or more running, so the cards' Stop stays where a thumb reaches.
int timerPanelRecentCount(int running) => running >= 2 ? 2 : 3;

/// How many matches the find-or-make box lists before its New task row.
const int kTimerPanelMatches = 5;

/// How many started-here records are kept; the oldest go first.
const int kTimerStartsKept = 20;

/// A Stop for another company waits this long at most: a week-old stop would
/// rewrite a week of someone's time log (the widgets' rule).
const Duration kQueuedTimerStopMaxAge = Duration(days: 7);

/// The key of one running session: a task's entry that started at [since],
/// to the second (the wire log holds whole seconds).
String timerStartKey(String companyId, String taskId, DateTime since) =>
    '$companyId|$taskId|${since.millisecondsSinceEpoch ~/ 1000}';

/// The sessions started on this device, newest last (`DevicePrefKeys
/// .timerStartedHere`). Anything unreadable reads as none.
List<String> parseTimerStarts(String stored) {
  if (stored.isEmpty) return const [];
  try {
    final decoded = jsonDecode(stored);
    if (decoded is! List) return const [];
    return [
      for (final e in decoded)
        if (e is String && e.isNotEmpty) e,
    ];
  } catch (_) {
    return const [];
  }
}

/// [stored] with [key] added as the newest, keeping [kTimerStartsKept].
String recordTimerStart(String stored, String key) {
  final keys = [...parseTimerStarts(stored)]
    ..remove(key)
    ..add(key);
  final kept = keys.length > kTimerStartsKept
      ? keys.sublist(keys.length - kTimerStartsKept)
      : keys;
  return jsonEncode(kept);
}

/// Whether the panel and its bar show [task]'s running timer: the user's own
/// (`isOwnTimer`, as the menu bar and the Lock Screen count them), or one
/// started on this device, until it stops — a timer started on a teammate's
/// task would otherwise run on, shown nowhere.
bool isPanelTimer(
  Task task, {
  required String companyId,
  required String userId,
  required Set<String> startedHere,
}) {
  if (isOwnTimer(task, userId)) return true;
  if (task.timeLog.isEmpty) return false;
  final since = task.timeLog.last.start;
  if (since == null || !task.timeLog.last.isRunning) return false;
  return startedHere.contains(timerStartKey(companyId, task.id, since));
}

/// A Stop made in the panel for a company that isn't the active one: the
/// outbox is bound to the active company's token, so it waits, stopped at the
/// tap's time, until that company is opened (as the Lock Screen's does).
class QueuedTimerStop {
  const QueuedTimerStop({
    required this.companyId,
    required this.taskId,
    required this.runningSince,
    required this.at,
  });

  final String companyId;
  final String taskId;

  /// The session it stops, as it was shown; a session restarted elsewhere
  /// since is left alone.
  final DateTime runningSince;

  /// The tap: when the timer stops.
  final DateTime at;

  String get key => timerStartKey(companyId, taskId, runningSince);

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    'runningSince': runningSince.millisecondsSinceEpoch,
    'at': at.millisecondsSinceEpoch,
  };

  static QueuedTimerStop? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final companyId = raw['companyId'];
    final taskId = raw['taskId'];
    final since = raw['runningSince'];
    final at = raw['at'];
    if (companyId is! String || companyId.isEmpty) return null;
    if (taskId is! String || taskId.isEmpty) return null;
    if (since is! int || at is! int) return null;
    return QueuedTimerStop(
      companyId: companyId,
      taskId: taskId,
      runningSince: DateTime.fromMillisecondsSinceEpoch(since),
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

/// The queued stops in [stored] (`DevicePrefKeys.timerQueuedStops`), oldest
/// first. Anything unreadable reads as none.
List<QueuedTimerStop> parseQueuedStops(String stored) {
  if (stored.isEmpty) return const [];
  try {
    final decoded = jsonDecode(stored);
    if (decoded is! List) return const [];
    return [for (final e in decoded) ?QueuedTimerStop.tryParse(e)];
  } catch (_) {
    return const [];
  }
}

String encodeQueuedStops(Iterable<QueuedTimerStop> stops) =>
    jsonEncode([for (final s in stops) s.toJson()]);

/// What the Start / Switch buttons under the running timers do: with exactly
/// one running a start is a switch (start it, then stop that one, only if the
/// start worked), otherwise it starts alongside.
enum TimerStartVerb { start, switchTo }

TimerStartVerb timerStartVerb(int running) =>
    running == 1 ? TimerStartVerb.switchTo : TimerStartVerb.start;

/// "5h 42m", "42m", "3h": a worked or estimated time to the minute, as the
/// Lock Screen and the menu bar show Task and Today.
String timerHoursMinutes(Duration value) {
  final minutes = value.isNegative ? 0 : value.inMinutes;
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '${m}m';
  if (m == 0) return '${h}h';
  return '${h}h ${m.toString().padLeft(2, '0')}m';
}

/// The Undo Stop countdown on the bar: [kTimerBarUndoTime] of time the user
/// could see it, so it pauses while a finger is on the bar, and never ends
/// while a screen reader is on (WCAG 2.2.1) — the panel's Just stopped still
/// ends it at its 15 minutes.
class BarUndoClock {
  BarUndoClock({this.limit = kTimerBarUndoTime});

  final Duration limit;
  Duration _spent = Duration.zero;
  DateTime? _runningSince;

  /// Starts (or resumes) counting at [now].
  void resume(DateTime now) => _runningSince ??= now;

  /// Stops counting at [now] — a finger went down on the bar.
  void pause(DateTime now) {
    final since = _runningSince;
    if (since == null) return;
    _spent += now.difference(since);
    _runningSince = null;
  }

  bool get paused => _runningSince == null;

  /// What is left at [now]; never below zero.
  Duration remaining(DateTime now) {
    final since = _runningSince;
    final spent = since == null ? _spent : _spent + now.difference(since);
    final left = limit - spent;
    return left.isNegative ? Duration.zero : left;
  }

  /// Whether the bar's Undo Stop is over at [now]. Never with a screen reader
  /// on ([unlimited]).
  bool expired(DateTime now, {required bool unlimited}) =>
      !unlimited && remaining(now) == Duration.zero;
}
