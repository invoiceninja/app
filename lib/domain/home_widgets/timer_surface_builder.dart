import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/home_widgets/widget_snapshot_builder.dart'
    show widgetDoneToday, widgetTaskTitle;
import 'package:admin/domain/menu_bar/menu_bar_state.dart' show recentlyTimed;
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// What the timer block needs about one company, read by the publisher from
/// Drift: the user's own tasks only (`isOwnTimer`).
class TimerSurfaceCompanyInput {
  const TimerSurfaceCompanyInput({
    required this.id,
    this.running = const [],
    this.recent = const [],
    this.booked = const [],
    this.pins = const [],
    this.clientNames = const {},
    this.projectNames = const {},
    this.statusColors = const {},
    this.canEdit,
  });

  final String id;

  /// The user's own running tasks.
  final List<Task> running;

  /// The user's own recently worked tasks that aren't running — for Today and,
  /// in the active company, the recent list.
  final List<Task> recent;

  /// The user's own tasks with a booking that hasn't ended: the watch offers
  /// the ones booked today with the answers worked out in advance (D4), even
  /// when nothing touched them lately.
  final List<Task> booked;

  /// The company's pins whose tasks a start may begin (the menu bar's rule:
  /// the user's own, synced, not invoiced, deleted or running), in the
  /// user's order. Read only for the active company.
  final List<({PinnedTimer pin, Task task})> pins;
  final Map<String, String> clientNames;
  final Map<String, String> projectNames;

  /// Each task status's own colour (`#RRGGBB`), only for a status that has
  /// one: a pin's launcher shortcut is tinted with it (docs/pinned-timers.md).
  final Map<String, String> statusColors;

  /// The user's edit rule; null offers no Stop and no quick start.
  final bool Function(Task task)? canEdit;
}

