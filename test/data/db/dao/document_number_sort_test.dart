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
///
/// User feedback (2026-12-24): with the prefix counted in the length, every
/// recurring invoice (`R00814`) sat above every other one (`00826`).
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

  test('a prefix does not count: R00814 sits below 00815', () async {
    for (final n in ['R00814', '00826', '00815', 'R00808', '00825', '00816']) {
      await invoice(n, n);
    }
    expect(await invoices(), [
      '00826',
      '00825',
      '00816',
      '00815',
      'R00814',
      'R00808',
    ]);
    expect((await invoices(ascending: true)).first, 'R00808');
  });

  test('any prefix is ignored, in any script, of any length', () async {
    for (final n in ['INV-0099', 'R-0100', '№ 0098', 'Ünï/0101', '0097']) {
      await invoice(n, n);
    }
    expect(await invoices(), [
      'Ünï/0101',
      'R-0100',
      'INV-0099',
      '№ 0098',
      '0097',
    ]);
  });

  test(
    'the prefix settles a tie, and a year stays part of the number',
    () async {
      for (final n in ['0814', 'R0814', 'R2026-0007', '2026-0008', 'DRAFT']) {
        await invoice(n, n);
      }
      // A number with no digits is the lowest, as on the server (0 there).
      expect(await invoices(), [
        '2026-0008',
        'R2026-0007',
        'R0814',
        '0814',
        'DRAFT',
      ]);
    },
  );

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
