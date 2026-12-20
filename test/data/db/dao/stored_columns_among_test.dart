// `storedColumnsAmong` reads a whole stored row through the table's row class
// (docs/performance-tracking.md § Checking a page against the stored rows
// read every column the slow way). `rowChangesStored` compares those values
// with a companion's, so the row-class read must hold exactly what reading
// every column one by one holds — the same names and the same SQL-side
// values, bools as bools — or an identical page would be written again, or a
// changed one skipped. That end to end: client_repository_test › a page
// identical to the stored row.

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/models/api/product_api_model.dart';
import 'package:admin/data/repositories/product_repository.dart';
import 'package:admin/data/services/products_api.dart';

class _FakeProductsApi implements ProductsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  test('a whole-row read holds what reading every column holds', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = ProductRepository(db: db, api: _FakeProductsApi());
    await repo.applyRefreshDelta(
      companyId: 'co',
      bundle: [
        for (var i = 0; i < 3; i++)
          ProductApi(
            id: 'p_$i',
            productKey: 'SKU-$i',
            notes: i.isEven ? 'Notes $i' : '',
            isDeleted: i == 2,
            archivedAt: i == 1 ? 1700000000 : 0,
            updatedAt: 100 + i,
          ),
      ],
    );
    final table = db.products;
    final ids = ['p_0', 'p_1', 'p_2', 'missing'];

    final whole = await storedColumnsAmong(
      db,
      table,
      companyIdColumn: table.companyId,
      idColumn: table.id,
      companyId: 'co',
      ids: ids,
    );
    final byColumn = await storedColumnsAmong(
      db,
      table,
      companyIdColumn: table.companyId,
      idColumn: table.id,
      companyId: 'co',
      ids: ids,
      columns: table.$columns,
    );

    expect(whole.keys, unorderedEquals(['p_0', 'p_1', 'p_2']));
    expect(whole, byColumn);
    expect(whole['p_2']![table.isDeleted.name], isTrue);
    // Scoped to its company.
    expect(
      await storedColumnsAmong(
        db,
        table,
        companyIdColumn: table.companyId,
        idColumn: table.id,
        companyId: 'other',
        ids: ids,
      ),
      isEmpty,
    );
  });
}
