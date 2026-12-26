import 'dart:async';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';

/// What an [ExpenseEditViewModel] reads from the app, shared by the full form
/// (`ExpenseEditScreen`) and the short one an invoice opens
/// (`showExpenseCreateDialog`), so a category, a tax or a receipt fills in the
/// same way in both.

/// New Expense's category and Should be invoiced from the vendor's and
/// client's history (docs/expense-value-sources.md).
ExpenseHistoryLookup expenseHistoryLookup(
  Services services,
  String companyId,
) => ExpenseHistoryLookup(
  vendorExpenses: (vendorId) => services.expenses.expenseHistoryForVendor(
    companyId: companyId,
    vendorId: vendorId,
  ),
  clientExpenses: (clientId) => services.expenses.expenseHistoryForClient(
    companyId: companyId,
    clientId: clientId,
  ),
  fetchedVendorExpenses: (vendorId) => services.expenses
      .fetchedExpenseHistoryForVendor(companyId: companyId, vendorId: vendorId),
  fetchedClientExpenses: (clientId) => services.expenses
      .fetchedExpenseHistoryForClient(companyId: companyId, clientId: clientId),
  lastVendorCategory: (vendorId) => services.expenses.lastCategoryForVendor(
    companyId: companyId,
    vendorId: vendorId,
  ),
  rules: () => services.transactionRules.watchAll(companyId: companyId).first,
  usableCategoryIds: () async => {
    for (final c
        in await services.expenseCategories
            .watchActive(companyId: companyId)
            .first)
      c.id,
  },
  vendorName: (vendorId) async =>
      (await services.vendors.watch(companyId: companyId, id: vendorId).first)
          ?.name ??
      '',
  clientName: (clientId) async =>
      (await services.clients.watch(companyId: companyId, id: clientId).first)
          ?.displayName ??
      '',
);

/// Remembers which expense a receipt file went to, for the duplicate check
/// (docs/expense-duplicates.md).
void Function(Iterable<String> fingerprints, String expenseId)
expenseFingerprintRecorder(Services services, String companyId) =>
    (fingerprints, expenseId) => unawaited(
      services.receiptFingerprints.set(
        recordReceiptFingerprints(
          services.receiptFingerprints.value,
          companyId,
          fingerprints,
          expenseId,
        ),
      ),
    );

/// What a receipt read is matched against (docs/receipt-ocr.md).
/// [localization] is captured by the caller: the context is built after an
/// await, when a `BuildContext` may be gone.
Future<ReceiptFillContext> Function() expenseReceiptFillContext(
  Services services,
  String companyId,
  Localization? localization,
) => () async {
  final company = await services.company.watchCompany(companyId).first;
  final rates = await services.taxRates.watchAll(companyId: companyId).first;
  return ReceiptFillContext(
    enabledTaxTiers: company?.enabledExpenseTaxRates ?? 0,
    taxRates: [
      for (final r in rates) (name: r.name, rate: numToDecimal(r.rate)),
    ],
    currencies: services.statics.currencies,
    companyCurrencyId: company?.settings.currencyId ?? '',
    receiptNote: (number) =>
        localization?.lookup('receipt_number_note', {'number': number}) ??
        'Receipt #$number',
  );
};
