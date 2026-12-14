import 'package:admin/app/services.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';

/// `DevicePrefKeys.invoiceTaskLines`: how tasks added to an invoice become
/// lines, remembered from the last choice on this device. Read when the Add
/// items sheet, the Add to invoice dialog or the Invoice action starts, and
/// written when the user picks, so nothing app-wide has to hold it.
abstract final class TaskLinesPref {
  static TaskLineGrouping read(DevicePrefsStore prefs) =>
      TaskLineGrouping.fromId(prefs.read(DevicePrefKeys.invoiceTaskLines));

  static Future<void> write(DevicePrefsStore prefs, TaskLineGrouping g) =>
      prefs.write(DevicePrefKeys.invoiceTaskLines, g.id);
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
