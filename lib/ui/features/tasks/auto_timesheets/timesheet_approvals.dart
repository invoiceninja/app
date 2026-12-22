import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;
import 'package:admin/domain/tasks/draft_rounding.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/timeline_lane.dart' show laneLog;
import 'package:admin/utils/notes_html.dart';

final _log = Logger('TimesheetApprovals');

/// A draft as the user saw it and approved it: its time and where it goes.
class DraftApproval {
  const DraftApproval({
    required this.spans,
    required this.destination,
    this.eventKey = '',
  });

  final List<TimeSpan> spans;
  final TimesheetDestination destination;

  /// The meeting it is (`DeviceEvent.logKey`), blank when it is not one.
  final String eventKey;
}

/// One task an approval changed, with what an Undo takes back.
class ApprovedChange {
  const ApprovedChange({
    required this.taskId,
    required this.created,
    required this.name,
    required this.entries,
    required this.drafts,
    this.rounded = const [],
    this.counted = Duration.zero,
  });

  final String taskId;
  final bool created;

  /// A new task's description as it was made, blank for an existing one.
  final String name;
  final List<TimeEntry> entries;
  final List<DraftApproval> drafts;

  /// Those of [entries] the server stores longer.
  final List<RoundedMark> rounded;

  /// Not in [entries], as the task counts it already (`FittedDrafts.counted`).
  final Duration counted;

  Iterable<TimeSpan> get spans => drafts.expand((d) => d.spans);
}

/// What an approval did, for the toast, the receipt and its one Undo.
class ApprovalOutcome {
  const ApprovalOutcome({
    required this.changes,
    required this.refused,
    this.roundedAway = const [],
    this.noRoom = const [],
  });

  final List<ApprovedChange> changes;

  /// Left as drafts, each with why: its task is invoiced or gone, the time is
  /// logged already, or (null) the save failed.
  final List<({DraftApproval draft, TimeLogReplaceResult? why})> refused;

  /// Those of [refused] the task's rounding would leave nothing of.
  final List<DraftApproval> roundedAway;

  /// Those of [refused] that, rounded, have no room beside the task's others.
  final List<DraftApproval> noRoom;

  List<DraftApproval> get approved => [for (final c in changes) ...c.drafts];

  /// The time as it was saved: with task rounding on it can be a little less
  /// than was drafted.
  List<TimeSpan> get saved => [
    for (final c in changes)
      for (final e in c.entries) (start: e.start!, end: e.stop!),
  ];
}

/// Turns approved drafts into time entries, and back
/// (docs/automatic-timesheets.md § Approving writes only what the user saw).
///
/// Every entry goes on through `TaskRepository.replaceTimeLog` or `create`,
/// so through the outbox, offline too. What reaches the server is the times
/// and a new task's name, which the user saw before approving: no app name,
/// window title or evidence.
class TimesheetApprovals {
  const TimesheetApprovals({
    required this.tasks,
    required this.firstStatusId,
    this.rounding,
    this.markMeetingLogged,
    this.unmarkMeetingLogged,
  });

  final TaskRepository tasks;

  /// The status a new task starts in; blank when the company has none.
  final Future<String> Function(String companyId) firstStatusId;

  /// How the server rounds the time of a task of the client (blank: none).
  final Future<TaskRounding> Function(String companyId, String clientId)?
  rounding;

  /// The device's record of logged meetings, so one approved here is not
  /// offered again by the Day view's own meetings to log.
  final Future<void> Function(String companyId, String key, String taskId)?
  markMeetingLogged;
  final Future<void> Function(String companyId, String key)?
  unmarkMeetingLogged;

