import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/bank_account_repository.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/expense_category_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/vendor_repository.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/utils/formatting.dart';

/// The most pages a coverage fetch reads (50 rows each): past it the window
/// is busier than the inbox can usefully show, and the device keeps what it
/// has.
const int kReviewCoverageMaxPages = 20;

/// The transactions a coverage fetch asks for: withdrawals not yet converted
/// (`BankTransactionFilters::client_status` ANDs the statuses with the
/// type). The repository adds `active_banks=true` itself.
const Set<String> kReviewTransactionStatuses = {
  'unmatched',
  'matched',
  'withdrawals',
};

/// The review inbox's reads, from Drift through the repositories, and its
/// coverage fetches through each repository's `ensurePageLoaded`.
class DriftReviewInboxSource implements ReviewInboxSource {
  DriftReviewInboxSource({
    required this.db,
    required this.transactions,
    required this.expenses,
    required this.vendors,
    required this.categories,
    required this.bankAccounts,
    required this.formatterFor,
    required this.online,
  });

  final AppDatabase db;
  final BankTransactionRepository transactions;
  final ExpenseRepository expenses;
  final VendorRepository vendors;
  final ExpenseCategoryRepository categories;
  final BankAccountRepository bankAccounts;
  final Future<Formatter> Function(String companyId) formatterFor;
  final Future<bool> Function() online;

  @override
  Stream<List<BankTransaction>> watchTransactions(
    String companyId,
    Date from,
  ) => transactions.watchReviewWindow(
    companyId: companyId,
    fromIso: from.toIso(),
  );

  @override
  Stream<List<Expense>> watchExpenses(String companyId, Date from) =>
      expenses.watchReviewWindow(companyId: companyId, fromIso: from.toIso());

  @override
  Stream<List<Expense>> watchExpensesByIds(String companyId, Set<String> ids) =>
      expenses.watchByIds(companyId: companyId, ids: ids);

  @override
  Stream<BankLinkClaims> watchClaims(String companyId) =>
      transactions.watchLinkClaims(companyId: companyId);

  @override
  Stream<Set<String>> watchUploadingExpenseIds(String companyId) =>
      db.outboxDao.watchUploadingEntityIds(
        companyId: companyId,
        entityType: expenses.entityTypeName,
      );

  @override
  Stream<Set<String>> watchExpensesWithChanges(String companyId) =>
      db.outboxDao.watchEntityIdsWithChanges(
        companyId: companyId,
        entityType: expenses.entityTypeName,
      );

  @override
  Stream<List<({String id, String name})>> watchVendors(String companyId) =>
      vendors.watchActiveNames(companyId: companyId);

  @override
  Stream<List<({String id, String name})>> watchBankAccounts(
    String companyId,
  ) => bankAccounts
      .watchAll(companyId: companyId)
      .map((rows) => [for (final a in rows) (id: a.id, name: a.name)]);

  @override
  Stream<bool> watchHasCategories(String companyId) => categories
      .watchActive(companyId: companyId)
      .map((rows) => rows.isNotEmpty)
      .distinct();

  @override
  Future<ReviewCompanyContext> companyContext(String companyId) async {
    final f = await formatterFor(companyId);
    return (currencyId: f.settings.currencyId, currencies: f.currencies);
  }

  @override
  Future<Map<String, DuplicateMatch>> duplicates({
    required String companyId,
    required List<Expense> expenses,
    required String companyCurrencyId,
    required String keptBothJson,
  }) => this.expenses.olderDuplicates(
    companyId: companyId,
    expenses: expenses,
    companyCurrencyId: companyCurrencyId,
    keptBothJson: keptBothJson,
  );

  @override
  Future<Map<String, String>> resolveTempIds(Set<String> ids) =>
      db.idRemapDao.resolveAllAnyType(ids);

  @override
  Future<bool> isOnline() => online();

  @override
  int get dataGeneration => db.dataGeneration;

  @override
  Future<List<BankTransaction>> transactionsByIds(
    String companyId,
    Set<String> ids,
  ) => transactions.byIds(companyId: companyId, ids: ids);

  @override
  Future<List<Expense>> expensesByIds(String companyId, Set<String> ids) =>
      expenses.byIds(companyId: companyId, ids: ids);

  @override
  Future<void> fetchTransactions(String companyId, Date from, Date to) =>
      _pageAll(
        (page) => transactions.ensurePageLoaded(
          companyId: companyId,
          page: page,
          extraFilters: {
            'client_status': kReviewTransactionStatuses,
            'date_range': {reviewDateRange(from, to)},
          },
        ),
      );

  @override
  Future<void> fetchExpenses(String companyId, Date from, Date to) => _pageAll(
    (page) => expenses.ensurePageLoaded(
      companyId: companyId,
      page: page,
      // The expenses a transaction could still be linked to, as React's
      // link picker asks (`ExpenseFilters::match_transactions`).
      extraFilters: {
        'match_transactions': {'true'},
        'date_range': {reviewDateRange(from, to)},
      },
    ),
  );

  static Future<void> _pageAll(Future<bool> Function(int page) load) async {
    for (var page = 1; page <= kReviewCoverageMaxPages; page++) {
      if (!await load(page)) return;
    }
  }
}

/// The server's `date_range` filter for [from] … [to] (`QueryFilters::
/// date_range`: two dates, comma-joined, on the `date` column).
String reviewDateRange(Date from, Date to) => '${from.toIso()},${to.toIso()}';
