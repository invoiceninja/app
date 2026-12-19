// The list placeholder used to read "Search or try is:archived" on every
// list. It now names the list ("Search invoices"), and the `is:` tip moved to
// the filter button's tooltip, so the syntax stays discoverable
// (docs/list-search-field.md).

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/core/list/search/is_filter_key.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '_token_search_harness.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  testWidgets('a list with a State filter teaches is:archived on the button', (
    tester,
  ) async {
    final vm = newHarnessVm(db);
    await pumpWideField(
      tester,
      vm: vm,
      keys: [const IsFilterKey(), FruitKey()],
    );
    expect(find.byTooltip('Add filter, or type is:archived'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a list with no State filter does not', (tester) async {
    final vm = newHarnessVm(db);
    await pumpWideField(tester, vm: vm, keys: [FruitKey()]);
    expect(find.byTooltip('Add filter'), findsOneWidget);
    expect(find.byTooltip('Add filter, or type is:archived'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });
}