/// The snapshot's `timer` block (`docs/timer-everywhere.md`). Pure.
///
/// [keepGoing] holds each running session's last Keep going
/// ([keepGoingKey] → when), which moves its "Still on it?" on.
/// [inFormTaskId] is the active company's task open in its edit form.
TimerSurface buildTimerSurface({
  required bool enabled,
  required bool appLock,
  required bool lockScreenNames,
  required bool animate,
  required StillOnItAfter stillOnItAfter,
  required String activeCompanyId,
  required List<TimerSurfaceCompanyInput> companies,
  required DateTime now,
  Map<String, DateTime> keepGoing = const {},
  String? inFormTaskId,
  bool watch = false,
  bool siri = false,
  bool tile = false,
}) {
  // A watch app fills the block even with the Live Activity or the
  // notification off (docs/watch-apps.md), and so do the iPhone's Siri and
  // Task Timer Control and Android's Quick Settings tile
  // (docs/timer-everywhere.md); `enabled` still says whether the Live
  // Activity or the notification shows it.
  // While App Lock is on nothing is named outside the app: the Lock Screen,
  // the Island and the notification are readable by whoever holds the phone.
  final names = !appLock;
  final active = companies.where((c) => c.id == activeCompanyId).firstOrNull;
  if (!enabled && !watch && !siri && !tile) {
    // Only the pins, for the launcher, which needs no notification
    // (docs/pinned-timers.md).
    final pins = _pinsOf(
      active,
      names: names,
      now: now,
      inFormTaskId: inFormTaskId,
    );
    return pins.isEmpty
        ? const TimerSurface.off()
        : TimerSurface(enabled: false, names: names, pins: pins);
  }
  // Filled for Siri alone (no Live Activity, notification or watch): a task's
  // name is needed only for Siri to say, which it does only with Show names.
  // Pins keep theirs: the Shortcuts app lists them by name. The tile names a
  // task by `names` alone (only while the phone is unlocked, its own rule).
  final siriOnly = !enabled && !watch && !tile && siri;
  final showTitles = names && (!siriOnly || lockScreenNames);
  String named(String value) => showTitles ? surfaceTitle(value) : '';
  final after = stillOnItAfter.after;

  final timers = <TimerSurfaceTimer>[];
  final everyTask = <Task>[];
  for (final c in companies) {
    everyTask
      ..addAll(c.running)
      ..addAll(c.recent);
    for (final t in c.running) {
      if (!t.isRunning) continue;
      final since = t.timeLog.last.start;
      if (since == null) continue;
      final asked = keepGoing[keepGoingKey(c.id, t.id, since)];
      timers.add(
        TimerSurfaceTimer(
          companyId: c.id,
          taskId: t.id,
          title: named(widgetTaskTitle(t)),
          client: named(c.clientNames[t.clientId] ?? ''),
          project: named(c.projectNames[t.projectId] ?? ''),
          runningSince: since,
          // Measured at the session's start, the session adds nothing; and
          // bookings are left out, as every duration in the app leaves them.
          workedSoFar: t.workedTime(since).inSeconds,
          estimate: t.estimatedSeconds > 0 ? t.estimatedSeconds : null,
          canStop: c.canEdit?.call(t) ?? false,
          inForm: c.id == activeCompanyId && t.id == inFormTaskId,
          stillOnItAt: after == null
              ? null
              : (asked != null && asked.isAfter(since) ? asked : since).add(
                  after,
                ),
        ),
      );
    }
  }
  timers.sort((a, b) => b.runningSince.compareTo(a.runningSince));

  final local = now.toLocal();
  final midnight = DateTime(local.year, local.month, local.day);
  final done = widgetDoneToday(everyTask, now: now).inSeconds;
  DateTime? todayStart;
  if (timers.length == 1) {
    final since = timers.single.runningSince;
    todayStart = (since.isAfter(midnight) ? since : midnight).subtract(
      Duration(seconds: done),
    );
  }

  final recent = <TimerSurfaceTask>[];
  if (active != null) {
    final seen = <String>{};
    final candidates = [
      for (final t in [...active.booked, ...active.recent])
        if (seen.add(t.id)) t,
    ];
    for (final t in recentlyTimed(candidates)) {
      if (t.isRunning || t.isDeleted) continue;
      final canEdit = active.canEdit?.call(t) ?? false;
      // Siri says when a booked task's booking begins ("booked from
      // 10:30 AM"); only the watch starts one, with its answers.
      final booked = watch || siri
          ? wristAnswers(t, now: now, canEdit: canEdit)
          : null;
      recent.add(
        TimerSurfaceTask(
          companyId: active.id,
          taskId: t.id,
          title: named(widgetTaskTitle(t)),
          client: named(active.clientNames[t.clientId] ?? ''),
          project: named(active.projectNames[t.projectId] ?? ''),
          quickStartUntil: quickStartUntil(t, now: now, canEdit: canEdit),
          wristUntil: watch
              ? wristQuickStartUntil(t, now: now, canEdit: canEdit)
              : null,
          lastWorked: watch ? _lastWorked(t, now) : null,
          booking: booked?.booking,
          answers: watch ? booked?.answers ?? const [] : const [],
          // Siri's and the tile's start shows its session before the app
          // runs, with Task's worked time and estimate.
          worked: siri || tile ? t.workedTime(now).inSeconds : null,
          estimate: (siri || tile) && t.estimatedSeconds > 0
              ? t.estimatedSeconds
              : null,
          // Past midnight (the watch's rule, D15): the snapshot is written
          // only when the app runs, so the first start of the morning works
          // from last night's.
          siriUntil: siri || tile
              ? wristQuickStartUntil(t, now: now, canEdit: canEdit)
              : null,
        ),
      );
      if (recent.length == kTimerSurfaceRecentTasks) break;
    }
  }

  final pins = _pinsOf(
    active,
    names: names,
    now: now,
    siri: siri,
    watch: watch,
    inFormTaskId: inFormTaskId,
  );

  return TimerSurface(
    enabled: enabled,
    watch: watch,
    siri: siri,
    tile: tile,
    names: names,
    lockScreenNames: lockScreenNames && names,
    animate: animate,
    stillOnItAfter: after,
    day: Date(local.year, local.month, local.day).toIso(),
    todayDone: done,
    todayStart: todayStart,
    lastStartDay: _lastStartDay(everyTask, now),
    timers: timers.take(kTimerSurfaceMaxTimers).toList(),
    runningCount: timers.length,
    recent: recent,
    pins: pins,
  );
}

