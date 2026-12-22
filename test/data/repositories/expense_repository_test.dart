import 'dart:async';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/domain/sync/mutation.dart';

import '_base_entity_repository_contract.dart';

/// Covers the universal `BaseEntityRepository` contract via the shared
/// harness, plus entity-specific assertions on Decimal precision and the
/// `effectiveExchangeRate` sentinel.
class _ExpenseFixture
    extends EntityRepositoryContractFixture<Expense, ExpenseApi> {
  @override
  String get entityType => 'expense';

  @override
  ExpenseRepository buildRepo(AppDatabase db) =>
      ExpenseRepository(db: db, api: _FakeExpensesApi());

  @override
  ExpenseApi buildApiModel({
    required String id,
    String? displayValue,
    int updatedAt = 1700000000,
  }) => ExpenseApi(
    id: id,
    // `displayValue` doesn't map cleanly onto Expense; use `number` so the
    // edit-copy test has somewhere to roundtrip a value through the
    // mapper + outbox without colliding with the date / amount math.
    number: displayValue ?? id,
    updatedAt: updatedAt,
  );

  @override
  Expense fromApi(ExpenseApi api) => Expense.fromApi(api);

  @override
  Expense editCopy(Expense item, {required String displayValue}) =>
      item.copyWith(number: displayValue);

  @override
  String idOf(Expense item) => item.id;

  @override
  Future<void> Function(
    BaseEntityRepository<Expense, ExpenseApi> repo, {
    required String companyId,
    required List<ExpenseApi> bundle,
  })?
  get applyRefreshDelta =>
      (repo, {required companyId, required bundle}) =>
          (repo as ExpenseRepository).applyRefreshDelta(
            companyId: companyId,
            bundle: bundle,
          );

  @override
  bool isDirtyOf(Expense item) => item.isDirty;

  @override
  DateTime Function(Expense item)? get updatedAtOf =>
      (item) => item.updatedAt;

  @override
  Future<SaveResult<Expense>> create(
    BaseEntityRepository<Expense, ExpenseApi> repo, {
    required String companyId,
    required Expense draft,
  }) => (repo as ExpenseRepository).create(companyId: companyId, draft: draft);

  @override
  Future<SaveResult<Expense>> save(
    BaseEntityRepository<Expense, ExpenseApi> repo, {
    required String companyId,
    required Expense entity,
  }) => (repo as ExpenseRepository).save(companyId: companyId, expense: entity);

  @override
  Future<void> delete(
    BaseEntityRepository<Expense, ExpenseApi> repo, {
    required String companyId,
    required String id,
  }) => (repo as ExpenseRepository).delete(companyId: companyId, id: id);
}

