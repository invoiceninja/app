import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';

/// Shift-click selects a range (invoiceninja/admin-portal#528).
class _Vm extends GenericListViewModel<String> {
  _Vm({
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
  });

  Set<int> hidden = {};

  @override
  EntityType get entityType => EntityType.product;
  @override
  List<ColumnDefinition<String>> get allColumns => [
    ColumnDefinition(
      id: 'name',
      labelKey: 'name',
      cellBuilder: (r, _) => Text(r),
    ),
  ];
  @override
  List<String> get defaultColumnIds => const ['name'];
  @override
  String get defaultSortField => 'name';
  @override
  bool isValidColumnId(String field) => field == 'name';
  @override
  String idOf(String item) => item;
  @override
  bool isArchived(String item) => false;
  @override
  bool isDeleted(String item) => false;
  @override
  Stream<List<String>> watchPage() =>
      Stream.value(const ['a', 'b', 'c', 'd', 'e']);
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
  Iterable<BulkAction<String>> get bulkActions => const [];
  @override
  bool isRowHidden(int index) => hidden.contains(index);
  @override
  bool get hasHiddenRows => hidden.isNotEmpty;
}

void main() {
  late AppDatabase db;
  late _Vm vm;

  Future<void> start(WidgetTester tester) async {
    await tester.runAsync(() async {
      db = AppDatabase(NativeDatabase.memory());
      vm = _Vm(
        companyId: 'co',
        navStateDao: db.navStateDao,
        userSettings: UserSettingsRepository(db: db),
      )..isShiftHeld = () => HardwareKeyboard.instance.isShiftPressed;
      for (var i = 0; i < 50 && vm.items.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(vm.items, hasLength(5));
    addTearDown(
      () => tester.runAsync(() async {
        vm.dispose();
        await db.close();
      }),
    );
  }

  Future<void> shift(WidgetTester tester, String id) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    vm.toggleSelected(id);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }

  testWidgets('every row between the two, in either direction', (tester) async {
    await start(tester);
    vm.toggleSelected('b');
    await shift(tester, 'd');
    expect(vm.selectedItems, ['b', 'c', 'd']);

    vm
      ..clearSelection()
      ..toggleSelected('d');
    await shift(tester, 'b');
    expect(vm.selectedItems, ['b', 'c', 'd']);
  });

  testWidgets('a range from a selected row to a selected one deselects', (
    tester,
  ) async {
    await start(tester);
    vm.selectAllVisible();
    vm.toggleSelected('b');
    await shift(tester, 'd');
    expect(vm.selectedItems, ['a', 'e']);
  });

  testWidgets('without Shift, or with nothing selected, only the row', (
    tester,
  ) async {
    await start(tester);
    vm
      ..toggleSelected('a')
      ..toggleSelected('c');
    expect(vm.selectedItems, ['a', 'c']);

    vm.clearSelection();
    await shift(tester, 'e');
    expect(vm.selectedItems, ['e']);
  });

  testWidgets('a row folded away in a group stays out', (tester) async {
    await start(tester);
    vm.hidden = {2};
    vm.toggleSelected('b');
    await shift(tester, 'd');
    expect(vm.selectedItems, ['b', 'd']);
  });

  testWidgets('a cleared selection, or Select All, forgets where it began', (
    tester,
  ) async {
    await start(tester);
    vm
      ..toggleSelected('b')
      ..clearSelection()
      ..selectAllVisible();
    await shift(tester, 'd');
    expect(vm.selectedItems, ['a', 'b', 'c', 'e']);
  });
}
