import 'package:decimal/decimal.dart';

import 'package:admin/app/services.dart';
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
