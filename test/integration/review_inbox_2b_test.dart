import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:admin/app/review_inbox_links.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/bank_link_guard.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/bank_transactions_api.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/expenses/review_amounts.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_event.dart';

import '../app/_review_inbox_fixtures.dart';

/// The review inbox's piece 2B writes through the real sync engine
/// (docs/expense-review-inbox.md): Confirm with the bank amount, Choose
/// another, Create expense in place, and Undo after a link landed.

/// A server that links, unlinks, creates and updates as Invoice Ninja's does.
class _Server {
  final lines = <String, BankTransactionApi>{};
  final expenses = <String, ExpenseApi>{};
  final matched = <Map<String, dynamic>>[];
  final unlinked = <List<String>>[];
  final updates = <Map<String, dynamic>>[];
  final creates = <Map<String, dynamic>>[];

  /// The unlink answers 200 and does nothing (no `edit` on the line).
  bool unlinkDoesNothing = false;

  /// Every expense write fails as a dropped connection does.
  bool offline = false;

  /// Only expense updates fail so.
  bool updatesOffline = false;

  /// Every read of a transaction fails as a dropped connection does.
  bool linesOffline = false;

  /// How many times a transaction was read.
  int lineReads = 0;

  /// `MatchBankTransactions::linkExpense`.
  BankTransactionApi? link(String id, String expenseId) {
    final line = lines[id];
    final e = expenses[expenseId];
    if (line == null || e == null || e.transactionId.isNotEmpty) return null;
    expenses[expenseId] = e.copyWith(
      transactionId: id,
      paymentDate: line.date,
      transactionReference: e.transactionReference.isEmpty
          ? line.description
          : e.transactionReference,
      updatedAt: e.updatedAt + 10,
    );
    final ids = [
      ...line.expenseId.split(',').where((x) => x.isNotEmpty),
      expenseId,
    ];
    return lines[id] = line.copyWith(
      expenseId: ids.join(','),
      statusId: kTransactionStatusConverted,
      updatedAt: line.updatedAt + 10,
    );
  }
}

class _Lines implements BankTransactionsApi {
  _Lines(this.server);
  final _Server server;

  @override
  Future<BankTransactionItemApi> get(String id) async {
    if (server.linesOffline) throw const NetworkException('Connection reset');
    server.lineReads++;
    final line = server.lines[id];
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
    final entry = transactions.single;
    server.matched.add(entry);
    final linked = server.link('${entry['id']}', '${entry['expense_id']}');
    return BankTransactionListApi(data: [?linked]);
  }

