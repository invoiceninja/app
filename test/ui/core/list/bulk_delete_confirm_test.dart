// invoiceninja/app#260: a bulk delete took the user's password, which the
// server never asked for. It asks "Are you sure?" instead, and one nothing
// can restore (payments) asks with Confirm actions off too.
//
// Same harness as `embedded_list_selection_test.dart`: the real scaffold
// against a real `Services` graph, rows from a fake view model.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/entity_list_screen_scaffold.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/core/list/standard_crud_bulk_actions.dart';

import '../../features/shell/_shell_test_helpers.dart';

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
    required super.searchDebounce,
    required super.persistDebounce,
    required this.restorable,
  });

  final bool restorable;
  final deletedIds = <String>[];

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
  Iterable<BulkAction<_Row>> get bulkActions => standardCrudBulkActions(
    isArchived: isArchived,
    isDeleted: isDeleted,
    archive: (_) async {},
    restore: (_) async {},
    delete: (id) async => deletedIds.add(id),
    restoresDeleted: restorable,
  );
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late _Vm vm;

  Future<void> pumpAndDelete(
    WidgetTester tester, {
    required bool confirmActions,
    bool restorable = true,
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme', isAdmin: true)],
    );
    addTearDown(fixture.dispose);
    fixture.services.confirmActions.value = confirmActions;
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
              restorable: restorable,
            ),
            sortOptions: (_) => const [],
            searchFieldBuilder: (_, _, _) => const SizedBox(height: 10),
            tileBuilder: (context, vm, row, index, options) =>
                ListTile(title: Text(row.id)),
            bulkActions: const [
              EntityListBulkAction(
                actionId: 'delete',
                icon: Icons.delete_outline,
                tooltipKey: 'delete',
                singleSuccessKey: 'deleted_invoice',
                pluralSuccessKey: 'deleted_invoices',
                nothingKey: 'delete',
              ),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);
    vm.toggleSelected('i1');
    vm.toggleSelected('i2');
    await _frames(tester);
    await tester.tap(find.text('Delete').first);
    await _frames(tester);
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  final dialog = find.byType(AlertDialog);
  Finder inDialog(Type button, String label) =>
      find.descendant(of: dialog, matching: find.widgetWithText(button, label));

  testWidgets('a bulk delete asks once, naming how many, with no password', (
    tester,
  ) async {
    await pumpAndDelete(tester, confirmActions: true);
    expect(find.text('Are you sure?'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.textContaining('2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      findsNothing,
      reason: 'no password field',
    );
    expect(vm.deletedIds, isEmpty);

    await tester.tap(inDialog(FilledButton, 'Delete'));
    await _frames(tester);
    expect(dialog, findsNothing);
    expect(vm.deletedIds, ['i1', 'i2']);
    await dispose(tester);
  });

  testWidgets('Cancel deletes nothing and keeps the selection', (tester) async {
    await pumpAndDelete(tester, confirmActions: true);
    await tester.tap(inDialog(OutlinedButton, 'Cancel'));
    await _frames(tester);
    expect(vm.deletedIds, isEmpty);
    expect(vm.countSelected, 2);
    await dispose(tester);
  });

  testWidgets('Confirm actions off: a restorable delete runs at once', (
    tester,
  ) async {
    await pumpAndDelete(tester, confirmActions: false);
    expect(dialog, findsNothing);
    expect(vm.deletedIds, ['i1', 'i2']);
    await dispose(tester);
  });

  testWidgets('Confirm actions off: one nothing can restore still asks', (
    tester,
  ) async {
    await pumpAndDelete(tester, confirmActions: false, restorable: false);
    expect(find.text('Are you sure?'), findsOneWidget);
    expect(vm.deletedIds, isEmpty);
    await dispose(tester);
  });
}
