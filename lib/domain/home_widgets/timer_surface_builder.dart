import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/home_widgets/widget_snapshot_builder.dart'
    show widgetDoneToday, widgetTaskTitle;
import 'package:admin/domain/menu_bar/menu_bar_state.dart' show recentlyTimed;
import 'package:admin/domain/tasks/task_schedule.dart';

/// What the timer block needs about one company, read by the publisher from
/// Drift: the user's own tasks only (`isOwnTimer`).
class TimerSurfaceCompanyInput {
  const TimerSurfaceCompanyInput({
    required this.id,
    this.running = const [],
    this.recent = const [],
    this.clientNames = const {},
    this.projectNames = const {},
    this.canEdit,
  });

  final String id;

  /// The user's own running tasks.
  final List<Task> running;

  /// The user's own recently worked tasks that aren't running — for Today and,
  /// in the active company, the recent list.
  final List<Task> recent;
  final Map<String, String> clientNames;
  final Map<String, String> projectNames;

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
}) {
  if (!enabled) return const TimerSurface.off();
  // While App Lock is on nothing is named outside the app: the Lock Screen,
  // the Island and the notification are readable by whoever holds the phone.
  final names = !appLock;
  String named(String value) => names ? value : '';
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

  final active = companies.where((c) => c.id == activeCompanyId).firstOrNull;
  final recent = <TimerSurfaceTask>[];
  if (active != null) {
    for (final t in recentlyTimed(active.recent)) {
      if (t.isRunning || t.isDeleted) continue;
      recent.add(
        TimerSurfaceTask(
          companyId: active.id,
          taskId: t.id,
          title: named(widgetTaskTitle(t)),
          client: named(active.clientNames[t.clientId] ?? ''),
          project: named(active.projectNames[t.projectId] ?? ''),
          quickStartUntil: quickStartUntil(
            t,
            now: now,
            canEdit: active.canEdit?.call(t) ?? false,
          ),
        ),
      );
      if (recent.length == kTimerSurfaceRecentTasks) break;
    }
  }

  return TimerSurface(
    enabled: true,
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
  );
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
