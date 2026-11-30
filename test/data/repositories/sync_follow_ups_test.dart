import 'dart:async';
import 'dart:convert';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/company_switched_exception.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_dispatcher.dart';
import 'package:admin/domain/sync/sync_event.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;

/// A save is done when the server accepts it; what it sets off for other
/// records (`RequestScope.afterLanding` — the client an invoice rolls up into,
/// the invoices a payment paid) runs after the row is deleted and its
/// `awaitRow` has answered, and before the drain sends the next row
/// (docs/sync.md § A save is done when the server accepts it; its follow-up
/// reads run after).

class _Dispatcher implements SyncDispatcher {
  _Dispatcher(this.onDispatch);
  final Future<void> Function(OutboxRow row) onDispatch;

  @override
  Future<void> dispatch({required OutboxRow row, required MutationKind kind}) =>
      onDispatch(row);

  @override
  Future<void> deleteLocalRecord({
    required String companyId,
    required String id,
  }) async {}

  @override
  Future<void> clearLocalDirty({
    required String companyId,
    required String id,
  }) async {}
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  SyncRepository engine(Future<void> Function(OutboxRow row) onDispatch) =>
      SyncRepository(
        db: db,
        registry: EntityRegistry({
          EntityType.client: EntityHandlers(
            type: EntityType.client,
            wireName: 'client',
            apiPath: '/api/v1/clients',
            routePath: '/clients',
            icon: Icons.people,
            dispatcher: _Dispatcher(onDispatch),
          ),
        }),
        now: () => DateTime.fromMillisecondsSinceEpoch(1000),
      );

  Future<int> enqueue(String entityId) => db.outboxDao.enqueue(
    OutboxCompanion.insert(
      companyId: 'co',
      entityType: 'client',
      entityId: entityId,
      mutationKind: MutationKind.update.wireName,
      payload: jsonEncode({'id': entityId}),
      idempotencyKey: 'k-$entityId',
      nextAttemptAt: 0,
      createdAt: 0,
    ),
  );

  test('the save answers while its follow-up read is still out — on the '
      'delete, not on a poll', () async {
    final followUp = Completer<void>();
    var followUpStarted = false;
    final sync = engine((row) async {
      await RequestScope.afterLanding(() async {
        followUpStarted = true;
        await followUp.future;
      });
    });
    final rowId = await enqueue('c1');

    // An hour's poll: only the outbox write can wake it in time.
    final result = await sync
        .awaitRow(
          rowId: rowId,
          companyId: 'co',
          pollInterval: const Duration(hours: 1),
        )
        .timeout(const Duration(seconds: 5));

    expect(result.outcome, SyncRowOutcome.success);
    expect(await db.outboxDao.byId(rowId), isNull);
    await pumpEventQueue();
    expect(followUpStarted, isTrue, reason: 'the follow-up still runs');
    expect(followUp.isCompleted, isFalse);
    followUp.complete();
    // The pass still running is the one that sent it, and it ends now.
    expect(await sync.drainOnce(companyId: 'co'), 1);
  });

  test('the follow-up runs bound to the row\'s company, and one it starts '
      'runs inline', () async {
    final seen = <String>[];
    final sync = engine((row) async {
      await RequestScope.afterLanding(() async {
        seen.add('outer:${RequestScope.current?.companyId}');
        await RequestScope.afterLanding(() async => seen.add('inner'));
        seen.add('outer done');
      });
      seen.add('dispatch done');
    });
    await enqueue('c1');
    expect(await sync.drainOnce(companyId: 'co'), 1);
    expect(seen, ['dispatch done', 'outer:co', 'inner', 'outer done']);
  });

  test('outside a drain the work runs at once', () async {
    var ran = false;
    await RequestScope.afterLanding(() async => ran = true);
    expect(ran, isTrue);
    // A scope that does not defer (every one but the drain's) runs it too.
    ran = false;
    await RequestScope(
      'co',
    ).run(() => RequestScope.afterLanding(() async => ran = true));
    expect(ran, isTrue);
  });

  for (final (label, error) in <(String, Object)>[
    ('a server error', const ServerException(500, 'down')),
    ('a 401', const UnauthorizedException('expired')),
    (
      'a company switch',
      const CompanySwitchedException(
        expected: 'co',
        active: 'other',
        entityType: 'an outbox request',
      ),
    ),
  ]) {
    test(
      '$label in a follow-up neither fails nor dead-letters the save',
      () async {
        final events = <SyncEvent>[];
        final sync = engine((row) async {
          await RequestScope.afterLanding(() async => throw error);
        });
        final sub = sync.events.listen(events.add);
        addTearDown(sub.cancel);
        final rowId = await enqueue('c1');

        final result = await sync.awaitRow(
          rowId: rowId,
          companyId: 'co',
          pollInterval: const Duration(milliseconds: 5),
        );
        await sync.drainOnce(companyId: 'co');

        expect(result.outcome, SyncRowOutcome.success);
        expect(await db.outboxDao.byId(rowId), isNull);
        expect(await sync.pendingCountFor('co'), 0);
        expect(events.whereType<DeadEvent>(), isEmpty);
      },
    );
  }

  test('a write that did not land drops its follow-ups', () async {
    var ran = false;
    final sync = engine((row) async {
      await RequestScope.afterLanding(() async => ran = true);
      throw const NetworkException('Connection lost');
    });
    final rowId = await enqueue('c1');
    await sync.drainOnce(companyId: 'co');
    expect((await db.outboxDao.byId(rowId))?.state, 'pending');
    expect(ran, isFalse);
  });

  test('a write that committed before a later failure still runs its '
      'follow-ups', () async {
    var ran = false;
    final sync = engine((row) async {
      await RequestScope.afterLanding(() async => ran = true);
      RequestScope.current!.markCommitted();
      throw const ServerException(200, 'reply undecodable');
    });
    final rowId = await enqueue('c1');
    await sync.drainOnce(companyId: 'co');
    expect(await db.outboxDao.byId(rowId), isNull);
    expect(ran, isTrue);
  });

  test('the next row is not sent until the follow-up before it is done, so '
      'a later queued edit never races it', () async {
    final order = <String>[];
    final followUp = Completer<void>();
    final sync = engine((row) async {
      order.add('send ${row.entityId}');
      if (row.entityId == 'c1') {
        await RequestScope.afterLanding(() async {
          order.add('follow-up c1');
          await followUp.future;
          order.add('follow-up c1 done');
        });
      }
    });
    final first = await enqueue('c1');
    final second = await enqueue('c2');

    final firstResult = await sync.awaitRow(
      rowId: first,
      companyId: 'co',
      pollInterval: const Duration(milliseconds: 5),
    );
    expect(firstResult.outcome, SyncRowOutcome.success);
    await pumpEventQueue();
    expect(order, ['send c1', 'follow-up c1']);
    expect(await db.outboxDao.byId(second), isNotNull);

    followUp.complete();
    final secondResult = await sync.awaitRow(
      rowId: second,
      companyId: 'co',
      pollInterval: const Duration(milliseconds: 5),
    );
    expect(secondResult.outcome, SyncRowOutcome.success);
    expect(order, ['send c1', 'follow-up c1', 'follow-up c1 done', 'send c2']);
  });
}
