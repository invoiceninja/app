// A wide row in selection mode toggles on a click anywhere on it — its
// Number included. The Number cell is a link that opens the record
// (`cellLink`), and its opaque `LinkText` won the gesture arena over the
// row's own tap, so a click on the number opened the record instead of
// selecting it (docs/row-actions-and-values.md § In selection mode a click
// anywhere on a row toggles it). Outside selection mode the link still opens.
//
// Same harness as `embedded_list_selection_test.dart`: the real scaffold
// against a real `Services` graph, rows from a fake view model.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/columns/column_cells.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/cell_slot.dart';
import 'package:admin/ui/core/list/entity_list_screen_scaffold.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/core/list/selectable_list_row.dart';

import '../../features/shell/_shell_test_helpers.dart';

final opened = <String>[];
final linked = <String>[];

class _Row {
  const _Row(this.id);
  final String id;
}

final _cols = <ColumnDefinition<_Row>>[
  ColumnDefinition(
    id: 'id',
    labelKey: 'id',
    cellBuilder: (r, ctx) => cellLink(ctx, r.id, onTap: () => linked.add(r.id)),
  ),
];

class _Vm extends GenericListViewModel<_Row> {
  _Vm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
    required super.searchDebounce,
    required super.persistDebounce,
  });

  final archived = <String>[];

  @override
  EntityType get entityType => EntityType.invoice;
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
  Stream<List<_Row>> watchPage() =>
      Stream.value(const [_Row('i1'), _Row('i2')]);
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
  Iterable<BulkAction<_Row>> get bulkActions => [
    BulkAction<_Row>(
      id: 'archive',
      labelKey: 'archive',
      eligible: (_) => true,
      apply: (id) async => archived.add(id),
    ),
  ];
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late _Vm vm;

  setUp(() {
    opened.clear();
    linked.clear();
  });

  Future<void> pumpList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme', isAdmin: true)],
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        SingleChildScrollView(
          child: EntityListScreenScaffold<_Row, _Vm>(
            titleKey: 'invoices',
            newRoute: '/invoices/new',
            newLabelKey: 'new_invoice',
            emptyIcon: Icons.receipt_long_outlined,
            emptyTitleKey: 'no_invoices_yet',
            wantsFormatter: false,
            embedded: true,
            embeddedNewOverride: (_) {},
            buildVm: (services, companyId) => vm = _Vm(
              companyId: companyId,
              navStateDao: services.db.navStateDao,
              userSettings: services.userSettings,
              searchDebounce: const Duration(milliseconds: 1),
              persistDebounce: const Duration(milliseconds: 1),
            ),
            sortOptions: (_) => const [],
            searchFieldBuilder: (_, _, _) => const SizedBox(height: 10),
            bulkActions: const [],
            // A wide row as the entity tiles build one: the row's tap opens
            // the record, or toggles it while selecting; each column through
            // `CellSlot`.
            tileBuilder: (context, vm, row, index, options) =>
                SelectableListRow(
                  selected: vm.isSelected(row.id),
                  urlSelected: false,
                  hideBottomDivider: false,
                  onTap: () => options.selecting
                      ? vm.toggleSelected(row.id)
                      : opened.add(row.id),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        for (final col in _cols)
                          CellSlot<_Row>(
                            column: col,
                            entity: row,
                            child: col.cellBuilder(row, context),
                          ),
                      ],
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
    await _frames(tester);
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('outside selection the Number opens the record', (tester) async {
    await pumpList(tester);
    await tester.tap(find.text('i2'));
    await _frames(tester);
    expect(linked, ['i2']);
    expect(vm.isSelected('i2'), isFalse);
    await dispose(tester);
  });

  testWidgets('in selection a click on the Number toggles the row', (
    tester,
  ) async {
    await pumpList(tester);
    vm.toggleSelected('i1');
    await _frames(tester);

    await tester.tap(find.text('i2'));
    await _frames(tester);
    expect(linked, isEmpty, reason: 'the link must not open the record');
    expect(opened, isEmpty);
    expect(vm.isSelected('i2'), isTrue);

    await tester.tap(find.text('i2'));
    await _frames(tester);
    expect(vm.isSelected('i2'), isFalse);
    expect(linked, isEmpty);
    await dispose(tester);
  });
}
