import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// Why tasks can't be merged: the localization key that says so.
enum TaskMergeProblem {
  /// A task on an invoice, deleted, or with its timer running.
  notMergeable('merge_tasks_not_mergeable'),

  /// Tasks of two clients: the time would be billed to the wrong one.
  differentClients('merge_tasks_different_clients'),

  /// Two entries at once, which the server refuses in one task.
  overlap('merge_tasks_overlap');

  const TaskMergeProblem(this.messageKey);
  final String messageKey;
}

/// Why [tasks] can't be made into one, or null when they can.
TaskMergeProblem? taskMergeProblem(List<Task> tasks) {
  if (tasks.any((t) => t.isDeleted || t.isInvoiced || t.isRunning)) {
    return TaskMergeProblem.notMergeable;
  }
  final clients = {
    for (final t in tasks)
      if (t.clientId.isNotEmpty) t.clientId,
  };
  if (clients.length > 1) return TaskMergeProblem.differentClients;
  if (timeLogProblem([for (final t in tasks) ...t.timeLog]) != null) {
    return TaskMergeProblem.overlap;
  }
  return null;
}

/// [keep] with the time of every one of [others], and their descriptions under
/// its own (invoiceninja/invoiceninja#12286). Its rate, project and status
/// stand; a client or project it has not got comes from them.
Task mergedTask(Task keep, List<Task> others) {
  final descriptions = <String>[];
  for (final t in [keep, ...others]) {
    final text = t.description.trim();
    if (text.isNotEmpty && !descriptions.contains(text)) descriptions.add(text);
  }
  final clientId = _first([keep.clientId, for (final t in others) t.clientId]);
  // A project only with the client it belongs to, which is the one client all
  // the tasks have.
  final projectId = keep.clientId.isEmpty || keep.projectId.isEmpty
      ? _first([keep.projectId, for (final t in others) t.projectId])
      : keep.projectId;
  return keep.copyWith(
    clientId: clientId,
    projectId: projectId,
    description: descriptions.join('\n'),
    timeLog: sortTimeLog([
      ...keep.timeLog,
      for (final t in others) ...t.timeLog,
    ]),
    estimatedSeconds: [
      keep,
      ...others,
    ].fold(0, (sum, t) => sum + t.estimatedSeconds),
  );
}

String _first(List<String> ids) =>
    ids.firstWhere((id) => id.isNotEmpty, orElse: () => '');
