import 'package:collection/collection.dart'
    show IterableIntegerExtension, ListEquality;

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/tasks/task_merge.dart';
import 'package:admin/domain/tasks/task_time_move.dart';
import 'package:admin/domain/tasks/time_up_to.dart';

/// How a merge or a move ended: null for done, else the localization key of
/// what to tell the user — one of [kTaskMergeQueued] for done offline,
/// waiting to sync.
typedef TaskMergeResult = String?;

/// The results that mean the merge or the move was queued offline: done on
/// this device, sent in order when it is back online.
const Set<String> kTaskMergeQueued = {
  'merged_tasks_queued',
  'moved_time_queued',
};

/// Merges tasks, or moves time between two, a step at a time, so that no time
/// is ever lost: each step is taken only once the server has the one before
/// it.
///
/// 1. Every task is read from the server: one whose time this device has not
///    got all of must not be emptied.
/// 2. The task kept is saved with all the time, and read back. A save that
///    wasn't taken is withdrawn, or it would go later and leave the time in
///    two tasks.
/// 3. Each of the others is read once more. Unless its time has changed
///    meanwhile it is emptied, and archived. Not deleted, which asks for a
///    password; emptied, or a report would count its time twice.
///
/// One of the others that can't be finished is left as it is, its time in two
/// tasks, and the user is told.
///
/// A move ([moveTime]) goes the same way: the time is in its new task, and read
/// back, before it leaves the old one.
///
/// Every save here is of the server's copy, and takes the place of a change to
/// the task still waiting to be sent. So a task with one is left alone.
///
/// **Offline** there is no server to read, so the merge or the move is worked
/// out from this device's copies, changes waiting to be sent included, and
/// queued as one outbox batch (`TaskRepository.queueMerge` / `saveInOrder`):
/// the task gaining the time first, the ones losing it after, each waiting on
/// the one before and dying if it fails. Time is then never lost nor counted
/// twice by this device's own saves (docs/entry-bulk-edit.md).
class TaskMerger {
  const TaskMerger({
    required this.tasks,
    required this.fetch,
    required this.awaitRow,
    required this.withdraw,
    required this.isOnline,
    required this.isCurrentCompany,
  });

  final TaskRepository tasks;

  /// One task as the server has it.
  final Future<Task> Function(String id) fetch;

  /// The server's answer to a queued change.
  final Future<SyncRowResult> Function(int rowId) awaitRow;

  /// Takes back a queued change that has not reached the server.
  final Future<void> Function(int rowId) withdraw;
  final Future<bool> Function() isOnline;

  /// Whether the company the tasks are in is still the one signed in to.
  final bool Function() isCurrentCompany;

  Future<TaskMergeResult> merge({
    required String companyId,
    required String keepId,
    required List<String> otherIds,
  }) async {
    if (!await isOnline()) {
      return _queueMerge(companyId, keepId: keepId, otherIds: otherIds);
    }
    final Task keep;
    final others = <Task>[];
    try {
      keep = await fetch(keepId);
      for (final id in otherIds) {
        if (!isCurrentCompany()) return 'error';
        others.add(await fetch(id));
      }
    } catch (_) {
      return 'merge_tasks_failed';
    }
    if (!isCurrentCompany()) return 'error';
    if (await _unsent(companyId, [keepId, ...otherIds])) {
      return 'sync_first_generic';
    }
    final problem = taskMergeProblem([keep, ...others]);
    if (problem != null) return problem.messageKey;

    final merged = mergedTask(keep, others);
    if (!await _save(companyId, merged)) return 'merge_tasks_failed';
    if (!await _has(keepId, merged.timeLog)) return 'merge_tasks_partly';

    var finished = true;
    for (final task in others) {
      if (!await _finish(companyId, task)) finished = false;
    }
    return finished ? null : 'merge_tasks_partly';
  }

  /// Moves [entries] from one task to another.
  Future<TaskMergeResult> moveTime({
    required String companyId,
    required String fromId,
    required String toId,
    required List<TimeEntry> entries,
  }) async {
    if (!await isOnline()) {
      return _queueMove(
        companyId,
        fromId: fromId,
        toId: toId,
        entries: entries,
      );
    }
    final Task from;
    final Task to;
    try {
      from = await fetch(fromId);
      if (!isCurrentCompany()) return 'error';
      to = await fetch(toId);
    } catch (_) {
      return 'move_time_failed';
    }
    if (!isCurrentCompany()) return 'error';
    if (await _unsent(companyId, [fromId, toId])) return 'sync_first_generic';
    final moved = moveTimeEntries(from: from, to: to, entries: entries);
    if (moved.problemKey != null) return moved.problemKey;

    if (!await _save(companyId, moved.to!)) return 'move_time_failed';
    if (!await _has(toId, moved.to!.timeLog) ||
        !await _has(fromId, from.timeLog) ||
        // One made while this ran: the save is of the whole task.
        await _unsent(companyId, [fromId]) ||
        !await _save(companyId, moved.from!)) {
      return 'move_time_partly';
    }
    return null;
  }

