import 'package:decimal/decimal.dart';

import 'package:admin/app/services.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/expenses/expense_markup_default.dart';

/// `DevicePrefKeys.invoiceExpenseLines`: how expenses added to an invoice
/// become lines, remembered from the last choice on this device, as
/// `TaskLinesPref` remembers the task lines. Through its one owner,
/// `Services.invoiceExpenseLinesPref`.
abstract final class ExpenseLinesPref {
  static ExpenseLineGrouping read(Services services) =>
      ExpenseLineGrouping.fromId(services.invoiceExpenseLinesPref.value);

  static Future<void> write(Services services, ExpenseLineGrouping g) =>
      services.invoiceExpenseLinesPref.set(g.id);
}

/// Category id → name and vendor id → name, for the expense lines'
/// headings: archived ones included, and a blank name left blank (never an
/// id). Both are local reads; a failed one leaves its map empty, and a run
/// the map can't name goes under the unnamed heading
/// (`expensesToLineItems`).
Future<({Map<String, String> categories, Map<String, String> vendors})>
loadExpenseLineNames(Services services, String companyId) async {
  var categories = const <String, String>{};
  var vendors = const <String, String>{};
  try {
    categories = await services.expenseCategories.namesOf(companyId: companyId);
  } catch (_) {}
  try {
    vendors = await services.vendors.headingNames(companyId: companyId);
  } catch (_) {}
  return (categories: categories, vendors: vendors);
}

/// The user's default expense markup for [companyId] (Expense Settings), or
/// null for none. A failed read is none: billing must never stop for it.
Future<Decimal?> readExpenseMarkupDefault(
  Services services,
  String companyId,
) async {
  try {
    return ExpenseMarkupDefault.fromSettings(
      await services.userSettings.getSettings(companyId),
    );
  } catch (_) {
    return null;
  }
}
