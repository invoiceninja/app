// Shared fixtures for the review inbox's tests (docs/expense-review-inbox.md).

import 'dart:async';

import 'package:decimal/decimal.dart';

import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';

const reviewToday = Date(2026, 12, 18);
const reviewCo = 'co';
const receiptDoc = DocumentApi(id: 'd', name: 'receipt.jpg', size: 4000);

/// Expenses (16) + Transactions (256).
const int kExpensesAndTransactions = 16 | 256;

AuthSession reviewSession({
  String userId = 'me',
  String companyId = reviewCo,
  bool isAdmin = true,
  String permissions = '',
  int modules = kExpensesAndTransactions,
}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: userId,
  currentCompanyId: companyId,
  companies: [
    AuthCompany(
      id: companyId,
      name: 'Co',
      displayName: 'Co',
      permissions: permissions,
      isAdmin: isAdmin,
      isOwner: false,
      enabledModules: modules,
    ),
  ],
);

BankTransactionApi lineApi(
  String id, {
  String amount = '12.40',
  String date = '2026-12-12',
  String baseType = kTransactionTypeDebit,
  String statusId = kTransactionStatusUnmatched,
  String description = 'SQ *BLUE BOTTLE',
  String vendorId = '',
  String expenseId = '',
  String currencyId = '',
  String account = 'acct',
  bool deleted = false,
  bool archived = false,
}) => BankTransactionApi(
  id: id,
  amount: amount,
  date: date,
  baseType: baseType,
  statusId: statusId,
  description: description,
  vendorId: vendorId,
  expenseId: expenseId,
  currencyId: currencyId,
  bankIntegrationId: account,
  isDeleted: deleted,
  archivedAt: archived ? 1700000100 : 0,
  updatedAt: 1700000000,
);

BankTransaction line(
  String id, {
  String amount = '12.40',
  String date = '2026-12-12',
  String statusId = kTransactionStatusUnmatched,
  String description = 'SQ *BLUE BOTTLE',
  String expenseId = '',
  String currencyId = '',
  String account = 'acct',
}) => BankTransaction.fromApi(
  lineApi(
    id,
    amount: amount,
    date: date,
    statusId: statusId,
    description: description,
    expenseId: expenseId,
    currencyId: currencyId,
    account: account,
  ),
);

ExpenseApi expenseApi(
  String id, {
  String amount = '12.40',
  String date = '2026-12-12',
  String vendorId = 'v_blue',
  String currencyId = '',
  String categoryId = 'cat',
  String transactionId = '',
  List<DocumentApi>? documents = const [receiptDoc],
  bool deleted = false,
  bool archived = false,
}) => ExpenseApi(
  id: id,
  number: id,
  amount: amount,
  date: date,
  vendorId: vendorId,
  currencyId: currencyId,
  categoryId: categoryId,
  transactionId: transactionId,
  documents: documents,
  isDeleted: deleted,
  archivedAt: archived ? 1700000100 : 0,
  createdAt: 1700000000,
  updatedAt: 1700000000,
);

Expense expense(
  String id, {
  String amount = '12.40',
  String date = '2026-12-12',
  String vendorId = 'v_blue',
  String currencyId = '',
  String categoryId = 'cat',
  List<DocumentApi>? documents = const [receiptDoc],
}) => Expense.fromApi(
  expenseApi(
    id,
    amount: amount,
    date: date,
    vendorId: vendorId,
    currencyId: currencyId,
    categoryId: categoryId,
    documents: documents,
  ),
);

final usd = Currency(
  id: '1',
  name: 'US Dollar',
  code: 'USD',
  symbol: r'$',
  precision: 2,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.one,
);

final eur = Currency(
  id: '3',
  name: 'Euro',
  code: 'EUR',
  symbol: '€',
  precision: 2,
  thousandSeparator: '.',
  decimalSeparator: ',',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.parse('0.9'),
);

/// A value a fake watch replays to each new subscriber, then follows.
class Live<T> {
  Live(this.value);

  T value;
  final _changes = StreamController<T>.broadcast();

  Stream<T> get stream async* {
    yield value;
    yield* _changes.stream;
  }

  void set(T next) {
    value = next;
    _changes.add(next);
  }
}

