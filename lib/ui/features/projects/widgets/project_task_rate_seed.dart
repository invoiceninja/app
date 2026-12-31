import 'package:decimal/decimal.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/domain/tasks/task_rate.dart';
import 'package:admin/ui/features/projects/view_models/project_edit_view_model.dart';

/// Reads `company.settings.default_task_rate` off the company stream and seeds
/// it as a new project's task rate (React parity): the full New Project screen
/// and the quick create dialog (`showProjectCreateDialog`) both call it.
/// Bails if the VM was disposed before the (usually cached) company resolved.
/// Read from `rawSettings` — the typed `CompanySettings` subset doesn't carry
/// this field.
Future<void> seedCompanyTaskRate(
  Services services,
  String companyId,
  ProjectEditViewModel vm,
) async {
  final company = await services.company.watchCompany(companyId).first;
  if (vm.isDisposed) return;
  final raw = company?.rawSettings['default_task_rate'];
  final rate = raw is num ? raw.toDouble() : null;
  if (rate != null && rate > 0) {
    vm.seedDefaultTaskRate(Decimal.parse(rate.toString()));
  }
}

/// Gives a new project the rate the [client] just picked for it sets, its own
/// or its group's (React's client resolver knows only its own), in place of
/// the company's seeded one. Nothing changes when neither sets any. A rate of
/// 0, a client who isn't charged, leaves the project's blank, and its tasks
/// then bill at the client's.
///
/// [rateEdited], asked when the rate is known, keeps one the user typed.
Future<void> seedClientTaskRate(
  Services services,
  String companyId,
  ProjectEditViewModel vm,
  Client? client, {
  bool Function()? rateEdited,
}) async {
  if (client == null) return;
  var rate = overriddenTaskRate(client.settings);
  if (rate == null && client.groupSettingsId.isNotEmpty) {
    final groups = await services.groupSettings
        .watchAll(companyId: companyId)
        .first;
    for (final g in groups) {
      if (g.id == client.groupSettingsId) rate = overriddenTaskRate(g.settings);
    }
    if (vm.isDisposed || vm.draft.clientId != client.id) return;
  }
  if (rate == null || (rateEdited?.call() ?? false)) return;
  vm.setDefaultTaskRate(rate);
}
