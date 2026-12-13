import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/invoice_dao.dart';
import 'package:admin/data/db/dao/quote_dao.dart';

/// Sorting by Number, the Invoices list's default (newest first).
///
/// Beta feedback (2026-12-13): a new invoice "still ends at the end of the
/// list" under the default sort. The device ordered the number as text, so
/// `10` came after `9` under DESC, `15/2026` after `2/2026`, and a draft with
/// no number yet (a company that numbers on send, or a create still queued)
/// sorted below every numbered one. admin-portal ordered numbers naturally
/// (`compareNatural`) and a blank number as the highest, so the new draft led
/// the list; the server orders by the number's digits.
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  const co = 'co';

  Future<void> invoice(String id, String number) => db.invoiceDao.upsert(
    InvoicesCompanion.insert(
      id: id,
      companyId: co,
      updatedAt: 1,
      payload: '{}',
      number: Value(number),
    ),
  );

  Future<List<String>> invoices({bool ascending = false}) => db.invoiceDao
      .watchPage(
        companyId: co,
        offset: 0,
        limit: 10,
        sortField: InvoiceFieldIds.number,
        sortAscending: ascending,
      )
      .first
      .then((r) => r.map((e) => e.number).toList());

  test('a longer counter is a higher number', () async {
    await invoice('a', '9');
    await invoice('b', '10');
    await invoice('c', '100');
    expect(await invoices(), ['100', '10', '9']);
    expect(await invoices(ascending: true), ['9', '10', '100']);
  });

  test('a counter before the year: 15/2026 is above 2/2026', () async {
    await invoice('a', '2/2026');
    await invoice('b', '15/2026');
    await invoice('c', '9/2026');
    expect(await invoices(), ['15/2026', '9/2026', '2/2026']);
  });

  test('a draft with no number yet leads newest first', () async {
    await invoice('a', '0041');
    await invoice('draft', '');
    await invoice('b', '0042');
    expect(await invoices(), ['', '0042', '0041']);
    expect(await invoices(ascending: true), ['0041', '0042', '']);
  });

  test('same length keeps the text order, case-insensitively', () async {
    await invoice('a', 'INV-0002');
    await invoice('b', 'inv-0010');
    await invoice('c', 'INV-0003');
    expect(await invoices(), ['inv-0010', 'INV-0003', 'INV-0002']);
  });

  test('quotes order the same way', () async {
    Future<void> quote(String id, String number) => db.quoteDao.upsert(
      QuotesCompanion.insert(
        id: id,
        companyId: co,
        updatedAt: 1,
        payload: '{}',
        number: Value(number),
      ),
    );
    await quote('a', '9');
    await quote('b', '');
    await quote('c', '10');
    final rows = await db.quoteDao
        .watchPage(
          companyId: co,
          offset: 0,
          limit: 10,
          sortField: QuoteFieldIds.number,
          sortAscending: false,
        )
        .first;
    expect(rows.map((e) => e.number), ['', '10', '9']);
  });
}
