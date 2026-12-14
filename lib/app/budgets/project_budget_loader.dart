import 'package:admin/app/services.dart';
import 'package:admin/domain/tasks/budget_standing.dart';

/// Loads what [projectId]'s budgets are measured against, from Drift: the
/// project, its tasks on this device, and its client, group and company for
/// the rate cascade. Null when the project is unknown or has no budget.
Future<ProjectBudgetInputs?> loadProjectBudget(
  Services services, {
  required String companyId,
  required String projectId,
}) async {
  if (projectId.isEmpty) return null;
  final project = await services.projects
      .watch(companyId: companyId, id: projectId)
      .first;
  if (project == null) return null;
  final probe = ProjectBudgetInputs(project: project, tasks: const []);
  if (!probe.hasBudget) return null;
  final tasks = await services.tasks
      .watchForProject(
        companyId: companyId,
        projectId: projectId,
        // The server counts archived tasks' time in the project's hours.
        includeArchived: true,
      )
      .first;
  final company = await services.company.get(companyId);
  final client = project.clientId.isEmpty
      ? null
      : await services.clients
            .watchByRealId(companyId: companyId, id: project.clientId)
            .first;
  final group = (client == null || client.groupSettingsId.isEmpty)
      ? null
      : await services.groupSettings
            .watchByRealId(companyId: companyId, id: client.groupSettingsId)
            .first;
  return ProjectBudgetInputs(
    project: project,
    tasks: tasks,
    client: client,
    group: group,
    company: company,
  );
}
