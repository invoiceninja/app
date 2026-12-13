// Beta feedback (2026-12-13): "In the list of Invoices it remembers the last
// client."
//
// A row opened from a client's Invoices tab hands the Invoices list that
// client's scope (`standaloneIntent`), so the list beside the invoice is the
// client's invoices. The scope was then saved as the list's own filters, so
// the Invoices list kept the last client opened that way: after a restart, and
// whenever the user came back to it from the side menu.
//
// The handed-over scope is the list's for as long as the user is looking
// through that client's records. It is not saved, and opening the list from
// the side menu puts back the user's own filters. A filter the user changes
// while it is showing makes it theirs.

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/deep_link_filter_intent.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/core/list/list_entry_signal.dart';

class _Row {
  const _Row(this.id);
  final String id;
}

final _cols = <ColumnDefinition<_Row>>[
  for (final id in ['number', 'date'])
    ColumnDefinition(id: id, labelKey: id, cellBuilder: (r, _) => Text(r.id)),
];

class _Vm extends GenericListViewModel<_Row> {
  _Vm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
    this.clientId,
    this.type = EntityType.invoice,
  }) : super(
         searchDebounce: const Duration(milliseconds: 1),
         persistDebounce: const Duration(milliseconds: 1),
       );

  final String? clientId;
  final EntityType type;

  @override
  Set<String> get lockedFilterKeyIds => {if (clientId != null) 'client'};

  @override
  Map<String, Set<String>> get parentScopeFilters => {
    if (clientId != null) 'client_id': {clientId!},
  };

  @override
  EntityType get entityType => type;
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

  _Vm vmFor({String? clientId, EntityType type = EntityType.invoice}) {
    final vm = _Vm(
      companyId: 'co',
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
      clientId: clientId,
      type: type,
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

  /// The Invoices list with the user's own filter (Sent), then a row opened
  /// from client c1's Invoices tab.
  Future<_Vm> listOpenedFromClientTab() async {
    final list = vmFor();
    await _settle();
    await list.setExtraFilter(serverKey: 'status_id', values: {'2'});
    await _settle();
    final tab = vmFor(clientId: 'c1');
    await _settle();
    await list.applyDeepLinkIntent(tab.standaloneIntent()!);
    await _settle();
    return list;
  }

  test('the list beside the record is the client\'s', () async {
    final list = await listOpenedFromClientTab();
    expect(list.extraFilters['client_id'], {'c1'});
  });

  test('the client scope is not saved as the list\'s own filters', () async {
    await listOpenedFromClientTab();
    final slot = (await savedSlot())!;
    expect(slot['extraFilters'], {
      'status_id': ['2'],
    });
  });

  test('the side menu opens the list on the user\'s own filters', () async {
    final list = await listOpenedFromClientTab();
    ListEntrySignal.announce(EntityType.invoice);
    await _settle();
    expect(list.extraFilters, {
      'status_id': {'2'},
    });
  });

  test('another list\'s side-menu entry leaves it alone', () async {
    final list = await listOpenedFromClientTab();
    ListEntrySignal.announce(EntityType.payment);
    await _settle();
    expect(list.extraFilters['client_id'], {'c1'});
  });

  test('a filter changed while it shows makes the scope the user\'s', () async {
    final list = await listOpenedFromClientTab();
    await list.setSort(field: 'date', ascending: true);
    await _settle();
    final slot = (await savedSlot())!;
    expect((slot['extraFilters'] as Map)['client_id'], ['c1']);

    ListEntrySignal.announce(EntityType.invoice);
    await _settle();
    expect(list.extraFilters['client_id'], {'c1'});
  });

  test('a second client tab still returns to the user\'s filters', () async {
    final list = await listOpenedFromClientTab();
    final other = vmFor(clientId: 'c2');
    await _settle();
    await list.applyDeepLinkIntent(other.standaloneIntent()!);
    await _settle();
    expect(list.extraFilters['client_id'], {'c2'});

    ListEntrySignal.announce(EntityType.invoice);
    await _settle();
    expect(list.extraFilters, {
      'status_id': {'2'},
    });
  });

  test('a dashboard drill-down is still saved as the working filter', () async {
    final list = vmFor();
    await _settle();
    await list.applyDeepLinkIntent(
      ListFilterIntent(
        extraFilters: const {
          'overdue': {'true'},
        },
      ),
    );
    await _settle();
    final slot = (await savedSlot())!;
    expect(slot['extraFilters'], {
      'overdue': ['true'],
    });
  });
}
