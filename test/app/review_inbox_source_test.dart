import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/review_inbox_source.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/repositories/bank_account_repository.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/expense_category_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/vendor_repository.dart';
import 'package:admin/data/services/bank_accounts_api.dart';
import 'package:admin/data/services/bank_transactions_api.dart';
import 'package:admin/data/services/expense_categories_api.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/vendors_api.dart';
import 'package:admin/domain/sync/mutation.dart';

import '_review_inbox_fixtures.dart';

class _FakeBankTransactionsApi implements BankTransactionsApi {
  final calls = <Map<String, String>>[];
  int pages = 1;

  @override
  Future<
    ({BankTransactionListApi data, int? cursorUpdatedAt, String? cursorId})
  >
  list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    calls.add({
      ...filters,
      'page': '$page',
      'since': '${sinceUpdatedAt ?? ''}',
    });
    return (
      data: BankTransactionListApi(
        data: [
          if (page <= pages)
            for (var i = 0; i < perPage; i++)
              lineApi('t_${page}_$i', date: '2026-12-01'),
        ],
      ),
      cursorUpdatedAt: null,
      cursorId: null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeExpensesApi implements ExpensesApi {
  final calls = <Map<String, String>>[];

  @override
  Future<({ExpenseListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    calls.add({
      ...filters,
      'page': '$page',
      'since': '${sinceUpdatedAt ?? ''}',
    });
    return (
      data: ExpenseListApi(data: [expenseApi('e_server')]),
      cursorUpdatedAt: null,
      cursorId: null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _NoVendors implements VendorsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _NoCategories implements ExpenseCategoriesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _NoAccounts implements BankAccountsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The review inbox's reads and coverage fetches over Drift
/// (docs/expense-review-inbox.md § The inbox screen and its controller).
void main() {
  late AppDatabase db;
  late _FakeBankTransactionsApi linesApi;
  late _FakeExpensesApi expensesApi;
  late BankTransactionRepository lines;
  late ExpenseRepository expenses;
  late DriftReviewInboxSource source;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    linesApi = _FakeBankTransactionsApi();
    expensesApi = _FakeExpensesApi();
    lines = BankTransactionRepository(db: db, api: linesApi);
    expenses = ExpenseRepository(db: db, api: expensesApi);
    source = DriftReviewInboxSource(
      db: db,
      transactions: lines,
      expenses: expenses,
      vendors: VendorRepository(db: db, api: _NoVendors()),
      categories: ExpenseCategoryRepository(db: db, api: _NoCategories()),
      bankAccounts: BankAccountRepository(db: db, api: _NoAccounts()),
      formatterFor: (_) async => throw UnimplementedError(),
      online: () async => true,
    );
  });
  tearDown(() => db.close());

  test('the transactions read are the window\'s live withdrawals only, in '
      'SQL', () async {
    for (final api in [
      lineApi('in', date: '2026-10-19'),
      lineApi('converted', date: '2026-12-01', statusId: '3'),
      lineApi('before', date: '2026-10-18'),
      lineApi('credit', baseType: kTransactionTypeCredit),
      lineApi('deleted', deleted: true),
      lineApi('archived', archived: true),
    ]) {
      await lines.applyUpdateResponse(companyId: reviewCo, serverResponse: api);
    }
    final from = reviewToday.addDays(-60); // 2026-10-19
    final rows = await source.watchTransactions(reviewCo, from).first;
    expect(rows.map((t) => t.id).toSet(), {'in', 'converted'});
  });

  test(
    'the expenses read are the live ones dated from the given day',
    () async {
      for (final api in [
        expenseApi('in', date: '2026-10-14'),
        expenseApi('before', date: '2026-10-13'),
        expenseApi('undated', date: ''),
        expenseApi('deleted', deleted: true),
        expenseApi('archived', archived: true),
      ]) {
        await expenses.applyUpdateResponse(
          companyId: reviewCo,
          serverResponse: api,
        );
      }
      final rows = await source
          .watchExpenses(reviewCo, reviewToday.addDays(-65))
          .first;
      expect(rows.map((e) => e.id).toSet(), {'in'});
      // A converted transaction's expense is read by id, whatever its date.
      final named = await source.watchExpensesByIds(reviewCo, {
        'before',
        'nope',
      }).first;
      expect(named.map((e) => e.id), ['before']);
    },
  );

  test(
    'an expense with a document upload queued counts as uploading',
    () async {
      await db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: reviewCo,
          entityType: 'expense',
          entityId: 'e1',
          mutationKind: MutationKind.documentUpload.wireName,
          payload: '{}',
          idempotencyKey: 'k1',
          createdAt: 1,
          nextAttemptAt: 1,
        ),
      );
      await db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: reviewCo,
          entityType: 'expense',
          entityId: 'e2',
          mutationKind: MutationKind.update.wireName,
          payload: '{}',
          idempotencyKey: 'k2',
          createdAt: 1,
          nextAttemptAt: 1,
        ),
      );
      expect(await source.watchUploadingExpenseIds(reviewCo).first, {'e1'});
    },
  );

  test('the coverage fetches put the inbox filters on the wire and page to '
      'the end, never through the delta cursor', () async {
    linesApi.pages = 2;
    final from = reviewToday.addDays(-60);
    await source.fetchTransactions(reviewCo, from, reviewToday);
    expect(linesApi.calls, hasLength(3), reason: 'two full pages, then none');
    final wire = linesApi.calls.first;
    expect(wire['client_status'], 'matched,unmatched,withdrawals');
    expect(wire['active_banks'], 'true');
    expect(wire['date_range'], '2026-10-19,2026-12-18');
    expect(wire['since'], '', reason: 'a narrowed fetch reads no cursor');

    await source.fetchExpenses(reviewCo, from.addDays(-5), reviewToday);
    final expenseWire = expensesApi.calls.single;
    expect(expenseWire['match_transactions'], 'true');
    expect(expenseWire['date_range'], '2026-10-14,2026-12-18');
    final stored = await source.watchExpenses(reviewCo, from).first;
    expect(stored.map((e) => e.id), contains('e_server'));
  });

  test('the date range is two ISO dates, comma-joined', () {
    expect(
      reviewDateRange(reviewToday.addDays(-1), reviewToday),
      '2026-12-17,2026-12-18',
    );
  });
}
