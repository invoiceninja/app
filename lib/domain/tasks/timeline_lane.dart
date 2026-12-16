import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// The timeline lane's rules (docs/timeline-lane.md): which entries a day's
/// lane draws, as what, side by side how, and the log each drag would save.
///
/// A lane measures a day in **wall-clock minutes** from its local midnight
/// (0 to 1440), never elapsed time, so a DST day still draws 24 hours and an
/// entry at 9:00 sits on the 9 AM line. Entries have no ids, so a block names
/// its entry by its index in the task's sorted log ([laneLog]), which every
/// edit here takes and returns whole.

/// Minutes in a lane.
const int kLaneMinutes = 24 * 60;

/// The snap for a drag, and the step of a keyboard nudge.
const int kLaneSnapMinutes = 15;

/// The task's log as the lane indexes it: sorted, no start-less entries — the
/// log the server keeps (`sortTimeLog`).
List<TimeEntry> laneLog(Task task) => sortTimeLog(task.timeLog);

/// How a block is drawn.
enum LaneBlockKind {
  /// Time worked and billable.
  worked,

  /// Time worked, not billable.
  notBillable,

  /// Set aside, not worked yet: counts for nothing ([isTimeEntryBooking]).
  booked,

  /// The running timer: its end is now.
  running,
}

/// One entry's piece of one day's lane.
class LaneBlock {
  const LaneBlock({
    required this.task,
    required this.index,
    required this.entry,
    required this.kind,
    required this.locked,
    required this.startMinute,
    required this.endMinute,
    required this.continuesBefore,
    required this.continuesAfter,
  });

  final Task task;

  /// The entry's index in [laneLog] of [task].
  final int index;
  final TimeEntry entry;
  final LaneBlockKind kind;

  /// The task is invoiced: nothing on it can be dragged.
  final bool locked;

  /// Where the piece starts and ends on the lane, in minutes from midnight,
  /// clipped to the day.
  final int startMinute;
  final int endMinute;

  /// The entry began on an earlier day / runs into the next one. A clipped
  /// edge is not a handle: dragging it would move a time this lane can't show.
  final bool continuesBefore;
  final bool continuesAfter;

  bool get isRunning => kind == LaneBlockKind.running;

  /// Same entry of the same task — a block survives a rebuild by this.
  String get key => '${task.id}#$index';
}

/// Local midnight starting [day].
DateTime laneDayStart(Date day) => DateTime(day.year, day.month, day.day);

/// The wall-clock minute of [t] on [day]'s lane: below 0 before the day,
/// past [kLaneMinutes] after it.
int laneMinuteOf(DateTime t, Date day) {
  final l = t.toLocal();
  final d = Date(l.year, l.month, l.day);
  final days = d.differenceInDays(day);
  return days * kLaneMinutes + l.hour * 60 + l.minute;
}

/// The instant at wall-clock [minute] of [day] (UTC, as entries hold it).
/// Minute 1440 is the next day's midnight.
DateTime laneInstant(Date day, int minute) =>
    DateTime(day.year, day.month, day.day, 0, minute).toUtc();

/// [minute] rounded to the nearest [step].
int snapMinute(int minute, {int step = kLaneSnapMinutes}) =>
    step <= 1 ? minute : ((minute / step).round() * step);

/// The tasks of [tasks] with time within two days of [days] (an entry
/// crossing midnight, a zone's offset): all [laneBlocks] needs for those
/// days. The Week's list is every active task of the company, so the lane
/// looks only at these (benchmark `tasks.week_lane_blocks`).
List<Task> tasksNearDays(
  Iterable<Task> tasks,
  List<Date> days, {
  required DateTime now,
}) {
  if (days.isEmpty) return const [];
  final from = days.first.toDateTime().subtract(const Duration(days: 2));
  final to = days.last.toDateTime().add(const Duration(days: 2));
  return [
    for (final t in tasks)
      if (t.timeLog.any((e) {
        final start = e.start;
        if (start == null) return false;
        final stop = e.stop ?? now;
        return !stop.isBefore(from) && !start.isAfter(to);
      }))
        t,
  ];
}

