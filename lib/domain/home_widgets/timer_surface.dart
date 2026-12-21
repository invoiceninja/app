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

import 'package:characters/characters.dart';

const int kTimerContractVersion = 1;

/// The most running timers the block lists; `runningCount` counts them all.
const int kTimerSurfaceMaxTimers = 3;

/// The recent tasks the block offers to start: the Control's Resume is the
/// first, Start Task Timer… lists them all.
const int kTimerSurfaceRecentTasks = 5;

/// The pinned timers the block offers to start (docs/pinned-timers.md), for
/// Siri's and the Shortcuts app's Start (a pin) and Android's launcher
/// shortcuts. Neither native reader is built yet (Tasks R3a).
const int kTimerSurfacePins = 5;

/// The longest a name in the block runs (a task, client, project or pin
/// title), in characters: a task's description has no cap of its own, and the
/// watch projection must stay under `kWatchStateMaxBytes`. A longer one ends
/// in "…"; every surface shows two lines of it at most.
const int kTimerSurfaceTitleMax = 120;

/// [value] cut to [kTimerSurfaceTitleMax] characters as a reader counts
/// them (grapheme clusters: a family emoji or a flag is one, never split),
/// and to as many code points, so a cluster carrying hundreds of combining
/// marks can't grow the projection past its size (review round 3, F7).
String surfaceTitle(String value) {
  if (value.runes.length <= kTimerSurfaceTitleMax) return value;
  final kept = StringBuffer();
  var runes = 0;
  var clusters = 0;
  for (final g in value.characters) {
    final n = g.runes.length;
    if (clusters + 1 > kTimerSurfaceTitleMax - 1) break;
    if (runes + n > kTimerSurfaceTitleMax - 1) {
      // A cluster that alone outgrows the cap (Zalgo text) keeps its start.
      if (n > kTimerSurfaceTitleMax - 1) {
        kept.write(
          String.fromCharCodes(g.runes.take(kTimerSurfaceTitleMax - 1 - runes)),
        );
      }
      break;
    }
    kept.write(g);
    runes += n;
    clusters++;
  }
  return '${kept.toString().trimRight()}…';
}

/// The longest a quick start stays valid even with nothing in its way: the
/// snapshot it came from is rewritten long before, while the app runs.
const Duration kQuickStartMaxValidity = Duration(hours: 12);