  /// Moves [entries] from a task to a new one like it, and returns the new
  /// one as the server has it (docs/invoice-task-lines.md § Billing a task up
  /// to the month's end). Online only, as [moveTime] goes: the new task has
  /// the time, read back, before the old one loses it. When the old one is
  /// sure to keep it, the new one is deleted again.
  Future<({Task? made, TaskMergeResult problemKey})> splitOff({
    required String companyId,
    required String fromId,
    required List<TimeEntry> entries,
  }) async {
    ({Task? made, String? problemKey}) no(String key) =>
        (made: null, problemKey: key);
    if (!await isOnline()) return no('move_time_offline');
    final Task from;
    try {
      from = await fetch(fromId);
    } catch (_) {
      return no('move_time_failed');
    }
    if (!isCurrentCompany()) return no('error');
    if (await _unsent(companyId, [fromId])) return no('sync_first_generic');
    if (from.isInvoiced || from.isDeleted) return no('move_time_locked');
    final rest = [...from.timeLog];
    for (final entry in entries) {
      if (!rest.remove(entry)) return no('bill_time_changed');
    }

    final tempId = tasks.mintTempId();
    final created = await _send(
      () async => (await tasks.create(
        companyId: companyId,
        draft: taskLike(from, timeLog: entries),
        existingTempId: tempId,
      )).outboxRowId,
    );
    final id = await tasks.resolveId(tempId);
    if (!_took(created) || id == tempId) {
      // One that may yet be made has the time as well, until it is checked.
      return no(
        await _unsent(companyId, [tempId]) || id != tempId
            ? 'move_time_partly'
            : 'move_time_failed',
      );
    }
    // Takes the new task back: safe only while nothing that takes its time off
    // the old one can still arrive.
    Future<({Task? made, String? problemKey})> undo() async => no(
      isCurrentCompany() && await _delete(companyId, id)
          ? 'move_time_failed'
          : 'move_time_partly',
    );
    final Task made;
    try {
      made = await fetch(id);
      final old = await fetch(fromId);
      if (!_sameLog(made, entries) ||
          !_sameLog(old, from.timeLog) ||
          old.isInvoiced ||
          old.isDeleted ||
          // A timer started on it since, say: the save below is of the whole
          // task, and takes the place of a change still waiting.
          await _unsent(companyId, [fromId])) {
        return await undo();
      }
    } catch (_) {
      return undo();
    }

    final answer = await _send(
      () async => (await tasks.save(
        companyId: companyId,
        task: from.copyWith(timeLog: rest),
      )).outboxRowId,
    );
    if (_took(answer)) return (made: made, problemKey: null);
    if (_refused(answer)) {
      // Withdrawn, the local copy is still without the time, and its next
      // save would send it so.
      try {
        await tasks.refreshByIds(companyId: companyId, ids: [fromId]);
      } catch (_) {}
      return undo();
    }
    // Anything else may have been taken, or may be yet.
    return no('move_time_partly');
  }

  Future<List<Task>?> _local(String companyId, List<String> ids) async {
    final found = await tasks.getByIds(companyId: companyId, ids: ids);
    final byId = {for (final t in found) t.id: t};
    final out = <Task>[];
    for (final id in ids) {
      final t = byId[id];
      if (t == null) return null;
      out.add(t);
    }
    return out;
  }

  /// Whether any of [ids] is still in an earlier offline move or merge (a
  /// batch row in any state): a second one would take the task's row out of
  /// that batch, so the side losing time could go without the side gaining
  /// it (docs/entry-bulk-edit.md).
  Future<TaskMergeResult> _inBatch(String companyId, List<String> ids) async {
    var waiting = false;
    for (final id in ids) {
      for (final r in await tasks.db.outboxDao.rowsForEntity(
        companyId: companyId,
        entityType: tasks.entityTypeName,
        entityId: id,
      )) {
        if (r.batchId == null) continue;
        // One that failed or may have failed goes nowhere by itself.
        if (r.state == 'dead' || r.state == 'unconfirmed') {
          return 'time_move_failed_first';
        }
        waiting = true;
      }
    }
    return waiting ? 'time_move_still_queued' : null;
  }

  /// Moves each source's entries to [toId]: online one source at a time, as
  /// [moveTime]; offline as one batch, the target first, so no source is
  /// emptied unless the target took its time. A result per source id.
  Future<Map<String, TaskMergeResult>> moveTimeFromMany({
    required String companyId,
    required String toId,
    required Map<String, List<TimeEntry>> sources,
  }) async {
    if (await isOnline()) {
      return {
        for (final MapEntry(key: fromId, value: entries) in sources.entries)
          fromId: await moveTime(
            companyId: companyId,
            fromId: fromId,
            toId: toId,
            entries: entries,
          ),
      };
    }
    final result = await _queueMoveMany(companyId, toId, sources);
    return {for (final id in sources.keys) id: result};
  }