/// The active company's pins a start may begin. A pin is known by its name,
/// so none leaves the app under App Lock; one the user may no longer edit is
/// not offered at all, as in the menu bar and the panel. A running one stays
/// listed (a launcher shortcut on the home screen must not go grey while its
/// timer runs), with no quick start.
List<TimerSurfacePin> _pinsOf(
  TimerSurfaceCompanyInput? active, {
  required bool names,
  required DateTime now,
  bool siri = false,
  bool watch = false,
  String? inFormTaskId,
}) {
  final pins = <TimerSurfacePin>[];
  if (active == null || !names) return pins;
  final listed = <({PinnedTimer pin, Task task})>[];
  for (final p in active.pins) {
    final t = p.task;
    if (t.isDeleted || t.isInvoiced) continue;
    final canEdit = active.canEdit?.call(t) ?? false;
    if (!canEdit) continue;
    final label = p.pin.label.trim();
    pins.add(
      TimerSurfacePin(
        companyId: active.id,
        taskId: t.id,
        pin: p.pin.id,
        title: surfaceTitle(label.isNotEmpty ? label : widgetTaskTitle(t)),
        quickStartUntil: t.isRunning
            ? null
            : quickStartUntil(t, now: now, canEdit: canEdit),
        booking: siri && !t.isRunning
            ? wristAnswers(t, now: now, canEdit: canEdit)?.booking
            : null,
        // Not for a running one: its time grows, and the block would be
        // rewritten at every rebuild for nothing a start could use.
        siriUntil: siri && !t.isRunning
            ? wristQuickStartUntil(t, now: now, canEdit: canEdit)
            : null,
        worked: siri && !t.isRunning ? t.workedTime(now).inSeconds : null,
        estimate: siri && !t.isRunning && t.estimatedSeconds > 0
            ? t.estimatedSeconds
            : null,
        // The watch's one-tap start of a pin (docs/watch-apps.md): the
        // recent list's rule, checked by the phone against this offer.
        wristUntil: watch && !t.isRunning
            ? wristQuickStartUntil(t, now: now, canEdit: canEdit)
            : null,
        // A running one's launcher shortcut reads Stop and stops this session.
        runningSince: t.isRunning && t.timeLog.isNotEmpty
            ? t.timeLog.last.start
            : null,
        color: active.statusColors[t.statusId] ?? '',
        inForm: t.isRunning && t.id == inFormTaskId,
      ),
    );
    listed.add(p);
    if (pins.length == kTimerSurfacePins) break;
  }
  return _tellApart(pins, listed, active.clientNames);
}

/// [pins] with a `detail` on each whose title another pin shares (case and
/// spacing aside): the client when theirs differ, else the pin's description
/// — so two launcher shortcuts never read alike (docs/pinned-timers.md).
List<TimerSurfacePin> _tellApart(
  List<TimerSurfacePin> pins,
  List<({PinnedTimer pin, Task task})> listed,
  Map<String, String> clientNames,
) {
  String key(String title) =>
      title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final groups = <String, List<int>>{};
  for (var i = 0; i < pins.length; i++) {
    groups.putIfAbsent(key(pins[i].title), () => []).add(i);
  }
  final out = [...pins];
  for (final group in groups.values.where((g) => g.length > 1)) {
    String client(int i) => clientNames[listed[i].task.clientId]?.trim() ?? '';
    final byClient = group.map(client).toSet().length > 1;
    for (final i in group) {
      final p = pins[i];
      final c = client(i);
      final detail = byClient && c.isNotEmpty
          ? c
          : listed[i].pin.description.trim();
      out[i] = TimerSurfacePin(
        companyId: p.companyId,
        taskId: p.taskId,
        pin: p.pin,
        title: p.title,
        quickStartUntil: p.quickStartUntil,
        booking: p.booking,
        worked: p.worked,
        estimate: p.estimate,
        siriUntil: p.siriUntil,
        wristUntil: p.wristUntil,
        runningSince: p.runningSince,
        color: p.color,
        inForm: p.inForm,
        detail: surfaceTitle(detail),
      );
    }
  }
  return out;
}

/// Until when starting [task] from outside the app is a plain start with no
/// question — the `quickStart` rule: a start from outside the app runs only
/// when it was worked out in advance and is still valid.
///
/// Null unless starting it now appends a running entry (`planTaskStart`'s
/// `append`: no booking to claim or ask about, nothing in the way) on a task
/// the user may edit that the server knows. Otherwise the earliest moment the
/// answer could change: an entry of its own beginning or ending, local
/// midnight (a booking's day decides whether it is claimed), or
/// [kQuickStartMaxValidity] from [now], down to the hour. The app plans again when it applies
/// the start, at the tap's time, against the task as it is then.
DateTime? quickStartUntil(
  Task task, {
  required DateTime now,
  required bool canEdit,
}) {
  if (!canEdit || task.isRunning || task.isInvoiced || task.isDeleted) {
    return null;
  }
  if (task.id.isEmpty || task.id.startsWith('tmp_')) return null;
  final plan = planTaskStart(
    task.timeLog,
    now: now,
    dueDate: task.dueDate,
    estimatedSeconds: task.estimatedSeconds,
  );
  if (plan.outcome != TaskStartOutcome.append) return null;
  final local = now.toLocal();
  var until = DateTime(local.year, local.month, local.day + 1);
  // On the hour, so the block doesn't change — and the native side redraw —
  // with every rebuild as the clock moves.
  final far = now.add(kQuickStartMaxValidity).toLocal();
  final cap = DateTime(far.year, far.month, far.day, far.hour);
  if (cap.isBefore(until)) until = cap;
  for (final e in task.timeLog) {
    for (final t in [e.start, e.stop]) {
      if (t != null && t.isAfter(now) && t.isBefore(until)) until = t;
    }
  }
  return until;
}

