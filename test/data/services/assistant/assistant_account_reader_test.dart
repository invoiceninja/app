import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/assistant/assistant_account_reader.dart';
import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/entity_type.dart';

const _everything = {
  EntityType.invoice,
  EntityType.client,
  EntityType.payment,
  EntityType.credit,
  EntityType.quote,
  EntityType.recurringInvoice,
  EntityType.task,
  EntityType.project,
  EntityType.expense,
  EntityType.transaction,
};

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  final now = DateTime(2026, 12, 6, 12);
  const today = Date(2026, 12, 6);
  String day(int offset) => today.addDays(offset).toIso();
  int at(int days) =>
      now.add(Duration(days: days)).millisecondsSinceEpoch ~/ 1000;

  AssistantAccountReader reader() => AssistantAccountReader(db, now: () => now);
  Future<AssistantAccountFacts> review({Set<EntityType> sees = _everything}) =>
      reader().review('co', sees: sees);

  Future<void> client(
    String id, {
    String name = 'Acme',
    String balance = '0',
    String email = 'a@b.co',
    List<String> otherEmails = const [],
    bool deleted = false,
    String currency = '',
    String country = '',
    String classification = '',
    String company = 'co',
    String? group,
  }) => db.clientDao.upsert(
    ClientsCompanion.insert(
      id: id,
      companyId: company,
      updatedAt: 1,
      name: name,
      number: id,
      email: email,
      displayName: name,
      balance: balance,
      isDeleted: Value(deleted),
      countryId: Value(country),
      classification: Value(classification),
      groupSettingsId: Value(group),
      payload: jsonEncode({
        'id': id,
        'settings': {'currency_id': currency},
        'contacts': [
          for (final e in [email, ...otherEmails]) {'email': e},
        ],
      }),
    ),
  );

  var n = 0;
  Future<String> invoice({
    String clientId = 'c1',
    String status = '2',
    String amount = '100',
    String? balance,
    int due = 10,
    int date = -10,
    int created = -30,
    bool archived = false,
    Map<String, Object?> payload = const {},
    String company = 'co',
  }) async {
    final id = 'inv${n++}';
    await db.invoiceDao.upsert(
      InvoicesCompanion.insert(
        id: id,
        companyId: company,
        updatedAt: 1,
        createdAt: Value(at(created)),
        archivedAt: Value(archived ? 1 : null),
        payload: jsonEncode(payload),
        clientId: Value(clientId),
        statusId: Value(status),
        amount: Value(amount),
        balance: Value(balance ?? (status == '4' ? '0' : amount)),
        date: Value(day(date)),
        dueDate: Value(day(due)),
      ),
    );
    return id;
  }

  Future<void> payment({
    String status = '4',
    String applied = '0',
    int date = -5,
    String clientId = 'c1',
    bool manual = false,
  }) => db.paymentDao.upsert(
    PaymentsCompanion.insert(
      id: 'pay${n++}',
      companyId: 'co',
      updatedAt: 1,
      payload: '{}',
      clientId: Value(clientId),
      statusId: Value(status),
      amount: const Value('50'),
      applied: Value(applied),
      currencyId: const Value('1'),
      date: Value(day(date)),
      isManual: Value(manual),
    ),
  );

  Future<void> synced(Iterable<String> types) async {
    for (final t in types) {
      await db.syncStateDao.markFullSync(
        companyId: 'co',
        entityType: t,
        now: 1,
      );
    }
  }

  group('invoices', () {
    test('overdue, per currency, as the Overdue list has them', () async {
      await client('c1');
      await client('c2', currency: '3');
      await client('gone', deleted: true);
      final only = await invoice(due: -3, amount: '10.10');
      expect((await review()).overdue.onlyId, only);
      await invoice(due: -3, amount: '0.20');
      await invoice(due: -3, clientId: 'c2', amount: '5');
      await invoice(due: 3);
      await invoice(due: -3, status: '4');
      await invoice(due: -3, status: '1');
      await invoice(due: -3, archived: true);
      await invoice(due: -3, company: 'other');
      await invoice(due: -3, clientId: 'gone', amount: '70');

      final facts = await review();
      expect(facts.overdue.count, 3);
      expect(facts.overdue.amounts, {
        '': Decimal.parse('10.3'),
        '3': Decimal.fromInt(5),
      });
      expect(facts.overdue.onlyId, isNull);
      // The deleted client's is nobody's any more: that is its own finding.
      expect(facts.ofDeletedClients.count, 1);
      expect(facts.deletedClientIds, {'gone'});
    });

    test(
      'money in a currency this device can\'t tell is not half told',
      () async {
        await client('c1');
        await client('grouped', group: 'not here');
        await invoice(due: -3);
        await invoice(due: -3, clientId: 'grouped');
        final overdue = (await review()).overdue;
        expect(overdue.count, 2);
        expect(overdue.amounts, isEmpty);
      },
    );

    test('a draft is left a week', () async {
      await client('c1');
      await invoice(status: '1', created: -8);
      await invoice(status: '1', created: -6);
      await db.invoiceDao.upsert(
        InvoicesCompanion.insert(
          id: 'offline',
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
        ),
      );
      expect((await review()).drafts.count, 1);
    });

    test('an email that bounced, unless they saw the invoice anyway', () async {
      await client('c1');
      Map<String, Object?> sent(String status, {String viewed = ''}) => {
        'invitations': [
          {'email_status': status, 'viewed_date': viewed},
        ],
        'public_notes': 'The last one bounced, spam or not',
      };
      await invoice(payload: sent('bounced'));
      await invoice(payload: sent('spam'));
      await invoice(payload: sent('delivered'));
      await invoice(payload: sent('bounced', viewed: '2026-11-30'));
      await invoice(payload: sent('bounced'), status: '4');
      expect((await review()).undelivered.count, 2);
    });
  });

  test('payments: failed lately or not applied, of who still owes', () async {
    await client('c1');
    await client('paid');
    await invoice();
    await payment(status: '3');
    await payment(status: '3', date: -40);
    await payment(status: '3', clientId: 'paid');
    await payment();
    await payment(applied: '50');
    await payment(clientId: 'paid');
    final facts = await review();
    expect(facts.failedPayments.count, 1);
    expect(facts.failedPayments.amounts, {'1': Decimal.fromInt(50)});
    expect(facts.unapplied.count, 1);
  });

  test('a credit is unused only if there is something to use it on', () async {
    Future<void> credit(String clientId, {String balance = '20'}) =>
        db.creditDao.upsert(
          CreditsCompanion.insert(
            id: 'cr${n++}',
            companyId: 'co',
            updatedAt: 1,
            payload: '{}',
            clientId: Value(clientId),
            statusId: const Value('2'),
            amount: const Value('20'),
            balance: Value(balance),
          ),
        );
    await client('c1');
    await client('c2');
    await invoice();
    await credit('c1');
    await credit('c1', balance: '0');
    await credit('c2');
    expect((await review()).unusedCredits.count, 1);
  });

  test(
    'quotes: about to lapse, or lapsed not long ago, with no answer',
    () async {
      Future<void> quote(
        int due, {
        String status = '2',
        String invoiceId = '',
      }) => db.quoteDao.upsert(
        QuotesCompanion.insert(
          id: 'q${n++}',
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          clientId: const Value('c1'),
          statusId: Value(status),
          invoiceId: Value(invoiceId),
          amount: const Value('10'),
          dueDate: Value(day(due)),
        ),
      );
      await client('c1');
      await quote(0);
      await quote(7);
      await quote(8);
      await quote(3, status: '3');
      await quote(3, invoiceId: 'i1');
      await quote(3, status: '1');
      await quote(-1);
      await quote(-60);
      await quote(-61);
      final facts = await review();
      expect(facts.expiringQuotes.count, 2);
      expect(facts.expiredQuotes.count, 2);
    },
  );

  test('recurring invoices: paused, or on their last', () async {
    Future<void> recurring(String status, int left) =>
        db.recurringInvoiceDao.upsert(
          RecurringInvoicesCompanion.insert(
            id: 'r${n++}',
            companyId: 'co',
            updatedAt: 1,
            payload: '{}',
            clientId: const Value('c1'),
            statusId: Value(status),
            amount: const Value('10'),
            remainingCycles: Value(left),
          ),
        );
    await client('c1');
    await recurring('3', 5);
    await recurring('2', 1);
    await recurring('2', -1);
    await recurring('1', 1);
    final facts = await review();
    expect((facts.pausedRecurring.count, facts.endingRecurring.count), (1, 1));
    // By the cycle, which differ: no sum of them means anything.
    expect(facts.pausedRecurring.amounts, isEmpty);
  });

  test('tasks: worked for a client over a week ago, to be billed', () async {
    Future<void> task(
      Object? log, {
      String clientId = 'c1',
      bool running = false,
      String invoiceId = '',
    }) => db.taskDao.upsert(
      TasksCompanion.insert(
        id: 't${n++}',
        companyId: 'co',
        updatedAt: 1,
        clientId: Value(clientId),
        isRunning: Value(running),
        invoiceId: Value(invoiceId),
        payload: jsonEncode({
          'time_log': log is String ? log : jsonEncode(log),
        }),
      ),
    );
    await client('c1');
    final old = [
      [at(-10), at(-9), 'x', true],
    ];
    await task(old);
    // The shorter entry an older server sends is billable.
    await task([
      [at(-10), at(-9)],
    ]);
    await task(old, clientId: '');
    await task(old, running: true);
    await task(old, invoiceId: 'i1');
    await task([
      [at(-2), at(-1), '', true],
    ]);
    await task([
      [at(2), at(3), '', true],
    ]);
    await task([
      [at(-10), at(-9), '', false],
    ]);
    await task('');
    await task('not json');
    expect((await review()).uninvoicedTasks.count, 2);
  });

  test('expenses: to be billed to a client, over a week old', () async {
    Future<void> expense({
      String clientId = 'c1',
      bool bill = true,
      int created = -10,
      String invoiceId = '',
    }) => db.expenseDao.upsert(
      ExpensesCompanion.insert(
        id: 'e${n++}',
        companyId: 'co',
        updatedAt: 1,
        createdAt: Value(at(created)),
        payload: '{}',
        clientId: Value(clientId),
        amount: const Value('12'),
        currencyId: const Value('1'),
        shouldBeInvoiced: Value(bill),
        invoiceId: Value(invoiceId),
      ),
    );
    await client('c1');
    await expense();
    await expense(clientId: '');
    await expense(bill: false);
    await expense(created: -2);
    await expense(invoiceId: 'i1');
    final expenses = (await review()).uninvoicedExpenses;
    expect(expenses.count, 1);
    expect(expenses.amounts, {'1': Decimal.fromInt(12)});
  });

  test('clients who can\'t be emailed what there is to send', () async {
    await client('a', name: 'Owes', email: '', balance: '10');
    await client('b', name: 'Drafted', email: '');
    await invoice(clientId: 'b', status: '1');
    await client('c', name: 'Neither', email: '');
    await client('d', name: 'Reached', balance: '10');
    await client(
      'e',
      name: 'Other contact',
      email: '',
      balance: '10',
      otherEmails: ['x@y.co'],
    );
    expect(
      [for (final c in (await review()).clientsWithoutEmail) c.name],
      ['Drafted', 'Owes'],
    );
  });

  test('changes that did not get through, of this company', () async {
    Future<void> row(String state, {String company = 'co'}) =>
        db.outboxDao.enqueue(
          OutboxCompanion.insert(
            companyId: company,
            entityType: 'client',
            entityId: 'x',
            mutationKind: 'update',
            payload: '{}',
            idempotencyKey: '${n++}',
            nextAttemptAt: 0,
            state: Value(state),
            createdAt: 0,
          ),
        );
    await row('dead');
    await row('unconfirmed');
    await row('pending');
    await row('dead', company: 'other');
    expect((await review()).unsynced, 2);
  });

  test(
    'only the lists the user has are read; what is all here is known',
    () async {
      await client('c1', email: '', balance: '10');
      await invoice(due: -3);
      await synced(['invoice', 'recurring_invoice']);
      final facts = await review(sees: {EntityType.task});
      expect(facts.overdue.count, 0);
      expect(facts.clientsWithoutEmail, isEmpty);
      expect(facts.synced, {EntityType.invoice, EntityType.recurringInvoice});
    },
  );

  group('how it is used', () {
    Future<AssistantUsageFacts> usage({
      Map<EntityType, int?> server = const {},
      List<(EntityType, Map<String, String>)>? asked,
      Set<EntityType> creates = _everything,
      bool admin = true,
    }) => reader().usage(
      'co',
      sees: _everything,
      creates: creates,
      isAdmin: admin,
      canConnectBanks: true,
      canSendEInvoices: true,
      peppolCountries: const {'276'},
      serverCount: (type, filters) async {
        asked?.add((type, filters));
        return server[type];
      },
    );

    test('what was billed, cancelled and typed in of late', () async {
      await client('c1', country: '276', classification: 'business');
      await client('c2', country: '276');
      await client('c3', country: '840', classification: 'business');
      await invoice(status: '2');
      await invoice(status: '4', archived: true);
      await invoice(status: '1');
      await invoice(date: -100);
      await invoice(status: '5', date: -100);
      await invoice(status: '5', date: -200);
      await payment(manual: true);
      await payment(manual: true, date: -100);
      await payment();
      final facts = await usage();
      expect(facts.billed, 2);
      expect(facts.cancelled, 1);
      expect(facts.manualPayments, 1);
      expect(facts.peppolBusinesses, 1);
    });

    test('the same amount month after month, by hand', () async {
      await client('c1', name: 'Acme');
      await client('c2', name: 'Beta');
      await client('c3', name: 'Recurs');
      await synced(['recurring_invoice']);
      for (final ago in [-5, -35, -65, -95]) {
        await invoice(date: ago, status: '4', archived: true, amount: '250');
        await invoice(date: ago, clientId: 'c2', amount: '${100 - ago}');
        await invoice(
          date: ago,
          clientId: 'c3',
          payload: const {'recurring_id': 'r1'},
        );
      }
      expect((await usage()).billedAlike, (name: 'Acme', months: 4));

      // One that recurs already is no news.
      await db.recurringInvoiceDao.upsert(
        RecurringInvoicesCompanion.insert(
          id: 'r9',
          companyId: 'co',
          updatedAt: 1,
          payload: '{}',
          clientId: const Value('c1'),
          statusId: const Value('2'),
        ),
      );
      expect((await usage()).billedAlike, isNull);
    });

    test(
      'a schedule this device may not hold is the server\'s to know',
      () async {
        await client('c1', name: 'Acme');
        for (final ago in [-5, -35, -65]) {
          await invoice(date: ago);
        }
        final asked = <(EntityType, Map<String, String>)>[];
        expect(
          (await usage(asked: asked)).billedAlike,
          isNull,
          reason: 'offline',
        );
        expect(
          asked.where((a) => a.$1 == EntityType.recurringInvoice).single.$2,
          {'client_id': 'c1', 'client_status': 'active,paused'},
        );
        expect(
          (await usage(server: {EntityType.recurringInvoice: 1})).billedAlike,
          isNull,
        );
        expect(
          (await usage(
            server: {EntityType.recurringInvoice: 0},
          )).billedAlike?.name,
          'Acme',
        );
      },
    );

    test(
      'what isn\'t here is asked after; what can\'t be told isn\'t known',
      () async {
        await client('c1');
        await invoice();
        final asked = <(EntityType, Map<String, String>)>[];
        // Only what a suggestion could be made of: no projects, so no tasks.
        expect((await usage(asked: asked)).hasExpenses, isNull);
        expect([for (final a in asked) a.$1], [EntityType.expense]);
        expect(asked.single.$2, {'status': 'active,archived,deleted'});
        expect(
          (await usage(server: {EntityType.expense: 4})).hasExpenses,
          isTrue,
        );
        expect(
          (await usage(server: {EntityType.expense: 0})).hasExpenses,
          isFalse,
        );
        await synced(['expense']);
        asked.clear();
        expect((await usage(asked: asked)).hasExpenses, isFalse);
        expect(asked, isEmpty);
      },
    );
  });
}
