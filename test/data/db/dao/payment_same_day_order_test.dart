// Payments that share a date run newest first (beta feedback, 5.1.44): a
// payment's `date` is date-only, so within a day the tie-break decides, and it
// was the hashed id, which put an 8:00 payment above an 11:20 one. The entry
// time (`created_at`) breaks the tie, the way React's default `sort=id|desc`
// lists them and the server's `id` tie-break pages them; a payment entered on
// this device and not sent yet has none (0) and is the newest of all.

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/payment_dao.dart';

void main() {
  late AppDatabase db;
  const co = 'co1';

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> payment(
    String id, {
    required String date,
    required int createdAt,
  }) => db
      .into(db.payments)
      .insert(
        PaymentsCompanion.insert(
          id: id,
          companyId: co,
          updatedAt: 1,
          payload: '{}',
          clientId: const Value('c1'),
          date: Value(date),
          createdAt: Value(createdAt),
        ),
      );

  // 12 Dec at 08:00, 08:00, 11:00 and 11:20, and 11 Dec at 16:00 (UTC
  // seconds), under ids whose text order is none of those.
  Future<void> seed() async {
    await payment('Zq', date: '2026-12-12', createdAt: 1765526400); // 08:00
    await payment('Ab', date: '2026-12-12', createdAt: 1765526401); // 08:00
    await payment('Mx', date: '2026-12-12', createdAt: 1765537200); // 11:00
    await payment('Bd', date: '2026-12-12', createdAt: 1765538400); // 11:20
    await payment('Aa', date: '2026-12-11', createdAt: 1765468800); // 16:00
  }

  Future<List<String>> page({bool ascending = false}) async =>
      (await db.paymentDao
              .watchPage(
                companyId: co,
                offset: 0,
                limit: 50,
                sortField: PaymentFieldIds.date,
                sortAscending: ascending,
              )
              .first)
          .map((r) => r.id)
          .toList();

  test('the list runs a day\'s payments newest first', () async {
    await seed();
    expect(await page(), ['Bd', 'Mx', 'Ab', 'Zq', 'Aa']);
  });

  test('oldest first runs them in the order they were entered', () async {
    await seed();
    expect(await page(ascending: true), ['Aa', 'Zq', 'Ab', 'Mx', 'Bd']);
  });

  test('a payment not sent yet is the newest of its day', () async {
    await seed();
    await payment('tmp_1', date: '2026-12-12', createdAt: 0);
    expect((await page()).take(2), ['tmp_1', 'Bd']);
    expect((await page(ascending: true)).last, 'tmp_1');
  });

  test('a client\'s payments run newest first within a day too', () async {
    await seed();
    final rows = await db.paymentDao
        .watchForClient(companyId: co, clientId: 'c1')
        .first;
    expect(rows.map((r) => r.id), ['Bd', 'Mx', 'Ab', 'Zq', 'Aa']);
  });
}
