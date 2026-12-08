import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// The entries of [task] that can go to another task: the finished ones. A
/// running timer is stopped first.
List<TimeEntry> movableTimeEntries(Task task) => [
  for (final e in task.timeLog)
    if (e.start != null && !e.isRunning) e,
];

/// Whether [task]'s time may change: the server holds an invoiced task's.
bool canMoveTimeOf(Task task) => !task.isDeleted && !task.isInvoiced;

/// The tasks [from]'s time can go to: those of the same client first, then the
/// rest, the last updated ahead.
List<Task> moveTimeTargets(Iterable<Task> tasks, {required Task from}) =>
    [
      for (final t in tasks)
        if (t.id != from.id && !t.id.startsWith('tmp_') && canMoveTimeOf(t)) t,
    ]..sort((a, b) {
      int rank(Task t) => t.clientId == from.clientId ? 0 : 1;
      final byClient = rank(a).compareTo(rank(b));
      return byClient != 0 ? byClient : b.updatedAt.compareTo(a.updatedAt);
    });

/// [from] and [to] with [entries] gone from one to the other
/// (invoiceninja/invoiceninja#9205), or the localization key of why not.
///
/// Two clients are fine, unlike in a merge: time put on the wrong one is the
/// reason to move it.
({Task? from, Task? to, String? problemKey}) moveTimeEntries({
  required Task from,
  required Task to,
  required List<TimeEntry> entries,
}) {
  ({Task? from, Task? to, String? problemKey}) no(String key) =>
      (from: null, to: null, problemKey: key);
  if (from.id == to.id || !canMoveTimeOf(from) || !canMoveTimeOf(to)) {
    return no('move_time_locked');
  }
  final left = [...from.timeLog];
  for (final entry in entries) {
    // Changed or gone since the user picked it.
    if (entry.isRunning || !left.remove(entry)) return no('move_time_failed');
  }
  final log = sortTimeLog([...to.timeLog, ...entries]);
  if (timeLogProblem(log) != null) return no('move_time_overlap');
  return (
    from: from.copyWith(timeLog: left),
    to: to.copyWith(timeLog: log),
    problemKey: null,
  );
}
