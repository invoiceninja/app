import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/payment_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/data/services/payments_api.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/mutation.dart';

/// A payment's effect on its invoices and client shows at once, and gives way
/// to the server's copy when the payment lands, dies or is discarded
/// (docs/entering-a-payment.md § A payment shows its effect at once). Driven
/// through the real sync engine and `BaseEntitySyncDispatcher`, so the
/// release hooks are the ones production runs.

class _InvoicesServer implements InvoicesApi {
  final Map<String, InvoiceApi> server = {};

  @override
  Future<InvoiceItemApi> getWithSchedule(String id) async {
    final invoice = server[id];
    if (invoice == null) throw StateError('no invoice $id');
    return InvoiceItemApi(data: invoice);
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected API call: ${invocation.memberName}');
}

class _ClientsServer implements ClientsApi {
  final Map<String, ClientApi> server = {};

  @override
  Future<ClientItemApi> get(String id) async {
    final client = server[id];
    if (client == null) throw StateError('no client $id');
    return ClientItemApi(data: client);
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected API call: ${invocation.memberName}');
}

class _PaymentsServer implements PaymentsApi {
  /// What `create` does: answer with a payment, or throw.
  Future<PaymentItemApi> Function(Map<String, dynamic> payload)? onCreate;
  Future<PaymentApi> Function(String id, List<Map<String, dynamic>>)? onApply;

  @override
  Future<PaymentItemApi> create({
    required Map<String, dynamic> payload,
    required String idempotencyKey,
    bool requiresPassword = false,
    Map<String, String>? query,
  }) => onCreate!(payload);

  @override
  Future<PaymentApi> apply({
    required String id,
    required List<Map<String, dynamic>> allocations,
    required String idempotencyKey,
  }) => onApply!(id, allocations);

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected API call: ${invocation.memberName}');
}

InvoiceApi _invoice(
  String id, {
  String status = '2',
  String amount = '100',
  String balance = '100',
  String paid = '0',
  String partial = '0',
  int updatedAt = 1700000000,
}) => InvoiceApi(
  id: id,
  number: id,
  clientId: 'c1',
  statusId: status,
  amount: amount,
  balance: balance,
  paidToDate: paid,
  partial: partial,
  date: '2026-01-01',
  updatedAt: updatedAt,
);

void main() {
  late AppDatabase db;
  late _InvoicesServer invoicesApi;
  late _ClientsServer clientsApi;
  late _PaymentsServer paymentsApi;
  late InvoiceRepository invoices;
  late ClientRepository clients;
  late PaymentRepository payments;
  late SyncRepository engine;
  late List<Set<String>> refetchedInvoices;
  const co = 'co';

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    invoicesApi = _InvoicesServer();
    clientsApi = _ClientsServer();
    paymentsApi = _PaymentsServer();
    refetchedInvoices = [];
    invoices = InvoiceRepository(
      db: db,
      api: invoicesApi,
      settings: SettingsRepository(db: db),
    );
    clients = ClientRepository(db: db, api: clientsApi);
    payments = PaymentRepository(
      db: db,
      api: paymentsApi,
      // As `refreshRelatedEntities` does: after the row has landed.
      onRelatedEntitiesAffected: (companyId, byType) =>
          RequestScope.afterLanding(() async {
            final ids = byType[EntityType.invoice] ?? const <String>{};
            refetchedInvoices.add(ids);
            await invoices.refreshByIds(companyId: companyId, ids: ids);
            await clients.refreshByIds(
              companyId: companyId,
              ids: byType[EntityType.client] ?? const <String>{},
            );
          }),
    );
    engine = SyncRepository(
      db: db,
      registry: EntityRegistry({
        EntityType.invoice: EntityHandlers(
          type: EntityType.invoice,
          wireName: 'invoice',
          apiPath: '/api/v1/invoices',
          routePath: '/invoices',
          icon: Icons.receipt,
          dispatcher: BaseEntitySyncDispatcher<InvoiceItemApi, InvoiceApi>(
            api: invoicesApi,
            repo: invoices,
            dataOf: (i) => i.data,
          ),
        ),
        EntityType.payment: EntityHandlers(
          type: EntityType.payment,
          wireName: 'payment',
          apiPath: '/api/v1/payments',
          routePath: '/payments',
          icon: Icons.payment,
          dispatcher: BaseEntitySyncDispatcher<PaymentItemApi, PaymentApi>(
            api: paymentsApi,
            repo: payments,
            dataOf: (i) => i.data,
            customActions: {
              MutationKind.applyPayment:
                  ({required row, required payload}) async =>
                      paymentsApi.onApply!(
                        payload['id'] as String,
                        (payload['invoices'] as List)
                            .cast<Map<String, dynamic>>(),
                      ),
            },
          ),
        ),
      }),
    );

    // What the device has cached, and the server holds, before the payment.
    invoicesApi.server
      ..['i1'] = _invoice('i1')
      ..['i2'] = _invoice('i2', balance: '80', paid: '20', status: '3')
      ..['d1'] = _invoice('d1', status: '1', balance: '0');
    clientsApi.server['c1'] = const ClientApi(
      id: 'c1',
      name: 'Acme',
      balance: '180',
      paidToDate: '20',
      updatedAt: 1700000000,
    );
    await invoices.refreshByIds(companyId: co, ids: ['i1', 'i2', 'd1']);
    await clients.refreshByIds(companyId: co, ids: ['c1']);
  });
  tearDown(() async => db.close());

