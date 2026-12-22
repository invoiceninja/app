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
