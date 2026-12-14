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
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';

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
      expect(rows.last.requiresPassword, isTrue);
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

  group('the category of the last expense with a vendor', () {
    const co = 'co';
    late AppDatabase db;
    late ExpenseRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
    });
    tearDown(() => db.close());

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

    Future<String?> last(String vendorId) =>
        repo.lastCategoryForVendor(companyId: co, vendorId: vendorId);

    test('is the newest one, whatever order they were entered in', () async {
      await category('fuel');
      await category('food');
      await expense('fuel', '2026-03-02');
      await expense('food', '2026-03-01');
      await expense('food', '2026-03-05', vendorId: 'v2');
      expect(await last('v1'), 'fuel');
      expect(await last('v2'), 'food');
    });

    test(
      'passes over an expense with no category, or an archived one',
      () async {
        await category('fuel');
        await category('old', archivedAt: 5);
        await expense('fuel', '2026-03-01');
        await expense('old', '2026-03-02');
        await expense('', '2026-03-03');
        expect(await last('v1'), 'fuel');
      },
    );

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

    test(
      'is null with none, or with no vendor; a failed fetch is quiet',
      () async {
        expect(await last('v1'), isNull);
        expect(await last(''), isNull);
        expect(await last('tmp_x'), isNull);
      },
    );
  });
}

class _FakeExpensesApi implements ExpensesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
