import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/time_entry.dart';

/// How the server rounds a task's time entries: each entry's end, on every save
/// and after it checked the log, up or down to [seconds]
/// (`TaskRepository::roundTimeLog`).
class TaskRounding {
  const TaskRounding({required this.seconds, required this.up});

  static const none = TaskRounding(seconds: 1, up: true);

  final int seconds;
  final bool up;

  bool get on => seconds > 1;

  /// [e] as the server stores it (`roundTimeLog`): its end moved, a running
  /// entry left alone. Rounding down, one step or less becomes nothing.
  TimeEntry stored(TimeEntry e) {
    final start = e.start, stop = e.stop;
    if (!on || start == null || stop == null) return e;
    final length = stop.difference(start).inSeconds;
    final steps = up
        ? (length / seconds).ceil()
        : length <= seconds
        ? 0
        : length ~/ seconds;
    return e.copyWith(stop: start.add(Duration(seconds: steps * seconds)));
  }
}

/// [added] as it can go onto a task that holds [existing], so that what the
/// server stores is the time worked, rounded once, and overlaps nothing: it
/// rounds each entry alone, after it checked the log, and refuses every later
/// save of a task whose entries overlap.
///
/// Pieces less than a step apart become one from the first start, as long as
/// they add up to. One that would be stored reaching into the next entry
/// starts earlier by less than a step where the task has room, else is cut to
/// the steps that fit. Null entries: a piece would be stored as nothing, now
/// ([away]) or on the next save, or has no room for one step.
({List<TimeEntry>? entries, bool away}) entriesForRounding(
  List<TimeEntry> added,
  List<TimeEntry> existing,
  TaskRounding rounding,
) {
  if (!rounding.on) return (entries: added, away: false);
  final step = Duration(seconds: rounding.seconds);
  Duration length(TimeEntry e) => e.stop!.difference(e.start!);
  final held = [
    for (final e in existing)
      if (e.start != null) rounding.stored(e),
  ];
  final joined = <TimeEntry>[];
  for (final e in added) {
    final last = joined.lastOrNull;
    if (last != null &&
        e.start!.difference(last.stop!) < step &&
        !held.any(
          (h) => !h.start!.isBefore(last.start!) && h.start!.isBefore(e.start!),
        )) {
      joined.last = last.copyWith(stop: last.stop!.add(length(e)));
    } else {
      joined.add(e);
    }
  }
  final out = <TimeEntry>[];
  for (final (i, e) in joined.indexed) {
    final stored = rounding.stored(e);
    if (length(rounding.stored(stored)) == Duration.zero) {
      return (entries: null, away: true);
    }
    DateTime? before, next = i + 1 < joined.length ? joined[i + 1].start : null;
    for (final h in [...held, if (out.isNotEmpty) rounding.stored(out.last)]) {
      if (h.start!.isBefore(e.start!)) {
        if (h.stop case final stop? when before?.isBefore(stop) ?? true) {
          before = stop;
        }
      } else if (next?.isAfter(h.start!) ?? true) {
        next = h.start;
      }
    }
    var start = before != null && before.isAfter(e.start!) ? before : e.start!;
    var most = length(stored);
    if (next != null && start.add(most).isAfter(next)) {
      final earlier = next.subtract(most);
      final a = earlier.toLocal(), b = e.start!.toLocal();
      if (!(before?.isAfter(earlier) ?? false) && a.day == b.day) {
        start = earlier;
      } else {
        final steps = next.difference(start).inSeconds ~/ rounding.seconds;
        if (steps < (rounding.up ? 1 : 2)) return (entries: null, away: false);
        most = step * steps;
      }
    }
    final worked = length(e);
    out.add(
      e.copyWith(start: start, stop: start.add(worked < most ? worked : most)),
    );
  }
  return (entries: out, away: false);
}

/// Resolved the way the server's `getSetting` does: the client's settings,
/// then its group's, then the company's — the first level that sets the key.
/// Pass whichever rows are loaded; a null level is skipped. The server's
/// defaults are `task_round_up = true`, `task_round_to_nearest = 1`.
TaskRounding taskRounding({
  Client? client,
  GroupSetting? group,
  Company? company,
}) {
  final seconds =
      _int(client?.settings?['task_round_to_nearest']) ??
      _int(group?.settings?['task_round_to_nearest']) ??
      company?.settings.taskRoundToNearest?.toInt() ??
      1;
  if (seconds <= 1) return TaskRounding.none;
  return TaskRounding(
    seconds: seconds,
    up:
        _bool(client?.settings?['task_round_up']) ??
        _bool(group?.settings?['task_round_up']) ??
        company?.settings.taskRoundUp ??
        true,
  );
}

/// The interval, in seconds, the server rounds a task's time entries *up* to
/// on every save (`TaskRepository::roundTimeLog`), or 1 when it doesn't round
/// up: `task_round_to_nearest` of 0 or 1, or `task_round_up` off (rounding
/// down never moves an end past the moment it was stopped). Resolved as
/// [taskRounding].
int taskRoundUpSeconds({
  Client? client,
  GroupSetting? group,
  Company? company,
}) {
  final r = taskRounding(client: client, group: group, company: company);
  return r.up ? r.seconds : 1;
}

/// A sparse settings map's value as the server reads it: absent, null or ''
/// means "inherit".
bool? _bool(Object? raw) => switch (raw) {
  final bool b => b,
  final num n => n != 0,
  final String s when s == 'true' || s == '1' => true,
  final String s when s == 'false' || s == '0' => false,
  _ => null,
};

int? _int(Object? raw) => switch (raw) {
  final num n => n.toInt(),
  final String s when s.trim().isNotEmpty => num.tryParse(s.trim())?.toInt(),
  _ => null,
};
