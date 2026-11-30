import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/credit_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/purchase_order_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/domain/credit_status.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/domain/purchase_order_status.dart';
import 'package:admin/data/models/domain/quote_status.dart';
import 'package:admin/data/repositories/credit_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/purchase_order_repository.dart';
import 'package:admin/data/repositories/quote_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/services/credits_api.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/data/services/purchase_orders_api.dart';
import 'package:admin/data/services/quotes_api.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/sync/mutation.dart';

class _FakeInvoicesApi implements InvoicesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeQuotesApi implements QuotesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeCreditsApi implements CreditsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakePurchaseOrdersApi implements PurchaseOrdersApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A status verb writes its result locally first and queues its row in the
/// same transaction (docs/sync.md § A status verb writes its result locally
/// first) — so the pill changes on the tap and the verb's button is gone
/// before a second tap can queue it twice.
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<void> seedCompany([Map<String, dynamic> settings = const {}]) =>
      db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co',
          name: 'Acme',
          settings: jsonEncode(settings),
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
        ),
      ]);

  Future<List<OutboxRow>> outbox() => db.select(db.outbox).get();

  /// Applies [apply] as the drain would while dispatching [id]'s newest row.
  Future<void> asDrainFor(String id, Future<void> Function() apply) async {
    final row = [
      for (final r in await outbox())
        if (r.entityId == id) r,
    ].first;
    await RequestScope(
      row.companyId,
      sourceRowId: row.id,
      sourceEntityType: row.entityType,
      sourceEntityId: id,
    ).run(apply);
  }

  group('invoice', () {
    InvoiceRepository repo() => InvoiceRepository(
      db: db,
      api: _FakeInvoicesApi(),
      settings: SettingsRepository(db: db),
    );

    Future<void> seed(InvoiceRepository r, InvoiceApi api) =>
        r.applyUpdateResponse(companyId: 'co', serverResponse: api);

    setUp(() => seedCompany());

    test(
      'Mark Sent flips a draft to sent, dirty, and queues one row',
      () async {
        final r = repo();
        await seed(
          r,
          const InvoiceApi(id: 'i1', statusId: '1', amount: '120.50'),
        );

        await r.markSent(companyId: 'co', id: 'i1');

        final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
        expect(after.statusId, InvoiceStatus.sent);
        expect(after.balance, Decimal.parse('120.50'));
        expect(after.isDirty, isTrue);
        final rows = await outbox();
        expect(rows.single.mutationKind, MutationKind.markSent.wireName);
        expect(jsonDecode(rows.single.payload), {'id': 'i1'});
      },
    );

    test('Mark Paid zeroes the balance and adds it to paid-to-date', () async {
      final r = repo();
      await seed(
        r,
        const InvoiceApi(
          id: 'i1',
          statusId: '3',
          amount: '100',
          balance: '60',
          paidToDate: '40',
          partial: '10',
        ),
      );

      await r.markPaid(companyId: 'co', id: 'i1');

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.statusId, InvoiceStatus.paid);
      expect(after.balance, Decimal.zero);
      expect(after.paidToDate, Decimal.parse('100'));
      expect(after.partial, Decimal.zero);
      expect(
        (await outbox()).single.mutationKind,
        MutationKind.markPaid.wireName,
      );
    });

    test('Mark Paid on a draft pays its amount', () async {
      final r = repo();
      await seed(r, const InvoiceApi(id: 'i1', statusId: '1', amount: '75'));

      await r.markPaid(companyId: 'co', id: 'i1');

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.statusId, InvoiceStatus.paid);
      expect(after.paidToDate, Decimal.parse('75'));
      expect(after.balance, Decimal.zero);
    });

    test('Cancel zeroes the balance of a sent invoice', () async {
      final r = repo();
      await seed(
        r,
        const InvoiceApi(id: 'i1', statusId: '2', amount: '50', balance: '50'),
      );

      await r.cancel(companyId: 'co', id: 'i1');

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.statusId, InvoiceStatus.cancelled);
      expect(after.balance, Decimal.zero);
      expect(after.isDirty, isTrue);
    });

    test('Cancel under Verifactu is queued but not projected — the server '
        'decides it per client', () async {
      await seedCompany({'e_invoice_type': 'VERIFACTU'});
      final r = repo();
      await seed(
        r,
        const InvoiceApi(id: 'i1', statusId: '2', amount: '50', balance: '50'),
      );

      await r.cancel(companyId: 'co', id: 'i1');

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.statusId, InvoiceStatus.sent);
      expect(after.isDirty, isFalse);
      expect(
        (await outbox()).single.mutationKind,
        MutationKind.cancelEntity.wireName,
      );
    });

    test('a verb the server would refuse writes nothing locally', () async {
      final r = repo();
      await seed(r, const InvoiceApi(id: 'i1', statusId: '4', amount: '9'));

      await r.markSent(companyId: 'co', id: 'i1');

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.statusId, InvoiceStatus.paid);
      expect(after.isDirty, isFalse);
      expect(await outbox(), hasLength(1));
    });

    test('the echo replaces the projection and clears the flag', () async {
      final r = repo();
      await seed(r, const InvoiceApi(id: 'i1', statusId: '1', amount: '10'));
      await r.markSent(companyId: 'co', id: 'i1');

      await asDrainFor(
        'i1',
        () => r.applyUpdateResponse(
          companyId: 'co',
          serverResponse: const InvoiceApi(
            id: 'i1',
            number: '0042',
            statusId: '2',
            amount: '10',
            balance: '10',
            updatedAt: 1700000100,
          ),
        ),
      );

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.number, '0042', reason: 'what only the server knew');
      expect(after.statusId, InvoiceStatus.sent);
      expect(after.isDirty, isFalse);
    });

    test('an earlier verb\'s echo yields to a later one still queued — '
        'Mark Sent\'s reply does not put Mark Paid back on screen', () async {
      final r = repo();
      await seed(r, const InvoiceApi(id: 'i1', statusId: '1', amount: '10'));
      await r.markSent(companyId: 'co', id: 'i1');
      await r.markPaid(companyId: 'co', id: 'i1');
      expect(await outbox(), hasLength(2));

      await asDrainFor(
        'i1',
        () => r.applyUpdateResponse(
          companyId: 'co',
          serverResponse: const InvoiceApi(
            id: 'i1',
            statusId: '2',
            amount: '10',
            balance: '10',
            updatedAt: 1700000100,
          ),
        ),
      );

      final after = (await r.watch(companyId: 'co', id: 'i1').first)!;
      expect(after.statusId, InvoiceStatus.paid);
      expect(after.isDirty, isTrue);
    });
  });

  group('quote', () {
    QuoteRepository repo() => QuoteRepository(db: db, api: _FakeQuotesApi());

    for (final (name, from, to, verb) in [
      (
        'Mark Sent',
        '1',
        QuoteStatus.sent,
        (QuoteRepository r) => r.markSent(companyId: 'co', id: 'q1'),
      ),
      (
        'Approve',
        '2',
        QuoteStatus.approved,
        (QuoteRepository r) => r.approve(companyId: 'co', id: 'q1'),
      ),
      (
        'Cancel',
        '2',
        QuoteStatus.cancelled,
        (QuoteRepository r) => r.cancel(companyId: 'co', id: 'q1'),
      ),
    ]) {
      test('$name flips the quote locally and queues its row', () async {
        final r = repo();
        await r.applyUpdateResponse(
          companyId: 'co',
          serverResponse: QuoteApi(id: 'q1', statusId: from, amount: '5'),
        );

        await verb(r);

        final after = (await r.watch(companyId: 'co', id: 'q1').first)!;
        expect(after.statusId, to);
        expect(after.isDirty, isTrue);
        expect(await outbox(), hasLength(1));
      });
    }

    test('Cancel of a draft is left to the server, which refuses it', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const QuoteApi(id: 'q1', statusId: '1'),
      );

      await r.cancel(companyId: 'co', id: 'q1');

      final after = (await r.watch(companyId: 'co', id: 'q1').first)!;
      expect(after.statusId, QuoteStatus.draft);
      expect(after.isDirty, isFalse);
    });
  });

  group('credit', () {
    CreditRepository repo() => CreditRepository(db: db, api: _FakeCreditsApi());

    test('Mark Sent flips a draft and sets its balance', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const CreditApi(id: 'c1', statusId: '1', amount: '30'),
      );

      await r.markSent(companyId: 'co', id: 'c1');

      final after = (await r.watch(companyId: 'co', id: 'c1').first)!;
      expect(after.statusId, CreditStatus.sent);
      expect(after.balance, Decimal.parse('30'));
      expect(after.isDirty, isTrue);
    });

    test('Mark Paid is not projected — the server\'s result is not certain '
        'here', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const CreditApi(id: 'c1', statusId: '2', amount: '30'),
      );

      await r.markPaid(companyId: 'co', id: 'c1');

      final after = (await r.watch(companyId: 'co', id: 'c1').first)!;
      expect(after.statusId, CreditStatus.sent);
      expect(after.isDirty, isFalse);
      expect(await outbox(), hasLength(1));
    });
  });

  group('purchase order', () {
    PurchaseOrderRepository repo() =>
        PurchaseOrderRepository(db: db, api: _FakePurchaseOrdersApi());

    test('Mark Sent flips a draft and sets its balance', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const PurchaseOrderApi(
          id: 'p1',
          statusId: '1',
          amount: '12',
        ),
      );

      await r.markSent(companyId: 'co', id: 'p1');

      final after = (await r.watch(companyId: 'co', id: 'p1').first)!;
      expect(after.statusId, PurchaseOrderStatus.sent);
      expect(after.balance, Decimal.parse('12'));
    });

    test('Cancel flips a sent order', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const PurchaseOrderApi(id: 'p1', statusId: '2'),
      );

      await r.cancel(companyId: 'co', id: 'p1');

      final after = (await r.watch(companyId: 'co', id: 'p1').first)!;
      expect(after.statusId, PurchaseOrderStatus.cancelled);
      expect(after.isDirty, isTrue);
    });
  });

  group('Undo of an archive', () {
    QuoteRepository repo() => QuoteRepository(db: db, api: _FakeQuotesApi());

    test('before it was sent takes the archive back: nothing reaches the '
        'server and the record is clean again', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const QuoteApi(id: 'q1', statusId: '2'),
      );
      await r.archive(companyId: 'co', id: 'q1');
      expect(
        (await r.watch(companyId: 'co', id: 'q1').first)!.archivedAt,
        isNotNull,
      );

      await r.restore(companyId: 'co', id: 'q1');

      expect(await outbox(), isEmpty);
      final after = (await r.watch(companyId: 'co', id: 'q1').first)!;
      expect(after.archivedAt, isNull);
      expect(after.isDirty, isFalse);
    });

    test('keeps the flag of another queued change of the record', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const QuoteApi(id: 'q1', statusId: '1'),
      );
      await r.markSent(companyId: 'co', id: 'q1');
      await r.archive(companyId: 'co', id: 'q1');

      await r.restore(companyId: 'co', id: 'q1');

      final rows = await outbox();
      expect(rows.single.mutationKind, MutationKind.markSent.wireName);
      final after = (await r.watch(companyId: 'co', id: 'q1').first)!;
      expect(after.archivedAt, isNull);
      expect(after.isDirty, isTrue);
    });

    test('after it was sent queues a restore', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const QuoteApi(id: 'q1', statusId: '2'),
      );
      await r.archive(companyId: 'co', id: 'q1');
      final archiveRow = (await outbox()).single;
      await db.outboxDao.markInFlight(archiveRow.id);

      await r.restore(companyId: 'co', id: 'q1');

      final kinds = [for (final row in await outbox()) row.mutationKind];
      expect(kinds, [
        MutationKind.archive.wireName,
        MutationKind.restore.wireName,
      ]);
      expect(
        (await r.watch(companyId: 'co', id: 'q1').first)!.archivedAt,
        isNull,
      );
    });

    test('a delete is never taken back locally — it may have been of an '
        'archived record', () async {
      final r = repo();
      await r.applyUpdateResponse(
        companyId: 'co',
        serverResponse: const QuoteApi(id: 'q1', statusId: '2'),
      );
      await r.delete(companyId: 'co', id: 'q1');

      await r.restore(companyId: 'co', id: 'q1');

      expect(
        [for (final row in await outbox()) row.mutationKind],
        [MutationKind.delete.wireName, MutationKind.restore.wireName],
      );
    });
  });
}
