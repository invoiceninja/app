// Beta feedback (2026-12-13): "Invoices sorting by date of creation is not
// applied to other clients, or the same client when that client is reopened.
// It will again sort by invoice number."
//
// A list embedded in a record's tab kept its sort only in memory, so every
// client opened on the default. Each table has one sort now: a record's tab
// opens on the sort of that entity's list (React's sub-tables start from the
// table's saved sort), and a sort picked in a tab is that list's sort (as
// admin-portal, where the tab was the list).

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';

class _Row {
  const _Row(this.id);
  final String id;
}

final _cols = <ColumnDefinition<_Row>>[
  for (final id in ['number', 'created_at', 'date'])
    ColumnDefinition(id: id, labelKey: id, cellBuilder: (r, _) => Text(r.id)),
];

class _Vm extends GenericListViewModel<_Row> {
  _Vm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
    this.clientId,
  }) : super(
         searchDebounce: const Duration(milliseconds: 1),
         persistDebounce: const Duration(milliseconds: 1),
       );

  final String? clientId;

  @override
  Set<String> get lockedFilterKeyIds => {if (clientId != null) 'client'};

  @override
  EntityType get entityType => EntityType.invoice;
  @override
  List<ColumnDefinition<_Row>> get allColumns => _cols;
  @override
  List<String> get defaultColumnIds => const ['number'];
  @override
  String get defaultSortField => 'number';
  @override
  bool get defaultSortAscending => false;
  @override
  bool isValidColumnId(String field) => _cols.any((c) => c.id == field);
  @override
  String idOf(_Row item) => item.id;
  @override
  bool isArchived(_Row item) => false;
  @override
  bool isDeleted(_Row item) => false;
  @override
  Stream<List<_Row>> watchPage() => Stream.value(const [_Row('i1')]);
  @override
  Future<bool> fetchPage({
    required int page,
    required String? search,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
    required bool ignoreCursor,
  }) async => false;
  @override
  Future<void> refreshAll() async {}
  @override
  Iterable<BulkAction<_Row>> get bulkActions => const [];
}

Future<void> _settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  _Vm vmFor({String? clientId}) {
    final vm = _Vm(
      companyId: 'co',
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
      clientId: clientId,
    );
    addTearDown(vm.dispose);
    return vm;
  }

  Future<Map<String, dynamic>?> savedSlot() async {
    final raw = (await db.navStateDao.current())?.filtersJson;
    if (raw == null || raw.isEmpty) return null;
    final doc = jsonDecode(raw) as Map<String, dynamic>;
    return (doc['co'] as Map<String, dynamic>?)?['invoice']
        as Map<String, dynamic>?;
  }

  test('a client tab opens on the sort of the Invoices list', () async {
    final list = vmFor();
    await _settle();
    await list.setSort(field: 'created_at', ascending: false);
    await _settle();

    final tab = vmFor(clientId: 'c1');
    await _settle();
    expect(tab.sortField, 'created_at');
    expect(tab.sortAscending, isFalse);
  });

  test('a sort picked in one client tab is the next client tab\'s', () async {
    final first = vmFor(clientId: 'c1');
    await _settle();
    await first.setSort(field: 'created_at', ascending: false);
    await _settle();

    final second = vmFor(clientId: 'c2');
    await _settle();
    expect(second.sortField, 'created_at');
    expect(second.sortAscending, isFalse);
  });

  test('the tab writes only the sort, never its client scope', () async {
    final list = vmFor();
    await _settle();
    await list.setExtraFilter(serverKey: 'status_id', values: {'2'});
    await _settle();

    final tab = vmFor(clientId: 'c1');
    await _settle();
    tab.setSearch('acme', immediate: true);
    await tab.setSort(field: 'date', ascending: true);
    await _settle();

    final slot = (await savedSlot())!;
    expect(slot['sortField'], 'date');
    expect(slot['sortAscending'], isTrue);
    expect(slot['search'], '');
    expect(slot['extraFilters'], {
      'status_id': ['2'],
    });
  });

  test('a tab with nothing saved opens on the default', () async {
    final tab = vmFor(clientId: 'c1');
    await _settle();
    expect(tab.sortField, 'number');
    expect(tab.sortAscending, isFalse);
  });
}
