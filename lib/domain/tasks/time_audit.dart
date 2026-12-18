import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart' show isOwnTimer;
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// The time audit: entries a person would want to look at again, each with
/// the one-tap fix that applies (docs/time-audit.md).
///
/// Three things are flagged, only in the user's own finished entries:
/// - **an overlap across two different tasks**. Several timers at once are
///   supported, so the user can dismiss one as meant. An overlap inside one
///   task can't be stored: the server refuses it ([timeLogProblem]). Two
///   entries that start at the same instant are not one: that is how typed
///   durations are stored (the weekly sheet and Log time put each at 09:00),
///   and no clock starts two timers on the same second;
/// - **an entry longer than [kTimeAuditLongEntry]** (a setting), usually a
///   timer left running overnight;
/// - **a zero-length entry**.
///
/// Running timers are not judged ("Still on it?" and idle detection cover
/// them), nor is anything that isn't over yet, nor a booking that passed
/// unworked ([TaskScheduleState.late]): a booking is a plan.
///
/// It sees only the tasks it is given, which are what this device holds, so
/// the result carries how many entries it checked for the screen to say so.

/// The default for "longer than", in Device Settings.
const Duration kTimeAuditLongEntry = Duration(hours: 10);

enum TimeAuditKind { overlap, longEntry, zeroLength }

/// One entry of one task, as it was read: [index] points into
/// [Task.timeLog], which has no ids.
class AuditedEntry {
  const AuditedEntry(this.task, this.index);

  final Task task;
  final int index;

  TimeEntry get entry => task.timeLog[index];
  DateTime get start => entry.start!;
  DateTime get stop => entry.stop!;

  /// Survives a re-read while the entry is unchanged, so a dismissal holds
  /// until the entry is edited.
  String get key =>
      '${task.id}@${start.millisecondsSinceEpoch ~/ 1000}'
      '-${stop.millisecondsSinceEpoch ~/ 1000}';
}

/// The fixes an overlap offers, each changing one side, named for the entry
/// it changes.
enum OverlapFix {
  /// "End (the earlier) at (the later's start)": the earlier entry is trimmed. Not
  /// when the later one sits inside it with time left after ([cutOut]).
  endEarlier,

  /// "Start (the later) at (the earlier's end)": the later entry is trimmed. Only
  /// when it runs past the earlier one, or nothing of it would be left.
  startLater,

  /// "Cut (the window) out of (the earlier)": the later entry sits inside it, so the
  /// window is cut out, leaving two pieces.
  cutOut,
}

class TimeAuditIssue {
  const TimeAuditIssue._(
    this.kind,
    this.entry, {
    this.other,
    required this.day,
  });

  final TimeAuditKind kind;

  /// The entry flagged; for an overlap, the one that began first.
  final AuditedEntry entry;

  /// For an overlap, the entry that began inside [entry].
  final AuditedEntry? other;

  /// The local day it shows on: where the overlap begins, else where the
  /// entry begins, but never before the first day audited.
  final Date day;

  /// Kept with the dismissals: the kind and every entry it names.
  String get key => switch (kind) {
    TimeAuditKind.overlap => 'overlap|${entry.key}|${other!.key}',
    TimeAuditKind.longEntry => 'long|${entry.key}',
    TimeAuditKind.zeroLength => 'zero|${entry.key}',
  };

  /// The overlapping window, for an overlap.
  ({DateTime from, DateTime to})? get overlap {
    final o = other;
    if (o == null) return null;
    return (
      from: o.start,
      to: entry.stop.isBefore(o.stop) ? entry.stop : o.stop,
    );
  }

  /// An invoiced task can't be changed (`invoice_task_lock`), nor a deleted
  /// one: what it offers is Open.
  static bool _canChange(AuditedEntry e) =>
      !e.task.isInvoiced && !e.task.isDeleted;

  /// Whether any one-tap fix applies.
  bool get fixable => switch (kind) {
    TimeAuditKind.overlap => overlapFixes.isNotEmpty,
    TimeAuditKind.longEntry => splitAtMidnight() != null,
    TimeAuditKind.zeroLength => _canChange(entry),
  };

