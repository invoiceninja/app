import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/db/dao/expense_dao.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/ui/features/expenses/view_models/expense_list_view_model.dart';

/// First coverage for `ExpenseListViewModel`. Mirrors
/// `client_list_view_model_test.dart` — fake API + real in-memory repository.
///
/// Expenses are one of the VMs that widen `isValidColumnId` beyond the column
/// catalogue (it also accepts `updated_at`), which makes the
/// `isValidColumnId(defaultSortField)` check worth pinning: `isValidColumnId`
/// is the sort gate, and a default that fails it makes the list silently load
/// nothing.
class _FakeExpensesApi implements ExpensesApi {
  final Map<int, List<ExpenseApi>> pages = {};
  final List<({int page, String? search, Map<String, String> filters})> calls =
      [];
  Object? nextError;

  @override
  Future<({ExpenseListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    calls.add((
      page: page,
      search: search,
      filters: Map<String, String>.from(filters),
    ));
    if (nextError != null) {
      final err = nextError;
      nextError = null;
      throw err!;
    }
    final rows = pages[page] ?? const <ExpenseApi>[];
    return (
      data: ExpenseListApi(data: rows),
      cursorUpdatedAt: rows.isNotEmpty ? rows.last.updatedAt : null,
      cursorId: rows.isNotEmpty ? rows.last.id : null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

ExpenseApi _row(String id) => ExpenseApi(id: id, updatedAt: 100);

/// Counts the list's duplicate runs.
class _CountingExpenseRepository extends ExpenseRepository {
  _CountingExpenseRepository({required super.db, required super.api});

  int duplicateRuns = 0;

  @override
  Future<Map<String, DuplicateMatch>> olderDuplicates({
    required String companyId,
    required List<Expense> expenses,
    required String companyCurrencyId,
    Set<String> Function(String expenseId)? dismissedFor,
    String keptBothJson = '',
  }) {
    duplicateRuns++;
    return super.olderDuplicates(
      companyId: companyId,
      expenses: expenses,
      companyCurrencyId: companyCurrencyId,
      dismissedFor: dismissedFor,
      keptBothJson: keptBothJson,
    );
  }
}

void main() {
  late AppDatabase db;
  late _FakeExpensesApi api;
  late ExpenseRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    api = _FakeExpensesApi();
    repo = ExpenseRepository(db: db, api: api);
  });
  tearDown(() async => db.close());

  ExpenseListViewModel vmFor() {
    final vm = ExpenseListViewModel(
      repo: repo,
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
      companyId: 'co',
      searchDebounce: const Duration(milliseconds: 1),
      persistDebounce: const Duration(milliseconds: 1),
    );
    addTearDown(vm.dispose);
    return vm;
  }

  /// The constructor kicks off an unawaited initial load; every test settles
  /// before asserting so tearDown can't close the DB mid-flight.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Past the duplicate flags' 300 ms debounce, and their store read.
  Future<void> settleDuplicates() async {
    await settle();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await settle();
  }

  group('initial load', () {
    test('fetches page 1 on construction and exposes the rows', () async {
      api.pages[1] = [_row('e1'), _row('e2')];

      final vm = vmFor();
      await settle();

      expect(api.calls, hasLength(1));
      expect(api.calls.single.page, 1);
      expect(vm.items.map((e) => e.id), ['e1', 'e2']);
    });

    test('captures a fetch error, and retryInitial clears it', () async {
      api.nextError = Exception('boom');

      final vm = vmFor();
      await settle();
      expect(vm.initialError, isNotNull);

      api.pages[1] = [_row('e1')];
      await vm.retryInitial();
      await settle();

      expect(vm.initialError, isNull);
      expect(vm.items.map((e) => e.id), ['e1']);
    });
  });

  group('possible duplicates', () {
    ExpenseApi twin(String id, int createdAt, {String date = '2026-12-12'}) =>
        ExpenseApi(
          id: id,
          number: id,
          vendorId: 'v1',
          amount: '59.99',
          date: date,
          createdAt: createdAt,
          updatedAt: 100,
        );

    test('flags the newer of two alike expenses only, and drops the flag '
        'once the pair is kept', () async {
      api.pages[1] = [
        twin('old', 1700000000),
        twin('new', 1700500000, date: '2026-12-14'),
        // Same vendor and amount, but a week away: not a match.
        twin('far', 1700900000, date: '2026-12-21'),
      ];
      final kept = ValueNotifier<String>('');
      addTearDown(kept.dispose);
      final vm = ExpenseListViewModel(
        repo: repo,
        navStateDao: db.navStateDao,
        userSettings: UserSettingsRepository(db: db),
        companyId: 'co',
        searchDebounce: const Duration(milliseconds: 1),
        persistDebounce: const Duration(milliseconds: 1),
        duplicatesKept: kept,
        companyCurrencyId: () async => '1',
      );
      addTearDown(vm.dispose);
      await settleDuplicates();
      expect(vm.items, hasLength(3));
      expect(vm.possibleDuplicates.keys, ['new']);
      expect(vm.possibleDuplicates['new']!.expense.id, 'old');

      kept.value = recordKeptBoth(kept.value, 'co', 'new', 'old');
      await settleDuplicates();
      expect(vm.possibleDuplicates, isEmpty);
    });

    test('the flags are worked out once the rows and kept pairs stop '
        'changing, not once per change', () async {
      api.pages[1] = [
        twin('old', 1700000000),
        twin('new', 1700500000, date: '2026-12-14'),
      ];
      final counting = _CountingExpenseRepository(db: db, api: api);
      final kept = ValueNotifier<String>('');
      addTearDown(kept.dispose);
      final vm = ExpenseListViewModel(
        repo: counting,
        navStateDao: db.navStateDao,
        userSettings: UserSettingsRepository(db: db),
        companyId: 'co',
        searchDebounce: const Duration(milliseconds: 1),
        persistDebounce: const Duration(milliseconds: 1),
        duplicatesKept: kept,
        companyCurrencyId: () async => '1',
      );
      addTearDown(vm.dispose);
      await settle();
      // A burst, as a sync brings: rows written one after another, and a
      // pair kept on another screen.
      for (var i = 0; i < 3; i++) {
        await counting.applyRefreshDelta(
          companyId: 'co',
          bundle: [twin('x$i', 1700900000 + i, date: '2027-0${i + 1}-01')],
        );
        await settle();
      }
      kept.value = recordKeptBoth('', 'co', 'x0', 'x1');
      await settleDuplicates();

      expect(counting.duplicateRuns, 1);
      expect(vm.possibleDuplicates.keys, ['new']);
    });

    test('no flags without the kept-pairs preference', () async {
      api.pages[1] = [twin('old', 1700000000), twin('new', 1700500000)];
      final vm = vmFor();
      await settle();
      expect(vm.items, hasLength(2));
      expect(vm.possibleDuplicates, isEmpty);
    });
  });

  group('sort contract', () {
    test('the default sort field is accepted by the sort gate', () async {
      final vm = vmFor();
      await settle();

      expect(vm.sortField, ExpenseFieldIds.date);
      expect(
        vm.isValidColumnId(vm.defaultSortField),
        isTrue,
        reason: 'a default the gate rejects makes the list load nothing',
      );
    });

    test('updated_at is explicitly accepted by the widened gate', () async {
      final vm = vmFor();
      await settle();

      // `ExpenseListViewModel.isValidColumnId` is
      // `isSortableColumnId(...) || field == updatedAt` — the second arm is
      // what keeps a saved "sort by last updated" working.
      expect(vm.isValidColumnId(ExpenseFieldIds.updatedAt), isTrue);
    });

    test('an unknown field is rejected', () async {
      final vm = vmFor();
      await settle();

      expect(vm.isValidColumnId('not_a_field'), isFalse);
    });

    test('every default column is a real column id', () async {
      final vm = vmFor();
      await settle();

      expect(
        vm.allColumns.map((c) => c.id).toSet(),
        containsAll(vm.defaultColumnIds),
      );
    });
  });

  group('lifecycle state filter', () {
    test('setStates sends the lifecycle `status` param', () async {
      api.pages[1] = [_row('e1')];
      final vm = vmFor();
      await settle();
      api.calls.clear();

      await vm.setStates({EntityState.active, EntityState.deleted});
      await settle();

      expect(vm.states, {EntityState.active, EntityState.deleted});
      expect(api.calls, isNotEmpty);
      expect(api.calls.last.filters['status'], contains('deleted'));
    });
  });
}
