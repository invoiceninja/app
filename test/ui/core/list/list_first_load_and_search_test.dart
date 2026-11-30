// A list's first load and its search, as the user sees them:
//
//  * with nothing cached, placeholder rows until the server's first page
//    (`awaitingFirstPage`) — never over rows already on the device;
//  * a search runs the local query first and asks the server only once typing
//    has paused, with the server's progress in the search field
//    (`searchPending` / `searchFetching`), not the footer.
//
// docs/entity-lists.md § A first load with nothing cached draws placeholder
// rows; docs/local-search-matching.md § The local query runs before the
// server is asked.

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/list/entity_list_screen_scaffold.dart'
    show SearchFetchProgress;
import 'package:admin/ui/core/list/entity_list_skeleton.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';

import '../../../_localization_helper.dart';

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

  group('first load', () {
    test(
      'an empty cache awaits the first page until the server answers',
      () async {
        final vm = build(rows: const []);
        await settle();
        expect(vm.awaitingFirstPage, isTrue);

        vm.server.complete(false);
        await settle();
        expect(vm.awaitingFirstPage, isFalse);
        vm.dispose();
      },
    );

    test('never over cached rows', () async {
      final vm = build(rows: const [_Row('a')]);
      await settle();
      expect(vm.isLoadingPage, isTrue, reason: 'the first page is still out');
      expect(vm.awaitingFirstPage, isFalse);
      vm.server.complete(false);
      await settle();
      vm.dispose();
    });

    test('never before the cache has answered', () async {
      final vm = build();
      await settle();
      expect(vm.isLoadingPage, isTrue);
      expect(
        vm.awaitingFirstPage,
        isFalse,
        reason: 'an unread cache may hold rows; placeholders would flash',
      );
      vm.server.complete(false);
      await settle();
      vm.dispose();
    });
  });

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

  testWidgets('placeholder rows take the list row height', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: const Scaffold(body: EntityListSkeleton(rows: 4)),
      ),
    );
    final row = find.byKey(const ValueKey('entity_list_skeleton_row_0'));
    expect(row, findsOneWidget);
    expect(
      find.byKey(const ValueKey('entity_list_skeleton_row_3')),
      findsOneWidget,
    );
    final context = tester.element(row);
    expect(
      tester.getSize(row).height,
      // The real row's floor; its rule is painted, not laid out.
      entityListRowHeight(context),
    );
    // Static: no spinner, no shimmer.
    expect(find.byType(ProgressIndicator), findsNothing);
    expect(
      find.descendant(
        of: find.byType(EntityListSkeleton),
        matching: find.byWidgetPredicate((w) => w is AnimatedWidget),
      ),
      findsNothing,
    );
  });

  testWidgets('on a wide table the placeholder rows take the table\'s slots', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final columns = <ColumnDefinition<_Row>>[
      ColumnDefinition(
        id: 'name',
        labelKey: 'name',
        cellBuilder: (r, _) => Text(r.id),
      ),
      ColumnDefinition(
        id: 'amount',
        labelKey: 'amount',
        width: 137,
        align: ColumnAlign.end,
        cellBuilder: (r, _) => Text(r.id),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: EntityListSkeleton(rows: 2, wideTable: true, columns: columns),
        ),
      ),
    );
    final row = find.byKey(const ValueKey('entity_list_skeleton_row_0'));
    // The fixed column at its width, its bar at its end.
    final cell = find.descendant(
      of: row,
      matching: find.byWidgetPredicate((w) => w is SizedBox && w.width == 137),
    );
    expect(cell, findsOneWidget);
    final align = tester.widget<Align>(
      find.descendant(of: cell, matching: find.byType(Align)).first,
    );
    expect(align.alignment, AlignmentDirectional.centerEnd);
    // The status pill's slot closes the row, as on a real one.
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == kColWPillSlot,
        ),
      ),
      findsWidgets,
    );
  });

  testWidgets('the search bar waits 300 ms, and is named for a screen reader', (
    tester,
  ) async {
    Future<void> show(bool active) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(body: SearchFetchProgress(active: active)),
      ),
    );
    final bar = find.byKey(const ValueKey('list_search_progress'));

    // A quick answer draws nothing.
    await show(true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(bar, findsNothing);
    await show(false);
    await tester.pump(const Duration(milliseconds: 200));
    expect(bar, findsNothing);

    // A slow one shows after 300 ms, with a label.
    await show(true);
    await tester.pump(const Duration(milliseconds: 310));
    expect(bar, findsOneWidget);
    expect(
      tester.widget<LinearProgressIndicator>(bar).semanticsLabel,
      'Loading',
    );
    await show(false);
    await tester.pump();
    expect(bar, findsNothing);
  });
}
