import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/system_search_reads.dart';
import 'package:admin/domain/system_search/system_search_item.dart';

/// The one read behind the device's search index: one company's rows,
/// newest first, never deleted ones, with the billing document's party
/// (docs/system-search.md § How it works).
void main() {
  late AppDatabase db;
  late SystemSearchReads reads;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    reads = SystemSearchReads(db);
  });
  tearDown(() => db.close());

  Future<void> client(
    String id,
    String company, {
    String name = '',
    String display = '',
    int updatedAt = 1,
    bool archived = false,
    bool deleted = false,
  }) => db.clientDao.upsert(
    ClientsCompanion.insert(
      id: id,
      companyId: company,
      name: name,
      number: 'N-$id',
      email: 'secret@example.com',
      displayName: display,
      balance: '999.00',
      updatedAt: updatedAt,
      archivedAt: Value(archived ? 1 : null),
      isDeleted: Value(deleted),
      payload: '{"id":"$id"}',
    ),
  );

  test(
    'one company, newest first, deleted left out, archived marked',
    () async {
      await client('a', 'co1', name: 'Acme', updatedAt: 1);
      await client('b', 'co1', name: 'Bolt', updatedAt: 3, archived: true);
      await client('c', 'co1', name: 'Gone', updatedAt: 2, deleted: true);
      await client('d', 'co2', name: 'Other', updatedAt: 9);
      final rows = await reads.page(
        SystemSearchKind.client,
        'co1',
        limit: 10,
        offset: 0,
      );
      expect(rows.map((r) => r.id), ['b', 'a']);
      expect(rows.first.archived, isTrue);
      expect(rows.last.archived, isFalse);
      expect(rows.first.number, 'N-b');
      expect(rows.first.updatedAt, 3);
      final page2 = await reads.page(
        SystemSearchKind.client,
        'co1',
        limit: 1,
        offset: 1,
      );
      expect(page2.map((r) => r.id), ['a']);
    },
  );

  test('an invoice reads its client from the same company', () async {
    await client('c1', 'co1', name: 'Acme', display: 'Acme Corp');
    await db.invoiceDao.upsert(
      InvoicesCompanion.insert(
        id: 'i1',
        companyId: 'co1',
        updatedAt: 5,
        clientId: const Value('c1'),
        number: const Value('INV-1'),
        poNumber: const Value('PO-9'),
        date: const Value('2026-12-01'),
        payload: '{"id":"i1"}',
      ),
    );
    final rows = await reads.page(
      SystemSearchKind.invoice,
      'co1',
      limit: 10,
      offset: 0,
    );
    expect(rows, hasLength(1));
    final r = rows.single;
    expect(r.number, 'INV-1');
    expect(r.poNumber, 'PO-9');
    expect(r.date, '2026-12-01');
    expect(r.partyName, 'Acme');
    expect(r.partyDisplayName, 'Acme Corp');
    expect(r.partyNumber, 'N-c1');
    expect(
      await reads.page(SystemSearchKind.invoice, 'co2', limit: 10, offset: 0),
      isEmpty,
    );
  });

  test('every type reads without error', () async {
    for (final kind in SystemSearchKind.values) {
      expect(
        await reads.page(kind, 'co1', limit: 5, offset: 0),
        isEmpty,
        reason: kind.name,
      );
    }
  });
}
