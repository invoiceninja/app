import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart'
    show NotifyAction, NotifyVariant;
import 'package:admin/ui/features/tasks/task_round_up_lookup.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_entry_selection.dart';
import 'package:admin/ui/features/tasks/widgets/edit/entry_bulk_dialogs.dart'
    show EntryOp;
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';

/// The last lane change, to put back.
class _Undo {
  _Undo({
    required this.taskId,
    required this.before,
    required this.beforeDue,
    required this.after,
    required this.afterDue,
  });

  final String taskId;
  final List<TimeEntry> before;
  final Date? beforeDue;
  final List<TimeEntry> after;
  final Date? afterDue;

  /// The toast that offers it.
  int? toast;
  bool used = false;
}

/// Saves what the timeline lane changes — each a task save through the
/// outbox, so it works offline — confirms it with a toast that can undo it,
/// and keeps the last one for ⌘Z / Ctrl+Z (docs/timeline-lane.md).
///
/// Every save and every undo goes through `TaskRepository.replaceTimeLog`,
/// which writes only over the log the change was worked out from: a sync
/// that lands mid-drag, or after the change, is never written over.
class TimelineEdits {
  TimelineEdits({
    required this.services,
    required this.companyId,
    this.military = false,
  });

  final Services services;
  final String companyId;
  final bool military;
  _Undo? _last;

  /// Every change whose toast may still offer its Undo.
  final List<_Undo> _offered = [];

  /// Takes away what [taskId]'s earlier toasts offer: its log has moved on, so
  /// they could no longer put theirs back. Another task's stays.
  void _withdraw(String taskId) {
    for (final u in _offered.where((u) => u.taskId == taskId)) {
      if (u.toast case final id?) services.toasts.dismiss(id);
    }
    _offered.removeWhere((u) => u.taskId == taskId);
  }

  bool get canUndo => _last != null;

  String _range(TimeEntry e) {
    String clock(DateTime? t) {
      final l = t?.toLocal();
      return l == null
          ? ''
          : formatTimeOfDay(l.hour, l.minute, military: military);
    }

    return e.stop == null
        ? clock(e.start)
        : '${clock(e.start)} – ${clock(e.stop)}';
  }

  /// The entry [after] has that [before] doesn't (a move, a resize, a new
  /// one), or the other way round for a removal.
  static TimeEntry? _changed(List<TimeEntry> before, List<TimeEntry> after) {
    for (final e in after) {
      if (!before.contains(e)) return e;
    }
    for (final e in before) {
      if (!after.contains(e)) return e;
    }
    return null;
  }

  /// Saves a lane change made to [block], after asking first for a removal
  /// when Confirm actions is on.
  Future<void> commit(
    BuildContext context,
    LaneBlock block,
    LaneEdit edit,
    LaneChange change,
  ) async {
    final task = block.task;
    final name = taskPrimaryLabel(task);
    if (change == LaneChange.remove && services.confirmActions.value) {
      final ok = await showConfirmActionDialog(
        context,
        title: context.tr('timeline_delete_entry'),
        subject: '$name\n${ltrValue(context, _range(block.entry))}',
        destructive: true,
        confirmLabel: context.tr('delete'),
      );
      if (!ok || !context.mounted) return;
    }
    final before = laneLog(task);
    var after = edit.log;
    final at = change == LaneChange.split
        ? _changed(before, after)?.stop
        : null;
    if (at != null) {
      // The line stands where the user put it; the split goes where the
      // server's rounding leaves both halves as they are.
      final rounding = await lookupLocalTaskRounding(
        services,
        companyId: companyId,
        clientId: task.clientId,
      );
      if (!context.mounted) return;
      final split = splitEntry(before, block.index, at, rounding: rounding);
      if (split == null || split.problem != null) {
        services.toasts.error(
          split == null
              ? context.tr('entries_split_too_short')
              : timeLogProblemMessage(context, split.problem!),
        );
        return;
      }
      after = split.log;
    }
    // Read now: the message is made once the save is done, when the lane may
    // be gone.
    final rtl = Directionality.of(context) == TextDirection.rtl;
    String ltr(String times) => rtl ? ltrIsolate(times) : times;
    await _save(
      context,
      taskId: task.id,
      before: before,
      beforeDue: task.dueDate,
      after: after,
      afterDue: edit.dueDate,
      message: (changed) => switch (change) {
        LaneChange.move => context.tr('timeline_moved', {
          'task': name,
          'range': changed == null ? '' : ltr(_range(changed)),
        }),
        LaneChange.resize => context.tr('timeline_resized', {
          'task': name,
          'range': changed == null ? '' : ltr(_range(changed)),
        }),
        LaneChange.remove => context.tr('timeline_removed', {'task': name}),
        LaneChange.split => context.tr('timeline_split', {
          'task': name,
          // The first half's end: where the entry was split.
          'time': changed?.stop == null
              ? ''
              : ltr(_range(changed!.copyWith(start: changed.stop, stop: null))),
        }),
      },
    );
  }

