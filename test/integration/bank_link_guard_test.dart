import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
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
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_event.dart';

/// A bank link is checked before (when queued so) and after an empty answer,
/// and a refused one settles on its own path: no dead row, nothing it held
/// left queued or dirty, one notice, never a landed win
/// (docs/expense-review-inbox.md).
class _FakeBankTransactionsApi implements BankTransactionsApi {
  /// What the server holds, by id; a missing id answers [NotFoundException].
  final lines = <String, BankTransactionApi>{};

  /// What `match` answers: the line it linked, or none (a skip).
  BankTransactionApi? Function(String id, String expenseId)? onMatch;
  final matched = <List<Map<String, dynamic>>>[];

  /// Set to make the read-back fail as a dropped connection does.
  bool failReads = false;

  @override
  Future<BankTransactionItemApi> get(String id) async {
    if (failReads) throw const NetworkException('Connection reset');
    final line = lines[id];
    if (line == null) throw const NotFoundException();
    return BankTransactionItemApi(data: line);
  }

  @override
  Future<BankTransactionListApi> match({
    required List<Map<String, dynamic>> transactions,
    required String idempotencyKey,
  }) async {
    // As `ApiClient` does for a write the server answered.
    RequestScope.current
      ?..markWriteSent()
      ..markCommitted();
    matched.add(transactions);
    final entry = transactions.single;
    final linked = onMatch?.call('${entry['id']}', '${entry['expense_id']}');
    return BankTransactionListApi(data: [?linked]);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeExpensesApi implements ExpensesApi {
  final expenses = <String, ExpenseApi>{};
  final updates = <Map<String, dynamic>>[];
  final creates = <Map<String, dynamic>>[];

  @override
  Future<ExpenseItemApi> get(String id) async {
    final e = expenses[id];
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
    updates.add(payload);
    return ExpenseItemApi(
      data: (expenses[id] ?? ExpenseApi(id: id)).copyWith(
        updatedAt: 1700000500,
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
    creates.add(payload);
    final made = ExpenseApi(id: 'e_real', amount: '12', updatedAt: 1700000400);
    expenses['e_real'] = made;
    return ExpenseItemApi(data: made);
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _co = 'co';

BankTransactionApi _line({
  String id = 'tx_1',
  String expenseId = '',
  String statusId = kTransactionStatusUnmatched,
  String baseType = kTransactionTypeDebit,
  bool isDeleted = false,
  int updatedAt = 1700000000,
}) => BankTransactionApi(
  id: id,
  description: 'BLUE BOTTLE',
  baseType: baseType,
  statusId: statusId,
  expenseId: expenseId,
  amount: '12',
  isDeleted: isDeleted,
  updatedAt: updatedAt,
);

ExpenseApi _expense({
  String id = 'e_1',
  String transactionId = '',
  bool isDeleted = false,
  int updatedAt = 1700000000,
}) => ExpenseApi(
  id: id,
  amount: '12',
  transactionId: transactionId,
  isDeleted: isDeleted,
  updatedAt: updatedAt,
);

void main() {
  late AppDatabase db;
  late _FakeBankTransactionsApi linesApi;
  late _FakeExpensesApi expensesApi;
  late BankTransactionRepository lines;
  late ExpenseRepository expenses;
  late SyncRepository sync;
  late List<SyncEvent> events;
  late List<LandedMutation> landed;
  late List<Map<EntityType, Set<String>>> refreshed;
  late List<StreamSubscription<Object>> subs;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    linesApi = _FakeBankTransactionsApi();
    expensesApi = _FakeExpensesApi();
    refreshed = [];
    lines = BankTransactionRepository(
      db: db,
      api: linesApi,
      // As DI wires it: after the row lands, or at once outside its scope.
      onRelatedEntitiesAffected: (_, byType) =>
          RequestScope.afterLanding(() async => refreshed.add(byType)),
    );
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
                  MutationKind.matchToPayment: guard.convert,
                  MutationKind.linkToPayment: guard.convert,
                  MutationKind.matchToExpense: guard.convert,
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
    // As DI wires it: a record a discard released is read back.
    sync.refreshRecord = (companyId, type, id) async {
      if (type == EntityType.expense) {
        await expenses.refreshByIds(companyId: companyId, ids: [id]);
      }
    };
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

  /// Both records on the server and on the device.
  Future<void> seed({
    required BankTransactionApi line,
    required ExpenseApi expense,
  }) async {
    linesApi.lines[line.id] = line;
    expensesApi.expenses[expense.id] = expense;
    await lines.applyUpdateResponse(companyId: _co, serverResponse: _line());
    await expenses.applyUpdateResponse(
      companyId: _co,
      serverResponse: _expense(),
    );
  }

  Future<Expense?> localExpense(String id) =>
      expenses.watch(companyId: _co, id: id).first;

  Future<List<OutboxRow>> outbox() => db.select(db.outbox).get();

  /// The server links [expenseId] to [id] as `linkExpense` does.
  BankTransactionApi linkOnServer(String id, String expenseId) {
    final linked = linesApi.lines[id]!.copyWith(
      expenseId: expenseId,
      statusId: kTransactionStatusConverted,
      updatedAt: 1700000300,
    );
    linesApi.lines[id] = linked;
    expensesApi.expenses[expenseId] = expensesApi.expenses[expenseId]!.copyWith(
      transactionId: id,
      updatedAt: 1700000300,
    );
    return linked;
  }

  group('after an empty answer', () {
    test('a skipped link is refused: fresh copies, the reason, no dead row, '
        'its batch discarded and the expense released, never landed', () async {
      // Linked to another transaction on the server since the device looked.
      await seed(
        line: _line(),
        expense: _expense(transactionId: 'tx_other', updatedAt: 1700000200),
      );
      // The amount change queued behind the link, as the inbox does.
      final e = (await localExpense('e_1'))!;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        batchId: 'b1',
      );
      await expenses.save(
        companyId: _co,
        expense: e.copyWith(amount: Decimal.parse('13.40')),
        batchId: 'b1',
      );
      expect((await localExpense('e_1'))!.isDirty, isTrue);

      await sync.drainOnce(companyId: _co);
      await pumpEventQueue();

      expect(linesApi.matched, hasLength(1));
      expect(expensesApi.updates, isEmpty, reason: 'the follower never went');
      expect(await outbox(), isEmpty, reason: 'nothing dead, nothing queued');
      final after = (await localExpense('e_1'))!;
      expect(after.isDirty, isFalse);
      expect(after.transactionId, 'tx_other', reason: 'the fresh copy');
      expect(after.amount, Decimal.parse('12'));
      final refused = events.whereType<RefusedEvent>().single;
      expect(refused.reasonKey, kLinkRefusedExpenseLinked);
      expect(refused.entityId, 'tx_1');
      expect(events.whereType<DeadEvent>(), isEmpty);
      expect(
        landed.where((m) => m.mutationKind == 'link_to_expense'),
        isEmpty,
        reason: 'a refused link is not a win for the review prompt',
      );
    });

    test('a link that landed though the answer was empty counts as '
        'landed', () async {
      await seed(line: _line(), expense: _expense());
      // The server links it, and answers with nothing.
      linesApi.onMatch = (id, expenseId) {
        linkOnServer(id, expenseId);
        return null;
      };
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
      );

      await sync.drainOnce(companyId: _co);

      expect(await outbox(), isEmpty);
      expect(events.whereType<RefusedEvent>(), isEmpty);
      expect(landed.single.mutationKind, 'link_to_expense');
      final line = await lines.watch(companyId: _co, id: 'tx_1').first;
      expect(line!.linkedExpenseIds, ['e_1']);
    });

    test('an answer with the line is applied as before', () async {
      await seed(line: _line(), expense: _expense());
      linesApi.onMatch = linkOnServer;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
      );

      await sync.drainOnce(companyId: _co);

      expect(await outbox(), isEmpty);
      expect(landed.single.mutationKind, 'link_to_expense');
      final line = await lines.watch(companyId: _co, id: 'tx_1').first;
      expect(line!.linkedExpenseIds, ['e_1']);
    });
  });

  group('a conversion the server answers with nothing', () {
    final kinds = <String, Future<void> Function()>{
      'match_to_payment': () => lines.matchToPayment(
        companyId: _co,
        transactionId: 'tx_1',
        invoiceIds: const ['i_1', 'i_2'],
      ),
      'link_to_payment': () => lines.linkToPayment(
        companyId: _co,
        transactionId: 'tx_1',
        paymentId: 'p_1',
      ),
      'match_to_expense': () => lines.matchToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        vendorId: 'v_1',
        categoryId: 'c_1',
      ),
    };
    // What each one leaves on the transaction when it is ours.
    final converted = _line(
      statusId: kTransactionStatusConverted,
      updatedAt: 1700000300,
    );
    final ours = {
      'match_to_payment': converted.copyWith(
        paymentId: 'p_new',
        invoiceIds: 'i_1,i_2',
      ),
      'link_to_payment': converted.copyWith(paymentId: 'p_1'),
      'match_to_expense': converted.copyWith(
        expenseId: 'e_new',
        vendorId: 'v_1',
        ninjaCategoryId: 'c_1',
      ),
    };
    final theirs = {
      'match_to_payment': converted.copyWith(
        paymentId: 'p_x',
        invoiceIds: 'i_9',
      ),
      'link_to_payment': converted.copyWith(paymentId: 'p_x'),
      'match_to_expense': converted.copyWith(
        expenseId: 'e_x',
        vendorId: 'v_9',
        ninjaCategoryId: 'c_1',
      ),
    };

    for (final MapEntry(key: kind, value: queue) in kinds.entries) {
      test('$kind: converted elsewhere is refused, with the fresh '
          'copy', () async {
        await seed(line: theirs[kind]!, expense: _expense());
        await queue();
        await sync.drainOnce(companyId: _co);

        expect(linesApi.matched, hasLength(1));
        expect(await outbox(), isEmpty);
        final refused = events.whereType<RefusedEvent>().single;
        expect(refused.reasonKey, kConvertRefusedConverted);
        expect(refused.label, 'BLUE BOTTLE');
        await pumpEventQueue();
        final read = refreshed.expand((m) => m.values).expand((ids) => ids);
        expect(
          read,
          containsAll(switch (kind) {
            'match_to_payment' => ['i_1', 'i_2', 'i_9', 'p_x'],
            'link_to_payment' => ['p_1', 'p_x'],
            _ => ['e_x'],
          }),
        );
        expect(events.whereType<DeadEvent>(), isEmpty);
        expect(landed, isEmpty);
        final local = await lines.watch(companyId: _co, id: 'tx_1').first;
        expect(local!.isConverted, isTrue);
      });

      test('$kind: one that landed, its first answer lost, counts as '
          'landed', () async {
        await seed(line: ours[kind]!, expense: _expense());
        await queue();
        await sync.drainOnce(companyId: _co);

        expect(await outbox(), isEmpty);
        expect(events.whereType<RefusedEvent>(), isEmpty);
        expect(landed.single.mutationKind, kind);
        final local = await lines.watch(companyId: _co, id: 'tx_1').first;
        expect(local!.isConverted, isTrue);
      });

      test('$kind: skipped and still unconverted, or gone, is '
          'refused', () async {
        await seed(line: _line(), expense: _expense());
        await queue();
        await sync.drainOnce(companyId: _co);
        linesApi.lines.clear();
        await queue();
        await sync.drainOnce(companyId: _co);

        expect(await outbox(), isEmpty);
        final reason = kind == 'match_to_payment'
            ? kConvertRefusedCheckPayments
            : kConvertRefusedNotConverted;
        expect(events.whereType<RefusedEvent>().map((e) => e.reasonKey), [
          reason,
          reason,
        ]);
        expect(landed, isEmpty);
      });
    }

    test('a deposit that reached only the first of two invoices, and a '
        'category the server left out, still landed', () async {
      await seed(
        line: ours['match_to_payment']!.copyWith(invoiceIds: 'i_1'),
        expense: _expense(),
      );
      await kinds['match_to_payment']!();
      await sync.drainOnce(companyId: _co);
      linesApi.lines['tx_1'] = ours['match_to_expense']!.copyWith(
        ninjaCategoryId: '',
      );
      await kinds['match_to_expense']!();
      await sync.drainOnce(companyId: _co);

      expect(events.whereType<RefusedEvent>(), isEmpty);
      expect(landed, hasLength(2));
    });

    test('a failed read-back is retried, not counted', () async {
      await seed(line: ours['link_to_payment']!, expense: _expense());
      linesApi.failReads = true;
      await kinds['link_to_payment']!();
      await sync.drainOnce(companyId: _co);

      expect(landed, isEmpty);
      expect(events.whereType<RefusedEvent>(), isEmpty);
      expect(await outbox(), hasLength(1));

      linesApi.failReads = false;
      await sync.flushNow(companyId: _co);
      expect(await outbox(), isEmpty);
      expect(landed.single.mutationKind, 'link_to_payment');
    });
  });

  group("refusals keep what is the user's", () {
    test('the fresh copies are applied with nothing queued behind', () async {
      // No follower, so no read-back after a discard: the guard's own apply
      // is the only way the device can learn the expense is taken.
      await seed(line: _line(), expense: _expense());
      expensesApi.expenses['e_1'] = _expense(
        transactionId: 'tx_other',
        updatedAt: 1700000200,
      );
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
      );

      await sync.drainOnce(companyId: _co);

      expect((await localExpense('e_1'))!.transactionId, 'tx_other');
      expect(
        events.whereType<RefusedEvent>().single.reasonKey,
        kLinkRefusedExpenseLinked,
      );
    });

    test('after a post the reason is the expense, not the transaction another '
        'expense of the same pick converted', () async {
      // e_0 landed first and converted the transaction; e_1 is taken.
      await seed(
        line: _line(expenseId: 'e_0', statusId: kTransactionStatusConverted),
        expense: _expense(transactionId: 'tx_other'),
      );
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
      );

      await sync.drainOnce(companyId: _co);

      expect(
        events.whereType<RefusedEvent>().single.reasonKey,
        kLinkRefusedExpenseLinked,
      );
    });

    test('a failed read-back is retried, and what was queued behind it '
        'waits', () async {
      await seed(line: _line(), expense: _expense());
      final e = (await localExpense('e_1'))!;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        batchId: 'b1',
      );
      await expenses.save(
        companyId: _co,
        expense: e.copyWith(amount: Decimal.parse('13.40')),
        batchId: 'b1',
      );
      linesApi.failReads = true;

      await sync.drainOnce(companyId: _co);

      expect(linesApi.matched, hasLength(1));
      expect(expensesApi.updates, isEmpty, reason: 'built on the link');
      final rows = await outbox();
      expect(rows, hasLength(2));
      expect(rows.first.mutationKind, 'link_to_expense');
      expect(rows.first.state, 'pending', reason: 'retried, not settled');
      expect(landed, isEmpty);
      expect(events.whereType<RefusedEvent>(), isEmpty);
    });

    test('a save the user made on top of the batch is failed, not '
        'discarded', () async {
      await seed(
        line: _line(),
        expense: _expense(transactionId: 'tx_other', updatedAt: 1700000200),
      );
      final e = (await localExpense('e_1'))!;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        batchId: 'b1',
      );
      await expenses.save(
        companyId: _co,
        expense: e.copyWith(amount: Decimal.parse('13.40')),
        batchId: 'b1',
      );
      await expenses.save(
        companyId: _co,
        expense: e.copyWith(
          amount: Decimal.parse('13.40'),
          publicNotes: 'Team lunch',
        ),
      );

      await sync.drainOnce(companyId: _co);
      await pumpEventQueue();

      expect(expensesApi.updates, isEmpty);
      final held = (await outbox()).single;
      expect(held.state, 'dead');
      expect(held.lastError, kLinkRefusedHeldSaveError);
      final local = (await localExpense('e_1'))!;
      expect(local.publicNotes, 'Team lunch', reason: 'the edit is kept');
      expect(local.isDirty, isTrue);
      expect(
        events.whereType<RefusedEvent>().single.reasonKey,
        kLinkRefusedExpenseLinked,
      );
    });