/// A [ReviewInboxSource] over in-memory values.
class FakeReviewInboxSource implements ReviewInboxSource {
  final transactions = Live<List<BankTransaction>>(const []);
  final expenses = Live<List<Expense>>(const []);
  final claims = Live<BankLinkClaims>(BankLinkClaims.none);
  final uploading = Live<Set<String>>(const {});
  final withChanges = Live<Set<String>>(const {});
  final vendors = Live<List<({String id, String name})>>(const [
    (id: 'v_blue', name: 'Blue Bottle'),
  ]);
  final accounts = Live<List<({String id, String name})>>(const [
    (id: 'acct', name: 'Chase'),
  ]);
  final hasCategories = Live<bool>(false);

  Map<String, DuplicateMatch> duplicateMatches = const {};
  Map<String, String> remap = const {};
  bool online = true;
  int generation = 0;

  @override
  int get dataGeneration => generation;

  /// What the device holds beyond the window, by id (pruning reads it too).
  final extraTransactions = <BankTransaction>[];
  final extraExpenses = <Expense>[];

  @override
  Future<List<BankTransaction>> transactionsByIds(
    String companyId,
    Set<String> ids,
  ) async => [
    for (final t in [...transactions.value, ...extraTransactions])
      if (ids.contains(t.id)) t,
  ];

  @override
  Future<List<Expense>> expensesByIds(
    String companyId,
    Set<String> ids,
  ) async => [
    for (final e in [...expenses.value, ...extraExpenses])
      if (ids.contains(e.id)) e,
  ];

  /// When set, every run's company context throws it.
  Object? runError;

  /// Every `companyContext` call: one per run.
  int runs = 0;
  int transactionsWatched = 0;

  /// When set, a run's duplicates wait for this.
  Completer<void>? holdDuplicates;

  final transactionFetches = <(Date, Date)>[];
  final expenseFetches = <(Date, Date)>[];
  Completer<void>? holdFetches;
  Object? fetchError;

  @override
  Stream<List<BankTransaction>> watchTransactions(String companyId, Date from) {
    transactionsWatched++;
    return transactions.stream;
  }

  @override
  Stream<List<Expense>> watchExpenses(String companyId, Date from) =>
      expenses.stream;

  @override
  Stream<List<Expense>> watchExpensesByIds(String companyId, Set<String> ids) =>
      expenses.stream.map(
        (rows) => [
          for (final e in rows)
            if (ids.contains(e.id)) e,
        ],
      );

  @override
  Stream<BankLinkClaims> watchClaims(String companyId) => claims.stream;

  @override
  Stream<Set<String>> watchUploadingExpenseIds(String companyId) =>
      uploading.stream;

  @override
  Stream<Set<String>> watchExpensesWithChanges(String companyId) =>
      withChanges.stream;

  @override
  Stream<List<({String id, String name})>> watchVendors(String companyId) =>
      vendors.stream;

  @override
  Stream<List<({String id, String name})>> watchBankAccounts(
    String companyId,
  ) => accounts.stream;

  @override
  Stream<bool> watchHasCategories(String companyId) => hasCategories.stream;

  @override
  Future<ReviewCompanyContext> companyContext(String companyId) async {
    runs++;
    if (runError != null) throw runError!;
    return (currencyId: '1', currencies: {'1': usd, '3': eur});
  }

  @override
  Future<Map<String, DuplicateMatch>> duplicates({
    required String companyId,
    required List<Expense> expenses,
    required String companyCurrencyId,
    required String keptBothJson,
  }) async {
    final hold = holdDuplicates;
    final answer = duplicateMatches;
    if (hold != null) await hold.future;
    return answer;
  }

  @override
  Future<Map<String, String>> resolveTempIds(Set<String> ids) async => {
    for (final id in ids)
      if (remap[id] case final real?) id: real,
  };

  @override
  Future<bool> isOnline() async => online;

  @override
  Future<void> fetchTransactions(String companyId, Date from, Date to) async {
    transactionFetches.add((from, to));
    await holdFetches?.future;
    if (fetchError != null) throw fetchError!;
  }

  @override
  Future<void> fetchExpenses(String companyId, Date from, Date to) async {
    expenseFetches.add((from, to));
    await holdFetches?.future;
    if (fetchError != null) throw fetchError!;
  }
}