  /// Moves [task]'s entries that start on [from] to [to] at the same times
  /// (a month chip dropped on another day), a booking's due date with them.
  /// [dayLabel] names [to] in the toast.
  Future<void> moveDay(
    BuildContext context,
    Task task, {
    required Date from,
    required Date to,
    required String dayLabel,
  }) async {
    final edit = moveDayEntries(task, from: from, to: to, now: DateTime.now());
    if (edit == null) return;
    if (edit.problem != null) {
      services.toasts.error(timeLogProblemMessage(context, edit.problem!));
      return;
    }
    final name = taskPrimaryLabel(task);
    await _save(
      context,
      taskId: task.id,
      before: laneLog(task),
      beforeDue: task.dueDate,
      after: edit.log,
      afterDue: edit.dueDate,
      message: (_) =>
          context.tr('timeline_moved_day', {'task': name, 'day': dayLabel}),
    );
  }

  /// Runs [op] on each task's chosen entries (the Day view's selection bar,
  /// docs/entry-bulk-edit.md), checking every task first: one the server
  /// would refuse saves nothing. Each task is one save over the log it was
  /// worked out from; one task's change can be undone.
  Future<void> applyToGroups(
    BuildContext context,
    List<ChosenGroup> groups,
    EntryOp op,
  ) async {
    final edits = [for (final g in groups) (g, op(g.log, g.chosen))];
    for (final (_, edit) in edits) {
      if (edit.problem != null) {
        services.toasts.error(timeLogProblemMessage(context, edit.problem!));
        return;
      }
    }
    final count = groups.fold<int>(0, (n, g) => n + g.chosen.length);
    final message = context.tr(
      count == 1 ? 'entries_changed_one' : 'entries_changed',
      {'count': '$count'},
    );
    if (edits.length == 1) {
      final (g, edit) = edits.single;
      await applyLog(context, g, edit.log, message: message);
      return;
    }
    final l10n = Localization.of(context);
    String tr(String key, [Map<String, String>? params]) =>
        l10n?.lookup(key, params) ?? key;
    // Every task as stored now, before anything is saved: one invoiced or
    // changed by a sync meanwhile stops them all, rather than leaving some
    // changed and some not.
    for (final (g, _) in edits) {
      final stored = (await services.tasks.getByIds(
        companyId: companyId,
        ids: [g.task.id],
      )).firstOrNull;
      final TimeLogReplaceResult? stop = stored == null || stored.isDeleted
          ? TimeLogReplaceResult.missing
          : stored.isInvoiced
          ? TimeLogReplaceResult.refused
          : !_sameLog(laneLog(stored), g.log)
          ? TimeLogReplaceResult.changedElsewhere
          : null;
      if (stop != null) {
        _report(stop, tr);
        return;
      }
    }
    var saved = 0;
    for (final (g, edit) in edits) {
      TimeLogReplaceResult result;
      try {
        result = await services.tasks.replaceTimeLog(
          companyId: companyId,
          taskId: g.task.id,
          expected: g.log,
          next: edit.log,
        );
      } catch (_) {
        result = TimeLogReplaceResult.invalid;
      }
      if (result == TimeLogReplaceResult.saved) {
        saved++;
        _withdraw(g.task.id);
      }
    }
    _last = null;
    if (saved == edits.length) {
      services.toasts.success(message);
    } else {
      services.toasts.error(
        tr('entries_changed_partly', {
          'done': '$saved',
          'count': '${edits.length}',
        }),
      );
    }
  }