    test('the merged-save mark is never sent', () async {
      await seed(line: _line(), expense: _expense());
      final e = (await localExpense('e_1'))!;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        batchId: 'b1',
      );
      await expenses.save(companyId: _co, expense: e, batchId: 'b1');
      await expenses.save(
        companyId: _co,
        expense: e.copyWith(publicNotes: 'Team lunch'),
      );
      linesApi.onMatch = linkOnServer;

      await sync.drainOnce(companyId: _co);

      expect(expensesApi.updates.single.keys, isNot(contains('__merged_save')));
      expect(expensesApi.updates.single['public_notes'], 'Team lunch');
      expect(await outbox(), isEmpty);
    });
  });

  group('checked first', () {
    test('a re-sent link that already landed counts as landed, with no '
        'second post', () async {
      await seed(line: _line(), expense: _expense());
      linkOnServer('tx_1', 'e_1');
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        checkFirst: true,
      );

      await sync.drainOnce(companyId: _co);

      expect(linesApi.matched, isEmpty);
      expect(await outbox(), isEmpty);
      expect(events.whereType<RefusedEvent>(), isEmpty);
      expect(landed.single.mutationKind, 'link_to_expense');
      final line = await lines.watch(companyId: _co, id: 'tx_1').first;
      expect(line!.linkedExpenseIds, ['e_1']);
    });

    for (final (label, line, expense, reason) in [
      (
        'a converted transaction',
        _line(expenseId: 'e_9', statusId: kTransactionStatusConverted),
        _expense(),
        kLinkRefusedTransactionLinked,
      ),
      (
        'a deposit',
        _line(baseType: kTransactionTypeCredit),
        _expense(),
        kLinkRefusedNotWithdrawal,
      ),
      (
        'a deleted transaction',
        _line(isDeleted: true),
        _expense(),
        kLinkRefusedTransactionGone,
      ),
      (
        'a deleted expense',
        _line(),
        _expense(isDeleted: true),
        kLinkRefusedExpenseGone,
      ),
      (
        'an expense linked elsewhere',
        _line(),
        _expense(transactionId: 'tx_other'),
        kLinkRefusedExpenseLinked,
      ),
    ]) {
      test('refuses $label without posting', () async {
        await seed(line: line, expense: expense);
        await lines.linkToExpense(
          companyId: _co,
          transactionId: 'tx_1',
          expenseId: 'e_1',
          checkFirst: true,
        );

        await sync.drainOnce(companyId: _co);

        expect(linesApi.matched, isEmpty);
        expect(await outbox(), isEmpty);
        expect(events.whereType<RefusedEvent>().single.reasonKey, reason);
        expect(landed, isEmpty);
      });
    }

    test('a purged expense is refused, not parked as a conflict', () async {
      await seed(line: _line(), expense: _expense());
      expensesApi.expenses.remove('e_1');
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        checkFirst: true,
      );

      await sync.drainOnce(companyId: _co);

      expect(await outbox(), isEmpty);
      expect(
        events.whereType<RefusedEvent>().single.reasonKey,
        kLinkRefusedExpenseGone,
      );
      expect(events.whereType<ConflictEvent>(), isEmpty);
    });

    test('free records are linked', () async {
      await seed(line: _line(), expense: _expense());
      linesApi.onMatch = linkOnServer;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        checkFirst: true,
      );

      await sync.drainOnce(companyId: _co);

      expect(linesApi.matched.single.single, {
        'id': 'tx_1',
        'expense_id': 'e_1',
      }, reason: 'the check-first flag is never sent');
      expect(await outbox(), isEmpty);
      expect(landed.single.mutationKind, 'link_to_expense');
    });
  });

  group('an expense save never sends its link', () {
    test('the update leaves transaction_id out, and the device keeps '
        'it', () async {
      await seed(
        line: _line(),
        expense: _expense(transactionId: 'tx_1'),
      );
      await expenses.applyUpdateResponse(
        companyId: _co,
        serverResponse: _expense(transactionId: 'tx_1', updatedAt: 1700000100),
      );
      final e = (await localExpense('e_1'))!;
      expect(e.transactionId, 'tx_1');

      await expenses.save(
        companyId: _co,
        expense: e.copyWith(publicNotes: 'Team lunch'),
      );
      final saved = (await localExpense('e_1'))!;
      expect(saved.transactionId, 'tx_1', reason: 'still linked locally');
      final queued =
          jsonDecode((await outbox()).single.payload) as Map<String, dynamic>;
      expect(queued.containsKey('transaction_id'), isFalse);

      await sync.drainOnce(companyId: _co);

      expect(expensesApi.updates.single.containsKey('transaction_id'), isFalse);
      expect(expensesApi.updates.single['public_notes'], 'Team lunch');
    });

    test('a save keeps the link the device holds, whatever the form '
        'had', () async {
      await seed(line: _line(), expense: _expense());
      final stale = (await localExpense('e_1'))!;
      // The link landed while the form was open.
      await expenses.applyUpdateResponse(
        companyId: _co,
        serverResponse: _expense(transactionId: 'tx_1', updatedAt: 1700000100),
      );
      await expenses.save(
        companyId: _co,
        expense: stale.copyWith(publicNotes: 'Team lunch'),
      );
      expect((await localExpense('e_1'))!.transactionId, 'tx_1');
    });

    test('a create leaves it out too', () async {
      await expenses.create(
        companyId: _co,
        draft: Expense.fromApi(_expense(id: '', transactionId: 'tx_1')),
      );
      final queued =
          jsonDecode((await outbox()).single.payload) as Map<String, dynamic>;
      expect(queued.containsKey('transaction_id'), isFalse);
    });

    test('a plain save while a batched update waits takes its place in the '
        'batch, keeping what the link will set', () async {
      await seed(line: _line(), expense: _expense());
      final e = (await localExpense('e_1'))!;
      await lines.linkToExpense(
        companyId: _co,
        transactionId: 'tx_1',
        expenseId: 'e_1',
        batchId: 'b1',
      );
      final predicted = await expenses.save(
        companyId: _co,
        expense: e.copyWith(
          amount: Decimal.parse('13.40'),
          transactionReference: 'BLUE BOTTLE',
        ),
        batchId: 'b1',
      );
      final again = await expenses.save(
        companyId: _co,
        expense: e.copyWith(amount: Decimal.parse('14')),
      );

      expect(again.outboxRowId, predicted.outboxRowId);
      final rows = await outbox();
      expect(rows, hasLength(2));
      final update = rows.last;
      expect(update.batchId, 'b1');
      final body = jsonDecode(update.payload) as Map<String, dynamic>;
      expect(body['amount'], '14');
      expect(body['transaction_reference'], 'BLUE BOTTLE');
    });
  });

  test('an offline expense create and its link land after the remap', () async {
    linesApi.lines['tx_1'] = _line();
    await lines.applyUpdateResponse(companyId: _co, serverResponse: _line());
    final made = await expenses.create(
      companyId: _co,
      draft: Expense.fromApi(_expense(id: '')),
    );
    final tmpId = made.entity.id;
    expect(tmpId, startsWith('tmp_'));
    await lines.linkToExpense(
      companyId: _co,
      transactionId: 'tx_1',
      expenseId: tmpId,
      checkFirst: true,
      batchId: 'b1',
    );
    linesApi.onMatch = linkOnServer;

    await sync.drainOnce(companyId: _co);
    if ((await outbox()).isNotEmpty) await sync.drainOnce(companyId: _co);

    expect(expensesApi.creates, hasLength(1));
    expect(expensesApi.creates.single.containsKey('transaction_id'), isFalse);
    expect(linesApi.matched.single.single['expense_id'], 'e_real');
    expect(await outbox(), isEmpty);
    expect(events.whereType<RefusedEvent>(), isEmpty);
  });
}
