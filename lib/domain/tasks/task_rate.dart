import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';

/// Resolve a task's effective hourly rate via the Invoice Ninja cascade:
///
///   `task.rate → project.taskRate → client.settings.default_task_rate →
///    group.settings.default_task_rate → company.settings.default_task_rate`
///
/// as the server's `Task::getRate` does. On a task or a project 0 means "not
/// set": theirs is a plain number, 0 until someone types one. On a client or a
/// group only a missing or blank value does: theirs is an override, so 0 is a
/// client who isn't charged, and stops the cascade (docs/tasks-views.md). Pass
/// whichever related entities are loaded; `null` levels are skipped. The
/// result is what an invoice line
/// derived from this task should cost — a task left at rate 0 under a company
/// (or client / project) default invoices at the inherited rate, not $0.
Decimal resolveTaskRate({
  required Task task,
  Project? project,
  Client? client,
  GroupSetting? group,
  Company? company,
}) => resolveTaskRateWithSource(
  task: task,
  project: project,
  client: client,
  group: group,
  company: company,
).rate;

/// The level of the task-rate cascade a resolved rate came from.
/// [none] means nothing up the cascade sets one: the rate is the task's own,
/// which is then zero.
enum TaskRateSource { task, project, client, group, company, none }

/// [resolveTaskRate] together with the level that answered — what the task
/// edit form names under a blank Rate field ("From project"). One walk of the
/// cascade, so the figure and its source can never disagree.
({Decimal rate, TaskRateSource source}) resolveTaskRateWithSource({
  required Task task,
  Project? project,
  Client? client,
  GroupSetting? group,
  Company? company,
}) {
  if (task.rate > Decimal.zero) {
    return (rate: task.rate, source: TaskRateSource.task);
  }
  if (project != null && project.taskRate > Decimal.zero) {
    return (rate: project.taskRate, source: TaskRateSource.project);
  }
  final clientRate = overriddenTaskRate(client?.settings);
  if (clientRate != null) {
    return (rate: clientRate, source: TaskRateSource.client);
  }
  final groupRate = overriddenTaskRate(group?.settings);
  if (groupRate != null) {
    return (rate: groupRate, source: TaskRateSource.group);
  }
  final companyRate = company?.settings.defaultTaskRate;
  if (companyRate != null && companyRate > 0) {
    final parsed = Decimal.tryParse(companyRate.toString());
    if (parsed != null) return (rate: parsed, source: TaskRateSource.company);
  }
  return (rate: task.rate, source: TaskRateSource.none);
}

/// The `default_task_rate` a client's or a group's sparse settings set, 0
/// included. They are raw JSON, where the value may be a `num` or a `String`.
/// Null when absent, blank, unparseable or negative: the level sets none.
Decimal? overriddenTaskRate(Map<String, dynamic>? settings) {
  final raw = settings?['default_task_rate'];
  if (raw == null) return null;
  final parsed = Decimal.tryParse(raw.toString());
  return (parsed != null && parsed >= Decimal.zero) ? parsed : null;
}