  static bool _sameLog(List<TimeEntry> a, List<TimeEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Saves [next] as [group]'s task's log, with Undo.
  Future<bool> applyLog(
    BuildContext context,
    ChosenGroup group,
    List<TimeEntry> next, {
    required String message,
  }) => _save(
    context,
    taskId: group.task.id,
    before: group.log,
    beforeDue: group.task.dueDate,
    after: next,
    afterDue: group.task.dueDate,
    message: (_) => message,
  );

  /// Saves [next] as [task]'s whole log, worked out from the log it holds
  /// now (a Time check fix), with Undo. Returns whether it was saved.
  Future<bool> saveLog(
    BuildContext context,
    Task task,
    List<TimeEntry> next, {
    required String message,
  }) => _save(
    context,
    taskId: task.id,
    before: laneLog(task),
    beforeDue: task.dueDate,
    after: next,
    afterDue: task.dueDate,
    message: (_) => message,
  );

  /// Saves a new entry's log on an existing task (the New entry form).
  /// Returns whether it was saved.
  Future<bool> logOn(
    BuildContext context, {
    required String taskId,
    required String taskName,
    required List<TimeEntry> before,
    required Date? due,
    required LaneEdit edit,
    required int minutes,
  }) => _save(
    context,
    taskId: taskId,
    before: before,
    beforeDue: due,
    after: edit.log,
    afterDue: edit.dueDate,
    message: (_) => context.tr('timeline_logged', {
      'duration': laneDurationLabel(minutes),
      'task': taskName,
    }),
  );

  Future<bool> _save(
    BuildContext context, {
    required String taskId,
    required List<TimeEntry> before,
    required Date? beforeDue,
    required List<TimeEntry> after,
    required Date? afterDue,
    required String Function(TimeEntry? changed) message,
  }) async {
    final l10n = Localization.of(context);
    String tr(String key) => l10n?.lookup(key) ?? key;
    final TimeLogReplaceResult result;
    try {
      result = await services.tasks.replaceTimeLog(
        companyId: companyId,
        taskId: taskId,
        expected: before,
        next: after,
        setDueDate: afterDue != beforeDue,
        dueDate: afterDue,
      );
    } catch (_) {
      services.toasts.error(tr('timeline_not_saved'));
      return false;
    }
    if (result != TimeLogReplaceResult.saved) {
      _report(result, tr);
      return false;
    }
    final undo = _Undo(
      taskId: taskId,
      before: before,
      beforeDue: beforeDue,
      after: after,
      afterDue: afterDue,
    );
    _last = undo;
    final text = message(_changed(before, after));
    _withdraw(taskId);
    undo.toast = services.toasts.show(
      variant: NotifyVariant.success,
      message: text,
      action: NotifyAction(tr('undo'), () => _undo(undo, tr)),
    );
    _offered.add(undo);
    return true;
  }

  void _report(TimeLogReplaceResult result, String Function(String) tr) {
    switch (result) {
      case TimeLogReplaceResult.changedElsewhere:
        services.toasts.info(tr('timeline_changed_elsewhere'));
      case TimeLogReplaceResult.refused:
        services.toasts.info(tr('timeline_invoiced'));
      case TimeLogReplaceResult.missing:
      case TimeLogReplaceResult.invalid:
        services.toasts.error(tr('timeline_not_saved'));
      case TimeLogReplaceResult.saved:
        break;
    }
  }

  /// Puts the last change back (⌘Z / Ctrl+Z), only while the task's time is
  /// still what it made it.
  Future<void> undoLast(BuildContext context) async {
    final u = _last;
    if (u == null) return;
    final l10n = Localization.of(context);
    await _undo(u, (key) => l10n?.lookup(key) ?? key);
  }

  Future<void> _undo(_Undo u, String Function(String) tr) async {
    if (u.used) return;
    u.used = true;
    if (identical(_last, u)) _last = null;
    // Undone by its chord, its toast has nothing left to offer.
    _withdraw(u.taskId);
    Future<TimeLogReplaceResult> putBack(List<TimeEntry> expected) =>
        services.tasks.replaceTimeLog(
          companyId: companyId,
          taskId: u.taskId,
          expected: expected,
          next: u.before,
          setDueDate: u.beforeDue != u.afterDue,
          dueDate: u.beforeDue,
        );
    TimeLogReplaceResult result;
    try {
      result = await putBack(u.after);
      if (result == TimeLogReplaceResult.changedElsewhere) {
        // Once the server has saved the change, the log is what it rounded
        // the change to: still ours to put back.
        final task = (await services.tasks.getByIds(
          companyId: companyId,
          // Made offline, it may have its real id by now.
          ids: [await services.tasks.resolveId(u.taskId)],
        )).firstOrNull;
        final rounding = await lookupLocalTaskRounding(
          services,
          companyId: companyId,
          clientId: task?.clientId ?? '',
        );
        if (rounding.on) {
          result = await putBack([for (final e in u.after) rounding.stored(e)]);
        }
      }
    } catch (_) {
      services.toasts.error(tr('timeline_not_saved'));
      return;
    }
    if (result == TimeLogReplaceResult.saved) {
      services.toasts.info(tr('timeline_undone'));
    } else {
      _report(result, tr);
    }
  }
}
