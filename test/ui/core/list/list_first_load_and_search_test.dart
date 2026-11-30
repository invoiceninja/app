// A list's search, as the user sees it:
//
//  * a search runs the local query first and asks the server only once typing
//    has paused, with the server's progress in the search field
//    (`searchPending` / `searchFetching`), not the footer.
//
// docs/local-search-matching.md § The local query runs before the
// server is asked.

import 'dart:async';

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
  ColumnDefinition(id: 'id', labelKey: 'id', cellBuilder: (r, _) => Text(r.id)),
];

class _Vm extends GenericListViewModel<_Row> {
  _Vm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
    required this.rows,
    super.searchDebounce,
    super.localSearchDebounce,
  }) : super(persistDebounce: const Duration(milliseconds: 1));

  /// What the local query answers; null never answers.
  final List<_Row>? rows;

  /// The order things happened in: `local:<term>` for each local query,
  /// `server:<term>` for each fetch.
  final List<String> log = [];
  Completer<bool> server = Completer<bool>();

  @override
  EntityType get entityType => EntityType.quote;
  @override
  List<ColumnDefinition<_Row>> get allColumns => _cols;
  @override
  List<String> get defaultColumnIds => const ['id'];
  @override
  String get defaultSortField => 'id';
  @override
  bool isValidColumnId(String field) => field == 'id';
  @override
  String idOf(_Row item) => item.id;
  @override
  bool isArchived(_Row item) => false;
  @override
  bool isDeleted(_Row item) => false;
  @override
  Stream<List<_Row>> watchPage() {
    log.add('local:$search');
    final rows = this.rows;
    return rows == null ? const Stream.empty() : Stream.value(rows);
  }

  @override
  Future<bool> fetchPage({
    required int page,
    required String? search,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
    required bool ignoreCursor,
  }) {
    log.add('server:${search ?? ''}');
    return server.future;
  }

  @override
  Future<void> refreshAll() async {}

  @override
  Iterable<BulkAction<_Row>> get bulkActions => const [];
}

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  _Vm build({
    List<_Row>? rows,
    Duration searchDebounce = const Duration(milliseconds: 300),
    Duration localSearchDebounce = const Duration(milliseconds: 60),
  }) => _Vm(
    companyId: 'co',
    navStateDao: db.navStateDao,
    userSettings: UserSettingsRepository(db: db),
    rows: rows,
    searchDebounce: searchDebounce,
    localSearchDebounce: localSearchDebounce,
  );

  group('search', () {
    test('the local query runs before the server is asked', () async {
      final vm = build(rows: const [_Row('a')]);
      await settle();
      vm.server.complete(false);
      await settle();
      vm.log.clear();
      vm.server = Completer<bool>();

      vm.setSearch('acme');
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(vm.log, ['local:acme'], reason: 'no request yet');
      expect(vm.search, 'acme');
      expect(vm.searchPending, isTrue);
      expect(vm.searchFetching, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 260));
      expect(vm.log, ['local:acme', 'server:acme']);
      expect(vm.searchFetching, isTrue);
      expect(vm.isLoadingPage, isTrue);

      vm.server.complete(false);
      await settle();
      expect(vm.searchFetching, isFalse);
      expect(vm.searchPending, isFalse);
      expect(vm.isLoadingPage, isFalse);
      vm.dispose();
    });

    test(
      'typing on withdraws the server half; the last term is asked once',
      () async {
        final vm = build(rows: const []);
        await settle();
        vm.server.complete(false);
        await settle();
        vm.log.clear();
        vm.server = Completer<bool>();

        vm.setSearch('a');
        await Future<void>.delayed(const Duration(milliseconds: 90));
        vm.setSearch('ac');
        await Future<void>.delayed(const Duration(milliseconds: 90));
        vm.setSearch('acm');
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(vm.log, ['local:a', 'local:ac', 'local:acm', 'server:acm']);
        vm.server.complete(false);
        await settle();
        vm.dispose();
      },
    );

    test('back to the term already applied still asks the server', () async {
      final vm = build(rows: const []);
      await settle();
      vm.server.complete(false);
      await settle();
      vm.log.clear();
      vm.server = Completer<bool>();

      vm.setSearch('ab');
      await Future<void>.delayed(const Duration(milliseconds: 90));
      // `abc` typed and deleted inside the server's wait.
      vm.setSearch('abc');
      vm.setSearch('ab');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(vm.log, ['local:ab', 'server:ab']);
      expect(vm.searchFetching, isTrue);
      vm.server.complete(false);
      await settle();
      expect(vm.isLoadingPage, isFalse);
      vm.dispose();
    });

    test('a filter change retires a waiting server half', () async {
      final vm = build(rows: const []);
      await settle();
      vm.server.complete(false);
      await settle();
      vm.log.clear();
      vm.server = Completer<bool>();

      vm.setSearch('ab');
      await Future<void>.delayed(const Duration(milliseconds: 90));
      unawaited(vm.setStates({EntityState.archived}));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(vm.log.where((e) => e.startsWith('server:')), ['server:ab']);
      expect(vm.searchPending, isFalse);
      vm.server.complete(false);
      await settle();
      vm.dispose();
    });
  });
}