/// Every block on [day]'s lane across [tasks], earliest first. An entry that
/// crosses midnight is on both days, clipped; the running one ends at [now].
List<LaneBlock> laneBlocks(
  Iterable<Task> tasks,
  Date day, {
  required DateTime now,
}) {
  final out = <LaneBlock>[];
  for (final task in tasks) {
    final log = laneLog(task);
    for (var i = 0; i < log.length; i++) {
      final e = log[i];
      final start = e.start!;
      final stop = e.stop ?? (now.isAfter(start) ? now : start);
      final from = laneMinuteOf(start, day);
      var to = laneMinuteOf(stop, day);
      if (to < from) to = from;
      // On the day when any of it is; an entry ending exactly at midnight did
      // no work on the next day. A zero-length entry is on its start's day.
      final onDay = from == to
          ? from >= 0 && from < kLaneMinutes
          : from < kLaneMinutes && to > 0;
      if (!onDay) continue;
      out.add(
        LaneBlock(
          task: task,
          index: i,
          entry: e,
          kind: e.isRunning
              ? LaneBlockKind.running
              : isTimeEntryBooking(e, now: now, dueDate: task.dueDate)
              ? LaneBlockKind.booked
              : e.billable
              ? LaneBlockKind.worked
              : LaneBlockKind.notBillable,
          locked: task.isInvoiced,
          startMinute: from.clamp(0, kLaneMinutes),
          endMinute: to.clamp(0, kLaneMinutes),
          continuesBefore: from < 0,
          continuesAfter: to > kLaneMinutes,
        ),
      );
    }
  }
  out.sort((a, b) {
    final c = a.startMinute.compareTo(b.startMinute);
    if (c != 0) return c;
    // The longer first, so it takes the leftmost column.
    return b.endMinute.compareTo(a.endMinute);
  });
  return out;
}

/// A block's place across the lane: column [column] of [columns].
typedef LanePlacement = ({LaneBlock block, int column, int columns});

/// The blocks a cluster had no column for, drawn as one "+N" in a narrow
/// slot after its columns, from [startMinute].
typedef LaneOverflow = ({List<LaneBlock> blocks, int startMinute, int columns});

/// The lane laid out: blocks that overlap sit side by side, up to
/// [maxColumns] (3 on a day, 2 in a week), and the rest go into a "+N".
///
/// [minMinutes] is the shortest a block is drawn, so two short blocks that
/// would be drawn over each other are laid out as overlapping too.
({List<LanePlacement> placed, List<LaneOverflow> overflow}) layoutLane(
  List<LaneBlock> blocks, {
  int maxColumns = 3,
  int minMinutes = 0,
}) {
  final placed = <LanePlacement>[];
  final overflow = <LaneOverflow>[];
  int drawnEnd(LaneBlock b) => b.endMinute - b.startMinute < minMinutes
      ? b.startMinute + minMinutes
      : b.endMinute;

  var i = 0;
  while (i < blocks.length) {
    // A cluster: blocks chained by overlap.
    final cluster = <LaneBlock>[blocks[i]];
    var end = drawnEnd(blocks[i]);
    var j = i + 1;
    while (j < blocks.length && blocks[j].startMinute < end) {
      cluster.add(blocks[j]);
      final e = drawnEnd(blocks[j]);
      if (e > end) end = e;
      j++;
    }
    i = j;

    final columnEnds = <int>[];
    final columnOf = <int>[];
    for (final b in cluster) {
      var c = columnEnds.indexWhere((e) => e <= b.startMinute);
      if (c < 0) {
        c = columnEnds.length;
        columnEnds.add(drawnEnd(b));
      } else {
        columnEnds[c] = drawnEnd(b);
      }
      columnOf.add(c);
    }
    final needed = columnEnds.length;
    final shown = needed > maxColumns ? maxColumns : needed;
    final hidden = <LaneBlock>[];
    for (var k = 0; k < cluster.length; k++) {
      if (columnOf[k] < shown) {
        placed.add((block: cluster[k], column: columnOf[k], columns: shown));
      } else {
        hidden.add(cluster[k]);
      }
    }
    if (hidden.isNotEmpty) {
      overflow.add((
        blocks: hidden,
        startMinute: hidden.first.startMinute,
        columns: shown,
      ));
    }
  }
  return (placed: placed, overflow: overflow);
}

/// What a drag would save: the task's whole new log and the first reason the
/// server would refuse it, plus the due date that follows a moved booking.
typedef LaneEdit = ({
  List<TimeEntry> log,
  TimeLogProblem? problem,
  Date? dueDate,
});

LaneEdit _withDue(EntryEdit edit, Date? dueDate) =>
    (log: edit.log, problem: edit.problem, dueDate: dueDate);

/// A booking's due date follows it to another day when it was on its own day
/// — the scheduling sheets write the two together ([isTimeEntryBooking]).
Date? _followDue(Task task, TimeEntry before, DateTime newStart, DateTime now) {
  final due = task.dueDate;
  if (due == null) return due;
  if (!isTimeEntryBooking(before, now: now, dueDate: due)) return due;
  final was = before.start!.toLocal();
  if (Date(was.year, was.month, was.day) != due) return due;
  final l = newStart.toLocal();
  return Date(l.year, l.month, l.day);
}

/// Entry [index] moved to start at wall-clock [startMinute] of [day], keeping
/// its length. A running entry keeps running: only its start moves.
LaneEdit? moveLaneEntry(
  Task task,
  int index, {
  required Date day,
  required int startMinute,
  required DateTime now,
}) {
  final log = laneLog(task);
  if (index < 0 || index >= log.length) return null;
  final e = log[index];
  final start = laneInstant(day, startMinute);
  final stop = e.stop;
  final moved = e.copyWith(
    start: start,
    stop: stop?.add(start.difference(e.start!)),
  );
  return _replace(task, log, index, moved, now);
}

