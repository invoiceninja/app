/// The running timer outside the app: the snapshot's `timer` block, which the
/// iPhone Live Activity, the Android Live Update, the Controls and the
/// home-screen Timer widget read — see `docs/timer-everywhere.md`.
///
/// A leaf like `widget_snapshot.dart`: no Flutter, no Drift. It names only the
/// signed-in user's own timers (`isOwnTimer`), in every company the session
/// lists, and is display-ready except for the clocks, which the native side
/// ticks from the bases here.
///
/// **Bump [kTimerContractVersion] only for a change an older native reader
/// would misread.** Adding a field is not one. The block has its own version
/// so the home-screen widgets' `v` (and every widget already on a home screen)
/// is untouched by it.
library;

import 'dart:convert';

const int kTimerContractVersion = 1;

/// The most running timers the block lists; `runningCount` counts them all.
const int kTimerSurfaceMaxTimers = 3;

/// The recent tasks the block offers to start: the Control's Resume is the
/// first, Start Task Timer… lists them all.
const int kTimerSurfaceRecentTasks = 5;

/// The longest a quick start stays valid even with nothing in its way: the
/// snapshot it came from is rewritten long before, while the app runs.
const Duration kQuickStartMaxValidity = Duration(hours: 12);

/// How long after a Stop its Undo Stop may be tapped — the stopped card's
/// life on the Lock Screen. A later one is refused, since it would bill the
/// time since the stop as worked.
const Duration kTimerUndoWindow = Duration(minutes: 15);

/// "Ask if a timer is still running after" — Device Settings, stored as
/// [stored] in `DevicePrefKeys.timerStillOnItAfter`.
enum StillOnItAfter {
  hours2('2', Duration(hours: 2)),
  hours4('4', Duration(hours: 4)),
  hours6('6', Duration(hours: 6)),
  never('never', null);

  const StillOnItAfter(this.stored, this.after);

  final String stored;

  /// Null for [never].
  final Duration? after;

  /// The design's default: six hours.
  static const StillOnItAfter fallback = StillOnItAfter.hours6;

  static StillOnItAfter parse(String? value) {
    for (final v in values) {
      if (v.stored == value) return v;
    }
    return fallback;
  }
}

/// The snapshot's `timer` block.
class TimerSurface {
  const TimerSurface({
    required this.enabled,
    this.names = false,
    this.lockScreenNames = false,
    this.animate = true,
    this.stillOnItAfter,
    this.day = '',
    this.todayDone,
    this.todayStart,
    this.lastStartDay,
    this.timers = const [],
    this.runningCount = 0,
    this.recent = const [],
  });

  /// Signed out, switched off, or nothing to say: the activity ends and the
  /// notification goes. Names nothing.
  const TimerSurface.off()
    : enabled = false,
      names = false,
      lockScreenNames = false,
      animate = true,
      stillOnItAfter = null,
      day = '',
      todayDone = null,
      todayStart = null,
      lastStartDay = null,
      timers = const [],
      runningCount = 0,
      recent = const [];

  /// Device Settings → Running timer → Live Activity / Timer notification.
  final bool enabled;

  /// Whether names left the app at all: false while App Lock is on, and then
  /// every `title`, `client` and `project` is empty.
  final bool names;

  /// iPhone: Show names on the Lock Screen, and so in the start alert, the
  /// Smart Stack and CarPlay (decision D2: hidden by default). Never true
  /// without [names]. Android ignores it: its notification follows the
  /// system's sensitive-content setting.
  final bool lockScreenNames;

  /// Animate the Icon. The native side also stills everything under the
  /// system's Reduce Motion, which only it can read.
  final bool animate;

  /// When to ask "Still on it?" — null for Never.
  final Duration? stillOnItAfter;

  /// `yyyy-MM-dd`, the device's local day [todayDone] and [todayStart] were
  /// worked out for. A reader whose day is no longer this hides Today.
  final String day;

  /// Finished, worked (not booked) time today across the user's own tasks
  /// the app holds, in seconds. Today = this + each listed timer's share of
  /// the day (`now - max(runningSince, midnight)`). Null when unknown.
  final int? todayDone;

  /// With exactly one timer running: the moment Today counts up from
  /// (`max(runningSince, midnight) - todayDone`), so a minute-precision
  /// countup shows it with no update. Null with none or several running.
  final DateTime? todayStart;

  /// `yyyy-MM-dd`, the local day of the user's latest start the app knows,
  /// or null for none. A start on another day is the first of the day
  /// (decision D6: only that one expands the Island).
  final String? lastStartDay;

