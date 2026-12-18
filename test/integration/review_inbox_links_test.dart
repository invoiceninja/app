import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:admin/app/review_inbox_links.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/repositories/bank_link_guard.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/bank_transactions_api.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_event.dart';

import '../app/_review_inbox_fixtures.dart';

/// The review inbox's Confirm, Confirm N and their Undo, through the real
/// sync engine (docs/expense-review-inbox.md § The inbox screen and its
/// controller).
class _FakeBankTransactionsApi implements BankTransactionsApi {
  final lines = <String, BankTransactionApi>{};
  final matched = <List<Map<String, dynamic>>>[];

  @override
  Future<BankTransactionItemApi> get(String id) async {
    final line = lines[id];
    if (line == null) throw const NotFoundException();
    return BankTransactionItemApi(data: line);
  }

  @override
  Future<BankTransactionListApi> match({
    required List<Map<String, dynamic>> transactions,
    required String idempotencyKey,
  }) async {
    RequestScope.current
      ?..markWriteSent()
      ..markCommitted();
    matched.add(transactions);
    final entry = transactions.single;
    final id = '${entry['id']}';
    final linked = lines[id]!.copyWith(
      expenseId: '${entry['expense_id']}',
      statusId: kTransactionStatusConverted,
      updatedAt: 1700000300,
    );
    lines[id] = linked;
    return BankTransactionListApi(data: [linked]);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeExpensesApi implements ExpensesApi {
  final expenses = <String, ExpenseApi>{};

  @override
  Future<ExpenseItemApi> get(String id) async {
    final e = expenses[id];
    if (e == null) throw const NotFoundException();
    return ExpenseItemApi(data: e);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late _FakeBankTransactionsApi linesApi;
  late _FakeExpensesApi expensesApi;
  late BankTransactionRepository lines;
  late ExpenseRepository expenses;
  late SyncRepository sync;
  late ReviewInboxLinks links;
  late List<SyncEvent> events;
  late List<LandedMutation> landed;
  late List<StreamSubscription<Object>> subs;
  late DateTime clock;

  /// The app's wiring: a queued row kicks a drain at once.
  late BankTransactionRepository kickingLines;
  late ReviewInboxLinks kickingLinks;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    linesApi = _FakeBankTransactionsApi();
    expensesApi = _FakeExpensesApi();
    clock = DateTime(2026, 12, 18, 12);
    lines = BankTransactionRepository(db: db, api: linesApi, now: () => clock);
    expenses = ExpenseRepository(db: db, api: expensesApi);
    final guard = BankLinkGuard(
      transactionsApi: linesApi,
      expensesApi: expensesApi,
      transactions: lines,
      expenses: expenses,
    );
    sync = SyncRepository(
      db: db,
      now: () => clock,
      registry: EntityRegistry({
        EntityType.transaction: EntityHandlers(
          type: EntityType.transaction,
          wireName: 'bank_transaction',
          apiPath: '/api/v1/bank_transactions',
          routePath: '/transactions',
          icon: Icons.account_balance,
          dispatcher:
              BaseEntitySyncDispatcher<
                BankTransactionItemApi,
                BankTransactionApi
              >(
                api: linesApi,
                repo: lines,
                dataOf: (i) => i.data,
                customActions: {MutationKind.linkToExpense: guard.link},
              ),
        ),
        EntityType.expense: EntityHandlers(
          type: EntityType.expense,
          wireName: 'expense',
          apiPath: '/api/v1/expenses',
          routePath: '/expenses',
          icon: Icons.receipt,
          dispatcher: BaseEntitySyncDispatcher<ExpenseItemApi, ExpenseApi>(
            api: expensesApi,
            repo: expenses,
            dataOf: (i) => i.data,
          ),
        ),
      }),
    );
    links = ReviewInboxLinks(
      transactions: lines,
      expenses: expenses,
      sync: sync,
    );
    kickingLines = BankTransactionRepository(
      db: db,
      api: linesApi,
      now: () => clock,
      onEnqueued: (companyId) => sync.drainOnce(companyId: companyId),
    );
    kickingLinks = ReviewInboxLinks(
      transactions: kickingLines,
      expenses: expenses,
      sync: sync,
    );
    events = [];
    landed = [];
    subs = [sync.events.listen(events.add), sync.landed.listen(landed.add)];
  });

  tearDown(() async {
    for (final s in subs) {
      await s.cancel();
    }
    await sync.dispose();
    await db.close();
  });

  /// A pair on the server and on the device, and its card.
  Future<ReviewCard> pair(String t, String e, {String amount = '12.40'}) async {
    final line = lineApi(t, amount: amount);
    final exp = expenseApi(e, amount: amount);
    linesApi.lines[t] = line;
    expensesApi.expenses[e] = exp;
    await lines.applyUpdateResponse(companyId: reviewCo, serverResponse: line);
    await expenses.applyUpdateResponse(
      companyId: reviewCo,
      serverResponse: exp,
    );
    return reviewCards(
      ReviewInputs(
        transactions: [line_(line)],
        expenses: [expense(e, amount: amount)],
        today: reviewToday,
        companyCurrencyId: '1',
      ),
    ).single;
  }

  Future<List<OutboxRow>> outbox() => (db.select(
    db.outbox,
  )..orderBy([(o) => OrderingTerm(expression: o.id)])).get();

  test(
    'Confirm queues one link, checked first, in a batch of its own',
    () async {
      final card = await pair('t1', 'e1');
      final row = await links.confirm(companyId: reviewCo, card: card);
      final rows = await outbox();
      expect(rows.single.id, row);
      expect(rows.single.mutationKind, MutationKind.linkToExpense.wireName);
      expect(rows.single.batchId, isNotNull);
      final payload = jsonDecode(rows.single.payload) as Map<String, dynamic>;
      expect(payload[kCheckLinkFirstPayloadKey], isTrue);
      expect(payload['transactions'], [
        {'id': 't1', 'expense_id': 'e1'},
      ]);
    },
  );

  test('Undo before it is sent takes back the link and what its batch '
      'queued after it, and nothing reaches the server', () async {
    final card = await pair('t1', 'e1');
    final row = await links.confirm(companyId: reviewCo, card: card);
    // Something queued behind it in its batch.
    final batchId = (await outbox()).single.batchId;
    await lines.unlinkTransactions(
      companyId: reviewCo,
      transactionIds: ['t1'],
      batchId: batchId,
    );
    // And something else of the company's, which stays.
    await lines.archive(companyId: reviewCo, id: 't_other');
    expect(await outbox(), hasLength(3));

    expect(await links.takeBack(companyId: reviewCo, rowIds: [row]), 1);

    final left = await outbox();
    expect(left.single.mutationKind, MutationKind.archive.wireName);
    expect(
      (await lines.linkClaims(companyId: reviewCo)).transactionIds,
      isNot(contains('t1')),
    );
    await sync.drainOnce(companyId: reviewCo);
    expect(linesApi.matched, isEmpty);
  });

  test('Undo after it was sent takes nothing back', () async {
    final card = await pair('t1', 'e1');
    final row = await links.confirm(companyId: reviewCo, card: card);
    await sync.drainOnce(companyId: reviewCo);
    expect(linesApi.matched, hasLength(1));
    expect(await links.takeBack(companyId: reviewCo, rowIds: [row]), 0);
  });

  test('Undo of a link tried once is refused: it may have landed', () async {
    final card = await pair('t1', 'e1');
    final row = await links.confirm(companyId: reviewCo, card: card);
    await (db.update(db.outbox)..where((o) => o.id.equals(row))).write(
      const OutboxCompanion(attempts: Value(1)),
    );
    expect(await links.takeBack(companyId: reviewCo, rowIds: [row]), 0);
    expect(await outbox(), hasLength(1));
  });

  test('Confirm N queues one link per pair, each in its own batch; one '
      'refusal costs only its own pair', () async {
    final cards = [
      await pair('t1', 'e1'),
      await pair('t2', 'e2', amount: '20.00'),
      await pair('t3', 'e3', amount: '30.00'),
    ];
    // Linked elsewhere on the server since the device looked.
    expensesApi.expenses['e2'] = expensesApi.expenses['e2']!.copyWith(
      transactionId: 't_other',
      updatedAt: 1700000200,
    );

    final rows = await links.confirmAll(companyId: reviewCo, cards: cards);
    final queued = await outbox();
    expect(queued.map((r) => r.id), rows);
    expect(queued.map((r) => r.batchId).toSet(), hasLength(3));

    await sync.drainOnce(companyId: reviewCo);

    expect(await outbox(), isEmpty);
    expect(linesApi.matched.map((m) => m.single['id']), [
      't1',
      't3',
    ], reason: 'the refused one was checked first and never posted');
    final refused = events.whereType<RefusedEvent>().single;
    expect(refused.entityId, 't2');
    expect(
      landed.where((m) => m.mutationKind == 'link_to_expense'),
      hasLength(2),
    );
    expect(events.whereType<DeadEvent>(), isEmpty);
  });

  group('parked for the Undo', () {
    final window = ReviewInboxLinks.undoWindow(const Duration(seconds: 8));

    test('Undo right after Confirm takes the link back, though queuing it '
        'kicked a drain', () async {
      final card = await pair('t1', 'e1');
      final row = await kickingLinks.confirm(
        companyId: reviewCo,
        card: card,
        notBefore: window,
      );
      // The kick, and the pass it makes.
      await pumpEventQueue();
      await sync.drainOnce(companyId: reviewCo);
      expect(linesApi.matched, isEmpty, reason: 'parked, so not sent');
      final parked = (await outbox()).single;
      expect(parked.attempts, 0);
      expect(parked.lastError, isNull);

      expect(
        await kickingLinks.takeBack(companyId: reviewCo, rowIds: [row]),
        1,
      );
      expect(await outbox(), isEmpty);
    });

    test('a parked link is sent once its time comes, and the retry timer is '
        'armed for then', () async {
      final card = await pair('t1', 'e1');
      await kickingLinks.confirm(
        companyId: reviewCo,
        card: card,
        notBefore: window,
      );
      await pumpEventQueue();
      await sync.drainOnce(companyId: reviewCo);
      expect(linesApi.matched, isEmpty);
      expect(await sync.debugNextRetryIn(reviewCo), window);

      clock = clock.add(window);
      await sync.drainOnce(companyId: reviewCo);
      expect(linesApi.matched, hasLength(1));
      expect(await outbox(), isEmpty);
      expect(landed.single.mutationKind, 'link_to_expense');
    });

    test('the window is the toast\'s time and a margin', () {
      expect(window, const Duration(seconds: 10));
    });
  });
}

BankTransaction line_(BankTransactionApi api) => BankTransaction.fromApi(api);
