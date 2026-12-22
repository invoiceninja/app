import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// Edits to chosen time entries of one task: the selection bar's Billable,
/// Description, Shift times, Merge and Split, and Move to task's two halves
/// (docs/entry-bulk-edit.md).
///
/// Entries have no ids on the wire, so a choice is a set of indices into the
/// task's log as it was read. Every edit returns the whole new log, sorted,
/// with the first reason the server would refuse it ([timeLogProblem]), so a
/// preview can show it before anything is saved.
typedef EntryEdit = ({List<TimeEntry> log, TimeLogProblem? problem});

EntryEdit _result(List<TimeEntry> log) {
  final sorted = sortTimeLog(log);
  return (log: sorted, problem: timeLogProblem(sorted));
}

List<TimeEntry> _map(
  List<TimeEntry> log,
  Set<int> chosen,
  TimeEntry Function(TimeEntry) edit,
) => [
  for (var i = 0; i < log.length; i++)
    chosen.contains(i) ? edit(log[i]) : log[i],
];

/// Billable or not, on each chosen entry.
EntryEdit setEntriesBillable(
  List<TimeEntry> log,
  Set<int> chosen, {
  required bool billable,
}) => _result(_map(log, chosen, (e) => e.copyWith(billable: billable)));

/// How a new description goes onto an entry.
enum DescriptionEdit { replace, append }

/// [text] as each chosen entry's description, or added to the end of it (on
/// a new line; an empty one just takes it).
EntryEdit setEntriesDescription(
  List<TimeEntry> log,
  Set<int> chosen, {
  required String text,
  DescriptionEdit mode = DescriptionEdit.replace,
}) => _result(
  _map(log, chosen, (e) {
    final now = e.description.trim();
    final next = switch (mode) {
      DescriptionEdit.replace => text,
      DescriptionEdit.append => now.isEmpty ? text : '$now\n$text',
    };
    return e.copyWith(description: next);
  }),
);

/// Each chosen entry earlier or later by [by]. A running entry keeps running:
/// only its start moves.
EntryEdit shiftEntries(List<TimeEntry> log, Set<int> chosen, Duration by) =>
    _result(
      _map(
        log,
        chosen,
        (e) => e.copyWith(start: e.start?.add(by), stop: e.stop?.add(by)),
      ),
    );

/// Each chosen entry moved to [day] at the same wall-clock time, so a DST
/// change between the days doesn't move it by an hour.
EntryEdit moveEntriesToDay(List<TimeEntry> log, Set<int> chosen, Date day) =>
    _result(
      _map(log, chosen, (e) {
        final start = e.start;
        if (start == null) return e;
        final local = start.toLocal();
        final moved = DateTime(
          day.year,
          day.month,
          day.day,
          local.hour,
          local.minute,
          local.second,
        ).toUtc();
        final stop = e.stop;
        // Held in UTC, as every entry is: a local instant equals no entry
        // read from the wire, so a move would compare as a change to itself.
        return e.copyWith(
          start: moved,
          stop: stop == null ? null : moved.add(stop.difference(start)),
        );
      }),
    );

/// The chosen entries as one: from the earliest start, as long as their
/// times added up, so a gap between them is dropped and the billed time
/// stays the same. Descriptions are joined with "; " (each once), and it is
/// billable if any of them was. Null when fewer than two are chosen or one
/// runs: a running entry has no length to add.
TimeEntry? mergedEntry(List<TimeEntry> log, Set<int> chosen) {
  final entries = [
    for (final i in chosen.toList()..sort())
      if (i >= 0 && i < log.length) log[i],
  ];
  if (entries.length < 2 ||
      entries.any((e) => e.start == null || e.stop == null)) {
    return null;
  }
  entries.sort((a, b) => a.start!.compareTo(b.start!));
  final total = entries.fold(
    Duration.zero,
    (sum, e) => sum + e.stop!.difference(e.start!),
  );
  final descriptions = <String>[];
  for (final e in entries) {
    final d = e.description.trim();
    if (d.isNotEmpty && !descriptions.contains(d)) descriptions.add(d);
  }
  final start = entries.first.start!;
  return TimeEntry(
    start: start,
    stop: start.add(total),
    description: descriptions.join('; '),
    billable: entries.any((e) => e.billable),
  );
}

/// The log with the chosen entries replaced by [mergedEntry]. Null when they
/// can't be merged.
EntryEdit? mergeEntries(List<TimeEntry> log, Set<int> chosen) {
  final merged = mergedEntry(log, chosen);
  if (merged == null) return null;
  return _result([
    for (var i = 0; i < log.length; i++)
      if (!chosen.contains(i)) log[i],
    merged,
  ]);
}

/// Whether the chosen entries differ in Billable, which a merge settles as
/// billable: the dialog says so.
bool mergeChangesBillable(List<TimeEntry> log, Set<int> chosen) =>
    chosen.map((i) => log[i].billable).toSet().length > 1;

/// Where [e] is really split for [at], when the server rounds the task's time:
/// a whole number of steps after its start. Split anywhere else, the first
/// half would be stored reaching into the second, and every later save of the
/// task refused. Rounding down stores a piece of one step or less as nothing,
/// and does it again on every save, so there each half is two steps or more
/// once rounded. Null when [e] is too short.
DateTime? roundedSplitAt(TimeEntry e, DateTime at, TaskRounding rounding) {
  final start = e.start, stop = e.stop;
  if (start == null || stop == null) return null;
  if (!rounding.on) return at;
  final n = rounding.seconds;
  final length = stop.difference(start).inSeconds;
  final least = rounding.up ? 1 : 2;
  // The last step that leaves a second half: anything, or two steps.
  final most = rounding.up ? (length - 1) ~/ n : length ~/ n - 2;
  if (most < least) return null;
  final steps = (at.difference(start).inSeconds / n).round();
  return start.add(Duration(seconds: steps.clamp(least, most) * n));
}

/// Entry [index] split at [at] into two, each keeping its description and
/// Billable. Null unless [at] falls strictly inside a finished entry. With the
/// task's time rounded, the split is at [roundedSplitAt]; null when there is
/// none.
EntryEdit? splitEntry(
  List<TimeEntry> log,
  int index,
  DateTime at, {
  TaskRounding rounding = TaskRounding.none,
}) {
  if (index < 0 || index >= log.length) return null;
  final e = log[index];
  final start = e.start, stop = e.stop;
  if (start == null || stop == null) return null;
  if (!at.isAfter(start) || !at.isBefore(stop)) return null;
  final split = roundedSplitAt(e, at, rounding);
  if (split == null) return null;
  return _result([
    for (var i = 0; i < log.length; i++)
      if (i != index) log[i],
    e.copyWith(stop: split),
    e.copyWith(start: split),
  ]);
}

/// Moving the chosen entries of one task onto another: the source without
/// them and the target with them, each checked as the server will. A running
/// entry stays where it is (the caller leaves it out of the choice).
({EntryEdit source, EntryEdit target}) moveEntriesBetween({
  required List<TimeEntry> source,
  required Set<int> chosen,
  required List<TimeEntry> target,
}) => (
  source: _result([
    for (var i = 0; i < source.length; i++)
      if (!chosen.contains(i)) source[i],
  ]),
  target: _result([
    ...target,
    for (var i = 0; i < source.length; i++)
      if (chosen.contains(i)) source[i],
  ]),
);