  @override
  Future<BankTransactionListApi> bulkAction({
    required String action,
    required List<String> ids,
    required String idempotencyKey,
  }) async {
    RequestScope.current
      ?..markWriteSent()
      ..markCommitted();
    expect(action, 'unlink');
    server.unlinked.add(ids);
    final out = <BankTransactionApi>[];
    for (final id in ids) {
      final line = server.lines[id]!;
      if (server.unlinkDoesNothing) {
        out.add(line);
        continue;
      }
      for (final e in line.expenseId.split(',').where((x) => x.isNotEmpty)) {
        server.expenses[e] = server.expenses[e]!.copyWith(transactionId: '');
      }
      out.add(
        server.lines[id] = line.copyWith(
          expenseId: '',
          statusId: kTransactionStatusUnmatched,
          updatedAt: line.updatedAt + 10,
        ),
      );
    }
    return BankTransactionListApi(data: out);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Expenses implements ExpensesApi {
  _Expenses(this.server);
  final _Server server;

  @override
  Future<ExpenseItemApi> get(String id) async {
    if (server.offline) throw const NetworkException('Connection reset');
    final e = server.expenses[id];
    if (e == null) throw const NotFoundException();
    return ExpenseItemApi(data: e);
  }

  @override
  Future<ExpenseItemApi> update({
    required String id,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
    bool requiresPassword = false,
    Map<String, String>? query,
  }) async {
    if (server.offline || server.updatesOffline) {
      throw const NetworkException('Connection reset');
    }
    RequestScope.current
      ?..markWriteSent()
      ..markCommitted();
    server.updates.add(payload);
    final e = server.expenses[id]!;
    return ExpenseItemApi(
      data: server.expenses[id] = e.copyWith(
        amount: (payload['amount'] as Object?) ?? e.amount,
        paymentDate: '${payload['payment_date'] ?? e.paymentDate}',
        transactionReference:
            '${payload['transaction_reference'] ?? e.transactionReference}',
        updatedAt: e.updatedAt + 10,
      ),
    );
  }

  @override
  Future<ExpenseItemApi> create({
    required Map<String, dynamic> payload,
    required String idempotencyKey,
    bool requiresPassword = false,
    Map<String, String>? query,
  }) async {
    if (server.offline) throw const NetworkException('Connection reset');
    RequestScope.current
      ?..markWriteSent()
      ..markCommitted();
    server.creates.add(payload);
    return ExpenseItemApi(
      data: server.expenses['e_real'] = ExpenseApi(
        id: 'e_real',
        amount: (payload['amount'] as Object?) ?? '0',
        date: '${payload['date'] ?? ''}',
        vendorId: '${payload['vendor_id'] ?? ''}',
        updatedAt: 1700000400,
      ),
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late _Server server;
  late BankTransactionRepository lines;
  late ExpenseRepository expenses;
  late SyncRepository sync;
  late ReviewInboxLinks links;
  late List<SyncEvent> events;
  late StreamSubscription<SyncEvent> sub;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    server = _Server();
    final linesApi = _Lines(server);
    final expensesApi = _Expenses(server);
    lines = BankTransactionRepository(db: db, api: linesApi);
    expenses = ExpenseRepository(db: db, api: expensesApi);
    final guard = BankLinkGuard(
      transactionsApi: linesApi,
      expensesApi: expensesApi,
      transactions: lines,
      expenses: expenses,
    );
    sync = SyncRepository(
      db: db,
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
                customActions: {
                  MutationKind.linkToExpense: guard.link,
                  MutationKind.unlinkTransaction: guard.unlink,
                },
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
    sync.refreshRecord = (companyId, type, id) async {
      if (type == EntityType.expense) {
        await expenses.refreshByIds(companyId: companyId, ids: [id]);
      }
    };
    links = ReviewInboxLinks(
      transactions: lines,
      expenses: expenses,
      sync: sync,
    );
    events = [];
    sub = sync.events.listen(events.add);
  });

  tearDown(() async {
    await sub.cancel();
    await sync.dispose();
    await db.close();
  });

  Future<List<OutboxRow>> outbox() => (db.select(
    db.outbox,
  )..orderBy([(o) => OrderingTerm(expression: o.id)])).get();

  Future<Expense?> local(String id) =>
      expenses.watch(companyId: reviewCo, id: id).first;

  /// [line] and [expense] on the server and the device.
  Future<void> seed(BankTransactionApi line, List<ExpenseApi> list) async {
    server.lines[line.id] = line;
    await lines.applyUpdateResponse(companyId: reviewCo, serverResponse: line);
    for (final e in list) {
      server.expenses[e.id] = e;
      await expenses.applyUpdateResponse(
        companyId: reviewCo,
        serverResponse: e,
      );
    }
  }

  ReviewCard cardFor(BankTransactionApi line, ExpenseApi e) {
    final cards = reviewCards(
      ReviewInputs(
        transactions: [BankTransaction.fromApi(line)],
        expenses: [Expense.fromApi(e)],
        today: reviewToday,
        companyCurrencyId: '1',
        vendors: const [(id: 'v_nopa', name: 'Nopa')],
      ),
    );
    return cards.firstWhere((c) => c.kind == ReviewCardKind.pair);
  }

  // A tip: $42.00 on the receipt, $50.40 charged.
  final tipLine = lineApi(
    't1',
    amount: '50.40',
    date: '2026-12-11',
    description: 'NOPA SAN FRANCISCO',
  );
  final tipExpense = expenseApi(
    'e1',
    amount: '42.00',
    date: '2026-12-10',
    vendorId: 'v_nopa',
  );

  group('Confirm, use bank amount', () {
    test('the update goes only after the link, at the bank amount, carrying '
        'what the link sets, and the prediction is never sent', () async {
      await seed(tipLine, [tipExpense]);
      await links.confirmUsingBankAmount(
        companyId: reviewCo,
        card: cardFor(tipLine, tipExpense),
      );
      final queued = await outbox();
      expect(queued.map((r) => r.mutationKind), ['link_to_expense', 'update']);
      expect(queued[1].batchId, queued[0].batchId);
      final predicted = jsonDecode(
        queued[1].payload,
      )[kLinkPredictionPayloadKey];
      expect(predicted, {
        'payment_date': '2026-12-11',
        'transaction_reference': 'NOPA SAN FRANCISCO',
        'amount': '50.4',
      });
      // The local copy shows the bank's amount at once.
      expect((await local('e1'))!.amount.toString(), '50.4');

      await sync.drainOnce(companyId: reviewCo);

      expect(server.matched, hasLength(1));
      final update = server.updates.single;
      expect(update['amount'], '50.4');
      expect(update['payment_date'], '2026-12-11');
      expect(update['transaction_reference'], 'NOPA SAN FRANCISCO');
      expect(update.containsKey(kLinkPredictionPayloadKey), isFalse);
      expect(await outbox(), isEmpty);
    });

    test('a refused link discards the amount change', () async {
      await seed(tipLine, [tipExpense]);
      final card = cardFor(tipLine, tipExpense);
      // Linked elsewhere since the device looked.
      server.expenses['e1'] = tipExpense.copyWith(transactionId: 't_other');
      await links.confirmUsingBankAmount(companyId: reviewCo, card: card);

      await sync.drainOnce(companyId: reviewCo);
      await pumpEventQueue();

      expect(server.matched, isEmpty, reason: 'checked first');
      expect(server.updates, isEmpty);
      expect(await outbox(), isEmpty);
      expect(events.whereType<RefusedEvent>(), hasLength(1));
    });

    test('a plain save merged into the update, then refused, is held dead '
        'without the fields the link would have set', () async {
      await seed(tipLine, [tipExpense]);
      final card = cardFor(tipLine, tipExpense);
      await links.confirmUsingBankAmount(companyId: reviewCo, card: card);
      // The user edits the notes while the link waits: merged in place.
      final e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Team dinner'),
      );
      final merged = (await outbox())[1];
      expect(carriesMergedSave(merged.payload), isTrue);
      expect(
        (jsonDecode(merged.payload) as Map)[kLinkPredictionPayloadKey],
        isNotNull,
        reason: 'the merge keeps what was predicted named',
      );
      server.expenses['e1'] = tipExpense.copyWith(transactionId: 't_other');

      await sync.drainOnce(companyId: reviewCo);

      final held = (await outbox()).single;
      expect(held.state, 'dead');
      expect(held.lastError, kLinkRefusedHeldSaveError);
      final body = jsonDecode(held.payload) as Map<String, dynamic>;
      expect(body['public_notes'], 'Team dinner');
      expect(body.containsKey('payment_date'), isFalse);
      expect(body.containsKey('transaction_reference'), isFalse);
      expect(body.containsKey(kLinkPredictionPayloadKey), isFalse);
      expect(
        body.containsKey('amount'),
        isFalse,
        reason: 'the bank amount was the prediction, not the user\'s',
      );
      // On the device too: the form's next save must not send the date the
      // link never set, nor the bank's amount.
      final after = (await local('e1'))!;
      expect(after.paymentDate, isNull);
      expect(after.transactionReference, '');
      expect(after.amount.toString(), '42');
      expect(after.publicNotes, 'Team dinner');
    });

    test('an amount the user typed since stays in the held save and on the '
        'device', () async {
      await seed(tipLine, [tipExpense]);
      final card = cardFor(tipLine, tipExpense);
      await links.confirmUsingBankAmount(companyId: reviewCo, card: card);
      final e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(amount: Decimal.parse('45')),
      );
      server.expenses['e1'] = tipExpense.copyWith(transactionId: 't_other');

      await sync.drainOnce(companyId: reviewCo);

      final body = jsonDecode((await outbox()).single.payload) as Map;
      expect(body['amount'], '45');
      expect((await local('e1'))!.amount.toString(), '45');
    });

    test('Undo of it refuses to take back a form edit merged into it, and '
        'says so', () async {
      await seed(tipLine, [tipExpense]);
      final link = await links.confirmUsingBankAmount(
        companyId: reviewCo,
        card: cardFor(tipLine, tipExpense),
      );
      final e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Team dinner'),
      );
      expect(await links.takeBack(companyId: reviewCo, rowIds: [link]), 0);
      final left = await outbox();
      expect(left.map((r) => r.mutationKind), ['link_to_expense', 'update']);
      expect(jsonDecode(left[1].payload)['public_notes'], 'Team dinner');
      expect(
        await links.notTakenBack(reviewCo, link, online: () async => true),
        UndoLandedOutcome.editedSince,
      );
    });

    test('an edit queued before it survives it, and its take-back', () async {
      await seed(tipLine, [tipExpense]);
      final card = cardFor(tipLine, tipExpense);
      // Offline: the user's own edit waits to sync.
      final e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Client lunch'),
      );
      final edit = (await outbox()).single;
      final link = await links.confirmUsingBankAmount(
        companyId: reviewCo,
        card: card,
      );
      expect((await outbox()).first.id, edit.id, reason: 'not replaced');
      expect(await links.takeBack(companyId: reviewCo, rowIds: [link]), 1);
      final left = (await outbox()).single;
      expect(left.id, edit.id);
      expect(jsonDecode(left.payload)['public_notes'], 'Client lunch');
    });
  });

  group('Undo while it is still being sent', () {
    test('offline, it says to connect; online, to try again in a '
        'moment', () async {
      final line = lineApi('t1');
      await seed(line, [expenseApi('e1')]);
      final row = await links.confirm(
        companyId: reviewCo,
        card: cardFor(line, expenseApi('e1')),
      );
      // Tried offline: queued again, so no longer taken back.
      server.linesOffline = true;
      await sync.drainOnce(companyId: reviewCo);
      expect(await links.takeBack(companyId: reviewCo, rowIds: [row]), 0);
      expect(
        await links.notTakenBack(reviewCo, row, online: () async => false),
        UndoLandedOutcome.offline,
      );
      expect(
        await links.notTakenBack(reviewCo, row, online: () async => true),
        UndoLandedOutcome.stillSending,
      );
    });
  });

  group('A plain save while its link waits', () {
    final exactLine = lineApi('t1', date: '2026-12-12');
    final exactExpense = expenseApi('e1');

    Future<void> confirmed(ExpenseApi e) async {
      await seed(exactLine, [e]);
      await links.confirm(companyId: reviewCo, card: cardFor(exactLine, e));
    }

    test('an empty payment date is not sent over the one the link set, nor '
        'a reference', () async {
      await confirmed(exactExpense);
      final e = (await local('e1'))!;
      expect(e.paymentDate, isNull);
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Client lunch'),
      );
      await sync.drainOnce(companyId: reviewCo);

      final update = server.updates.single;
      expect(update['public_notes'], 'Client lunch');
      expect(update.containsKey('payment_date'), isFalse);
      expect(update.containsKey('transaction_reference'), isFalse);
      expect(server.expenses['e1']!.paymentDate, '2026-12-12');
      expect(server.expenses['e1']!.transactionReference, 'SQ *BLUE BOTTLE');
      expect(await outbox(), isEmpty);
    });

    test('an older payment date is not sent over the one the link '
        'set', () async {
      await confirmed(exactExpense.copyWith(paymentDate: '2026-11-01'));
      final e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Client lunch'),
      );
      await sync.drainOnce(companyId: reviewCo);

      expect(server.updates.single.containsKey('payment_date'), isFalse);
      expect(server.expenses['e1']!.paymentDate, '2026-12-12');
    });

    test('a payment date the user changed is sent', () async {
      await confirmed(exactExpense);
      final e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(paymentDate: const Date(2026, 12, 1)),
      );
      await sync.drainOnce(companyId: reviewCo);

      expect(server.updates.single['payment_date'], '2026-12-01');
    });

    test('a change of it in a save the next one replaces is still '
        'sent', () async {
      await confirmed(exactExpense);
      var e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(paymentDate: const Date(2026, 12, 1)),
      );
      e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Client lunch'),
      );
      expect((await outbox()).map((r) => r.mutationKind), [
        'link_to_expense',
        'update',
      ], reason: 'the second save replaced the first');
      await sync.drainOnce(companyId: reviewCo);

      final update = server.updates.single;
      expect(update['payment_date'], '2026-12-01');
      expect(update['public_notes'], 'Client lunch');
    });

    test('an edit of an expense made in place, in its Undo window, sends '
        'neither field', () async {
      final alone = lineApi(
        't9',
        amount: '64.99',
        date: '2026-12-09',
        description: 'AMAZON MKTPLACE PMTS',
        vendorId: 'v_amazon',
      );
      await seed(alone, const []);
      final made = await links.createAndLink(
        companyId: reviewCo,
        transactionId: 't9',
        draft: expenseForTransaction(
          BankTransaction.fromApi(alone),
          blank: Expense.fromApi(const ExpenseApi(exchangeRate: '1')),
          shouldBeInvoiced: false,
          invoiceDocuments: false,
        ),
      );
      final e = (await local(made.expenseId))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Printer ink'),
      );
      final queued = jsonDecode((await outbox()).last.payload) as Map;
      expect(queued['public_notes'], 'Printer ink');
      expect(queued.containsKey('payment_date'), isFalse);
      expect(queued.containsKey('transaction_reference'), isFalse);

      await sync.drainOnce(companyId: reviewCo);
      final update = server.updates.single;
      expect(update.containsKey('payment_date'), isFalse);
      expect(update.containsKey('transaction_reference'), isFalse);
      expect(server.expenses['e_real']!.paymentDate, '2026-12-09');
    });
  });

  group('A form opened before its link landed', () {
    final exactLine = lineApi('t1', date: '2026-12-12');
    final exactExpense = expenseApi('e1');

    /// The form opens, then the link is confirmed and lands.
    Future<Expense> openedThenLinked(ExpenseApi e) async {
      await seed(exactLine, [e]);
      final form = (await local('e1'))!;
      await links.confirm(companyId: reviewCo, card: cardFor(exactLine, e));
      await sync.drainOnce(companyId: reviewCo);
      expect(server.lines['t1']!.expenseId, 'e1');
      return form;
    }

    test('its empty payment date is not sent over the one the link set, nor '
        'a reference', () async {
      final form = await openedThenLinked(exactExpense);
      expect(form.paymentDate, isNull);
      await expenses.save(
        companyId: reviewCo,
        expense: form.copyWith(publicNotes: 'Client lunch'),
        original: form,
      );
      await sync.drainOnce(companyId: reviewCo);

      final update = server.updates.single;
      expect(update['public_notes'], 'Client lunch');
      expect(update.containsKey('payment_date'), isFalse);
      expect(update.containsKey('transaction_reference'), isFalse);
      expect(server.expenses['e1']!.paymentDate, '2026-12-12');
      // The device keeps the server's, so the next form opens on it.
      expect((await local('e1'))!.paymentDate, const Date(2026, 12, 12));
    });

    test('nor its older payment date', () async {
      final form = await openedThenLinked(
        exactExpense.copyWith(paymentDate: '2026-11-01'),
      );
      await expenses.save(
        companyId: reviewCo,
        expense: form.copyWith(publicNotes: 'Client lunch'),
        original: form,
      );
      await sync.drainOnce(companyId: reviewCo);

      expect(server.updates.single.containsKey('payment_date'), isFalse);
      expect(server.expenses['e1']!.paymentDate, '2026-12-12');
    });

    test('a payment date the user changed in it is sent', () async {
      final form = await openedThenLinked(exactExpense);
      await expenses.save(
        companyId: reviewCo,
        expense: form.copyWith(paymentDate: const Date(2026, 12, 1)),
        original: form,
      );
      await sync.drainOnce(companyId: reviewCo);

      expect(server.updates.single['payment_date'], '2026-12-01');
    });

    test('with no record to compare with, neither field is sent', () async {
      final form = await openedThenLinked(exactExpense);
      await expenses.save(
        companyId: reviewCo,
        expense: form.copyWith(paymentDate: const Date(2026, 12, 1)),
      );
      await sync.drainOnce(companyId: reviewCo);

      expect(server.updates.single.containsKey('payment_date'), isFalse);
    });

    test('a save queued while the link waited, then re-saved after it landed, '
        'sends no stale field', () async {
      await seed(exactLine, [exactExpense]);
      final form = (await local('e1'))!;
      await links.confirm(
        companyId: reviewCo,
        card: cardFor(exactLine, exactExpense),
      );
      await expenses.save(
        companyId: reviewCo,
        expense: form.copyWith(publicNotes: 'First'),
        original: form,
      );
      // The link lands; the save after it does not (the expense is dirty).
      server.updatesOffline = true;
      await sync.drainOnce(companyId: reviewCo);
      expect(server.lines['t1']!.expenseId, 'e1');
      final landed = (await local('e1'))!;
      expect(landed.transactionId, 't1', reason: 'written though dirty');
      expect(landed.paymentDate, const Date(2026, 12, 12));

      await expenses.save(
        companyId: reviewCo,
        expense: form.copyWith(publicNotes: 'Second'),
        original: form,
      );
      server.updatesOffline = false;
      await sync.flushNow(companyId: reviewCo);
      await sync.drainOnce(companyId: reviewCo);

      final update = server.updates.single;
      expect(update['public_notes'], 'Second');
      expect(update.containsKey('payment_date'), isFalse);
      expect(update.containsKey('transaction_reference'), isFalse);
      expect(server.expenses['e1']!.paymentDate, '2026-12-12');
    });
  });

  group('A save while its link waits, over a failed one', () {
    test('a payment date changed in a save that failed is still '
        'sent', () async {
      final exactLine = lineApi('t1', date: '2026-12-12');
      await seed(exactLine, [expenseApi('e1')]);
      await links.confirm(
        companyId: reviewCo,
        card: cardFor(exactLine, expenseApi('e1')),
      );
      var e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(paymentDate: const Date(2026, 12, 1)),
      );
      final failed = (await outbox()).last;
      expect(jsonDecode(failed.payload)['payment_date'], '2026-12-01');
      // Rejected (a 422 on another field, say): dead, waiting for a fix.
      await (db.update(db.outbox)..where((o) => o.id.equals(failed.id))).write(
        const OutboxCompanion(state: Value('dead')),
      );
      e = (await local('e1'))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Fixed'),
      );
      final rows = await outbox();
      expect(rows.map((r) => r.mutationKind), ['link_to_expense', 'update']);
      final body = jsonDecode(rows.last.payload) as Map;
      expect(body['public_notes'], 'Fixed');
      expect(body['payment_date'], '2026-12-01');
    });
  });

  group('A refusal names its expense', () {
    test('two refusals of one bulk Confirm read apart', () async {
      final a = lineApi('t1');
      final b = lineApi('t2', amount: '20.00');
      await seed(a, [expenseApi('e1')]);
      await seed(b, [expenseApi('e2', amount: '20.00')]);
      final cards = [
        cardFor(a, expenseApi('e1')),
        cardFor(b, expenseApi('e2', amount: '20.00')),
      ];
      await links.confirmAll(companyId: reviewCo, cards: cards);
      server.expenses['e1'] = server.expenses['e1']!.copyWith(
        transactionId: 't_other',
      );
      server.expenses['e2'] = server.expenses['e2']!.copyWith(
        transactionId: 't_other',
      );

      await sync.drainOnce(companyId: reviewCo);
      await pumpEventQueue();

      expect(events.whereType<RefusedEvent>().map((e) => e.label), [
        '#e1',
        '#e2',
      ]);
    });
  });

  group('Choose another', () {
    test('one refused pick leaves the later ones queued, and they '
        'land', () async {
      final line = lineApi('t1');
      await seed(line, [expenseApi('e1'), expenseApi('e2'), expenseApi('e3')]);
      await links.linkExpenses(
        companyId: reviewCo,
        transactionId: 't1',
        expenseIds: ['e1', 'e2', 'e3'],
      );
      // e2 was linked elsewhere since: its post does nothing.
      server.expenses['e2'] = server.expenses['e2']!.copyWith(
        transactionId: 't_other',
      );

      await sync.drainOnce(companyId: reviewCo);
      await sync.drainOnce(companyId: reviewCo);
      await pumpEventQueue();

      expect(server.matched.map((m) => m['expense_id']), ['e1', 'e2', 'e3']);
      expect(server.lines['t1']!.expenseId, 'e1,e3');
      expect(await outbox(), isEmpty);
      expect(
        events.whereType<RefusedEvent>().single.reasonKey,
        kLinkRefusedExpenseLinked,
      );
    });

    test('when the first pick is refused for its expense, the next is checked '
        'first in its place', () async {
      final line = lineApi('t1');
      await seed(line, [expenseApi('e1'), expenseApi('e2')]);
      await links.linkExpenses(
        companyId: reviewCo,
        transactionId: 't1',
        expenseIds: ['e1', 'e2'],
      );
      server.expenses['e1'] = server.expenses['e1']!.copyWith(
        transactionId: 't_other',
      );

      await sync.drainOnce(companyId: reviewCo);
      await sync.drainOnce(companyId: reviewCo);
      await pumpEventQueue();

      expect(server.matched.map((m) => m['expense_id']), ['e2']);
      expect(server.lineReads, 2, reason: 'each checked before its post');
      expect(server.lines['t1']!.expenseId, 'e2');
      expect(await outbox(), isEmpty);
    });

    test('a refusal about the transaction takes the other picks with '
        'it', () async {
      final line = lineApi('t1');
      await seed(line, [expenseApi('e1'), expenseApi('e2')]);
      await links.linkExpenses(
        companyId: reviewCo,
        transactionId: 't1',
        expenseIds: ['e1', 'e2'],
      );
      server.lines['t1'] = lineApi('t1', archived: true);

      await sync.drainOnce(companyId: reviewCo);
      await sync.drainOnce(companyId: reviewCo);
      await pumpEventQueue();

      expect(server.matched, isEmpty);
      expect(await outbox(), isEmpty);
      expect(events.whereType<RefusedEvent>().map((e) => e.reasonKey), [
        kLinkRefusedTransactionGone,
      ], reason: 'one refusal, not one per pick');
    });

    test('several picks are one batch, and only the first is checked '
        'first', () async {
      final first = await links.linkExpenses(
        companyId: reviewCo,
        transactionId: 't1',
        expenseIds: ['e1', 'e2', 'e3'],
      );
      final rows = await outbox();
      expect(rows.first.id, first);
      expect(rows.map((r) => r.batchId).toSet(), hasLength(1));
      expect(rows.first.batchId, isNotNull);
      expect(
        [
          for (final r in rows)
            (jsonDecode(r.payload) as Map)[kCheckLinkFirstPayloadKey] == true,
        ],
        [true, false, false],
      );
    });
  });

  group('Create expense in place', () {
    final alone = lineApi(
      't9',
      amount: '64.99',
      date: '2026-12-09',
      description: 'AMAZON MKTPLACE PMTS',
      vendorId: 'v_amazon',
    );
    Expense draft() => expenseForTransaction(
      BankTransaction.fromApi(alone),
      blank: Expense.fromApi(const ExpenseApi(exchangeRate: '1')),
      shouldBeInvoiced: true,
      invoiceDocuments: false,
    );

    test('made offline, it lands, and its link names the real id after the '
        'remap; the create sends no payment date or reference', () async {
      await seed(alone, const []);
      final made = await links.createAndLink(
        companyId: reviewCo,
        transactionId: 't9',
        draft: draft(),
      );
      expect(made.expenseId, startsWith('tmp_'));
      server.offline = true;
      await sync.drainOnce(companyId: reviewCo);
      expect(server.creates, isEmpty);
      expect(await outbox(), hasLength(2));

      server.offline = false;
      await sync.flushNow(companyId: reviewCo);
      await sync.drainOnce(companyId: reviewCo);

      final created = server.creates.single;
      expect(created.containsKey('payment_date'), isFalse);
      expect(created.containsKey('transaction_reference'), isFalse);
      expect(created['vendor_id'], 'v_amazon');
      expect(created['should_be_invoiced'], isTrue);
      expect(server.matched.single['expense_id'], 'e_real');
      expect(await outbox(), isEmpty);
      expect(server.lines['t9']!.expenseId, 'e_real');
    });

    test('Undo before it is sent takes back both rows and the tmp_ '
        'expense', () async {
      await seed(alone, const []);
      final made = await links.createAndLink(
        companyId: reviewCo,
        transactionId: 't9',
        draft: draft(),
      );
      expect(await local(made.expenseId), isNotNull);
      expect(
        await links.takeBack(companyId: reviewCo, rowIds: [made.rowId]),
        1,
      );
      expect(await outbox(), isEmpty);
      expect(await local(made.expenseId), isNull);
    });

    test('Undo also takes what was queued against the tmp_ expense outside '
        'its batch', () async {
      await seed(alone, const []);
      final made = await links.createAndLink(
        companyId: reviewCo,
        transactionId: 't9',
        draft: draft(),
      );
      // Made in the Undo window: an edit, and a receipt.
      final e = (await local(made.expenseId))!;
      await expenses.save(
        companyId: reviewCo,
        expense: e.copyWith(publicNotes: 'Printer ink'),
      );
      await expenses.uploadDocument(
        companyId: reviewCo,
        entityId: made.expenseId,
        source: BytesUploadSource(Uint8List.fromList([1, 2, 3]), 'r.jpg'),
      );
      expect(await outbox(), hasLength(4));
      expect(
        await links.takeBack(companyId: reviewCo, rowIds: [made.rowId]),
        1,
      );
      expect(await outbox(), isEmpty);
      expect(await local(made.expenseId), isNull);
    });

    test('the batch is create, link, then the receipts', () async {
      await seed(alone, const []);
      await links.createAndLink(
        companyId: reviewCo,
        transactionId: 't9',
        draft: draft(),
        uploads: [
          BytesUploadSource(Uint8List.fromList([1]), 'r.jpg'),
        ],
      );
      final rows = await outbox();
      expect(rows.map((r) => r.mutationKind), [
        'create',
        'link_to_expense',
        MutationKind.documentUpload.wireName,
      ]);
      expect(rows.map((r) => r.batchId).toSet(), hasLength(1));
    });
  });

  group('Undo after the link landed', () {
    /// Confirm, and the link lands.
    Future<ReviewLinkRecord> landed({
      required BankTransactionApi line,
      required ExpenseApi e,
    }) async {
      await seed(line, [e]);
      final card = cardFor(line, e);
      await links.confirm(companyId: reviewCo, card: card);
      await sync.drainOnce(companyId: reviewCo);
      expect(server.lines[line.id]!.expenseId, e.id);
      return ReviewLinkRecord(
        transactionId: line.id,
        expenseId: e.id,
        transactionDate: card.transaction!.date,
        before: card.expense!,
        referenceSet: card.expense!.transactionReference.isEmpty
            ? card.transaction!.description
            : null,
      );
    }

    final exactLine = lineApi('t1', date: '2026-12-12');
    final exactExpense = expenseApi('e1');

    test('unlinks and puts back what the link set: the payment date it set '
        'over none is cleared, the reference it set restored', () async {
      final record = await landed(line: exactLine, e: exactExpense);
      expect(
        await links.undoLanded(companyId: reviewCo, record: record),
        UndoLandedOutcome.queued,
      );
      final queued = await outbox();
      expect(queued.map((r) => r.mutationKind), [
        'unlink_transaction',
        'update',
      ]);
      expect(queued[1].batchId, queued[0].batchId);

      await sync.drainOnce(companyId: reviewCo);

      expect(server.unlinked.single, ['t1']);
      final restore = server.updates.single;
      expect(restore['payment_date'], '');
      expect(restore['transaction_reference'], '');
      expect(await outbox(), isEmpty);
    });

    test('the restore never sends a payment date other than the server\'s '
        'own non-empty one, nor a reference changed since', () async {
      final record = await landed(line: exactLine, e: exactExpense);
      // Changed on the server since the link.
      server.expenses['e1'] = server.expenses['e1']!.copyWith(
        paymentDate: '2026-12-20',
        transactionReference: 'Paid by card',
      );
      await links.undoLanded(companyId: reviewCo, record: record);
      await sync.drainOnce(companyId: reviewCo);

      final restore = server.updates.single;
      expect(restore['payment_date'], '2026-12-20');
      expect(restore['transaction_reference'], 'Paid by card');
    });

    test('no Undo when the transaction holds another expense too', () async {
      final record = await landed(line: exactLine, e: exactExpense);
      server.lines['t1'] = server.lines['t1']!.copyWith(expenseId: 'e1,e9');
      expect(
        await links.undoLanded(companyId: reviewCo, record: record),
        UndoLandedOutcome.shared,
      );
      expect(await outbox(), isEmpty);
    });

    test('an unlink that did nothing is refused, its restore discarded, and '
        'the failure announced', () async {
      final record = await landed(line: exactLine, e: exactExpense);
      server.unlinkDoesNothing = true;
      await links.undoLanded(companyId: reviewCo, record: record);
      await sync.drainOnce(companyId: reviewCo);
      await pumpEventQueue();

      expect(server.unlinked, hasLength(1));
      expect(server.updates, isEmpty, reason: 'the restore never went');
      expect(await outbox(), isEmpty);
      expect(
        events.whereType<RefusedEvent>().single.reasonKey,
        kUnlinkRefusedStillLinked,
      );
    });

    test(
      'not over an edit of the expense waiting to sync, which survives',
      () async {
        final record = await landed(line: exactLine, e: exactExpense);
        final e = (await local('e1'))!;
        await expenses.save(
          companyId: reviewCo,
          expense: e.copyWith(publicNotes: 'Client lunch'),
        );
        expect(
          await links.undoLanded(companyId: reviewCo, record: record),
          UndoLandedOutcome.pendingChanges,
        );
        final left = (await outbox()).single;
        expect(jsonDecode(left.payload)['public_notes'], 'Client lunch');
      },
    );

    test('offline, it says so and queues nothing', () async {
      final record = await landed(line: exactLine, e: exactExpense);
      server.offline = true;
      expect(
        await links.undoLanded(companyId: reviewCo, record: record),
        UndoLandedOutcome.offline,
      );
      expect(await outbox(), isEmpty);
    });
  });
}
