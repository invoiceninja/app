import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/assistant/assistant_device_records.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  final past = Date.today().addDays(-10).toIso();
  final future = Date.today().addDays(10).toIso();

  Future<void> client(
    String id, {
    String? name,
    String currency = '',
    String? group,
    String company = 'co',
  }) => db.clientDao.upsert(
    ClientsCompanion.insert(
      id: id,
      companyId: company,
      groupSettingsId: Value(group),
      updatedAt: 1,
      payload: jsonEncode({
        'id': id,
        'settings': {'currency_id': currency},
      }),
      name: name ?? '',
      number: id,
      email: '',
      displayName: name ?? '',
      balance: '0',
    ),
  );

  Future<void> invoice(
    String id, {
    String clientId = 'c1',
    String status = '2',
    String balance = '100',
    String? due,
    bool deleted = false,
    String company = 'co',
  }) => db.invoiceDao.upsert(
    InvoicesCompanion.insert(
      id: id,
      companyId: company,
      updatedAt: 1,
      payload: '{}',
      number: Value('N$id'),
      clientId: Value(clientId),
      statusId: Value(status),
      balance: Value(balance),
      dueDate: Value(due ?? past),
      isDeleted: Value(deleted),
    ),
  );

  test('names the records it holds, and only those', () async {
    await client('c1', name: 'Acme');
    await invoice('1');
    await invoice('2', due: future);
    await invoice('9', company: 'other');
    final records = AssistantDeviceRecords(db);

    final found = await records.load('co', {
      (type: 'invoice', id: '1'),
      (type: 'invoice', id: '2'),
      (type: 'invoice', id: '9'),
      (type: 'client', id: 'c1'),
      (type: 'client', id: 'nobody'),
    });

    expect(found.keys, {'invoice:1', 'invoice:2', 'client:c1'});
    expect(found['invoice:1']!.label, 'N1 · Acme');
    expect(found['invoice:1']!.clientName, 'Acme');
    expect(found['invoice:1']!.overdue, isTrue);
    expect(found['invoice:2']!.overdue, isFalse);
    expect(found['client:c1']!.label, 'Acme');
  });

  test('a quote is named by its number and client', () async {
    await client('c1', name: 'Acme');
    await db.quoteDao.upsert(
      QuotesCompanion.insert(
        id: '1',
        companyId: 'co',
        updatedAt: 1,
        payload: '{}',
        number: const Value('Q1'),
        clientId: const Value('c1'),
      ),
    );
    // An invoice of the same id is another record.
    await invoice('1');

    final found = await AssistantDeviceRecords(
      db,
    ).load('co', {(type: 'quote', id: '1'), (type: 'quote', id: '2')});

    expect(found.keys, {'quote:1'});
    expect(found['quote:1']!.label, 'Q1 · Acme');
    expect(found['quote:1']!.clientName, 'Acme');
  });

  test('one it lacks is fetched only when asked, and best effort', () async {
    final asked = <String>[];
    final records = AssistantDeviceRecords(
      db,
      refresh: (companyId, type, ids) async {
        asked.add('$companyId $type $ids');
        if (type == 'invoice') throw StateError('offline');
        await client('c1', name: 'Acme');
      },
    );
    const refs = {(type: 'client', id: 'c1'), (type: 'invoice', id: '1')};

    expect(await records.load('co', refs), isEmpty);
    expect(asked, isEmpty);

    final found = await records.load('co', refs, fetchMissing: true);
    expect(asked, ['co client {c1}', 'co invoice {1}']);
    expect(found.keys, {'client:c1'});
  });

  test(
    'what is past due, per currency, as the Overdue tab counts it',
    () async {
      await client('c1', name: 'Acme');
      await client('c2', name: 'Euro', currency: '3');
      await invoice('1', balance: '100.10');
      await invoice('2', balance: '0.20');
      await invoice('3', clientId: 'c2', balance: '5');
      // None of these is late and owed here.
      await invoice('4', due: future);
      await invoice('5', status: '1');
      await invoice('6', status: '4', balance: '0');
      await invoice('7', deleted: true);
      await invoice('8', company: 'other');

      final totals = {
        for (final t in await AssistantDeviceRecords(db).overdue('co'))
          t.currencyId: (t.count, t.total),
      };
      expect(totals, {
        '': (2, Decimal.parse('100.30')),
        '3': (1, Decimal.parse('5')),
      });
      expect(
        totals.values.fold(0, (n, t) => n + t.$1),
        await db.invoiceDao
            .watchBadgeCount(companyId: 'co', modeId: 'overdue')
            .first,
      );
    },
  );

  test('past due in a currency it can not tell is kept apart', () async {
    await db
        .into(db.groupSettings)
        .insert(
          GroupSettingsCompanion.insert(
            id: 'g1',
            companyId: 'co',
            name: 'Retail',
            updatedAt: 1,
            payload: jsonEncode({'id': 'g1', 'settings': <String, Object?>{}}),
          ),
        );
    // The company's own, with no group or one that sets no currency.
    await client('c1', group: '');
    await client('c2', group: 'g1');
    await invoice('1', balance: '1');
    await invoice('2', clientId: 'c2', balance: '2');
    // Its own currency, whatever its group.
    await client('c3', currency: '3', group: 'gone');
    await invoice('3', clientId: 'c3', balance: '4');
    // A group this device lacks, a client it lacks, another company's client.
    await client('c4', group: 'gone');
    await client('c6', company: 'other');
    await invoice('4', clientId: 'c4', balance: '8');
    await invoice('5', clientId: 'c5', balance: '16');
    await invoice('6', clientId: 'c6', balance: '32');

    expect(
      {
        for (final t in await AssistantDeviceRecords(db).overdue('co'))
          t.currencyId: (t.count, t.total),
      },
      {
        '': (2, Decimal.parse('3')),
        '3': (1, Decimal.parse('4')),
        null: (3, Decimal.parse('56')),
      },
    );
  });

  test('covers everything only once a Sync walked to the end', () async {
    final records = AssistantDeviceRecords(db);
    await invoice('1');
    await invoice('2');
    var coverage = await records.invoiceCoverage('co');
    expect((coverage.checked, coverage.complete), (2, false));

    await db.syncStateDao.markFullSync(
      companyId: 'co',
      entityType: 'invoice',
      now: 1,
    );
    coverage = await records.invoiceCoverage('co');
    expect(coverage.complete, isTrue);
    // An answer that reads payments too needs those.
    coverage = await records.invoiceCoverage(
      'co',
      entityTypes: const {'invoice', 'payment'},
    );
    expect(coverage.complete, isFalse);
  });
}