  /// Approves [drafts] for [companyId]. Drafts going to one place are one
  /// save; one place failing never loses what the others did.
  /// [takenEvents] are meetings that already have a task: the server refuses
  /// a second one. [busy] is time still to be reviewed, which no entry may
  /// come to cover; [rounded], entries of earlier approvals the server stores
  /// longer; [roundings], from [roundingsFor], or each is looked up here.
  Future<ApprovalOutcome> approve({
    required String companyId,
    required List<DraftApproval> drafts,
    Set<String> takenEvents = const {},
    List<TimeSpan> busy = const [],
    RoundedUp rounded = const {},
    Map<String, TaskRounding> roundings = const {},
  }) async {
    final groups = <String, List<DraftApproval>>{};
    for (final d in drafts) {
      final to = d.destination;
      final key = to is NewTaskDestination ? '${to.key}|${to.name}' : to.key;
      groups.putIfAbsent(key, () => []).add(d);
    }
    final changes = <ApprovedChange>[];
    final refused = <({DraftApproval draft, TimeLogReplaceResult? why})>[];
    final roundedAway = <DraftApproval>[], noRoom = <DraftApproval>[];
    for (final MapEntry(key: place, value: all) in groups.entries) {
      var group = all;
      var entries = const <TimeEntry>[];
      var by = TaskRounding.none;
      var counted = Duration.zero;
      TimeLogReplaceResult? why;
      ({String taskId, bool created, String name})? saved;
      try {
        final to = all.first.destination;
        final task = to is ExistingTaskDestination
            ? await taskOf(companyId, to.taskId)
            : null;
        final client = to is NewTaskDestination
            ? to.clientId
            : task?.clientId ?? '';
        by = roundings[client] ?? await _roundingOf(companyId, client);
        final fitted = fitDrafts(
          [
            for (final d in all)
              [
                for (final s in d.spans)
                  (start: _second(s.start), end: _second(s.end)),
              ],
          ],
          task == null ? const [] : laneLog(task),
          by,
          rounded: rounded,
          taskId: task?.id ?? '',
          busy: [
            ...busy,
            for (final MapEntry(:key, :value) in groups.entries)
              if (key != place)
                for (final d in value) ...d.spans,
          ],
        );
        group = [
          for (final (i, d) in all.indexed)
            if (fitted.kept.contains(i)) d,
        ];
        for (final (i, d) in all.indexed) {
          if (fitted.kept.contains(i)) continue;
          final away = fitted.away.contains(i);
          final full = fitted.noRoom.contains(i);
          if (away) roundedAway.add(d);
          if (full) noRoom.add(d);
          refused.add((
            draft: d,
            why: away || full
                ? TimeLogReplaceResult.refused
                : TimeLogReplaceResult.changedElsewhere,
          ));
        }
        if (group.isEmpty) continue;
        entries = fitted.entries;
        counted = fitted.counted;
        (why, saved) = switch (to) {
          ExistingTaskDestination() => await _append(
            companyId,
            task,
            fitted.existing,
            entries,
          ),
          NewTaskDestination() => await _create(
            companyId,
            to,
            entries,
            _eventOf(group, [
              for (final MapEntry(:key, :value) in groups.entries)
                if (key != place) ...value,
            ], takenEvents),
          ),
        };
      } catch (e, st) {
        _failed('saving an approved draft', e, st);
      }
      if (saved == null) {
        refused.addAll([for (final d in group) (draft: d, why: why)]);
        continue;
      }
      changes.add(
        ApprovedChange(
          taskId: saved.taskId,
          created: saved.created,
          name: saved.name,
          entries: entries,
          drafts: group,
          counted: counted,
          rounded: [
            for (final e in entries)
              if (by.stored(e).stop case final stored?
                  when stored.isAfter(e.stop!))
                (
                  taskId: saved.taskId,
                  start: e.start!.millisecondsSinceEpoch,
                  end: e.stop!.millisecondsSinceEpoch,
                  stored: stored.millisecondsSinceEpoch,
                  seen: RoundedSeen.not,
                ),
          ],
        ),
      );
      for (final d in group) {
        if (d.eventKey.isEmpty) continue;
        try {
          await markMeetingLogged?.call(companyId, d.eventKey, saved.taskId);
        } catch (e, st) {
          _failed('marking a meeting logged', e, st);
        }
      }
    }
    return ApprovalOutcome(
      changes: changes,
      refused: refused,
      roundedAway: roundedAway,
      noRoom: noRoom,
    );
  }

  /// How the server rounds the time of each client's tasks [to] names, by
  /// client: asked first, as it can take seconds and what is checked before a
  /// save must not be old. One that fails is left out.
  Future<Map<String, TaskRounding>> roundingsFor(
    String companyId,
    Iterable<TimesheetDestination> to,
  ) async {
    if (rounding == null) return const {};
    final clients = <String>{};
    for (final d in to) {
      if (d is NewTaskDestination) clients.add(d.clientId);
      if (d is! ExistingTaskDestination) continue;
      try {
        final task = await taskOf(companyId, d.taskId);
        if (task != null) clients.add(task.clientId);
      } catch (e, st) {
        _failed('reading a task to round', e, st);
      }
    }
    final out = <String, TaskRounding>{};
    await Future.wait([
      for (final c in clients)
        () async {
          try {
            out[c] = await _roundingOf(companyId, c);
          } catch (e, st) {
            _failed('reading how time is rounded', e, st);
          }
        }(),
    ]);
    return out;
  }

  Future<TaskRounding> _roundingOf(String companyId, String clientId) async =>
      await rounding?.call(companyId, clientId) ?? TaskRounding.none;

