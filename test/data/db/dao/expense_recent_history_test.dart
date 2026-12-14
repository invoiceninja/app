// The reads behind New Expense's smarter defaults
// (lib/domain/expenses/expense_defaults.dart): a vendor's, and a client's,
// recent expenses. Company scoped, not deleted, in the window, newest first,
// capped, and answered from the parent's index rather than a company scan.

import 'package:drift/drift.dart' show Value;
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';

void main() {
  late AppDatabase db;
  late _SelectRecorder recorder;

  setUp(() async {
    recorder = _SelectRecorder();
    db = AppDatabase(NativeDatabase.memory().interceptWith(recorder));
    // Opens the store, so the indexes exist before the first plan.
    await db.customSelect('SELECT 1').getSingle();
  });
  tearDown(() => db.close());

  const since = Date(2025, 12, 14);

  Future<void> expense(
    String id, {
    String companyId = 'co',
    String vendorId = 'v1',
    String clientId = '',
    String date = '2026-06-01',
    bool deleted = false,
    bool dirty = false,
    int createdAt = 1,
  }) => db.expenseDao.upsert(
    ExpensesCompanion.insert(
      id: id,
      companyId: companyId,
      updatedAt: 1,
      createdAt: Value(createdAt),
      payload: '{}',
      vendorId: Value(vendorId),
      clientId: Value(clientId),
      date: Value(date),
      isDeleted: Value(deleted),
      isDirty: Value(dirty),
    ),
  );

  Future<List<String>> forVendor(String vendorId, {int limit = 50}) async => [
    for (final r in await db.expenseDao.recentForVendor(
      companyId: 'co',
      vendorId: vendorId,
      since: since,
      limit: limit,
    ))
      r.id,
  ];

  Future<List<String>> forClient(String clientId) async => [
    for (final r in await db.expenseDao.recentForClient(
      companyId: 'co',
      clientId: clientId,
      since: since,
    ))
      r.id,
  ];

  test('a vendor\'s expenses, newest first', () async {
    await expense('mar', date: '2026-03-01');
    await expense('nov', date: '2026-11-01');
    await expense('jun', date: '2026-06-01');
    expect(await forVendor('v1'), ['nov', 'jun', 'mar']);
  });

  test('leaves out deleted ones, another vendor\'s and another company\'s; '
      'keeps archived ones', () async {
    await expense('mine');
    await expense('gone', deleted: true);
    await expense('theirs', vendorId: 'v2');
    await expense('otherCo', companyId: 'co2');
    await db.expenseDao.upsert(
      ExpensesCompanion.insert(
        id: 'archived',
        companyId: 'co',
        updatedAt: 1,
        payload: '{}',
        vendorId: const Value('v1'),
        date: const Value('2026-05-01'),
        archivedAt: const Value(5),
      ),
    );
    expect(await forVendor('v1'), ['mine', 'archived']);
  });

  test('only the window: older and undated ones are out, the first day is '
      'in', () async {
    await expense('first', date: '2025-12-14');
    await expense('before', date: '2025-12-13');
    await expense('undated', date: '');
    expect(await forVendor('v1'), ['first']);
  });

  test('a same-day tie goes to the local edit, then the newer row', () async {
    await expense('older', createdAt: 1);
    await expense('newer', createdAt: 2);
    await expense('edited', dirty: true);
    expect(await forVendor('v1'), ['edited', 'newer', 'older']);
  });

  test('capped at the limit, keeping the newest', () async {
    for (var d = 1; d <= 9; d++) {
      await expense('d$d', date: '2026-07-0$d');
    }
    expect(await forVendor('v1', limit: 3), ['d9', 'd8', 'd7']);
  });

  test('a blank parent reads nothing', () async {
    await expense('noVendor', vendorId: '');
    expect(await forVendor(''), isEmpty);
    expect(await forClient(''), isEmpty);
  });

  test('a client\'s expenses, with the same rules', () async {
    await expense('a', clientId: 'c1', date: '2026-02-01');
    await expense('b', clientId: 'c1', date: '2026-08-01');
    await expense('gone', clientId: 'c1', deleted: true);
    await expense('old', clientId: 'c1', date: '2024-01-01');
    await expense('theirs', clientId: 'c2');
    await expense('otherCo', clientId: 'c1', companyId: 'co2');
    expect(await forClient('c1'), ['b', 'a']);
  });

  test('each read walks its parent\'s index, not the company', () async {
    final reads = <String, Future<Object?> Function()>{
      'idx_expenses_company_vendor_id': () => forVendor('v1'),
      'idx_expenses_company_client_id': () => forClient('c1'),
    };
    for (final MapEntry(key: index, value: read) in reads.entries) {
      recorder.selects.clear();
      await read();
      final (sql, args) = recorder.selects.firstWhere(
        (s) => s.$1.contains('FROM "expenses"'),
      );
      final plan = await db
          .customSelect(
            'EXPLAIN QUERY PLAN $sql',
            variables: [for (final a in args) drift.Variable(a)],
          )
          .get();
      final detail = plan.map((r) => r.data['detail'] as String).join(' | ');
      expect(detail, contains(index), reason: detail);
    }
  });
}

/// Every SELECT the database runs, with its arguments.
class _SelectRecorder extends drift.QueryInterceptor {
  final List<(String, List<Object?>)> selects = [];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    drift.QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add((statement, args));
    return executor.runSelect(statement, args);
  }
}
