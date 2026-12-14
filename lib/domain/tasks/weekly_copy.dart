/// The weekly timesheet's speed-ups: copying last week, rows added by hand,
/// and saved templates. Pure, so the rules test without a widget.
///
/// A row of the weekly sheet is a task with time in the week. A row added by
/// hand, a copied row without hours, or a template's row has no time yet, so
/// the sheet would not show it: those are kept on the device for their week
/// ([WeeklyAddedRows]) until a cell gets time and the task carries the row
/// itself.
library;

import 'dart:convert';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// Why a task of last week was left out of a copy.
enum WeekCopySkip {
  /// Invoiced: its time is locked to an invoice.
  invoiced,

  /// Archived or deleted since.
  inactive,

  /// Its timer is running: the sheet takes no time on a running task (the
  /// server wants the running entry last), so neither does a copy.
  running,

  /// Its new time would collide with a booking this week, which the server
  /// would refuse (`Request::checkTimeLog`).
  conflict,
}

/// One task of last week, as the copy dialog lists it.
class WeekCopyRow {
  const WeekCopyRow({
    required this.task,
    required this.lastWeek,
    required this.copied,
    this.skip,
  });

  final Task task;

  /// What the task had last week, worked time only.
  final Duration lastWeek;

  /// What the copy adds this week: [lastWeek] less the days that already have
  /// time this week. Zero for a skipped task and for a copy without hours.
  final Duration copied;

  final WeekCopySkip? skip;
}

/// What copying last week would do. Nothing is written until the caller
/// saves [newLogs] (one save per task, through the outbox).
class WeekCopyPlan {
  const WeekCopyPlan({required this.rows, required this.newLogs});

  /// Every task with time last week, in the order the sheet orders rows (the
  /// first start, then the id).
  final List<WeekCopyRow> rows;

  /// Task id → its whole new time log. Empty for a copy without hours.
  final Map<String, List<TimeEntry>> newLogs;

  /// The tasks that join this week.
  List<Task> get copiedTasks => [
    for (final r in rows)
      if (r.skip == null) r.task,
  ];

  Duration get copiedTotal =>
      rows.fold(Duration.zero, (sum, r) => sum + r.copied);

  int get skippedCount => rows.where((r) => r.skip != null).length;

  bool get isEmpty => rows.isEmpty;
}