/// Until when the watch may start [task] in place as a plain start (decision
/// D15): the same rule as [quickStartUntil] (a plain `append`, a task the
/// user may edit that the server knows), but valid until the task's next
/// entry begins or ends, or [kWristQuickStartMaxValidity] from [now] down to
/// the hour: no local midnight, which changes nothing for a plain start, so
/// the first start of the morning works from last night's snapshot.
DateTime? wristQuickStartUntil(
  Task task, {
  required DateTime now,
  required bool canEdit,
}) {
  if (!_startable(task, canEdit)) return null;
  final plan = planTaskStart(
    task.timeLog,
    now: now,
    dueDate: task.dueDate,
    estimatedSeconds: task.estimatedSeconds,
  );
  if (plan.outcome != TaskStartOutcome.append) return null;
  final far = now.add(kWristQuickStartMaxValidity).toLocal();
  return _nextEntryEdge(
    task,
    now: now,
    until: DateTime(far.year, far.month, far.day, far.hour),
  );
}

/// A booked task's answers for the watch (decision D4), each planned in
/// advance with its own validity: both while the booking is under way, only
/// `now` for one later today (`bookedStartChoice`). Null when starting it is
/// not a same-day claim, so it goes to the phone.
({TimerSurfaceBooking booking, List<TimerSurfaceAnswer> answers})? wristAnswers(
  Task task, {
  required DateTime now,
  required bool canEdit,
}) {
  if (!_startable(task, canEdit)) return null;
  final choice = bookedStartChoice(
    task.timeLog,
    now: now,
    dueDate: task.dueDate,
    estimatedSeconds: task.estimatedSeconds,
  );
  if (choice == null) return null;
  final start = choice.booking.start!;
  final end = choice.booking.stop!;
  final local = now.toLocal();
  // The day decides a claim (another day asks first), and the window's end
  // makes a live booking a late one.
  var until = DateTime(local.year, local.month, local.day + 1);
  if (end.isBefore(until)) until = end;
  until = _nextEntryEdge(task, now: now, until: until);
  return (
    booking: TimerSurfaceBooking(start: start, end: end),
    answers: [
      for (final a in choice.answers)
        TimerSurfaceAnswer(
          answer: a.name,
          startAt: a == TaskClaimFrom.booking ? start : null,
          // A booking later today has one answer until it begins; the next
          // snapshot after that offers both.
          wristUntil: until,
        ),
    ],
  );
}

bool _startable(Task task, bool canEdit) =>
    canEdit &&
    !task.isRunning &&
    !task.isInvoiced &&
    !task.isDeleted &&
    task.id.isNotEmpty &&
    !task.id.startsWith('tmp_');

/// [until], or the first moment before it that one of [task]'s entries
/// begins or ends after [now].
DateTime _nextEntryEdge(
  Task task, {
  required DateTime now,
  required DateTime until,
}) {
  var out = until;
  for (final e in task.timeLog) {
    for (final t in [e.start, e.stop]) {
      if (t != null && t.isAfter(now) && t.isBefore(out)) out = t;
    }
  }
  return out;
}

/// The end of [task]'s latest worked (not booked) entry, before [now].
DateTime? _lastWorked(Task task, DateTime now) {
  DateTime? latest;
  for (final e in task.timeLog) {
    final stop = e.stop;
    if (stop == null || stop.isAfter(now)) continue;
    if (isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) continue;
    if (latest == null || stop.isAfter(latest)) latest = stop;
  }
  return latest;
}

/// The local day of the latest worked start in [tasks] — a booking is a plan,
/// not a start.
String? _lastStartDay(List<Task> tasks, DateTime now) {
  DateTime? latest;
  for (final t in tasks) {
    for (final e in t.timeLog) {
      final start = e.start;
      if (start == null || start.isAfter(now)) continue;
      if (isTimeEntryBooking(e, now: now, dueDate: t.dueDate)) continue;
      if (latest == null || start.isAfter(latest)) latest = start;
    }
  }
  if (latest == null) return null;
  final local = latest.toLocal();
  return Date(local.year, local.month, local.day).toIso();
}