void main() {
  group('createSplit', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Expense part(String amount) =>
        emptyExpense().copyWith(vendorId: 'v1', amount: Decimal.parse(amount));
    final file = BytesUploadSource(Uint8List.fromList([1, 2, 3]), 'r.jpg');

    test(
      'queues every part and its own copy of the receipt, unchained',
      () async {
        final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
        final made = await repo.createSplit(
          companyId: 'co',
          parts: [part('42.62'), part('85.31')],
          files: [file],
        );
        expect(made.map((e) => e.id).toSet(), hasLength(2));
        expect(made.every((e) => e.id.startsWith('tmp_')), isTrue);
        final rows = await (db.select(
          db.outbox,
        )..orderBy([(o) => OrderingTerm(expression: o.id)])).get();
        expect(rows.map((r) => (r.entityId, r.mutationKind)), [
          (made[0].id, MutationKind.create.wireName),
          (made[0].id, MutationKind.documentUpload.wireName),
          (made[1].id, MutationKind.create.wireName),
          (made[1].id, MutationKind.documentUpload.wireName),
        ]);
        expect(rows.every((r) => r.batchId == null), isTrue);
      },
    );

    test('all of the parts or none', () async {
      final repo = _SecondUploadFails(db: db, api: _FakeExpensesApi());
      await expectLater(
        repo.createSplit(
          companyId: 'co',
          parts: [part('42.62'), part('85.31')],
          files: [file],
        ),
        throwsStateError,
      );
      expect(await db.select(db.outbox).get(), isEmpty);
      expect(await db.select(db.expenses).get(), isEmpty);
    });
  });

  runEntityRepositoryContract(_ExpenseFixture());

  group('ExpenseRepository — entity-specific', () {
    test('ExpenseApi → Expense round-trip preserves Decimal precision on '
        'amount, taxAmount1..3, taxRate1..3, and exchangeRate', () {
      const api = ExpenseApi(
        id: 'e_1',
        amount: '123.4567',
        exchangeRate: '0.876543',
        taxAmount1: '11.1111',
        taxAmount2: '22.2222',
        taxAmount3: '33.3333',
        taxRate1: '5.250',
        taxRate2: '7.125',
        taxRate3: '1.5',
      );
      final domain = Expense.fromApi(api);
      expect(domain.amount, Decimal.parse('123.4567'));
      expect(domain.exchangeRate, Decimal.parse('0.876543'));
      expect(domain.taxAmount1, Decimal.parse('11.1111'));
      expect(domain.taxAmount2, Decimal.parse('22.2222'));
      expect(domain.taxAmount3, Decimal.parse('33.3333'));
      expect(domain.taxRate1, Decimal.parse('5.250'));
      expect(domain.taxRate2, Decimal.parse('7.125'));
      expect(domain.taxRate3, Decimal.parse('1.5'));
    });

    test(
      'effectiveExchangeRate returns Decimal.one when stored exchangeRate is '
      'zero — the legacy "no conversion" sentinel from admin-portal',
      () {
        const zeroApi = ExpenseApi(id: 'e_2', exchangeRate: '0');
        final zero = Expense.fromApi(zeroApi);
        expect(zero.exchangeRate, Decimal.zero);
        expect(zero.effectiveExchangeRate, Decimal.one);

        // Sanity: a real exchange rate is returned unchanged.
        const realApi = ExpenseApi(id: 'e_3', exchangeRate: '1.25');
        final real = Expense.fromApi(realApi);
        expect(real.effectiveExchangeRate, Decimal.parse('1.25'));
      },
    );
  });

  // Sanity-check the in-memory DB harness still composes cleanly so future
  // entity-specific DB tests have a slot to drop into.
  group('ExpenseRepository — DB smoke', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });
    tearDown(() async {
      await db.close();
    });

    test('repo can be constructed against an in-memory DB', () {
      final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
      expect(repo.entityTypeName, 'expense');
    });
  });

  group("ExpenseRepository — a deleted client's expenses", () {
    const co = 'co';
    late AppDatabase db;
    late ExpenseRepository repo;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
      await db.clientDao.upsert(
        ClientsCompanion.insert(
          id: 'gone',
          companyId: co,
          updatedAt: 1000,
          payload: '{}',
          name: 'Gone',
          number: '1',
          email: '',
          displayName: 'Gone',
          balance: '0',
          isDeleted: const Value(true),
        ),
      );
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(
          const ExpenseApi(id: 'tmp_g', number: 'G', clientId: 'gone'),
        ),
      );
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(const ExpenseApi(id: 'tmp_n', number: 'N')),
      );
    });
    tearDown(() => db.close());

    test('the list hides them; a read that asks keeps them', () async {
      final listed = await repo.watchPage(companyId: co).first;
      expect(listed.map((e) => e.number), ['N']);
      final kept = await repo
          .watchPage(companyId: co, excludeDeletedClients: false)
          .first;
      expect(kept.map((e) => e.number).toSet(), {'G', 'N'});
    });
  });

  test('the link picker finds an unlinked expense behind a full window of '
      'newer linked ones', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
    await repo.applyRefreshDelta(
      companyId: 'co',
      bundle: [
        for (var i = 0; i < repo.pageSize; i++)
          ExpenseApi(
            id: 'linked_$i',
            date: '2026-12-01',
            transactionId: 'tx_$i',
            updatedAt: 1700000000,
          ),
        const ExpenseApi(id: 'free', date: '2020-01-01', updatedAt: 1700000000),
      ],
    );
    final plain = await repo.watchPage(companyId: 'co').first;
    expect(plain.map((e) => e.id), isNot(contains('free')));
    final unlinked = await repo
        .watchPage(
          companyId: 'co',
          extraFilters: const {
            'match_transactions': {'true'},
          },
        )
        .first;
    expect(unlinked.map((e) => e.id), ['free']);
  });

  // The expense status filter (`client_status`) is applied as a local Drift
  // predicate over the denormalized invoice_id / should_be_invoiced / is_paid
  // columns. Mirrors admin-portal `Expense.matchesStatuses`, including the
  // intentional paid/logged overlap (paid-but-not-invoiced is both).
  group('ExpenseRepository — status filter', () {
    const co = 'co';
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });
    tearDown(() async {
      await db.close();
    });

    Future<void> seed(ExpenseRepository repo) async {
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(const ExpenseApi(id: 'tmp_l', number: 'L')),
      );
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(
          const ExpenseApi(id: 'tmp_p', number: 'P', shouldBeInvoiced: true),
        ),
      );
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(
          const ExpenseApi(id: 'tmp_i', number: 'I', invoiceId: 'inv_1'),
        ),
      );
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(
          const ExpenseApi(id: 'tmp_d', number: 'D', paymentDate: '2026-06-01'),
        ),
      );
    }

    Future<Set<String>> numbersFor(
      ExpenseRepository repo,
      Set<String> statuses,
    ) async {
      final rows = await repo
          .watchPage(companyId: co, extraFilters: {'client_status': statuses})
          .first;
      return rows.map((e) => e.number).toSet();
    }

    test('each status narrows to the matching expenses', () async {
      final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
      await seed(repo);

      expect(await numbersFor(repo, {'invoiced'}), {'I'});
      expect(await numbersFor(repo, {'pending'}), {'P'});
      expect(await numbersFor(repo, {'paid'}), {'D'});
      // Logged = not-invoiced & not-should-be-invoiced — also matches the
      // paid-but-not-invoiced row (admin-portal overlap).
      expect(await numbersFor(repo, {'logged'}), {'L', 'D'});
      // Unpaid = is_paid false → everything except the paid row.
      expect(await numbersFor(repo, {'unpaid'}), {'L', 'P', 'I'});
    });

    test('multiple statuses union (OR)', () async {
      final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
      await seed(repo);
      expect(await numbersFor(repo, {'invoiced', 'paid'}), {'I', 'D'});
    });

    test('payment_type_id alone is not paid (server-aligned)', () async {
      // The server's `client_status` filter keys paid/unpaid on payment_date /
      // transaction_reference only — a payment type with no date/reference is
      // NOT paid. (Diverges from admin-portal, which counted the type too.)
      final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(
          const ExpenseApi(id: 'tmp_t', number: 'T', paymentTypeId: 'pt1'),
        ),
      );
      expect(await numbersFor(repo, {'paid'}), <String>{});
      expect(await numbersFor(repo, {'unpaid'}), {'T'});
      expect(await numbersFor(repo, {'logged'}), {'T'});
    });

    test('empty status set returns all', () async {
      final repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
      await seed(repo);
      final all = await repo.watchPage(companyId: co).first;
      expect(all.map((e) => e.number).toSet(), {'L', 'P', 'I', 'D'});
    });
  });

  group('possible duplicates', () {
    const co = 'co';
    late AppDatabase db;
    late ExpenseRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
    });
    tearDown(() => db.close());

    Future<void> saved(
      String id, {
      String vendorId = 'v1',
      String amount = '14.23',
      String date = '2026-12-12',
      bool deleted = false,
      List<DocumentApi>? documents,
    }) => repo.applyRefreshDelta(
      companyId: co,
      bundle: [
        ExpenseApi(
          id: id,
          number: id,
          vendorId: vendorId,
          amount: amount,
          date: date,
          isDeleted: deleted,
          documents: documents,
          updatedAt: 1700000000,
        ),
      ],
    );

    final draft = Expense.fromApi(
      const ExpenseApi(id: '', vendorId: 'v1', amount: '14.23'),
    ).copyWith(date: const Date(2026, 12, 14));

    Future<List<String>> ids({
      Expense? candidate,
      List<DuplicateFileProbe> files = const [],
      Map<String, String> owners = const {},
    }) async => [
      for (final m in await repo.possibleDuplicates(
        companyId: co,
        candidate: candidate ?? draft,
        companyCurrencyId: '1',
        files: files,
        fingerprintOwners: owners,
      ))
        m.expense.id,
    ];

    test('reads the vendor\'s expenses within three days off the device, '
        'never deleted ones', () async {
      await saved('near');
      await saved('far', date: '2026-12-01');
      await saved('gone', deleted: true);
      await saved('other', vendorId: 'v2');
      expect(await ids(), ['near']);
    });

    test('finds a file by its name and size, and a fingerprint\'s owner '
        'under the id its create landed as', () async {
      await saved(
        'byname',
        vendorId: 'x',
        date: '2025-01-01',
        documents: const [DocumentApi(id: 'd', name: 'IMG_1.jpg', size: 77)],
      );
      await saved('landed', vendorId: 'y', date: '2025-01-01');
      await db.idRemapDao.remember(
        tempId: 'tmp_abc',
        realId: 'landed',
        entityType: 'expense',
        now: 1,
      );
      expect(
        await ids(
          candidate: Expense.fromApi(const ExpenseApi(id: '')),
          files: const [
            DuplicateFileProbe(name: 'IMG_1.jpg', size: 77),
            DuplicateFileProbe(name: 'scan.pdf', size: 5, fingerprint: 'fp'),
          ],
          owners: const {'fp': 'tmp_abc', 'unrelated': 'byname'},
        ),
        unorderedEquals(['byname', 'landed']),
      );
    });
  });

  group('saved duplicates', () {
    const co = 'co';
    late AppDatabase db;
    late ExpenseRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
    });
    tearDown(() => db.close());

    Future<void> saved(
      String id, {
      required int createdAt,
      String vendorId = 'v1',
      String amount = '59.99',
      String date = '2026-12-12',
      List<DocumentApi>? documents,
    }) => repo.applyRefreshDelta(
      companyId: co,
      bundle: [
        ExpenseApi(
          id: id,
          number: id,
          vendorId: vendorId,
          amount: amount,
          date: date,
          documents: documents,
          createdAt: createdAt,
          updatedAt: 1700000000,
        ),
      ],
    );

    Future<List<Expense>> all(List<String> ids) async => [
      for (final id in ids) (await repo.watch(companyId: co, id: id).first)!,
    ];

    test('one read flags each newer expense with its older match', () async {
      await saved('old', createdAt: 1700000000);
      await saved('new', createdAt: 1700500000, date: '2026-12-14');
      // A mailbox expense with no vendor or amount: matched by its file.
      await saved(
        'scan',
        createdAt: 1600000000,
        vendorId: 'x',
        amount: '0',
        date: '2025-01-01',
        documents: const [DocumentApi(id: 'd1', name: 'r.pdf', size: 42)],
      );
      await saved(
        'mail',
        createdAt: 1700900000,
        vendorId: '',
        amount: '0',
        date: '2026-12-15',
        documents: const [
          DocumentApi(id: 'd2', name: 'r.pdf', size: 42),
          DocumentApi(id: 'd3', name: 'E-Mail.html', size: 9),
        ],
      );
      final found = await repo.olderDuplicates(
        companyId: co,
        expenses: await all(['old', 'new', 'scan', 'mail']),
        companyCurrencyId: '1',
      );
      expect(found.map((k, v) => MapEntry(k, v.expense.id)), {
        'new': 'old',
        'mail': 'scan',
      });

      final kept = recordKeptBoth('', co, 'old', 'new');
      final after = await repo.olderDuplicates(
        companyId: co,
        expenses: await all(['old', 'new']),
        companyCurrencyId: '1',
        dismissedFor: (id) => keptBothWith(kept, co, id),
      );
      expect(after, isEmpty);
    });

    test('a pair kept on New Expense before its create landed still holds '
        'once the tmp id is a real one', () async {
      await saved('old', createdAt: 1700000000);
      await saved('new', createdAt: 1700500000, date: '2026-12-14');
      await db.idRemapDao.remember(
        entityType: 'expense',
        tempId: 'tmp_abc',
        realId: 'new',
        now: 1,
      );
      final found = await repo.olderDuplicates(
        companyId: co,
        expenses: await all(['old', 'new']),
        companyCurrencyId: '1',
        keptBothJson: recordKeptBoth('', co, 'tmp_abc', 'old'),
      );
      expect(found, isEmpty);
    });

    test('Move receipt queues the upload to the other expense, then this '
        "one's delete", () async {
      await saved('old', createdAt: 1700000000);
      await saved(
        'new',
        createdAt: 1700500000,
        documents: const [
          DocumentApi(id: 'd1', name: 'Invoice_88412.pdf', type: 'pdf'),
          DocumentApi(id: 'd2', name: 'E-Mail.html', type: 'html'),
        ],
      );
      final asked = <String>[];
      final files = await repo.moveReceiptsAndDelete(
        companyId: co,
        from: (await all(['new'])).single,
        toId: 'old',
        download: (id) async {
          asked.add(id);
          return Uint8List.fromList([1, 2, 3]);
        },
      );
      // The receipt, not the mailbox's copy of the email.
      expect(asked, ['d1']);
      expect(files.single.fileName, 'Invoice_88412.pdf');
      final rows = await (db.select(
        db.outbox,
      )..orderBy([(r) => OrderingTerm(expression: r.id)])).get();
      expect(
        [for (final r in rows) '${r.mutationKind} ${r.entityId}'],
        ['document_upload old', 'delete new'],
      );
      // One batch: the delete waits for the upload (docs/sync.md).
      expect(rows.first.batchId, isNotNull);
      expect(rows.last.batchId, rows.first.batchId);
      expect((await all(['new'])).single.isDeleted, isTrue);
    });

    test('a receipt the other expense already holds is not uploaded again; '
        'with every one there, Move is the delete alone', () async {
      // The mailbox case: matched by the same file, so the older expense
      // already has it.
      await saved(
        'old',
        createdAt: 1700000000,
        documents: const [
          DocumentApi(id: 'd0', name: 'Invoice_88412.pdf', size: 4200),
        ],
      );
      await saved(
        'new',
        createdAt: 1700500000,
        documents: const [
          DocumentApi(id: 'd1', name: 'Invoice_88412.pdf', size: 4200),
          DocumentApi(id: 'd2', name: 'notes.pdf', size: 10),
          DocumentApi(id: 'd3', name: 'E-Mail.html', size: 9),
        ],
      );
      final asked = <String>[];
      Future<Uint8List> download(String id) async {
        asked.add(id);
        return Uint8List.fromList([1]);
      }

      final files = await repo.moveReceiptsAndDelete(
        companyId: co,
        from: (await all(['new'])).single,
        toId: 'old',
        download: download,
      );
      expect(asked, ['d2']);
      expect([for (final f in files) f.fileName], ['notes.pdf']);

      await db.delete(db.outbox).go();
      asked.clear();
      await saved(
        'new2',
        createdAt: 1700600000,
        documents: const [
          DocumentApi(id: 'd4', name: 'Invoice_88412.pdf', size: 4200),
        ],
      );
      final none = await repo.moveReceiptsAndDelete(
        companyId: co,
        from: (await all(['new2'])).single,
        toId: 'old',
        download: download,
      );
      expect(none, isEmpty);
      expect(asked, isEmpty, reason: 'nothing to fetch');
      final rows = await db.select(db.outbox).get();
      expect(
        [for (final r in rows) '${r.mutationKind} ${r.entityId}'],
        ['delete new2'],
      );
      expect(rows.single.batchId, isNull, reason: 'it waits on nothing');
    });

    test(
      'a match no longer on the device, or deleted, queues nothing',
      () async {
        await saved(
          'new',
          createdAt: 1700500000,
          documents: const [DocumentApi(id: 'd1', name: 'a.pdf', size: 5)],
        );
        final from = (await all(['new'])).single;
        Future<Uint8List> download(String _) async => Uint8List.fromList([1]);
        await expectLater(
          repo.moveReceiptsAndDelete(
            companyId: co,
            from: from,
            toId: 'gone',
            download: download,
          ),
          throwsA(isA<DuplicateGoneException>()),
        );
        await saved('old', createdAt: 1700000000);
        await repo.delete(companyId: co, id: 'old');
        await db.delete(db.outbox).go();
        await expectLater(
          repo.moveReceiptsAndDelete(
            companyId: co,
            from: from,
            toId: 'old',
            download: download,
          ),
          throwsA(isA<DuplicateGoneException>()),
        );
        expect(await db.select(db.outbox).get(), isEmpty);
        expect((await all(['new'])).single.isDeleted, isFalse);
      },
    );

    test('an expense a queued bank link names, or one linked since, is '
        'kept: Move queues nothing', () async {
      await saved('old', createdAt: 1700000000);
      await saved(
        'new',
        createdAt: 1700500000,
        documents: const [DocumentApi(id: 'd1', name: 'a.pdf', size: 5)],
      );
      final from = (await all(['new'])).single;
      var fetched = 0;
      Future<Uint8List> download(String _) async {
        fetched++;
        return Uint8List.fromList([1]);
      }

      final link = await db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: co,
          entityType: 'bank_transaction',
          entityId: 'tx_1',
          mutationKind: 'link_to_expense',
          payload: '{"transactions":[{"id":"tx_1","expense_id":"new"}]}',
          idempotencyKey: 'k1',
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      );
      await expectLater(
        repo.moveReceiptsAndDelete(
          companyId: co,
          from: from,
          toId: 'old',
          download: download,
        ),
        throwsA(isA<ExpenseLinkedException>()),
      );
      expect(fetched, 0, reason: 'checked before the downloads');
      expect([for (final r in await db.select(db.outbox).get()) r.id], [link]);

      // The link landed: the device's copy now names the transaction.
      await db.delete(db.outbox).go();
      await repo.applyRefreshDelta(
        companyId: co,
        bundle: const [
          ExpenseApi(
            id: 'new',
            number: 'new',
            vendorId: 'v1',
            amount: '14.23',
            date: '2026-12-12',
            transactionId: 'tx_1',
            documents: [DocumentApi(id: 'd1', name: 'a.pdf', size: 5)],
            updatedAt: 1700000100,
          ),
        ],
      );
      await expectLater(
        repo.moveReceiptsAndDelete(
          companyId: co,
          from: from,
          toId: 'old',
          download: download,
        ),
        throwsA(isA<ExpenseLinkedException>()),
      );
      expect(await db.select(db.outbox).get(), isEmpty);
      expect((await all(['new'])).single.isDeleted, isFalse);
    });

    test('a failed download queues nothing', () async {
      await saved('old', createdAt: 1700000000);
      await saved(
        'new',
        createdAt: 1700500000,
        documents: const [DocumentApi(id: 'd1', name: 'a.pdf', type: 'pdf')],
      );
      await expectLater(
        repo.moveReceiptsAndDelete(
          companyId: co,
          from: (await all(['new'])).single,
          toId: 'old',
          download: (_) async => Uint8List(0),
        ),
        throwsA(isA<EmptyDocumentException>()),
      );
      expect(await db.select(db.outbox).get(), isEmpty);
    });
  });

  group('a vendor\'s and a client\'s expense history', () {
    const co = 'co';
    late AppDatabase db;
    late ExpenseRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
    });
    tearDown(() => db.close());

    Future<void> expense(
      String categoryId,
      String date, {
      String vendorId = 'v1',
    }) => repo.create(
      companyId: co,
      draft: Expense.fromApi(
        ExpenseApi(
          id: 'tmp_$categoryId$date$vendorId',
          vendorId: vendorId,
          categoryId: categoryId,
          date: date,
        ),
      ),
    );

    String daysAgo(int n) => Date.today().addDays(-n).toIso();

    Future<List<String>> history(String vendorId) async => [
      for (final e in await repo.expenseHistoryForVendor(
        companyId: co,
        vendorId: vendorId,
      ))
        e.categoryId,
    ];

    test('a vendor\'s history is theirs, newest first, whatever order they '
        'were entered in', () async {
      await expense('fuel', daysAgo(10));
      await expense('food', daysAgo(11));
      await expense('rent', daysAgo(5), vendorId: 'v2');
      await expense('old', daysAgo(400));
      expect(await history('v1'), ['fuel', 'food']);
      expect(await history('v2'), ['rent']);
    });

    test('the vendor\'s last category is over all time, so a yearly vendor '
        'still has one; one no longer in use is passed over', () async {
      Future<void> category(String id, {int? archivedAt}) => db
          .into(db.expenseCategories)
          .insert(
            ExpenseCategoriesCompanion.insert(
              id: id,
              companyId: co,
              updatedAt: 1,
              createdAt: const Value(1),
              payload: '{}',
              archivedAt: Value(archivedAt),
            ),
          );
      await category('fuel');
      await category('gone', archivedAt: 5);
      await expense('fuel', daysAgo(400));
      await expense('gone', daysAgo(390));
      await expense('', daysAgo(380));
      expect(await history('v1'), isEmpty);
      expect(
        await repo.lastCategoryForVendor(companyId: co, vendorId: 'v1'),
        'fuel',
      );
      expect(
        await repo.lastCategoryForVendor(companyId: co, vendorId: 'v2'),
        isNull,
      );
    });

    test('a vendor picked again while its fetch is out waits for that '
        'fetch: A, then B, then A again, and A\'s history lands', () async {
      final api = _HeldExpensesApi({
        'v1': [
          ExpenseApi(
            id: 'e1',
            vendorId: 'v1',
            categoryId: 'fuel',
            date: daysAgo(3),
            updatedAt: 1,
          ),
        ],
      });
      final held = ExpenseRepository(db: db, api: api);
      Future<List<Expense>?> fetched(String vendorId) => held
          .fetchedExpenseHistoryForVendor(companyId: co, vendorId: vendorId);
      final first = fetched('v1');
      final other = fetched('v2');
      await pumpEventQueue();
      final again = fetched('v1');
      await pumpEventQueue();
      api.release();
      expect([for (final e in (await again)!) e.categoryId], ['fuel']);
      expect([for (final e in (await first)!) e.categoryId], ['fuel']);
      expect(await other, isEmpty);
      // One fetch per vendor, however often it is picked.
      expect(api.calls.where((f) => f['vendor_id'] == 'v1'), hasLength(1));
    });

    test('the device answers at once, without asking the server, even when '
        'it holds none of the vendor\'s expenses', () async {
      final api = _HeldExpensesApi(const {});
      final held = ExpenseRepository(db: db, api: api);
      var answered = false;
      unawaited(
        held
            .expenseHistoryForVendor(companyId: co, vendorId: 'v1')
            .then((_) => answered = true),
      );
      await pumpEventQueue();
      expect(answered, isTrue, reason: 'never waits on the network');
      expect(api.calls, isEmpty);
    });

    test('a client\'s newest page is fetched once per session even when the '
        'device holds some of their expenses, in the states the device '
        'counts, and read again', () async {
      ExpenseApi row(int i, {required bool billed}) => ExpenseApi(
        id: 'e$i',
        clientId: 'c1',
        date: daysAgo(i),
        shouldBeInvoiced: billed,
        updatedAt: 1,
      );
      // The device holds the newest 3, all billed.
      await repo.applyRefreshDelta(
        companyId: co,
        bundle: [for (var i = 1; i <= 3; i++) row(i, billed: true)],
      );
      final api = _HeldExpensesApi({
        'c1': [for (var i = 1; i <= 40; i++) row(i, billed: i <= 3)],
      })..release();
      final held = ExpenseRepository(db: db, api: api);
      expect(
        await held.expenseHistoryForClient(companyId: co, clientId: 'c1'),
        hasLength(3),
      );
      final fetched = await held.fetchedExpenseHistoryForClient(
        companyId: co,
        clientId: 'c1',
      );
      expect(fetched, hasLength(40));
      expect(fetched!.where((e) => !e.shouldBeInvoiced), hasLength(37));
      expect(api.calls, hasLength(1));
      expect(api.calls.single['client_id'], 'c1');
      // The device read counts archived expenses too; so does the fetch.
      expect(api.calls.single['status'], 'active,archived');
      await held.fetchedExpenseHistoryForClient(companyId: co, clientId: 'c1');
      expect(api.calls, hasLength(1), reason: 'once per session');
    });

    test('a wipe forgets the fetches: signed out and back in, the same run '
        'asks again', () async {
      final api = _HeldExpensesApi(const {})..release();
      final held = ExpenseRepository(db: db, api: api);
      Future<void> fetch() =>
          held.fetchedExpenseHistoryForVendor(companyId: co, vendorId: 'v1');
      await fetch();
      await fetch();
      expect(api.calls, hasLength(1));
      await db.wipe();
      await fetch();
      expect(api.calls, hasLength(2));
    });

    test('a vendor or client not yet on the server (tmp_) is read from the '
        'device and never fetched', () async {
      await repo.create(
        companyId: co,
        draft: Expense.fromApi(
          ExpenseApi(
            id: 'tmp_e1',
            vendorId: 'tmp_v',
            clientId: 'tmp_c',
            categoryId: 'fuel',
            date: daysAgo(2),
          ),
        ),
      );
      final api = _HeldExpensesApi(const {})..release();
      final held = ExpenseRepository(db: db, api: api);
      expect(
        await held.expenseHistoryForClient(companyId: co, clientId: 'tmp_c'),
        hasLength(1),
      );
      expect(await history('tmp_v'), ['fuel']);
      expect(
        await held.fetchedExpenseHistoryForClient(
          companyId: co,
          clientId: 'tmp_c',
        ),
        isNull,
      );
      expect(
        await held.fetchedExpenseHistoryForVendor(
          companyId: co,
          vendorId: 'tmp_v',
        ),
        isNull,
      );
      expect(api.calls, isEmpty);
    });

    test('recent expenses for a vendor and a client: a year back from today, '
        'newest first, mapped to the domain model', () async {
      Future<void> put(String id, String date) => repo.create(
        companyId: co,
        draft: Expense.fromApi(
          ExpenseApi(
            id: 'tmp_$id',
            vendorId: 'v1',
            clientId: 'c1',
            categoryId: 'fuel',
            date: date,
            shouldBeInvoiced: true,
          ),
        ),
      );
      await put('old', '2025-12-13');
      await put('a', '2026-01-10');
      await put('b', '2026-09-01');
      const today = Date(2026, 12, 14);
      final vendor = await repo.recentExpensesForVendor(
        companyId: co,
        vendorId: 'v1',
        today: today,
      );
      expect(
        [for (final e in vendor) e.date?.toIso()],
        ['2026-09-01', '2026-01-10'],
      );
      expect(vendor.first.categoryId, 'fuel');
      final client = await repo.recentExpensesForClient(
        companyId: co,
        clientId: 'c1',
        today: today,
      );
      expect(
        [for (final e in client) e.date?.toIso()],
        ['2026-09-01', '2026-01-10'],
      );
      expect(client.every((e) => e.shouldBeInvoiced), isTrue);
    });

    test('is empty with none, or with no vendor or client; a failed fetch is '
        'quiet', () async {
      expect(await history('v1'), isEmpty);
      expect(await history(''), isEmpty);
      expect(await history('tmp_x'), isEmpty);
      expect(
        await repo.expenseHistoryForClient(companyId: co, clientId: 'c1'),
        isEmpty,
      );
      // _FakeExpensesApi throws on list: offline, say.
      expect(
        await repo.fetchedExpenseHistoryForClient(
          companyId: co,
          clientId: 'c1',
        ),
        isNull,
      );
    });
  });
}