  Future<InvoiceRow> invoiceRow(String id) async =>
      (await db.invoiceDao.getByIds(companyId: co, ids: [id])).single;

  Future<ClientRow> clientRow() async =>
      (await db.clientDao.getByIds(companyId: co, ids: ['c1'])).single;

  Future<String> clientPaidToDate() async =>
      (jsonDecode((await clientRow()).payload)
              as Map<String, dynamic>)['paid_to_date']
          .toString();

  Payment draft(Map<String, String> allocations, {String amount = '0'}) =>
      Payment.fromApi(
        PaymentApi(
          clientId: 'c1',
          amount: amount,
          paymentables: [
            for (final e in allocations.entries)
              PaymentableApi(invoiceId: e.key, amount: e.value),
          ],
        ),
      );

  Future<void> pay(Map<String, String> allocations, {String amount = '0'}) =>
      payments.create(
        companyId: co,
        draft: draft(allocations, amount: amount),
        sendEmail: false,
      );

  group('a new payment projects at once', () {
    test('full, partial and several invoices, with the client', () async {
      await pay({'i1': '100', 'i2': '30'}, amount: '150');

      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '4');
      expect(Decimal.parse(i1.balance), Decimal.zero);
      expect(Decimal.parse(i1.paidToDate), Decimal.parse('100'));
      expect(i1.isDirty, isTrue);

      final i2 = await invoiceRow('i2');
      expect(i2.statusId, '3');
      expect(Decimal.parse(i2.balance), Decimal.parse('50'));
      expect(Decimal.parse(i2.paidToDate), Decimal.parse('50'));

      // The domain model reads the payload: it agrees with the columns.
      final decoded = await invoices
          .watchByRealId(companyId: co, id: 'i2')
          .first;
      expect(decoded!.balance, Decimal.parse('50'));
      expect(decoded.isDirty, isTrue);

      final client = await clientRow();
      expect(Decimal.parse(client.balance), Decimal.parse('50'));
      // The whole payment counts, its unapplied 20 included.
      expect(Decimal.parse(await clientPaidToDate()), Decimal.parse('170'));
      expect(client.isDirty, isTrue);
    });

    test('a draft is sent and paid', () async {
      await pay({'d1': '40'});
      final d1 = await invoiceRow('d1');
      expect(d1.statusId, '3');
      expect(Decimal.parse(d1.balance), Decimal.parse('60'));
      // +100 sent, -40 paid.
      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('240'));
    });

