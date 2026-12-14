import 'package:admin/app/services.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';

/// `DevicePrefKeys.invoiceTaskLines`: how tasks added to an invoice become
/// lines, remembered from the last choice on this device. Through its one
/// owner, `Services.invoiceTaskLinesPref`, so Device Settings' dropdown
/// follows a choice made in the Add items sheet.
abstract final class TaskLinesPref {
  static TaskLineGrouping read(Services services) =>
      TaskLineGrouping.fromId(services.invoiceTaskLinesPref.value);

  static Future<void> write(Services services, TaskLineGrouping g) =>
      services.invoiceTaskLinesPref.set(g.id);
}

/// User id → name for the company's users, for "grouped by person"'s
/// headings. The roster rides `/refresh`, so this reads Drift only.
Future<Map<String, String>> loadPersonNames(
  Services services,
  String companyId,
) async {
  final users = await services.user
      .watchAllForPicker(companyId: companyId)
      .first;
  return {
    for (final u in users)
      if (u.displayName.trim().isNotEmpty) u.id: u.displayName.trim(),
  };
}
