import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  final past = Date.today().addDays(-10).toIso();
  final future = Date.today().addDays(10).toIso();

  Future<void> client(
    String id, {
    String? name,
    String? displayName,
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
      displayName: displayName ?? name ?? '',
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

  test(
    'names tasks and their statuses, and says which run or are billed',
    () async {
      Future<void> task(
        String id, {
        bool running = false,
        String invoice = '',
      }) => db.taskDao.upsert(
        TasksCompanion.insert(
          id: id,
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          taskNumber: Value('00$id'),
          description: const Value('Rigging\nand more'),
          isRunning: Value(running),
          invoiceId: Value(invoice),
        ),
      );
      await task('1', running: true);
      await task('2', invoice: 'I1');
      await db.taskStatusDao.upsert(
        TaskStatusesCompanion.insert(
          id: 'S1',
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          name: const Value('Backlog'),
        ),
      );
      final found = await AssistantDeviceRecords(db).load('co', {
        (type: 'task', id: '1'),
        (type: 'task', id: '2'),
        (type: 'task', id: '3'),
        (type: 'task_status', id: 'S1'),
      });
      expect(found.keys, {'task:1', 'task:2', 'task_status:S1'});
      expect(found['task:1']!.label, '001 · Rigging');
      expect(
        (found['task:1']!.running, found['task:1']!.billed),
        (true, false),
      );
      expect(
        (found['task:2']!.running, found['task:2']!.billed),
        (false, true),
      );
      expect(found['task_status:S1']!.label, 'Backlog');
    },
  );

  test(
    'tells an archived record from a deleted one, of its own type',
    () async {
      await invoice('1');
      await invoice('2', deleted: true);
      await client('1', name: 'Acme');
      await db.clientDao.setArchived(
        companyId: 'co',
        id: '1',
        atEpochSeconds: 5,
      );
      final records = AssistantDeviceRecords(db);
      expect(await records.states('co', AssistantDoc.client, ['1', '9']), {
        '1': (archived: true, deleted: false),
      });
      expect(await records.states('co', AssistantDoc.invoice, ['1', '2']), {
        '1': (archived: false, deleted: false),
        '2': (archived: false, deleted: true),
      });
      for (final doc in AssistantDoc.values) {
        expect(await records.states('co', doc, ['nobody']), isEmpty);
      }
    },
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

  test("a starter never says a contact's name: it is sent", () async {
    await client('c1', displayName: 'Jane Doe');
    await invoice('1');

    final found = await AssistantDeviceRecords(
      db,
    ).load('co', {(type: 'invoice', id: '1'), (type: 'client', id: 'c1')});

    // The user's own screen may; what the starters are made of may not.
    expect(found['invoice:1']!.label, 'N1 · Jane Doe');
    expect(found['client:c1']!.label, 'Jane Doe');
    expect(found['invoice:1']!.clientName, '');
    expect(found['client:c1']!.clientName, '');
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

  test('so is a recurring invoice', () async {
    await client('c1', name: 'Acme');
    await db.recurringInvoiceDao.upsert(
      RecurringInvoicesCompanion.insert(
        id: '1',
        companyId: 'co',
        updatedAt: 1,
        payload: '{}',
        number: const Value('R1'),
        clientId: const Value('c1'),
      ),
    );
    final found = await AssistantDeviceRecords(
      db,
    ).load('co', {(type: 'recurring_invoice', id: '1')});
    expect(found['recurring_invoice:1']!.label, 'R1 · Acme');
  });

  test('a payment is named by its number and client, never the client '
      'alone', () async {
    await client('c1', name: 'Acme');
    for (final (id, number) in [('1', '0012'), ('2', '')]) {
      await db.paymentDao.upsert(
        PaymentsCompanion.insert(
          id: id,
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          number: Value(number),
          clientId: const Value('c1'),
        ),
      );
    }
    final found = await AssistantDeviceRecords(
      db,
    ).load('co', {(type: 'payment', id: '1'), (type: 'payment', id: '2')});
    expect(found['payment:1']!.label, '0012 · Acme');
    expect(found['payment:2']!.label, '');
  });

  test('a vendor, a project, a category and an expense are named', () async {
    for (final (company, name) in [('co', 'Staples'), ('other', 'Not ours')]) {
      await db.vendorDao.upsert(
        VendorsCompanion.insert(
          id: company == 'co' ? '1' : '2',
          companyId: company,
          updatedAt: 1,
          payload: '{}',
          name: name,
          number: '',
          idNumber: '',
          vatNumber: '',
          city: '',
          countryId: '',
          currencyId: '',
          phone: '',
          displayName: name,
        ),
      );
    }
    await db.projectDao.upsert(
      ProjectsCompanion.insert(
        id: '1',
        companyId: 'co',
        updatedAt: 1,
        payload: '{}',
        name: const Value('Site'),
      ),
    );
    for (final (id, deleted) in [('1', false), ('2', true)]) {
      await db.expenseCategoryDao.upsert(
        ExpenseCategoriesCompanion.insert(
          id: id,
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          name: const Value('Travel'),
          isDeleted: Value(deleted),
        ),
      );
    }
    for (final (id, number, vendor) in [
      ('1', '0007', '1'),
      ('2', '', '1'),
      ('3', '0008', ''),
    ]) {
      await db.expenseDao.upsert(
        ExpensesCompanion.insert(
          id: id,
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          number: Value(number),
          vendorId: Value(vendor),
        ),
      );
    }

    final found = await AssistantDeviceRecords(db).load('co', {
      for (final type in ['vendor', 'project', 'expense_category', 'expense'])
        for (final id in ['1', '2', '3']) (type: type, id: id),
    });

    expect(
      {for (final e in found.entries) e.key: e.value.label},
      {
        'vendor:1': 'Staples',
        'project:1': 'Site',
        'expense_category:1': 'Travel',
        'expense:1': '0007 · Staples',
        // Never the vendor alone.
        'expense:2': '',
        'expense:3': '0008',
      },
    );
  });

  test('lists what it made and hasn\'t sent, and nothing else', () async {
    await client('c1', name: 'Acme');
    await client('tmp_1', name: 'Globex');
    await client('tmp_2', name: 'Other', company: 'other');
    final records = AssistantDeviceRecords(db);
    expect(
      [
        for (final r in await records.unsent('co', AssistantDoc.client))
          r['id'],
      ],
      ['tmp_1'],
    );
    expect(await records.unsent('co', AssistantDoc.vendor), isEmpty);
    expect(await records.unsent('co', AssistantDoc.invoice), isEmpty);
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

  test('no invoices here is a new account only where the server has none '
      'either', () async {
    final records = AssistantDeviceRecords(db);
    var asked = 0;
    Future<bool> isNew(int? onServer) => records.hasNoInvoices('co', () async {
      asked++;
      return onServer;
    });
    await invoice('8', company: 'other');
    expect(await isNew(0), isTrue);
    // Just signed in, with nothing loaded yet; or it doesn't say.
    expect(await isNew(2400), isFalse);
    expect(await isNew(null), isFalse);
    expect(asked, 3);
    // Not asked what this device knows.
    await invoice('1');
    expect(await isNew(0), isFalse);
    expect(asked, 3);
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