/// Entry [index] with its start and / or stop at new wall-clock minutes of
/// [day]. Null when the result has no length (the end at or before the
/// start), or a running entry would start in the future or take a stop.
LaneEdit? resizeLaneEntry(
  Task task,
  int index, {
  required Date day,
  int? startMinute,
  int? stopMinute,
  required DateTime now,
}) {
  final log = laneLog(task);
  if (index < 0 || index >= log.length) return null;
  final e = log[index];
  if (e.isRunning && stopMinute != null) return null;
  final start = startMinute == null ? e.start! : laneInstant(day, startMinute);
  final stop = stopMinute == null ? e.stop : laneInstant(day, stopMinute);
  if (stop == null ? !start.isBefore(now) : !start.isBefore(stop)) return null;
  return _replace(task, log, index, e.copyWith(start: start, stop: stop), now);
}

LaneEdit _replace(
  Task task,
  List<TimeEntry> log,
  int index,
  TimeEntry next,
  DateTime now,
) {
  final out = [...log]..[index] = next;
  final sorted = sortTimeLog(out);
  return (
    log: sorted,
    problem: timeLogProblem(sorted),
    dueDate: _followDue(task, log[index], next.start!, now),
  );
}

/// A new finished entry from wall-clock [startMinute] to [stopMinute] of
/// [day] on [task]. Null when it has no length.
LaneEdit? addLaneEntry(
  Task task, {
  required Date day,
  required int startMinute,
  required int stopMinute,
  String description = '',
  bool billable = true,
}) {
  if (stopMinute <= startMinute) return null;
  final start = laneInstant(day, startMinute);
  final stop = laneInstant(day, stopMinute);
  // Wall-clock minutes that don't exist (a spring-forward hour) can land on
  // the same instant.
  if (!stop.isAfter(start)) return null;
  final entry = TimeEntry(
    start: start,
    stop: stop,
    description: description,
    billable: billable,
  );
  final sorted = sortTimeLog([...laneLog(task), entry]);
  return (log: sorted, problem: timeLogProblem(sorted), dueDate: task.dueDate);
}

/// Entry [index] removed.
LaneEdit? removeLaneEntry(Task task, int index) {
  final log = laneLog(task);
  if (index < 0 || index >= log.length) return null;
  return _withDue((
    log: [...log]..removeAt(index),
    problem: null,
  ), task.dueDate);
}

/// The log as [task] would keep it if [edit] changed nothing — a drop back
/// where it started saves nothing.
bool laneEditChanges(Task task, LaneEdit edit) {
  final log = laneLog(task);
  if (edit.dueDate != task.dueDate) return true;
  if (log.length != edit.log.length) return true;
  for (var i = 0; i < log.length; i++) {
    if (log[i] != edit.log[i]) return true;
  }
  return false;
}

/// Every entry [task] has that starts on [from], moved to [to] at the same
/// wall-clock times — the month calendar's chip drag and the weekly sheet's
/// cell drag. With [copy], the originals stay too. Running entries stay put.
LaneEdit? moveDayEntries(
  Task task, {
  required Date from,
  required Date to,
  bool copy = false,
  required DateTime now,
}) {
  final log = laneLog(task);
  final chosen = <int>{
    for (var i = 0; i < log.length; i++)
      if (!log[i].isRunning && _startDay(log[i]) == from) i,
  };
  if (chosen.isEmpty || from == to) return null;
  final moved = moveEntriesToDay(log, chosen, to);
  final List<TimeEntry> next;
  if (copy) {
    next = sortTimeLog([
      ...log,
      for (final e in moved.log)
        if (_startDay(e) == to && !log.contains(e)) e,
    ]);
  } else {
    next = moved.log;
  }
  var due = task.dueDate;
  if (due == from &&
      chosen.any(
        (i) => isTimeEntryBooking(log[i], now: now, dueDate: task.dueDate),
      ) &&
      !copy) {
    due = to;
  }
  return (log: next, problem: timeLogProblem(next), dueDate: due);
}

Date _startDay(TimeEntry e) {
  final l = e.start!.toLocal();
  return Date(l.year, l.month, l.day);
}

/// How many of [task]'s entries start on [day], and how many of those are
/// bookings — the month drag's tip ("Move Tuesday's 2 entries (1 booked)").
({int entries, int booked}) dayEntryCount(
  Task task,
  Date day, {
  required DateTime now,
}) {
  var entries = 0, booked = 0;
  for (final e in laneLog(task)) {
    if (e.isRunning || _startDay(e) != day) continue;
    entries++;
    if (isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) booked++;
  }
  return (entries: entries, booked: booked);
}