  /// The fixes an overlap offers, earlier side first; each only when the task
  /// it changes can be changed. Empty for any other kind.
  List<OverlapFix> get overlapFixes {
    final o = other;
    if (o == null) return const [];
    final inside = o.stop.isBefore(entry.stop);
    return [
      if (_canChange(entry)) inside ? OverlapFix.cutOut : OverlapFix.endEarlier,
      if (!inside && o.stop.isAfter(entry.stop) && _canChange(o))
        OverlapFix.startLater,
    ];
  }

  /// The entry [fix] changes: the later one for [OverlapFix.startLater].
  AuditedEntry changes(OverlapFix fix) =>
      fix == OverlapFix.startLater ? other! : entry;

  /// The changed task's log after [fix] (one of [overlapFixes]), or null when
  /// it isn't offered. The caller saves it on [changes]'s task with
  /// `replaceTimeLog`, passing [Task.timeLog] as expected, and offers Undo
  /// with the two swapped.
  EntryEdit? fixOverlap(OverlapFix fix) {
    if (!overlapFixes.contains(fix)) return null;
    final o = other!;
    final target = changes(fix);
    final log = target.task.timeLog;
    final e = log[target.index];
    final kept = switch (fix) {
      OverlapFix.endEarlier => [e.copyWith(stop: o.start)],
      OverlapFix.startLater => [e.copyWith(start: entry.stop)],
      OverlapFix.cutOut => [
        e.copyWith(stop: o.start),
        e.copyWith(start: o.stop),
      ],
    };
    return _edit([
      for (var j = 0; j < log.length; j++)
        if (j != target.index) log[j],
      ...kept,
    ]);
  }

  /// A zero-length entry's fix: its task's log without it. Null for any
  /// other kind, or a task that can't be changed. Saved as [fixOverlap]'s.
  EntryEdit? deleteEmpty() {
    if (kind != TimeAuditKind.zeroLength || !_canChange(entry)) return null;
    final log = entry.task.timeLog;
    return _edit([
      for (var j = 0; j < log.length; j++)
        if (j != entry.index) log[j],
    ]);
  }

  /// Whether Split at midnight applies: a long entry that crosses one.
  bool get crossesMidnight =>
      kind == TimeAuditKind.longEntry && _midnightsWithin(entry).isNotEmpty;

  /// The lengths [splitAtMidnight] leaves, in order: one a day. Empty when
  /// it doesn't cross a midnight.
  List<Duration> get splitLengths {
    if (kind != TimeAuditKind.longEntry) return const [];
    final cuts = _midnightsWithin(entry);
    if (cuts.isEmpty) return const [];
    final edges = [entry.start, ...cuts, entry.stop];
    return [
      for (var i = 1; i < edges.length; i++) edges[i].difference(edges[i - 1]),
    ];
  }

  /// A long entry split at each local midnight inside it, so every day gets
  /// its own share. Null unless it crosses one and the task can be changed.
  EntryEdit? splitAtMidnight() {
    if (kind != TimeAuditKind.longEntry || !_canChange(entry)) return null;
    final cuts = _midnightsWithin(entry);
    if (cuts.isEmpty) return null;
    final log = entry.task.timeLog;
    final e = log[entry.index];
    final pieces = <TimeEntry>[];
    var from = entry.start;
    for (final c in cuts) {
      pieces.add(e.copyWith(start: from, stop: c));
      from = c;
    }
    pieces.add(e.copyWith(start: from, stop: entry.stop));
    return _edit([
      for (var j = 0; j < log.length; j++)
        if (j != entry.index) log[j],
      ...pieces,
    ]);
  }
}

EntryEdit _edit(List<TimeEntry> log) {
  final sorted = sortTimeLog(log);
  return (log: sorted, problem: timeLogProblem(sorted));
}

/// Each local midnight strictly inside the entry, as UTC instants. Each is
/// built from the local calendar (`DateTime(y, m, d + 1)`), never by adding
/// 24 hours, so a day the clocks change keeps its midnight.
List<DateTime> _midnightsWithin(AuditedEntry e) {
  final out = <DateTime>[];
  final start = e.start.toLocal();
  final stop = e.stop;
  var d = DateTime(start.year, start.month, start.day + 1);
  while (d.isBefore(stop)) {
    out.add(d.toUtc());
    d = DateTime(d.year, d.month, d.day + 1);
  }
  return out;
}