  Future<TaskMergeResult> _queueMoveMany(
    String companyId,
    String toId,
    Map<String, List<TimeEntry>> sources,
  ) async {
    if (!isCurrentCompany()) return 'error';
    final ids = [toId, ...sources.keys];
    final busy = await _inBatch(companyId, ids);
    if (busy != null) return busy;
    final all = await _local(companyId, ids);
    if (all == null) return 'move_time_failed';
    var to = all.first;
    final froms = <Task>[];
    for (final from in all.skip(1)) {
      final moved = moveTimeEntries(
        from: from,
        to: to,
        entries: sources[from.id]!,
      );
      if (moved.problemKey != null) return moved.problemKey;
      to = moved.to!;
      froms.add(moved.from!);
    }
    await tasks.saveInOrder(companyId: companyId, tasks: [to, ...froms]);
    return 'moved_time_queued';
  }

  Future<TaskMergeResult> _queueMerge(
    String companyId, {
    required String keepId,
    required List<String> otherIds,
  }) async {
    if (!isCurrentCompany()) return 'error';
    final busy = await _inBatch(companyId, [keepId, ...otherIds]);
    if (busy != null) return busy;
    final all = await _local(companyId, [keepId, ...otherIds]);
    if (all == null) return 'merge_tasks_failed';
    final problem = taskMergeProblem(all);
    if (problem != null) return problem.messageKey;
    final keep = all.first, others = all.sublist(1);
    await tasks.queueMerge(
      companyId: companyId,
      keep: mergedTask(keep, others),
      others: others,
    );
    return 'merged_tasks_queued';
  }

  Future<TaskMergeResult> _queueMove(
    String companyId, {
    required String fromId,
    required String toId,
    required List<TimeEntry> entries,
  }) async {
    if (!isCurrentCompany()) return 'error';
    final busy = await _inBatch(companyId, [fromId, toId]);
    if (busy != null) return busy;
    final both = await _local(companyId, [fromId, toId]);
    if (both == null) return 'move_time_failed';
    final moved = moveTimeEntries(from: both[0], to: both[1], entries: entries);
    if (moved.problemKey != null) return moved.problemKey;
    await tasks.saveInOrder(
      companyId: companyId,
      tasks: [moved.to!, moved.from!],
    );
    return 'moved_time_queued';
  }

  /// Whether an edit of any of [ids] has yet to reach the server, one it
  /// refused included: that is the user's to fix or discard.
  Future<bool> _unsent(String companyId, List<String> ids) async {
    for (final id in ids) {
      if (await tasks.db.outboxDao.hasEditRowForEntity(
        companyId: companyId,
        entityType: tasks.entityTypeName,
        entityId: id,
      )) {
        return true;
      }
    }
    return false;
  }

  /// Whether the server's copy of [id] holds just the time in [log].
  Future<bool> _has(String id, List<TimeEntry> log) async {
    if (!isCurrentCompany()) return false;
    try {
      return const ListEquality<TimeEntry>().equals(
        (await fetch(id)).timeLog,
        log,
      );
    } catch (_) {
      return false;
    }
  }

  /// Empties and archives [task], whose time the kept task now has.
  Future<bool> _finish(String companyId, Task task) async {
    if (!await _has(task.id, task.timeLog)) return false;
    if (task.timeLog.isNotEmpty &&
        !await _save(companyId, task.copyWith(timeLog: const []))) {
      return false;
    }
    try {
      if (task.archivedAt == null) {
        await tasks.archive(companyId: companyId, id: task.id);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _save(String companyId, Task task) async => _took(
    await _send(
      () async =>
          (await tasks.save(companyId: companyId, task: task)).outboxRowId,
    ),
  );

  Future<bool> _delete(String companyId, String id) async => _took(
    await _send(() async {
      await tasks.delete(companyId: companyId, id: id);
      return (await tasks.db.outboxDao.rowsForEntity(
        companyId: companyId,
        entityType: tasks.entityTypeName,
        entityId: id,
      )).map((r) => r.id).max;
    }),
  );

  bool _took(SyncRowResult? answer) =>
      answer?.outcome == SyncRowOutcome.success;

  /// Whether the server answered that it did not make the change: no answer,
  /// or an error of its own, leaves it open.
  bool _refused(SyncRowResult? answer) =>
      answer?.outcome == SyncRowOutcome.validationFailed ||
      switch (answer?.statusCode) {
        final code? => code >= 400 && code < 500 && code != 408,
        null => false,
      };

  bool _sameLog(Task task, List<TimeEntry> log) =>
      const ListEquality<TimeEntry>().equals(task.timeLog, log);

  /// The server's answer to the change [queue] makes, null when there was no
  /// asking: one it didn't take is withdrawn.
  Future<SyncRowResult?> _send(Future<int> Function() queue) async {
    int? rowId;
    try {
      rowId = await queue();
      final answer = await awaitRow(rowId);
      if (_took(answer)) return answer;
      // One that may already be there waits for the user, in the Outbox.
      if (answer.outcome != SyncRowOutcome.unconfirmed) await withdraw(rowId);
      return answer;
    } catch (_) {
      if (rowId != null) await withdraw(rowId);
    }
    return null;
  }
}