/// The longest a start offered to the watch stays valid (decision D15): the
/// first start of the morning must work from last night's snapshot, and the
/// wrist may sit far from the phone. Down to the hour, like
/// [kQuickStartMaxValidity]; the app plans again when it applies the start.
const Duration kWristQuickStartMaxValidity = Duration(hours: 36);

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
    this.pins = const [],
    this.watch = false,
    this.siri = false,
    this.tile = false,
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
      recent = const [],
      pins = const [],
      watch = false,
      siri = false,
      tile = false;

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

  /// The active company's pinned timers that a start may begin, in the
  /// user's order, at most [kTimerSurfacePins]. None while App Lock is on:
  /// a pin is known by its name. Written even when the block is not [filled]
  /// (the Live Activity and the notification off, no watch), for the
  /// launcher and Siri.
  final List<TimerSurfacePin> pins;

  /// A watch app is installed and wants the content (docs/watch-apps.md):
  /// the block is filled when [enabled] **or** this, so the watch works with
  /// the Live Activity or the notification off. An old reader still treats
  /// `enabled: false` as "end everything"; the iPhone leaves its own 8-hour
  /// "Still on it?" reminder to the watch (one owner per notification, D11).
  final bool watch;

  /// The iPhone's Siri, App Shortcuts and Task Timer Control want the content
  /// (docs/timer-everywhere.md § Siri and the Task Timer Control): they read
  /// `recent[0]`, the pins and the running timers with the Live Activity off
  /// too. As with [watch], `enabled: false` still ends the Live Activity.
  final bool siri;

  /// Android's Quick Settings tile "Task timer" is added
  /// (docs/timer-everywhere.md § The Quick Settings tile): it reads the
  /// running timers and `recent[0]` with the notification off too, so the
  /// block is filled for it, `recent` carrying `siriUntil`, `worked` and
  /// `estimate`. As with [watch], `enabled: false` still ends the
  /// notification.
  final bool tile;

  /// Whether the block carries its content.
  bool get filled => enabled || watch || siri || tile;

  Map<String, Object?> toJson() => {
    'v': kTimerContractVersion,
    'enabled': enabled,
    if (watch) 'watch': true,
    if (siri) 'siri': true,
    if (tile) 'tile': true,
    if (filled) ...{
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
      'pins': [for (final p in pins) p.toJson()],
    } else if (pins.isNotEmpty) ...{
      // The Live Activity and the notification are off, and no watch: only
      // the pins, for the launcher and Siri.
      'names': names,
      'pins': [for (final p in pins) p.toJson()],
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

/// A booking of a [TimerSurfaceTask], claimed when it is started today.
class TimerSurfaceBooking {
  const TimerSurfaceBooking({required this.start, required this.end});

  final DateTime start;
  final DateTime end;

  Map<String, Object?> toJson() => {
    'start': start.millisecondsSinceEpoch,
    'end': end.millisecondsSinceEpoch,
  };
}

/// One start a booked task offers the watch, worked out in advance by
/// `planTaskStart` (decision D4): `booking` keeps the booked start
/// ([startAt]), `now` runs from the tap.
class TimerSurfaceAnswer {
  const TimerSurfaceAnswer({
    required this.answer,
    required this.wristUntil,
    this.startAt,
  });

  /// `booking` or `now` (`TaskClaimFrom.name`).
  final String answer;

  /// The booked start, for `booking`.
  final DateTime? startAt;

  /// A tap before this may start it on the wrist.
  final DateTime wristUntil;

  Map<String, Object?> toJson() => {
    'answer': answer,
    if (startAt != null) 'startAt': startAt!.millisecondsSinceEpoch,
    'wristUntil': wristUntil.millisecondsSinceEpoch,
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
    this.wristUntil,
    this.lastWorked,
    this.booking,
    this.answers = const [],
    this.worked,
    this.estimate,
    this.siriUntil,
  });

  final String companyId;
  final String taskId;
  final String title;
  final String client;
  final String project;

  /// Seconds worked on the task so far, and its estimate (null for none):
  /// for Siri's start, which shows the timer on the Live Activity before the
  /// app has applied it. Only in a block filled for Siri.
  final int? worked;
  final int? estimate;

  /// Until when Siri and the Task Timer Control may start it in place: the
  /// watch's rule (D15, `wristQuickStartUntil`), with no local-midnight cap,
  /// so the first start of the morning works from last night's snapshot; the
  /// app plans it again when it applies it. Only in a block filled for Siri.
  final DateTime? siriUntil;

  /// Until when a start from outside the app may start it in place, with no
  /// question to ask — null when it can't (it would claim a booking, the
  /// user may not edit it, it isn't on the server yet). Past this the start
  /// opens the app on the task instead.
  final DateTime? quickStartUntil;

  /// Until when the watch may start it in place as a plain start (D15): the
  /// task's next entry, or [kWristQuickStartMaxValidity]. Null when it can't
  /// (as for [quickStartUntil]) or when it is a booked start ([answers]).
  final DateTime? wristUntil;

  /// The end of its latest worked entry: "Resume last task, stopped 5:40 PM"
  /// under App Lock, where no name leaves the app.
  final DateTime? lastWorked;

  /// The booking a start today would claim, with [answers]; null otherwise.
  final TimerSurfaceBooking? booking;

  /// The booked starts the watch may make (D4); empty for none, and then a
  /// booked task goes to the phone.
  final List<TimerSurfaceAnswer> answers;

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    'title': title,
    'client': client,
    'project': project,
    'quickStart': quickStartUntil != null,
    if (quickStartUntil != null)
      'validUntil': quickStartUntil!.millisecondsSinceEpoch,
    if (wristUntil != null) 'wristUntil': wristUntil!.millisecondsSinceEpoch,
    if (lastWorked != null) 'lastWorked': lastWorked!.millisecondsSinceEpoch,
    if (booking != null) 'booking': booking!.toJson(),
    if (answers.isNotEmpty) 'answers': [for (final a in answers) a.toJson()],
    if (worked != null) 'worked': worked,
    if (estimate != null) 'estimate': estimate,
    if (siriUntil != null) 'siriUntil': siriUntil!.millisecondsSinceEpoch,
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

/// One pinned timer (docs/pinned-timers.md): its task, started with the pin's
/// description and Billable. A start names the pin by [pin]; the app reads the
/// description and Billable from its own pin store when it applies it, so
/// neither leaves the app.
class TimerSurfacePin {
  const TimerSurfacePin({
    required this.companyId,
    required this.taskId,
    required this.pin,
    required this.title,
    this.quickStartUntil,
    this.booking,
    this.worked,
    this.estimate,
    this.siriUntil,
    this.wristUntil,
    this.runningSince,
    this.color = '',
    this.detail = '',
    this.inForm = false,
  });

  /// A running pin whose task is open in its edit form: as the widget and
  /// the notification offer Open task there, not Stop, its launcher
  /// shortcut is the plain pin and a tap only opens the app.
  final bool inForm;

  final String companyId;
  final String taskId;

  /// When its task's running session began, for a pin whose task runs: an
  /// Android launcher shortcut then reads "Stop" and queues that
  /// session's Stop (docs/pinned-timers.md).
  final DateTime? runningSince;

  /// Its task status's own colour as `#RRGGBB`, or empty when the status has
  /// none (`isUnsetColor`): the launcher shortcut's tint, else its initial.
  final String color;

  /// What tells it apart from another pin of the same title: the client, or
  /// failing that the pin's description. Empty when no other pin reads alike.
  final String detail;

  /// As [TimerSurfaceTask.wristUntil]: only in a block filled for a watch,
  /// and only for a pin that isn't running. A watch starts the pin with a
  /// plain `quickStart` naming it (docs/watch-apps.md).
  final DateTime? wristUntil;

  /// As [TimerSurfaceTask.booking], [TimerSurfaceTask.worked],
  /// [TimerSurfaceTask.estimate] and [TimerSurfaceTask.siriUntil]: only in a
  /// block filled for Siri.
  final TimerSurfaceBooking? booking;
  final int? worked;
  final int? estimate;
  final DateTime? siriUntil;

  /// The pin's id in the app's pin store.
  final String pin;

  /// The pin's own label, else the task's title.
  final String title;

  /// As [TimerSurfaceTask.quickStartUntil]: until when a start may begin it in
  /// place; null opens the app on the task instead.
  final DateTime? quickStartUntil;

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    'pin': pin,
    'title': title,
    'quickStart': quickStartUntil != null,
    if (quickStartUntil != null)
      'validUntil': quickStartUntil!.millisecondsSinceEpoch,
    if (booking != null) 'booking': booking!.toJson(),
    if (worked != null) 'worked': worked,
    if (estimate != null) 'estimate': estimate,
    if (siriUntil != null) 'siriUntil': siriUntil!.millisecondsSinceEpoch,
    if (wristUntil != null) 'wristUntil': wristUntil!.millisecondsSinceEpoch,
    if (runningSince != null) 'running': true,
    if (runningSince != null)
      'runningSince': runningSince!.millisecondsSinceEpoch,
    if (color.isNotEmpty) 'color': color,
    if (detail.isNotEmpty) 'detail': detail,
    if (inForm) 'inForm': true,
  };
}