/// Plans copying the week before [weekStart] into the week that starts on it.
///
/// With [withHours], each task gets last week's entries a week on: the same
/// weekday, the same wall-clock times, descriptions and billable flags (a
/// running entry is copied as the time it had run). A day that already has
/// time this week keeps it: nothing is overwritten. Without hours, only the
/// rows are copied.
///
/// Days after today get nothing: their time would be a booking, which the
/// sheet doesn't show as worked (`docs/task-scheduling.md`).
WeekCopyPlan planCopyLastWeek({
  required Iterable<Task> tasks,
  required Date weekStart,
  required DateTime now,
  required bool withHours,
}) {
  final lastWeekStart = weekStart.addDays(-7);
  Date? dayOf(TimeEntry e) => timeEntryLocalDate(e);
  bool inWeek(Date d, Date start) {
    final offset = d.differenceInDays(start);
    return offset >= 0 && offset < 7;
  }

  final candidates = <({Task task, DateTime first})>[];
  for (final task in tasks) {
    DateTime? first;
    for (final e in task.timeLog) {
      final d = dayOf(e);
      if (d == null || !inWeek(d, lastWeekStart)) continue;
      if (isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) continue;
      if (first == null || e.start!.isBefore(first)) first = e.start;
    }
    if (first != null) candidates.add((task: task, first: first));
  }
  candidates.sort((a, b) {
    final c = a.first.compareTo(b.first);
    return c != 0 ? c : a.task.id.compareTo(b.task.id);
  });

  final rows = <WeekCopyRow>[];
  final newLogs = <String, List<TimeEntry>>{};
  for (final (:task, first: _) in candidates) {
    // Last week's worked entries, by weekday.
    final perDay = <int, List<TimeEntry>>{};
    for (final e in sortTimeLog(task.timeLog)) {
      final d = dayOf(e);
      if (d == null || !inWeek(d, lastWeekStart)) continue;
      if (isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) continue;
      (perDay[d.differenceInDays(lastWeekStart)] ??= []).add(e);
    }
    final lastWeek = perDay.values
        .expand((day) => day)
        .fold(Duration.zero, (sum, e) => sum + e.durationUpTo(now));

    final skip = task.isInvoiced
        ? WeekCopySkip.invoiced
        : task.isDeleted || task.archivedAt != null
        ? WeekCopySkip.inactive
        : withHours && task.isRunning
        ? WeekCopySkip.running
        : null;
    if (skip != null || !withHours) {
      rows.add(
        WeekCopyRow(
          task: task,
          lastWeek: lastWeek,
          copied: Duration.zero,
          skip: skip,
        ),
      );
      continue;
    }

    // Days of this week that already have time are left alone.
    final taken = <int>{
      for (final e in task.timeLog)
        if (dayOf(e) case final d? when inWeek(d, weekStart))
          d.differenceInDays(weekStart),
    };
    final added = <TimeEntry>[];
    final nowLocal = now.toLocal();
    final today = Date(nowLocal.year, nowLocal.month, nowLocal.day);
    for (final MapEntry(key: offset, value: entries) in perDay.entries) {
      if (taken.contains(offset)) continue;
      // A day still to come would get its time as a booking, which the sheet
      // doesn't show as worked and won't let a typed cell overlap: copied up
      // to today only, the rest left to fill in.
      if (weekStart.addDays(offset).differenceInDays(today) > 0) continue;
      for (final e in entries) {
        final worked = e.durationUpTo(now);
        if (worked <= Duration.zero) continue;
        // The same wall-clock time a week on, so a DST change between the
        // weeks doesn't move it by an hour.
        final l = e.start!.toLocal();
        final start = DateTime(
          l.year,
          l.month,
          l.day + 7,
          l.hour,
          l.minute,
          l.second,
        ).toUtc();
        // Today's time still to come would be a booking too (and more than
        // one blocks Start): copied up to now only.
        if (!start.isBefore(now)) continue;
        final stop = start.add(worked);
        added.add(
          TimeEntry(
            start: start,
            stop: stop.isAfter(now) ? now.toUtc() : stop,
            description: e.description,
            billable: e.billable,
          ),
        );
      }
    }
    if (added.isEmpty) {
      rows.add(
        WeekCopyRow(task: task, lastWeek: lastWeek, copied: Duration.zero),
      );
      continue;
    }
    final log = [...task.timeLog, ...added];
    if (timeLogProblem(log) != null) {
      rows.add(
        WeekCopyRow(
          task: task,
          lastWeek: lastWeek,
          copied: Duration.zero,
          skip: WeekCopySkip.conflict,
        ),
      );
      continue;
    }
    newLogs[task.id] = sortTimeLog(log);
    rows.add(
      WeekCopyRow(
        task: task,
        lastWeek: lastWeek,
        copied: added.fold(
          Duration.zero,
          (s, e) => s + e.stop!.difference(e.start!),
        ),
      ),
    );
  }
  return WeekCopyPlan(rows: rows, newLogs: newLogs);
}

/// Rows added to a week without time, kept on the device per week (the
/// week's first day as the key). The newest [maxWeeks] weeks are kept.
class WeeklyAddedRows {
  WeeklyAddedRows([Map<String, List<String>>? byWeek])
    : _byWeek = {
        for (final MapEntry(:key, :value) in (byWeek ?? const {}).entries)
          key: [...value],
      };

  static const maxWeeks = 12;

  final Map<String, List<String>> _byWeek;