    test('a payment with a conversion rate is left to the server', () async {
      await payments.create(
        companyId: co,
        draft: draft({
          'i1': '100',
        }).copyWith(exchangeRate: Decimal.parse('1.1')),
        sendEmail: false,
      );
      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '2');
      expect(i1.isDirty, isFalse);
    });

    test(
      'a re-save of the same queued payment does not count it twice',
      () async {
        final first = await payments.create(
          companyId: co,
          draft: draft({'i1': '30'}),
          sendEmail: false,
        );
        await payments.create(
          companyId: co,
          draft: draft({'i1': '30'}),
          sendEmail: false,
          existingTempId: first.entity.id,
        );
        expect(
          Decimal.parse((await invoiceRow('i1')).balance),
          Decimal.parse('70'),
        );
      },
    );

    // The queued create's allocations change before it is sent: the invoices
    // show the new payment, not the one it replaced — offline too, where no
    // server copy can stand in. The old projection used to be "released"
    // while the new row still held the invoice, so it kept the OLD figures
    // (Paid, nothing owing) under a dirty flag no refetch could get past.
    test('a re-save with a smaller amount shows the new one', () async {
      invoicesApi.server.clear(); // Offline: every fetch fails.
      clientsApi.server.clear();
      final first = await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
      );
      expect((await invoiceRow('i1')).statusId, '4');
      await payments.create(
        companyId: co,
        draft: draft({'i1': '50'}),
        sendEmail: false,
        existingTempId: first.entity.id,
      );
      await pumpEventQueue();

      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '3', reason: 'Partial, not the replaced Paid');
      expect(Decimal.parse(i1.balance), Decimal.parse('50'));
      expect(Decimal.parse(i1.paidToDate), Decimal.parse('50'));
      expect(i1.isDirty, isTrue, reason: 'the payment is still queued');
      final client = await clientRow();
      expect(Decimal.parse(client.balance), Decimal.parse('130'));
      expect(Decimal.parse(await clientPaidToDate()), Decimal.parse('70'));
    });

    test(
      'a re-save moved to another invoice puts the first one back',
      () async {
        invoicesApi.server.clear();
        clientsApi.server.clear();
        final first = await payments.create(
          companyId: co,
          draft: draft({'i1': '100'}),
          sendEmail: false,
        );
        await payments.create(
          companyId: co,
          draft: draft({'i2': '30'}),
          sendEmail: false,
          existingTempId: first.entity.id,
        );
        await pumpEventQueue();

        final i1 = await invoiceRow('i1');
        expect(i1.statusId, '2');
        expect(Decimal.parse(i1.balance), Decimal.parse('100'));
        expect(Decimal.parse(i1.paidToDate), Decimal.zero);
        expect(i1.isDirty, isFalse, reason: 'nothing queued projects onto it');
        final i2 = await invoiceRow('i2');
        expect(Decimal.parse(i2.balance), Decimal.parse('50'));
        expect(i2.isDirty, isTrue);
        final client = await clientRow();
        expect(Decimal.parse(client.balance), Decimal.parse('150'));
        expect(Decimal.parse(await clientPaidToDate()), Decimal.parse('50'));
      },
    );

    test(
      'a re-save over an invoice changed since takes nothing back',
      () async {
        invoicesApi.server.clear();
        clientsApi.server.clear();
        final first = await payments.create(
          companyId: co,
          draft: draft({'i1': '60', 'i2': '30'}),
          sendEmail: false,
        );
        // Something else wrote over i2 since: "before" is not underneath.
        await (db.update(db.invoices)..where((t) => t.id.equals('i2'))).write(
          const InvoicesCompanion(balance: Value('10')),
        );
        final clientBefore = (await clientRow()).balance;
        await payments.create(
          companyId: co,
          draft: draft({'i1': '50'}),
          sendEmail: false,
          existingTempId: first.entity.id,
        );
        await pumpEventQueue();

        // Neither taken back nor projected over: never counted twice.
        final i1 = await invoiceRow('i1');
        expect(Decimal.parse(i1.balance), Decimal.parse('40'));
        expect(
          Decimal.parse((await invoiceRow('i2')).balance),
          Decimal.parse('10'),
        );
        expect((await clientRow()).balance, clientBefore);
      },
    );

    test('offline it stays, over a fetch of the old server copy', () async {
      await pay({'i1': '100'});
      // A list page or detail re-fetch while the payment waits.
      await invoices.refreshByIds(companyId: co, ids: ['i1']);
      await clients.refreshByIds(companyId: co, ids: ['c1']);
      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '4');
      expect(i1.isDirty, isTrue, reason: 'shown as not yet synced');
      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('80'));
    });
  });

  group('the server copy replaces the projection', () {
    test('when the payment lands', () async {
      await pay({'i1': '100'});
      // The server's answer differs from the projection (it rounded, say):
      // the projection must not survive it.
      invoicesApi.server['i1'] = _invoice(
        'i1',
        status: '4',
        balance: '0',
        paid: '100',
        updatedAt: 1700000100,
      ).copyWith(number: 'server');
      clientsApi.server['c1'] = clientsApi.server['c1']!.copyWith(
        balance: '81',
        paidToDate: '120',
        updatedAt: 1700000100,
      );
      paymentsApi.onCreate = (payload) async => const PaymentItemApi(
        data: PaymentApi(
          id: 'p1',
          clientId: 'c1',
          amount: '100',
          updatedAt: 1700000100,
          paymentables: [PaymentableApi(id: 'pt', invoiceId: 'i1')],
        ),
      );
      await engine.drainOnce(companyId: co);

      final i1 = await invoiceRow('i1');
      expect(i1.number, 'server');
      expect(i1.isDirty, isFalse);
      final client = await clientRow();
      expect(Decimal.parse(client.balance), Decimal.parse('81'));
      expect(client.isDirty, isFalse);
    });

    test('but never over a queued edit of the invoice', () async {
      await pay({'i1': '100'});
      // The user edits the invoice after paying it, before either synced.
      await (db.update(db.invoices)..where((t) => t.id.equals('i1'))).write(
        const InvoicesCompanion(number: Value('edited'), isDirty: Value(true)),
      );
      await db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: co,
          entityType: 'invoice',
          entityId: 'i1',
          mutationKind: MutationKind.update.wireName,
          payload: jsonEncode({'id': 'i1'}),
          idempotencyKey: 'k',
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      );
      invoicesApi.server['i1'] = _invoice(
        'i1',
        status: '4',
        balance: '0',
        paid: '100',
        updatedAt: 1700000100,
      ).copyWith(number: 'server');
      paymentsApi.onCreate = (payload) async => const PaymentItemApi(
        data: PaymentApi(
          id: 'p1',
          clientId: 'c1',
          paymentables: [PaymentableApi(id: 'pt', invoiceId: 'i1')],
        ),
      );
      await engine.drainOnce(companyId: co);

      final i1 = await invoiceRow('i1');
      expect(i1.number, 'edited');
      expect(i1.isDirty, isTrue);
      // The client had no queued change of its own: released.
      expect((await clientRow()).isDirty, isFalse);
    });

    test('not while another queued payment still projects onto it', () async {
      await pay({'i1': '30'});
      await pay({'i1': '20'});
      expect(
        Decimal.parse((await invoiceRow('i1')).balance),
        Decimal.parse('50'),
      );
      var sent = 0;
      paymentsApi.onCreate = (payload) async {
        sent++;
        if (sent == 2) throw const RequestNotSentException('offline');
        return const PaymentItemApi(
          data: PaymentApi(
            id: 'p1',
            clientId: 'c1',
            paymentables: [PaymentableApi(id: 'pt', invoiceId: 'i1')],
          ),
        );
      };
      invoicesApi.server['i1'] = _invoice(
        'i1',
        status: '3',
        balance: '70',
        paid: '30',
        updatedAt: 1700000100,
      );
      await engine.drainOnce(companyId: co);
      // The second payment has not landed: its 20 is still shown.
      final i1 = await invoiceRow('i1');
      expect(Decimal.parse(i1.balance), Decimal.parse('50'));
      expect(i1.isDirty, isTrue);
    });
  });

  // A server copy of the invoice written under a queued payment — an earlier
  // status verb's echo — is older than the payment, so the payment goes back
  // on top, in queue order with the invoice's own verbs.
  group('a server copy under a queued payment', () {
    Future<OutboxRow> rowOf(String kind) async =>
        (await db.outboxDao.watchAll(co).first).firstWhere(
          (r) => r.mutationKind == kind,
        );

    Future<void> echoUnder(OutboxRow row, InvoiceApi copy) =>
        RequestScope(
          co,
          sourceRowId: row.id,
          sourceEntityType: row.entityType,
          sourceEntityId: row.entityId,
        ).run(
          () =>
              invoices.applyUpdateResponse(companyId: co, serverResponse: copy),
        );

    test('keeps the payment over an earlier Mark Sent\'s echo', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      await pay({'d1': '40'});
      expect(
        Decimal.parse((await invoiceRow('d1')).balance),
        Decimal.parse('60'),
      );

      // Mark Sent lands first; its echo is the server's copy before the
      // payment: sent, owing the whole 100.
      await echoUnder(
        await rowOf(MutationKind.markSent.wireName),
        _invoice('d1', status: '2', balance: '100', updatedAt: 1700000100),
      );

      final d1 = await invoiceRow('d1');
      expect(d1.statusId, '3');
      expect(Decimal.parse(d1.balance), Decimal.parse('60'));
      expect(Decimal.parse(d1.paidToDate), Decimal.parse('40'));
      expect(d1.isDirty, isTrue, reason: 'the payment still holds it');
    });

    test('a verb queued after the payment still has the last word', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      await pay({'d1': '40'});
      await invoices.markPaid(companyId: co, id: 'd1');

      await echoUnder(
        await rowOf(MutationKind.markSent.wireName),
        _invoice('d1', status: '2', balance: '100', updatedAt: 1700000100),
      );

      final d1 = await invoiceRow('d1');
      expect(d1.statusId, '4');
      expect(Decimal.parse(d1.balance), Decimal.zero);
      expect(Decimal.parse(d1.paidToDate), Decimal.parse('100'));
    });
  });

  // The local Mark Sent moves the invoice alone, while the server's adds its
  // amount to the client's balance: a payment that follows it projects that
  // step, as it does for a draft, so the client shows what the server will
  // end at (+100 sent, then what the payment took off).
  group('a payment after a queued Mark Sent', () {
    Future<OutboxRow> markSentRow() async =>
        (await db.outboxDao.watchAll(co).first).firstWhere(
          (r) => r.mutationKind == MutationKind.markSent.wireName,
        );

    Future<Decimal> clientBalance() async =>
        Decimal.parse((await clientRow()).balance);

    test('counts the invoice on the client', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      expect(await clientBalance(), Decimal.parse('180'));
      await pay({'d1': '40'});
      expect(await clientBalance(), Decimal.parse('240'));
      expect((await clientRow()).isDirty, isTrue);
    });

    test('counts it once over two payments', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      await pay({'d1': '40'});
      await pay({'d1': '20'});
      expect(await clientBalance(), Decimal.parse('220'));
    });

    test('holds the client when the payment covers the invoice', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      await pay({'d1': '100'});
      expect(await clientBalance(), Decimal.parse('180'));
      expect((await clientRow()).isDirty, isTrue);
    });

    test('stays exact over Mark Sent\'s echo', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      await pay({'d1': '40'});
      // The server after Mark Sent: owing 100, the client 280.
      clientsApi.server['c1'] = clientsApi.server['c1']!.copyWith(
        balance: '280',
        updatedAt: 1700000100,
      );
      await RequestScope(
        co,
        sourceRowId: (await markSentRow()).id,
        sourceEntityType: 'invoice',
        sourceEntityId: 'd1',
      ).run(
        () => invoices.applyUpdateResponse(
          companyId: co,
          serverResponse: _invoice(
            'd1',
            status: '2',
            balance: '100',
            updatedAt: 1700000100,
          ),
        ),
      );
      await clients.refreshByIds(companyId: co, ids: ['c1']);
      expect(await clientBalance(), Decimal.parse('240'));
      expect(
        Decimal.parse((await invoiceRow('d1')).balance),
        Decimal.parse('60'),
      );
    });
  });

  // An invoice's flag can mean two things at once: a status verb or archive
  // of its own, and a queued payment's projection. Releasing it for the first
  // must not drop the second, or a fetch shows the invoice without the
  // payment the user just entered.
  test(
    'a discarded invoice action keeps a queued payment\'s projection',
    () async {
      await pay({'i1': '100'});
      final archiveRow = await db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: co,
          entityType: 'invoice',
          entityId: 'i1',
          mutationKind: MutationKind.archive.wireName,
          payload: '{"id":"i1"}',
          idempotencyKey: 'k-archive',
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      );
      await engine.discardOutboxRow(archiveRow);
      await pumpEventQueue();

      final i1 = await invoiceRow('i1');
      expect(i1.isDirty, isTrue);
      expect(i1.statusId, '4');
    },
  );

  group('a payment that will not land reverts', () {
    test('a rejected (dead) create', () async {
      await pay({'i1': '100'});
      paymentsApi.onCreate = (payload) async =>
          throw const ValidationException('Amount too large', {});
      await engine.drainOnce(companyId: co);
      await pumpEventQueue();

      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '2');
      expect(Decimal.parse(i1.balance), Decimal.parse('100'));
      expect(i1.isDirty, isFalse);
      final client = await clientRow();
      expect(Decimal.parse(client.balance), Decimal.parse('180'));
      expect(client.isDirty, isFalse);
      expect(refetchedInvoices.single, {'i1'});
    });

    test('a discarded create', () async {
      final saved = await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
      );
      await engine.discardOutboxRow(saved.outboxRowId);
      await pumpEventQueue();

      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '2');
      expect(i1.isDirty, isFalse);
      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('180'));
    });
  });

  // Offline no refetch can stand in: the projection is taken back from what
  // the row recorded. It used to be released and left to a refetch, which
  // failed quietly, so the invoice kept reading Paid with its flag cleared.
  group('offline, a payment that will not land is taken back', () {
    setUp(() {
      invoicesApi.server.clear();
      clientsApi.server.clear();
    });

    Future<void> expectUntouched() async {
      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '2');
      expect(Decimal.parse(i1.balance), Decimal.parse('100'));
      expect(Decimal.parse(i1.paidToDate), Decimal.zero);
      expect(i1.isDirty, isFalse);
      final client = await clientRow();
      expect(Decimal.parse(client.balance), Decimal.parse('180'));
      expect(Decimal.parse(await clientPaidToDate()), Decimal.parse('20'));
      expect(client.isDirty, isFalse);
    }

    test('a discarded create', () async {
      final saved = await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
      );
      await engine.discardOutboxRow(saved.outboxRowId);
      await pumpEventQueue();
      await expectUntouched();
    });

    test('a rejected (dead) create', () async {
      await pay({'i1': '100'});
      paymentsApi.onCreate = (payload) async =>
          throw const ValidationException('Amount too large', {});
      await engine.drainOnce(companyId: co);
      await pumpEventQueue();
      await expectUntouched();
    });

    test('a discarded Apply', () async {
      await payments.applyRefreshDelta(
        companyId: co,
        bundle: const [
          PaymentApi(
            id: 'p9',
            clientId: 'c1',
            amount: '100',
            updatedAt: 1700000000,
          ),
        ],
      );
      await payments.apply(
        companyId: co,
        paymentId: 'p9',
        allocations: [
          {'invoice_id': 'i1', 'amount': '100'},
        ],
      );
      expect((await invoiceRow('i1')).statusId, '4');
      final row = (await db.outboxDao.watchAll(co).first).single;
      await engine.discardOutboxRow(row.id);
      await pumpEventQueue();
      await expectUntouched();
    });

    test('a re-save of a rejected create counts the payment once', () async {
      final first = await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
      );
      paymentsApi.onCreate = (payload) async =>
          throw const ValidationException('Amount too large', {});
      await engine.drainOnce(companyId: co);
      await pumpEventQueue();
      await payments.create(
        companyId: co,
        draft: draft({'i1': '50'}),
        sendEmail: false,
        existingTempId: first.entity.id,
      );
      await pumpEventQueue();

      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '3');
      expect(Decimal.parse(i1.balance), Decimal.parse('50'));
      expect(i1.isDirty, isTrue);
      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('130'));
      expect(Decimal.parse(await clientPaidToDate()), Decimal.parse('70'));
    });

    test('a re-save over a rejected create it could not take back '
        'projects nothing', () async {
      final first = await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
      );
      // Written over since: the death cannot take the projection back.
      await (db.update(db.invoices)..where((t) => t.id.equals('i1'))).write(
        const InvoicesCompanion(number: Value('x'), balance: Value('1')),
      );
      paymentsApi.onCreate = (payload) async =>
          throw const ValidationException('Amount too large', {});
      await engine.drainOnce(companyId: co);
      await pumpEventQueue();
      final clientBefore = (await clientRow()).balance;
      await payments.create(
        companyId: co,
        draft: draft({'i1': '50'}),
        sendEmail: false,
        existingTempId: first.entity.id,
      );
      await pumpEventQueue();

      expect(
        Decimal.parse((await invoiceRow('i1')).balance),
        Decimal.parse('1'),
      );
      expect((await clientRow()).balance, clientBefore);
    });

    // A dead row's projection was settled at its death — taken back, or the
    // take-back refused. Discarding it later used to take it back a second
    // time, off an identical payment queued since.
    Future<void> expectPaidByTheNewOne({String clientBalance = '80'}) async {
      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '4');
      expect(Decimal.parse(i1.balance), Decimal.zero);
      expect(i1.isDirty, isTrue);
      expect(
        Decimal.parse((await clientRow()).balance),
        Decimal.parse(clientBalance),
      );
    }

    test('discarding a rejected Apply leaves an identical one queued since '
        'on screen', () async {
      await payments.applyRefreshDelta(
        companyId: co,
        bundle: const [
          PaymentApi(
            id: 'p9',
            clientId: 'c1',
            amount: '100',
            updatedAt: 1700000000,
          ),
        ],
      );
      final allocations = [
        {'invoice_id': 'i1', 'amount': '100'},
      ];
      await payments.apply(
        companyId: co,
        paymentId: 'p9',
        allocations: allocations,
      );
      paymentsApi.onApply = (id, allocations) async =>
          throw const ValidationException('Amount too large', {});
      await engine.drainOnce(companyId: co);
      await pumpEventQueue();
      await expectUntouched();
      final dead = (await db.outboxDao.watchAll(co).first).single;
      expect(dead.state, 'dead');

      await payments.apply(
        companyId: co,
        paymentId: 'p9',
        allocations: allocations,
      );
      await expectPaidByTheNewOne();
      await engine.discardOutboxRow(dead.id);
      await pumpEventQueue();
      await expectPaidByTheNewOne();
    });

    // Discarding a never-synced create discards the payment, its re-save's
    // row with it: that row's projection goes too, and the failed one's is
    // not taken back a second time.
    for (final amount in ['100', '50']) {
      test('discarding a rejected create re-saved for $amount takes the '
          'payment off', () async {
        final first = await payments.create(
          companyId: co,
          draft: draft({'i1': '100'}),
          sendEmail: false,
        );
        paymentsApi.onCreate = (payload) async =>
            throw const ValidationException('Amount too large', {});
        await engine.drainOnce(companyId: co);
        await pumpEventQueue();
        await expectUntouched();
        await payments.create(
          companyId: co,
          draft: draft({'i1': amount}),
          sendEmail: false,
          existingTempId: first.entity.id,
        );
        expect((await invoiceRow('i1')).isDirty, isTrue);
        await engine.discardOutboxRow(first.outboxRowId);
        await pumpEventQueue();
        expect(await db.outboxDao.watchAll(co).first, isEmpty);
        await expectUntouched();
      });
    }

    test('a re-save before the death\'s release is taken back once', () async {
      final first = await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
      );
      // The form wakes on the death's write and re-saves before the
      // engine's release work for that death runs.
      final claimed = (await db.outboxDao.byId(
        first.outboxRowId,
      ))!.copyWith(state: 'in_flight');
      await db.outboxDao.markDead(id: first.outboxRowId, error: 'refused');
      await payments.create(
        companyId: co,
        draft: draft({'i1': '100'}),
        sendEmail: false,
        existingTempId: first.entity.id,
      );
      await expectPaidByTheNewOne();
      await payments.onOutboxRowReleased(claimed);
      await pumpEventQueue();
      await expectPaidByTheNewOne();
    });

    test('after a queued Mark Sent, only the payment\'s own share', () async {
      await invoices.markSent(companyId: co, id: 'd1');
      final saved = await payments.create(
        companyId: co,
        draft: draft({'d1': '40'}),
        sendEmail: false,
      );
      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('240'));
      await engine.discardOutboxRow(saved.outboxRowId);
      await pumpEventQueue();

      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('180'));
      final d1 = await invoiceRow('d1');
      expect(d1.statusId, '2', reason: 'Mark Sent is still queued');
      expect(Decimal.parse(d1.balance), Decimal.parse('100'));
      expect(d1.isDirty, isTrue);
    });
  });

  // The payment's own `applied` is left to the server's copy, so offline a
  // second Apply read the whole unapplied amount again and spent it twice.
  test('a second Apply offline sees only what the first left', () async {
    await payments.applyRefreshDelta(
      companyId: co,
      bundle: const [
        PaymentApi(id: 'p9', clientId: 'c1', amount: '100', updatedAt: 1),
      ],
    );
    Future<Decimal> free() async => payments.unappliedNow(
      companyId: co,
      payment: (await payments.watchByRealId(companyId: co, id: 'p9').first)!,
    );
    expect(await free(), Decimal.parse('100'));
    await payments.apply(
      companyId: co,
      paymentId: 'p9',
      allocations: [
        {'invoice_id': 'i2', 'amount': '30'},
      ],
    );
    expect(await free(), Decimal.parse('70'));
    await payments.apply(
      companyId: co,
      paymentId: 'p9',
      allocations: [
        {'invoice_id': 'i1', 'amount': '70'},
      ],
    );
    expect(await free(), Decimal.zero);

    // A discarded Apply spends nothing.
    final rows = await db.outboxDao.watchAll(co).first;
    final first = rows.reduce((a, b) => a.id < b.id ? a : b);
    await engine.discardOutboxRow(first.id);
    expect(await free(), Decimal.parse('30'));
  });

  test(
    'Apply on an existing payment projects without moving paid-to-date',
    () async {
      await payments.applyRefreshDelta(
        companyId: co,
        bundle: const [
          PaymentApi(
            id: 'p9',
            clientId: 'c1',
            amount: '50',
            updatedAt: 1700000000,
          ),
        ],
      );
      await payments.apply(
        companyId: co,
        paymentId: 'p9',
        allocations: [
          {'invoice_id': 'i1', 'amount': '50'},
        ],
      );
      final i1 = await invoiceRow('i1');
      expect(i1.statusId, '3');
      expect(Decimal.parse(i1.balance), Decimal.parse('50'));
      expect(Decimal.parse((await clientRow()).balance), Decimal.parse('130'));
      expect(Decimal.parse(await clientPaidToDate()), Decimal.parse('20'));
    },
  );
}
