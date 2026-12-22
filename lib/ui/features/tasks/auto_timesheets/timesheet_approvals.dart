import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;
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
  });

  final String taskId;
  final bool created;

  /// A new task's description as it was made, blank for an existing one.
  final String name;
  final List<TimeEntry> entries;
  final List<DraftApproval> drafts;

  Iterable<TimeSpan> get spans => drafts.expand((d) => d.spans);
}

/// What an approval did, for the toast, the receipt and its one Undo.
class ApprovalOutcome {
  const ApprovalOutcome({
    required this.changes,
    required this.refused,
    this.roundedAway = false,
  });

  final List<ApprovedChange> changes;

  /// Left as drafts, each with why: its task is invoiced or gone, the time is
  /// logged already, or (null) the save failed.
  final List<({DraftApproval draft, TimeLogReplaceResult? why})> refused;

  /// Some was refused because the task's rounding would leave nothing of it.
  final bool roundedAway;

  List<DraftApproval> get approved => [for (final c in changes) ...c.drafts];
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
  /// a second one.
  Future<ApprovalOutcome> approve({
    required String companyId,
    required List<DraftApproval> drafts,
    Set<String> takenEvents = const {},
  }) async {
    final groups = <String, List<DraftApproval>>{};
    for (final d in drafts) {
      final to = d.destination;
      final key = to is NewTaskDestination ? '${to.key}|${to.name}' : to.key;
      groups.putIfAbsent(key, () => []).add(d);
    }
    final changes = <ApprovedChange>[];
    final refused = <({DraftApproval draft, TimeLogReplaceResult? why})>[];
    var roundedAway = false;
    for (final group in groups.values) {
      var entries = sortTimeLog([
        for (final d in group)
          for (final s in d.spans)
            if (_second(s.end).isAfter(_second(s.start)))
              TimeEntry(start: _second(s.start), stop: _second(s.end)),
      ]);
      TimeLogReplaceResult? why;
      ({String taskId, bool created, String name})? saved;
      try {
        final fitted = await _fitted(
          companyId,
          group.first.destination,
          entries,
        );
        entries = fitted.entries ?? const [];
        if (fitted.away) roundedAway = true;
        (why, saved) = entries.isEmpty
            ? (
                fitted.away
                    ? TimeLogReplaceResult.refused
                    : TimeLogReplaceResult.invalid,
                null,
              )
            : switch (group.first.destination) {
                ExistingTaskDestination(:final taskId) => await _append(
                  companyId,
                  taskId,
                  entries,
                ),
                final NewTaskDestination to => await _create(
                  companyId,
                  to,
                  entries,
                  _eventOf(group, groups.values, takenEvents),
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
    );
  }

  /// [entries] as they can go where [to] says, its time rounded by the server.
  Future<({List<TimeEntry>? entries, bool away})> _fitted(
    String companyId,
    TimesheetDestination to,
    List<TimeEntry> entries,
  ) async {
    final task = to is ExistingTaskDestination
        ? await taskOf(companyId, to.taskId)
        : null;
    return entriesForRounding(
      entries,
      task == null ? const [] : laneLog(task),
      await _roundingOf(
        companyId,
        to is NewTaskDestination ? to.clientId : task?.clientId ?? '',
      ),
    );
  }

  Future<TaskRounding> _roundingOf(String companyId, String clientId) async =>
      await rounding?.call(companyId, clientId) ?? TaskRounding.none;

  /// The meeting [group] is and no other task is or will be, else blank.
  static String _eventOf(
    List<DraftApproval> group,
    Iterable<List<DraftApproval>> all,
    Set<String> taken,
  ) {
    final key = group.first.eventKey;
    final alone =
        group.every((d) => d.eventKey == key) &&
        !taken.contains(key) &&
        all.every((g) => g == group || g.every((d) => d.eventKey != key));
    return alone ? key : '';
  }

  /// The type only: a database error's text can carry a title.
  static void _failed(String what, Object e, StackTrace st) =>
      _log.warning('$what failed: ${e.runtimeType}', null, st);

  Future<(TimeLogReplaceResult, ({String taskId, bool created, String name})?)>
  _append(String companyId, String taskId, List<TimeEntry> entries) async {
    final task = await taskOf(companyId, taskId);
    if (task == null) return (TimeLogReplaceResult.missing, null);
    final before = laneLog(task);
    final result = await tasks.replaceTimeLog(
      companyId: companyId,
      taskId: task.id,
      expected: before,
      next: sortTimeLog([...before, ...entries]),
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
        final task = await taskOf(companyId, c.taskId);
        if (task == null) continue;
        final log = laneLog(task);
        final rounded = await _roundingOf(companyId, task.clientId);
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
