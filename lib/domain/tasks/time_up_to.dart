import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// What billing tasks only up to the end of last month comes to
/// (docs/invoice-task-lines.md § Billing a task up to the month's end).
class TimeUpTo {
  const TimeUpTo({
    required this.lastDay,
    required this.tasks,
    required this.parts,
    required this.later,
  });

  /// The last day billed, the end of the last finished month.
  final DateTime lastDay;

  /// The tasks to bill, the ones in [parts] with only that time.
  final List<Task> tasks;

  /// Task id → the entries to move to a task of their own, billed in its
  /// place (`TaskMerger.splitOff`).
  final Map<String, List<TimeEntry>> parts;

  /// The billable time left uninvoiced.
  final Duration later;
}

/// [tasks] billed only up to the end of the last finished month, or null when
/// there is nothing to choose: the question is asked only when they have
/// billable time on both sides of it.
///
/// An entry belongs to the day it starts on, as one line per day has it, so
/// one crossing midnight is never cut. A task whose billable time all came
/// later is left off.
///
/// The time invoiced is what moves, not the later time: the task it leaves
/// stays as it is, timer and number and all, for the next month.
TimeUpTo? timeUpTo(List<Task> tasks, {required DateTime now}) {
  final today = now.toLocal();
  final cutoff = DateTime(today.year, today.month);
  final out = <Task>[];
  final parts = <String, List<TimeEntry>>{};
  var later = Duration.zero;
  var billsEarlier = false;
  for (final task in tasks) {
    final before = <TimeEntry>[];
    var billedBefore = Duration.zero;
    var billedAfter = Duration.zero;
    var hasLater = false;
    for (final e in task.timeLog) {
      final start = e.start;
      if (start == null) continue;
      final booking = isTimeEntryBooking(e, now: now, dueDate: task.dueDate);
      final early = start.toLocal().isBefore(cutoff);
      if (!early) hasLater = true;
      if (booking || e.isRunning) continue;
      final billed = e.billable ? e.durationUpTo(now) : Duration.zero;
      if (early) {
        before.add(e);
        billedBefore += billed;
      } else {
        billedAfter += billed;
      }
    }
    later += billedAfter;
    if (billedBefore > Duration.zero) billsEarlier = true;
    if (billedAfter == Duration.zero && !(hasLater && before.isEmpty)) {
      out.add(task);
      continue;
    }
    if (billedBefore == Duration.zero) continue;
    out.add(task.copyWith(timeLog: before));
    parts[task.id] = before;
  }
  // Under a minute is a slip of the timer, and would read "0m".
  if (!billsEarlier || later.inMinutes == 0) return null;
  return TimeUpTo(
    lastDay: DateTime(cutoff.year, cutoff.month, 0),
    tasks: out,
    parts: parts,
    later: later,
  );
}

/// A new task like [task]: its client, project, rate, description, tags and
/// custom fields, and nothing of what it has been through.
Task taskLike(Task task, {List<TimeEntry> timeLog = const []}) => task.copyWith(
  id: '',
  number: '',
  invoiceId: '',
  timeLog: timeLog,
  estimatedSeconds: 0,
  dueDate: null,
  documents: const [],
  archivedAt: null,
  isDeleted: false,
  isDirty: false,
  // The same calendar event can't be two tasks: the server refuses it.
  meta: null,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
);