  /// The running timers, newest first, at most [kTimerSurfaceMaxTimers].
  final List<TimerSurfaceTimer> timers;
  final int runningCount;

  /// Recently worked tasks of the active company that aren't running, newest
  /// work first, at most [kTimerSurfaceRecentTasks].
  final List<TimerSurfaceTask> recent;

  Map<String, Object?> toJson() => {
    'v': kTimerContractVersion,
    'enabled': enabled,
    if (enabled) ...{
      'names': names,
      'lockScreenNames': lockScreenNames && names,
      'animate': animate,
      if (stillOnItAfter != null) 'stillOnItAfter': stillOnItAfter!.inSeconds,
      'day': day,
      if (todayDone != null) 'todayDone': todayDone,
      if (todayStart != null) 'todayStart': todayStart!.millisecondsSinceEpoch,
      if (lastStartDay != null) 'lastStartDay': lastStartDay,
      'timers': [for (final t in timers) t.toJson()],
      'runningCount': runningCount,
      'recent': [for (final t in recent) t.toJson()],
    },
  };
}

class TimerSurfaceTimer {
  const TimerSurfaceTimer({
    required this.companyId,
    required this.taskId,
    required this.runningSince,
    required this.workedSoFar,
    this.title = '',
    this.client = '',
    this.project = '',
    this.estimate,
    this.canStop = false,
    this.inForm = false,
    this.stillOnItAt,
  });

  final String companyId;
  final String taskId;
  final String title;
  final String client;
  final String project;

  /// This session's start: the big number counts up from it (decision D4),
  /// and every command about this timer carries it back as its guard.
  final DateTime runningSince;

  /// Seconds worked on the task before this session. Task =
  /// this + (now - [runningSince]), shown to the minute.
  final int workedSoFar;

  /// The task's estimate in seconds, or null for none.
  final int? estimate;

  /// The user may stop it (`canEditRecord`).
  final bool canStop;

  /// Open in its edit form in the app, which holds the timer as a draft until
  /// Save: Stop becomes Open task, and Stop all leaves it alone (D8).
  final bool inForm;

  /// When to ask "Still on it?" — the Live Activity's `staleDate`. Moved on by
  /// a Keep going. Null for Never.
  final DateTime? stillOnItAt;

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    'title': title,
    'client': client,
    'project': project,
    'runningSince': runningSince.millisecondsSinceEpoch,
    'workedSoFar': workedSoFar,
    if (estimate != null) 'estimate': estimate,
    'canStop': canStop,
    'inForm': inForm,
    if (stillOnItAt != null) 'stillOnItAt': stillOnItAt!.millisecondsSinceEpoch,
  };
}

class TimerSurfaceTask {
  const TimerSurfaceTask({
    required this.companyId,
    required this.taskId,
    this.title = '',
    this.client = '',
    this.project = '',
    this.quickStartUntil,
  });

  final String companyId;
  final String taskId;
  final String title;
  final String client;
  final String project;

  /// Until when a start from outside the app may start it in place, with no
  /// question to ask — null when it can't (it would claim a booking, the
  /// user may not edit it, it isn't on the server yet). Past this the start
  /// opens the app on the task instead.
  final DateTime? quickStartUntil;

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    'title': title,
    'client': client,
    'project': project,
    'quickStart': quickStartUntil != null,
    if (quickStartUntil != null)
      'validUntil': quickStartUntil!.millisecondsSinceEpoch,
  };
}

/// The key a Keep going is stored under: one running session.
String keepGoingKey(String companyId, String taskId, DateTime runningSince) =>
    '$companyId|$taskId|${runningSince.millisecondsSinceEpoch}';

/// The stored Keep goings (`DevicePrefKeys.timerKeepGoing`) — anything it
/// can't read is left out.
Map<String, DateTime> parseKeepGoing(String stored) {
  if (stored.isEmpty) return const {};
  try {
    final raw = jsonDecode(stored);
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.key is String && e.value is num)
          e.key as String: DateTime.fromMillisecondsSinceEpoch(
            (e.value as num).toInt(),
            isUtc: true,
          ),
    };
  } on FormatException {
    return const {};
  }
}

/// How many Keep goings are kept: one per running session is all that is
/// ever read, so the oldest go.
const int kKeepGoingKept = 20;

/// [acks] with [key] set to [at], as stored — the newest [kKeepGoingKept].
String recordKeepGoing(Map<String, DateTime> acks, String key, DateTime at) {
  final next = {...acks, key: at}.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return jsonEncode({
    for (final e in next.take(kKeepGoingKept))
      e.key: e.value.millisecondsSinceEpoch,
  });
}