  /// The meeting [group] is and no other task is or will be, else blank.
  static String _eventOf(
    List<DraftApproval> group,
    List<DraftApproval> others,
    Set<String> taken,
  ) {
    final key = group.first.eventKey;
    final alone =
        group.every((d) => d.eventKey == key) &&
        !taken.contains(key) &&
        others.every((d) => d.eventKey != key);
    return alone ? key : '';
  }

  /// The type only: a database error's text can carry a title.
  static void _failed(String what, Object e, StackTrace st) =>
      _log.warning('$what failed: ${e.runtimeType}', null, st);

  Future<(TimeLogReplaceResult, ({String taskId, bool created, String name})?)>
  _append(
    String companyId,
    Task? task,
    List<TimeEntry> existing,
    List<TimeEntry> entries,
  ) async {
    if (task == null) return (TimeLogReplaceResult.missing, null);
    final result = await tasks.replaceTimeLog(
      companyId: companyId,
      taskId: task.id,
      expected: laneLog(task),
      next: sortTimeLog([...existing, ...entries]),
    );
    if (result != TimeLogReplaceResult.saved) return (result, null);
    return (result, (taskId: task.id, created: false, name: ''));
  }

  Future<(TimeLogReplaceResult, ({String taskId, bool created, String name})?)>
  _create(
    String companyId,
    NewTaskDestination to,
    List<TimeEntry> entries,
    String eventKey,
  ) async {
    if (to.name.trim().isEmpty || timeLogProblem(entries) != null) {
      return (TimeLogReplaceResult.invalid, null);
    }
    final name = htmlFromPlainText(to.name);
    final draft = emptyTask().copyWith(
      description: name,
      clientId: to.clientId,
      projectId: to.projectId,
      statusId: await firstStatusId(companyId),
      timeLog: entries,
    );
    final saved = await tasks.create(
      companyId: companyId,
      // Its key keeps the phone from logging the meeting again.
      draft: eventKey.isEmpty
          ? draft
          : draft.copyWith(meta: TaskMeta(calendarEventId: eventKey)),
    );
    return (
      TimeLogReplaceResult.saved,
      (taskId: saved.entity.id, created: true, name: name),
    );
  }

  Future<Task?> taskOf(String companyId, String id) async =>
      (await tasks.getByIds(
        companyId: companyId,
        // Made offline, it may have synced since: its real id.
        ids: [await tasks.resolveId(id)],
      )).firstOrNull;

  /// Takes back [outcome]'s entries, and only those: anything else on the
  /// task stays, and so does an entry of ours the user has since described.
  /// Found by start and an end no further off than the server's rounding, so
  /// one the user has since stretched is left too. A task made
  /// here is archived once it is empty and still as made. The changes taken
  /// back; the others could not be.
  Future<List<ApprovedChange>> undo({
    required String companyId,
    required ApprovalOutcome outcome,
  }) async {
    final undone = <ApprovedChange>[];
    for (final c in outcome.changes.reversed) {
      try {
        final before = await taskOf(companyId, c.taskId);
        if (before == null) continue;
        final rounded = await _roundingOf(companyId, before.clientId);
        // Read again: asking for the client can take seconds.
        final task = await taskOf(companyId, c.taskId);
        if (task == null) continue;
        final log = laneLog(task);
        final off = rounded.on ? rounded.seconds : 0;
        bool ours(TimeEntry e) =>
            e.description.isEmpty &&
            c.entries.any((o) {
              final stop = e.stop;
              return stop != null &&
                  o.billable == e.billable &&
                  o.start!.isAtSameMomentAs(e.start!) &&
                  o.stop!.difference(stop).inSeconds.abs() <= off;
            });
        final left = [
          for (final e in log)
            if (!ours(e)) e,
        ];
        if (log.length - left.length != c.entries.length) continue;
        final result = await tasks.replaceTimeLog(
          companyId: companyId,
          taskId: task.id,
          expected: log,
          next: left,
        );
        if (result != TimeLogReplaceResult.saved) continue;
        undone.add(c);
        if (c.created && left.isEmpty && task.description == c.name) {
          try {
            await tasks.archive(companyId: companyId, id: task.id);
          } catch (e, st) {
            _failed('archiving an emptied task', e, st);
          }
        }
      } catch (e, st) {
        _failed('taking an approved draft back', e, st);
        continue;
      }
      for (final d in c.drafts) {
        if (d.eventKey.isEmpty) continue;
        try {
          await unmarkMeetingLogged?.call(companyId, d.eventKey);
        } catch (e, st) {
          _failed('offering a meeting again', e, st);
        }
      }
    }
    return undone;
  }

  /// To the whole second, as the server keeps times.
  static DateTime _second(DateTime t) => DateTime.fromMillisecondsSinceEpoch(
    t.millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );
}