/// The audit of [tasks] for [userId].
class TimeAudit {
  const TimeAudit({required this.issues, required this.checked});

  /// Oldest first, dismissed ones left out.
  final List<TimeAuditIssue> issues;

  /// How many entries were looked at, for "Checked 214 entries on this
  /// device".
  final int checked;

  /// The days that carry at least one issue, for the dots in Week and Month.
  Set<Date> get days => {for (final i in issues) i.day};
}

/// Audits the user's own finished entries in [tasks].
///
/// [from] / [to] (inclusive local days) bound it to the days shown; an entry
/// is checked when any part of it falls inside them. [dismissed] holds the
/// [TimeAuditIssue.key]s the user set aside. [now] is required, so a test
/// can say what is still to come.
TimeAudit auditTimeLogs(
  Iterable<Task> tasks, {
  required String userId,
  required DateTime now,
  Duration longEntry = kTimeAuditLongEntry,
  Date? from,
  Date? to,
  Set<String> dismissed = const {},
}) {
  final lower = from == null
      ? null
      : DateTime(from.year, from.month, from.day).toUtc();
  final upper = to == null
      ? null
      : DateTime(to.year, to.month, to.day + 1).toUtc();
  final entries = <AuditedEntry>[];
  for (final task in tasks) {
    if (task.isDeleted || !isOwnTimer(task, userId)) continue;
    // A booking whose window passed unworked looks like worked time; judging
    // it would trim real work to make room for a plan.
    if (taskScheduleState(
          task.timeLog,
          now: now,
          dueDate: task.dueDate,
          estimatedSeconds: task.estimatedSeconds,
        ) ==
        TaskScheduleState.late) {
      continue;
    }
    final log = task.timeLog;
    for (var i = 0; i < log.length; i++) {
      final e = log[i];
      final start = e.start, stop = e.stop;
      if (start == null || stop == null) continue;
      // Not over yet: a booking, or one under way.
      if (stop.isAfter(now)) continue;
      // Over before the window opens. A zero-length entry at its very first
      // instant is inside it.
      if (lower != null && !stop.isAfter(lower) && start.isBefore(lower)) {
        continue;
      }
      if (upper != null && !start.isBefore(upper)) continue;
      entries.add(AuditedEntry(task, i));
    }
  }

  Date dayOf(DateTime instant) {
    final local = instant.toLocal();
    final d = Date(local.year, local.month, local.day);
    return from != null && d.compareTo(from) < 0 ? from : d;
  }

  final issues = <TimeAuditIssue>[];
  void add(TimeAuditIssue issue) {
    if (!dismissed.contains(issue.key)) issues.add(issue);
  }

  for (final a in entries) {
    final length = a.stop.difference(a.start);
    if (length <= Duration.zero) {
      add(TimeAuditIssue._(TimeAuditKind.zeroLength, a, day: dayOf(a.start)));
    } else if (length > longEntry) {
      add(TimeAuditIssue._(TimeAuditKind.longEntry, a, day: dayOf(a.start)));
    }
  }

  // Overlaps: a sweep by start, holding the entries still open. Zero-length
  // entries cover no time, so they overlap nothing.
  final timed =
      [
        for (final e in entries)
          if (e.stop.isAfter(e.start)) e,
      ]..sort((a, b) {
        final c = a.start.compareTo(b.start);
        return c != 0 ? c : a.task.id.compareTo(b.task.id);
      });
  final open = <AuditedEntry>[];
  for (final b in timed) {
    open.removeWhere((a) => !a.stop.isAfter(b.start));
    for (final a in open) {
      if (a.task.id == b.task.id) continue;
      // Typed durations, stacked at the same start (above).
      if (a.start.isAtSameMomentAs(b.start)) continue;
      add(
        TimeAuditIssue._(
          TimeAuditKind.overlap,
          a,
          other: b,
          day: dayOf(b.start),
        ),
      );
    }
    open.add(b);
  }

  issues.sort((x, y) {
    final c = x.day.compareTo(y.day);
    if (c != 0) return c;
    final t = (x.other?.start ?? x.entry.start).compareTo(
      y.other?.start ?? y.entry.start,
    );
    return t != 0 ? t : x.key.compareTo(y.key);
  });
  return TimeAudit(issues: issues, checked: entries.length);
}
