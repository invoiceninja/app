import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/server_list_sort.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';

/// A sort the user picks travels with every page (`server_list_sort.dart`):
/// sorting only the cached window showed the oldest of the fifty newest
/// expenses, never the 2023 ones (beta feedback, 2026-12-04).
class _FakeVm extends GenericListViewModel<dynamic> {
  _FakeVm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
    required this.type,
    this.defaultField = 'number',
    this.defaultAscending = true,
    super.searchDebounce,
    super.persistDebounce,
  });

  final EntityType type;
  final String defaultField;
  final bool defaultAscending;

  int fetchCount = 0;
  Map<String, Set<String>> lastFetchExtraFilters = const {};

  @override
  EntityType get entityType => type;

  @override
  List<ColumnDefinition<dynamic>> get allColumns => const [];

  @override
  List<String> get defaultColumnIds => const [];

  @override
  String get defaultSortField => defaultField;

  @override
  bool get defaultSortAscending => defaultAscending;

  @override
  bool isValidColumnId(String field) => true;

  @override
  String idOf(dynamic item) => '';

  @override
  bool isArchived(dynamic item) => false;

  @override
  bool isDeleted(dynamic item) => false;

  @override
  Stream<List<dynamic>> watchPage() => const Stream.empty();

  @override
  Future<bool> fetchPage({
    required int page,
    required String? search,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
    required bool ignoreCursor,
  }) async {
    fetchCount++;
    lastFetchExtraFilters = extraFilters;
    return false;
  }

  @override
  Future<void> refreshAll() async {}

  @override
  Iterable<BulkAction<dynamic>> get bulkActions => const [];
}

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<_FakeVm> makeVm(
    EntityType type, {
    String defaultField = 'number',
    bool defaultAscending = true,
  }) async {
    final vm = _FakeVm(
      companyId: 'co',
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
      type: type,
      defaultField: defaultField,
      defaultAscending: defaultAscending,
      searchDebounce: const Duration(milliseconds: 1),
      persistDebounce: const Duration(milliseconds: 1),
    );
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    return vm;
  }

  test('a picked sort is sent with the page', () async {
    final vm = await makeVm(EntityType.expense);
    await vm.setSort(field: 'date', ascending: true);
    expect(vm.lastFetchExtraFilters[kServerSortFilterKey], {'date|asc'});
    expect(
      vm.lastFetchExtraFilters.containsKey(kServerSortTieBreakKey),
      isFalse,
    );
    vm.dispose();
  });

  test(
    'a newest-first default sends none, so the list keeps its delta cursor',
    () async {
      final vm = await makeVm(
        EntityType.payment,
        defaultField: 'date',
        defaultAscending: false,
      );
      expect(vm.serverSort, isEmpty);
      await vm.setSort(field: 'date', ascending: true);
      expect(vm.lastFetchExtraFilters[kServerSortFilterKey], {'date|asc'});
      await vm.setSort(field: 'date', ascending: false);
      expect(vm.serverSort, isEmpty);
      expect(
        vm.lastFetchExtraFilters.containsKey(kServerSortFilterKey),
        isFalse,
      );
      vm.dispose();
    },
  );

  test('an A to Z default pages A to Z on the server from the first fetch: '
      'paged id DESC, a Clients list showed the newest fifty clients A to Z '
      'and older ones near the top were missing', () async {
    final vm = await makeVm(
      EntityType.client,
      defaultField: 'name',
      defaultAscending: true,
    );
    expect(vm.fetchCount, greaterThan(0));
    expect(vm.lastFetchExtraFilters[kServerSortFilterKey], {'name|asc'});
    expect(vm.lastFetchExtraFilters[kServerSortTieBreakKey], {'id|asc'});
    vm.dispose();
  });

  test('an invoice list sorts by amount, then id', () async {
    final vm = await makeVm(EntityType.invoice);
    await vm.setSort(field: 'amount', ascending: false);
    expect(vm.lastFetchExtraFilters[kServerSortFilterKey], {'amount|desc'});
    expect(vm.lastFetchExtraFilters[kServerSortTieBreakKey], {'id|desc'});
    vm.dispose();
  });

  test('a column the server cannot order by sends none', () async {
    final vm = await makeVm(EntityType.expense);
    await vm.setSort(field: 'vendor_id', ascending: true);
    expect(vm.lastFetchExtraFilters.containsKey(kServerSortFilterKey), isFalse);
    vm.dispose();
  });

  test('nor does a grouped list, which orders by the group first', () async {
    final vm = await makeVm(EntityType.expense);
    await vm.setSort(field: 'date', ascending: true);
    await vm.setGroupField('category_id');
    expect(vm.lastFetchExtraFilters.containsKey(kServerSortFilterKey), isFalse);
    vm.dispose();
  });
}