/// Answers a vendor's or client's page once [release] is called: a fetch
/// still out.
class _HeldExpensesApi implements ExpensesApi {
  _HeldExpensesApi(this.byParent);
  final Map<String, List<ExpenseApi>> byParent;
  final calls = <Map<String, String>>[];
  final _gate = Completer<void>();
  void release() => _gate.complete();

  @override
  Future<({ExpenseListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    calls.add(Map.of(filters));
    await _gate.future;
    final rows =
        byParent[filters['vendor_id'] ?? filters['client_id']] ??
        const <ExpenseApi>[];
    return (
      data: ExpenseListApi(data: rows),
      cursorUpdatedAt: rows.isNotEmpty ? rows.last.updatedAt : null,
      cursorId: rows.isNotEmpty ? rows.last.id : null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeExpensesApi implements ExpensesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _SecondUploadFails extends ExpenseRepository {
  _SecondUploadFails({required super.db, required super.api});

  var _uploads = 0;

  @override
  Future<void> uploadDocument({
    required String companyId,
    required String entityId,
    required UploadSource source,
    String? batchId,
    Duration? notBefore,
  }) {
    if (++_uploads == 2) throw StateError('disk full');
    return super.uploadDocument(
      companyId: companyId,
      entityId: entityId,
      source: source,
      batchId: batchId,
      notBefore: notBefore,
    );
  }
}