  factory WeeklyAddedRows.decode(String? raw) {
    if (raw == null || raw.isEmpty) return WeeklyAddedRows();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return WeeklyAddedRows();
      return WeeklyAddedRows({
        for (final MapEntry(:key, :value) in map.entries)
          if (key is String &&
              key.contains('|') &&
              Date.tryParse(key.split('|').last) != null &&
              value is List)
            key: [
              for (final id in value)
                if (id is String && id.isNotEmpty) id,
            ],
      });
    } on FormatException {
      return WeeklyAddedRows();
    }
  }

  String encode() => jsonEncode(_byWeek);

  /// The key of [companyId]'s week starting [weekStart]: ids are a company's
  /// own, so each company keeps its own rows.
  static String _key(String companyId, Date weekStart) =>
      '$companyId|${weekStart.toIso()}';

  /// The task ids added to the week starting [weekStart], in the order added.
  List<String> rowsFor(String companyId, Date weekStart) =>
      List.unmodifiable(_byWeek[_key(companyId, weekStart)] ?? const []);

  /// Adds [taskIds] to the week (each once, keeping the first place).
  void add(String companyId, Date weekStart, Iterable<String> taskIds) {
    final key = _key(companyId, weekStart);
    final list = _byWeek.remove(key) ?? <String>[];
    for (final id in taskIds) {
      if (id.isNotEmpty && !list.contains(id)) list.add(id);
    }
    _byWeek[key] = list;
    // The oldest weeks go first, whichever company they belong to; never the
    // one just added to.
    final keys = _byWeek.keys.toList()
      ..sort((a, b) => a.split('|').last.compareTo(b.split('|').last));
    while (keys.length > maxWeeks * 4) {
      final oldest = keys.removeAt(0);
      if (oldest == key) continue;
      _byWeek.remove(oldest);
    }
  }

  /// Every task id any week names.
  Set<String> get allTaskIds => {for (final l in _byWeek.values) ...l};

  void remove(String companyId, Date weekStart, String taskId) {
    final key = _key(companyId, weekStart);
    final list = _byWeek[key];
    if (list == null) return;
    list.remove(taskId);
    if (list.isEmpty) _byWeek.remove(key);
  }

  /// A task id renamed by a sync (an offline create's `tmp_` id) keeps its
  /// rows.
  void remap(String from, String to) {
    for (final list in _byWeek.values) {
      final i = list.indexOf(from);
      if (i < 0) continue;
      if (list.contains(to)) {
        list.removeAt(i);
      } else {
        list[i] = to;
      }
    }
  }
}

/// A saved set of weekly rows: tasks only, never hours.
class WeeklyTemplate {
  const WeeklyTemplate({
    required this.id,
    required this.name,
    required this.taskIds,
    this.companyId = '',
  });

  final String id;

  /// The company whose tasks it names.
  final String companyId;
  final String name;
  final List<String> taskIds;

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'tasks': taskIds,
    'company': companyId,
  };

  static WeeklyTemplate? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final tasks = json['tasks'];
    if (id is! String || id.isEmpty || name is! String || tasks is! List) {
      return null;
    }
    final company = json['company'];
    return WeeklyTemplate(
      id: id,
      name: name,
      taskIds: [
        for (final t in tasks)
          if (t is String && t.isNotEmpty) t,
      ],
      companyId: company is String ? company : '',
    );
  }

  WeeklyTemplate copyWith({String? name, List<String>? taskIds}) =>
      WeeklyTemplate(
        id: id,
        name: name ?? this.name,
        taskIds: taskIds ?? this.taskIds,
        companyId: companyId,
      );
}

/// Every saved template, in the order they were saved.
List<WeeklyTemplate> decodeWeeklyTemplates(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (WeeklyTemplate.fromJson(item) case final t?) t,
    ];
  } on FormatException {
    return const [];
  }
}

String encodeWeeklyTemplates(List<WeeklyTemplate> templates) =>
    jsonEncode([for (final t in templates) t.toJson()]);

/// The template's tasks that can still be a row: active and not invoiced,
/// in the template's order. A task the device does not hold is left out.
List<Task> templateRows(WeeklyTemplate template, Map<String, Task> tasksById) =>
    [
      for (final id in template.taskIds)
        if (tasksById[id] case final t?
            when !t.isInvoiced && !t.isDeleted && t.archivedAt == null)
          t,
    ];
