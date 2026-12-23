import 'dart:convert';

import 'package:collection/collection.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

/// The time logged on this device, so automatic timesheets knows it on a task
/// that isn't the user's own (docs/automatic-timesheets.md § Time on a task
/// that isn't yours): the server says who made a task, never who logged an
/// entry of it.

/// How many entries are remembered, the newest: weeks of work.
const int kLoggedHereKept = 600;

/// One entry logged here: by its task and start, in seconds since the epoch.
typedef LoggedHere = ({String companyId, String taskId, int start, bool timed});

/// The entries in [stored]; none for anything unreadable.
List<LoggedHere> parseLoggedHere(String stored) {
  if (stored.isEmpty) return const [];
  try {
    final json = jsonDecode(stored);
    if (json is! List) return const [];
    return [
      for (final e in json)
        if (e case [
          final String company,
          final String task,
          final int start,
          final int timed,
        ])
          (companyId: company, taskId: task, start: start, timed: timed == 1),
    ];
  } on FormatException {
    return const [];
  }
}

int? _secondOf(TimeEntry e) => switch (e.start?.millisecondsSinceEpoch) {
  final ms? => ms ~/ 1000,
  null => null,
};

/// A task's log as a save here found it and left it.
typedef LogSaved = ({
  String taskId,
  List<TimeEntry> before,
  List<TimeEntry> after,
});

/// [stored] after one save here, of one task or, where time moved between
/// tasks, of all of them. An entry it adds was logged here, by a timer
/// (`timed`) where it is the one running. One moved to another task or another
/// start stays what it was: someone else's, put right, is still theirs.
/// [realIds] are those of the tasks made offline that have synced since.
String recordLoggedHere(
  String stored, {
  required String companyId,
  required List<LogSaved> saved,
  Map<String, String> realIds = const {},
}) {
  final all = [
    for (final e in parseLoggedHere(stored))
      (
        companyId: e.companyId,
        taskId: realIds[e.taskId] ?? e.taskId,
        start: e.start,
        timed: e.timed,
      ),
  ];
  final gone = <(String, int)>[];
  final added = <(String, int)>[];
  final running = <(String, int)>{};
  for (final s in saved) {
    final id = realIds[s.taskId] ?? s.taskId;
    final had = {for (final e in s.before) ?_secondOf(e)};
    final has = {for (final e in s.after) ?_secondOf(e)};
    gone.addAll([for (final at in had.difference(has)) (id, at)]);
    added.addAll([for (final at in has.difference(had)) (id, at)]);
    for (final e in s.after) {
      if (e.isRunning) {
        if (_secondOf(e) case final at?) running.add((id, at));
      }
    }
  }
  if (gone.isEmpty && added.isEmpty) return stored;
  LoggedHere? marked((String, int) key) => all.firstWhereOrNull(
    (e) => e.companyId == companyId && e.taskId == key.$1 && e.start == key.$2,
  );
  LoggedHere mark((String, int) key, {required bool timed}) =>
      (companyId: companyId, taskId: key.$1, start: key.$2, timed: timed);

  final next = <LoggedHere>[];
  final left = [...gone];
  final fresh = <(String, int)>[];
  for (final key in added) {
    // Recorded already: a refused create saved again.
    if (marked(key) != null) continue;
    final from = left.firstWhereOrNull((g) => g.$2 == key.$2);
    if (from == null) {
      fresh.add(key);
      continue;
    }
    left.remove(from);
    if (marked(from) case final was?) next.add(mark(key, timed: was.timed));
  }
  // Of the rest, as many as went are those moved to another start.
  final moved = [for (final g in left) marked(g)];
  for (final (i, key) in fresh.indexed) {
    if (i < moved.length) {
      if (moved[i] case final was?) next.add(mark(key, timed: was.timed));
      continue;
    }
    next.add(mark(key, timed: running.contains(key)));
  }
  final out = {for (final g in gone) ?marked(g)};
  final kept = [
    for (final e in all)
      if (!out.contains(e)) e,
    ...next,
  ];
  return _encode(
    kept.skip(
      kept.length > kLoggedHereKept ? kept.length - kLoggedHereKept : 0,
    ),
  );
}

/// [stored] without what started before [oldest].
String pruneLoggedHere(String stored, DateTime oldest) {
  final all = parseLoggedHere(stored);
  final from = oldest.millisecondsSinceEpoch ~/ 1000;
  if (all.every((e) => e.start >= from)) return stored;
  return _encode(all.where((e) => e.start >= from));
}

String _encode(Iterable<LoggedHere> entries) => entries.isEmpty
    ? ''
    : jsonEncode([
        for (final e in entries)
          [e.companyId, e.taskId, e.start, e.timed ? 1 : 0],
      ]);

/// Time on another's task that may be the user's.
class MaybeLogged {
  const MaybeLogged({
    required this.span,
    required this.task,
    required this.clientId,
    required this.here,
  });

  final TimeSpan span;

  /// What the task is called.
  final String task;
  final String clientId;

  /// It was entered on this device.
  final bool here;
}

/// Which of [maybe] can be the time in [spans], to be logged for [clientId]:
/// five minutes of it or more. What was entered here can be it whoever it is
/// for; what others may have entered, only for the same client.
MaybeLogged? maybeLoggedOf(
  List<MaybeLogged> maybe,
  List<TimeSpan> spans, {
  required String clientId,
}) => maybe.firstWhereOrNull(
  (m) =>
      (m.here || (clientId.isNotEmpty && m.clientId == clientId)) &&
      spans.fold(Duration.zero, (sum, s) {
            final from = s.start.isAfter(m.span.start) ? s.start : m.span.start;
            final to = s.end.isBefore(m.span.end) ? s.end : m.span.end;
            return to.isAfter(from) ? sum + to.difference(from) : sum;
          }) >=
          kDraftMinLength,
);

/// What tasks that aren't the user's own say of their time: [ours] is logged,
/// [maybe] is for the user to say.
class LoggedOnOthers {
  const LoggedOnOthers({this.ours = const [], this.maybe = const []});

  final List<TimeSpan> ours;
  final List<MaybeLogged> maybe;
}

/// Reads [tasks], none of them the user's own. A timer started here is theirs
/// whoever has the task, and so is time entered here on a task nobody has.
/// Entered here on a colleague's, it can be the colleague's own; and on a task
/// nobody has, an entry from elsewhere can be the user's, from their phone.
/// [here] by the tasks' real ids.
LoggedOnOthers loggedOnOthers(
  Iterable<Task> tasks, {
  required Iterable<LoggedHere> here,
  required DateTime now,
  RoundedUp rounded = const {},
}) {
  final known = {for (final e in here) (e.taskId, e.start): e.timed};
  final ours = <TimeSpan>[];
  final maybe = <MaybeLogged>[];
  for (final t in tasks) {
    final nobodys = t.assignedUserId.isEmpty;
    for (final e in t.timeLog) {
      final timed = known[(t.id, _secondOf(e))];
      if (timed == null && !nobodys) continue;
      final spans = loggedSpansOf(
        [
          t.copyWith(timeLog: [e]),
        ],
        now: now,
        rounded: rounded,
      );
      if (timed != null && (timed || nobodys)) {
        ours.addAll(spans);
        continue;
      }
      for (final s in spans) {
        maybe.add(
          MaybeLogged(
            span: s,
            task: switch (taskNameOf(t)) {
              '' when t.number.isNotEmpty => '#${t.number}',
              final name => name,
            },
            clientId: t.clientId,
            here: timed != null,
          ),
        );
      }
    }
  }
  return LoggedOnOthers(ours: ours, maybe: maybe);
}
