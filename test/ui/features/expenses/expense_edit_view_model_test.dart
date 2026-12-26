import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/expenses/expense_defaults.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';

/// First dedicated coverage for `ExpenseEditViewModel` — expenses were one of
/// three feature areas with no `test/ui/features/<name>/` directory, and the VM
/// appeared only incidentally in the shared locale-parse sweep.
///
/// The interesting logic is the **three-way currency conversion** between
/// `amount`, `exchangeRate` and `foreignAmount` (React `AdditionalInfo`
/// parity): editing the amount or the rate recomputes the foreign amount, but
/// editing the foreign amount back-computes the rate instead. Getting the
/// direction wrong silently books an expense at the wrong converted value.
///
/// Comma-decimal parsing is threaded through `useCommaAsDecimalPlace` per the
/// project-wide convention.
class _FakeExpensesApi implements ExpensesApi {
  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// A real engine whose `awaitRow` answers from [outcomes] instead of draining
/// — the rejected Save a form meets on screen.
class _ScriptedSync extends SyncRepository {
  _ScriptedSync(AppDatabase db, this.outcomes)
    : super(db: db, registry: EntityRegistry(const {}));

  final List<SyncRowOutcome> outcomes;

  @override
  Future<SyncRowResult> awaitRow({
    required int rowId,
    required String companyId,
    Duration timeout = const Duration(seconds: 30),
    Duration pollInterval = const Duration(milliseconds: 200),
    bool callerWillDisplayFailure = true,
  }) async => SyncRowResult(
    outcome: outcomes.removeAt(0),
    statusCode: 422,
    message: 'Rejected',
  );
}

/// Holds the awaited row until [release] — a save still out — then answers
/// with [result].
class _HeldSync extends SyncRepository {
  _HeldSync(AppDatabase db, this.result)
    : super(db: db, registry: EntityRegistry(const {}));

  final SyncRowResult Function(int rowId) result;
  final entered = Completer<void>();
  final _gate = Completer<void>();
  void release() => _gate.complete();

  @override
  Future<SyncRowResult> awaitRow({
    required int rowId,
    required String companyId,
    Duration timeout = const Duration(seconds: 30),
    Duration pollInterval = const Duration(milliseconds: 200),
    bool callerWillDisplayFailure = true,
  }) async {
    if (!entered.isCompleted) entered.complete();
    await _gate.future;
    return result(rowId);
  }
}

void main() {
  late AppDatabase db;
  late ExpenseRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = ExpenseRepository(db: db, api: _FakeExpensesApi());
  });
  tearDown(() async => db.close());

  ExpenseEditViewModel createVm({bool commaDecimal = false}) =>
      ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        useCommaAsDecimalPlace: commaDecimal,
      );

  ExpenseEditViewModel editVm(Expense existing) =>
      ExpenseEditViewModel(repo: repo, companyId: 'co', existing: existing);

  Future<int> pendingOutboxCount() async {
    final rows = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 60);
    return rows.length;
  }

  group('smarter defaults: the vendor\'s history fills in the category', () {
    late Map<String, Completer<List<Expense>>> vendors;
    late Map<String, Completer<List<Expense>>> clients;
    // The server's newest page, read again (null: nothing fetched).
    late Map<String, Completer<List<Expense>?>> fetchedVendors;
    late Map<String, Completer<List<Expense>?>> fetchedClients;
    var seq = 0;
    setUp(() {
      vendors = {};
      clients = {};
      fetchedVendors = {};
      fetchedClients = {};
    });

    /// Newest first, as the repository reads them.
    List<Expense> history(List<String> categories, {String vendorId = 'v1'}) =>
        [
          for (final c in categories)
            emptyExpense().copyWith(
              id: 'h${seq++}',
              vendorId: vendorId,
              categoryId: c,
            ),
        ];

    ExpenseHistoryLookup lookup({List<TransactionRule> rules = const []}) =>
        ExpenseHistoryLookup(
          vendorExpenses: (id) =>
              (vendors[id] ??= Completer<List<Expense>>()).future,
          clientExpenses: (id) =>
              (clients[id] ??= Completer<List<Expense>>()).future,
          fetchedVendorExpenses: (id) =>
              (fetchedVendors[id] ??= Completer<List<Expense>?>()).future,
          fetchedClientExpenses: (id) =>
              (fetchedClients[id] ??= Completer<List<Expense>?>()).future,
          lastVendorCategory: (id) async => {'v9': 'gifts'}[id],
          rules: () async => rules,
          vendorName: (id) async => {'v1': 'Uber', 'v2': 'Lyft'}[id] ?? '',
          clientName: (id) async => {'c1': 'Acme'}[id] ?? '',
        );

    ExpenseEditViewModel vendorVm({
      Expense? cloneFrom,
      Expense? existing,
      List<TransactionRule> rules = const [],
    }) {
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        cloneFrom: cloneFrom,
        existing: existing,
        history: lookup(rules: rules),
      );
      addTearDown(vm.dispose);
      return vm;
    }

    Future<void> answer(String vendorId, List<Expense> expenses) async {
      (vendors[vendorId] ??= Completer<List<Expense>>()).complete(expenses);
      await Future<void>.delayed(Duration.zero);
    }

    test('the most used category over the past year, labelled with its '
        'evidence', () async {
      final vm = vendorVm()..setVendorId('v1');
      await answer(
        'v1',
        history(['food', 'travel', 'travel', '', 'travel', 'travel']),
      );
      expect(vm.draft.categoryId, 'travel');
      expect(vm.categoryPrediction?.kind, CategoryPredictionKind.mostUsed);
      expect(
        vm.valueSources[ExpenseSourcedField.category],
        const SourcedValue(
          ExpenseValueSource.history,
          history: HistoryEvidence(
            kind: HistoryEvidenceKind.mostUsed,
            name: 'Uber',
            count: 4,
            outOf: 6,
          ),
        ),
      );
    });

    test('no clear favourite: the last one, as before', () async {
      final vm = vendorVm()..setVendorId('v1');
      await answer('v1', history(['food', 'travel', 'office']));
      expect(vm.draft.categoryId, 'food');
      expect(
        vm.valueSources[ExpenseSourcedField.category],
        const SourcedValue(
          ExpenseValueSource.history,
          history: HistoryEvidence(
            kind: HistoryEvidenceKind.lastUsed,
            name: 'Uber',
          ),
        ),
      );
    });

    test(
      'no history: a bank rule matching the vendor\'s name, From rule',
      () async {
        final rule = TransactionRule(
          id: 'r1',
          name: 'Ride share',
          appliesTo: kTransactionRuleAppliesDebit,
          matchesOnAll: false,
          autoConvert: false,
          vendorId: '',
          categoryId: 'travel',
          rules: const [
            RuleCriterion(
              searchKey: kRuleSearchKeyDescription,
              operator: kRuleOperatorContains,
              value: 'UBER',
            ),
          ],
          isDeleted: false,
          updatedAt: DateTime.utc(2026),
          createdAt: DateTime.utc(2026),
          archivedAt: null,
        );
        final vm = vendorVm(rules: [rule])..setVendorId('v1');
        await answer('v1', const []);
        expect(vm.draft.categoryId, 'travel');
        expect(
          vm.valueSources[ExpenseSourcedField.category],
          const SourcedValue(ExpenseValueSource.rule, ruleName: 'Ride share'),
        );
      },
    );

    test('a vendor used once a year: nothing in the past year, so its last '
        'category over all time, From history', () async {
      final vm = vendorVm()..setVendorId('v9');
      await answer('v9', const []);
      expect(vm.draft.categoryId, 'gifts');
      expect(
        vm.valueSources[ExpenseSourcedField.category]?.history?.kind,
        HistoryEvidenceKind.lastUsed,
      );
    });

    test(
      'a restored unsaved draft is the user\'s: no history label on its '
      'category or Should be invoiced, and nothing predicts over them',
      () async {
        final vm = vendorVm()
          ..setVendorId('v1')
          ..setClientId('c1');
        await answer('v1', history(['travel', 'travel']));
        (clients['c1'] ??= Completer<List<Expense>>()).complete([
          for (var i = 0; i < 4; i++)
            emptyExpense().copyWith(
              id: 'r$i',
              clientId: 'c1',
              shouldBeInvoiced: true,
            ),
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(vm.valueSources, hasLength(2));

        vm.restoreUnsavedDraft(vm.draft);
        expect(vm.valueSources, isEmpty);

        // A later pick of the same client or vendor labels nothing either.
        vm
          ..setClientId('c1')
          ..setVendorId('v1');
        await Future<void>.delayed(Duration.zero);
        expect(vm.valueSources, isEmpty);
        expect(vm.draft.categoryId, 'travel');
        expect(vm.draft.shouldBeInvoiced, isTrue);
      },
    );

    test('never over one the user picked; a pick takes the label away for '
        'good', () async {
      final vm = vendorVm()
        ..setCategoryId('mine')
        ..setVendorId('v1');
      await answer('v1', history(['travel', 'travel']));
      expect(vm.draft.categoryId, 'mine');
      expect(vm.valueSources[ExpenseSourcedField.category], isNull);

      // The one filled in, picked by hand, is the user's too.
      final other = vendorVm()..setVendorId('v1');
      await Future<void>.delayed(Duration.zero);
      expect(other.draft.categoryId, 'travel');
      other
        ..setCategoryId('travel')
        ..setVendorId('v2');
      await answer('v2', history(['food', 'food'], vendorId: 'v2'));
      expect(other.draft.categoryId, 'travel');
      expect(other.isCategoryFromVendor, isFalse);
      expect(other.valueSources[ExpenseSourcedField.category], isNull);
    });

    test('another vendor re-predicts while the category is still the '
        'predicted one, and clears it with no history', () async {
      final vm = vendorVm()..setVendorId('v1');
      await answer('v1', history(['travel', 'travel']));
      expect(vm.draft.categoryId, 'travel');

      vm.setVendorId('v2');
      // While v2 is asked, v1's evidence is no label for v2.
      expect(vm.valueSources[ExpenseSourcedField.category], isNull);
      await answer('v2', history(['food', 'food', 'food'], vendorId: 'v2'));
      expect(vm.draft.categoryId, 'food');
      expect(
        vm.valueSources[ExpenseSourcedField.category]?.history?.name,
        'Lyft',
      );

      vm.setVendorId('v3');
      await answer('v3', const []);
      expect(vm.draft.categoryId, isEmpty);
      expect(vm.valueSources[ExpenseSourcedField.category], isNull);
    });

    test(
      'a late answer about another vendor, or after a pick, is dropped',
      () async {
        final vm = vendorVm()
          ..setVendorId('v1')
          ..setVendorId('v2');
        await answer('v2', history(['food'], vendorId: 'v2'));
        await answer('v1', history(['travel', 'travel']));
        expect(vm.draft.categoryId, 'food');
        expect(
          vm.valueSources[ExpenseSourcedField.category]?.history?.name,
          'Lyft',
        );

        final cleared = vendorVm()
          ..setVendorId('v3')
          ..setCategoryId('');
        await answer('v3', history(['rent'], vendorId: 'v3'));
        expect(cleared.draft.categoryId, isEmpty);
      },
    );

    test('a saved expense never reads the history; a clone keeps its '
        'category', () async {
      final saved = Expense.fromApi(const ExpenseApi(id: 'e1', updatedAt: 1));
      final edit = vendorVm(existing: saved)
        ..setVendorId('v1')
        ..setClientId('c1');
      expect(vendors, isEmpty, reason: 'nothing read for a saved expense');
      expect(clients, isEmpty);
      final clone = vendorVm(
        cloneFrom: saved.copyWith(id: '', categoryId: 'rent'),
      )..setVendorId('v1');
      await answer('v1', history(['travel', 'travel']));
      expect(edit.draft.categoryId, isEmpty);
      expect(clone.draft.categoryId, 'rent');
    });

    Future<void> fetchedVendor(String id, List<Expense>? expenses) async {
      (fetchedVendors[id] ??= Completer<List<Expense>?>()).complete(expenses);
      await Future<void>.delayed(Duration.zero);
    }

    test('the device\'s answer shows at once; the server\'s page then '
        'replaces it while the category is still the predicted one', () async {
      final vm = vendorVm()..setVendorId('v1');
      await answer('v1', history(['travel', 'travel']));
      // Before the fetch lands.
      expect(fetchedVendors['v1']?.isCompleted, isFalse);
      expect(vm.draft.categoryId, 'travel');
      expect(vm.valueSources[ExpenseSourcedField.category]?.history?.count, 2);
      await fetchedVendor('v1', [
        ...history(['travel', 'travel']),
        ...history(['food', 'food', 'food', 'food', 'food']),
      ]);
      expect(vm.draft.categoryId, 'food');
      expect(
        vm.valueSources[ExpenseSourcedField.category]?.history,
        const HistoryEvidence(
          kind: HistoryEvidenceKind.mostUsed,
          name: 'Uber',
          count: 5,
          outOf: 7,
        ),
      );
    });

    test('a category picked before the server\'s page lands is kept; a '
        'failed fetch leaves the device\'s answer', () async {
      final picked = vendorVm()..setVendorId('v1');
      await answer('v1', history(['travel', 'travel']));
      picked.setCategoryId('rent');
      await fetchedVendor('v1', history(['food', 'food', 'food']));
      expect(picked.draft.categoryId, 'rent');

      vendors.clear();
      fetchedVendors.clear();
      final offline = vendorVm()..setVendorId('v1');
      await answer('v1', history(['travel', 'travel']));
      await fetchedVendor('v1', null);
      expect(offline.draft.categoryId, 'travel');
      expect(offline.categoryPrediction?.kind, CategoryPredictionKind.mostUsed);
    });

    group('Should be invoiced from the client\'s history', () {
      List<Expense> billed(int yes, int no, {String clientId = 'c1'}) => [
        for (var i = 0; i < yes + no; i++)
          emptyExpense().copyWith(
            id: 'b${seq++}',
            clientId: clientId,
            shouldBeInvoiced: i < yes,
          ),
      ];

      Future<void> clientAnswers(String id, List<Expense> expenses) async {
        (clients[id] ??= Completer<List<Expense>>()).complete(expenses);
        await Future<void>.delayed(Duration.zero);
      }

      Future<void> fetchedClient(String id, List<Expense>? expenses) async {
        (fetchedClients[id] ??= Completer<List<Expense>?>()).complete(expenses);
        await Future<void>.delayed(Duration.zero);
      }

      test('the device\'s newest 3 say billed, the server\'s 40 say not: '
          'the switch and its label follow the server', () async {
        final vm = vendorVm()..setClientId('c1');
        final device = billed(3, 0);
        await clientAnswers('c1', device);
        // The device's answer, before the fetch lands.
        expect(fetchedClients['c1']?.isCompleted, isFalse);
        expect(vm.draft.shouldBeInvoiced, isTrue);
        expect(
          vm.valueSources[ExpenseSourcedField.shouldBeInvoiced]?.history,
          const HistoryEvidence(
            kind: HistoryEvidenceKind.billed,
            name: 'Acme',
            count: 3,
            outOf: 3,
          ),
        );
        await fetchedClient('c1', [...device, ...billed(0, 37)]);
        expect(vm.draft.shouldBeInvoiced, isFalse);
        expect(
          vm.valueSources[ExpenseSourcedField.shouldBeInvoiced]?.history,
          const HistoryEvidence(
            kind: HistoryEvidenceKind.notBilled,
            name: 'Acme',
            count: 37,
            outOf: 40,
          ),
        );
      });

      test('a server page with no clear majority clears the device\'s '
          'prediction', () async {
        final vm = vendorVm()..setClientId('c1');
        final device = billed(3, 0);
        await clientAnswers('c1', device);
        expect(vm.draft.shouldBeInvoiced, isTrue);
        await fetchedClient('c1', [...device, ...billed(2, 5)]);
        expect(vm.draft.shouldBeInvoiced, isFalse);
        expect(vm.billablePrediction, isNull);
        expect(vm.valueSources[ExpenseSourcedField.shouldBeInvoiced], isNull);
      });

      test('a switch the user flipped before the server\'s page lands stays '
          'theirs', () async {
        final vm = vendorVm()..setClientId('c1');
        final device = billed(3, 0);
        await clientAnswers('c1', device);
        expect(vm.draft.shouldBeInvoiced, isTrue);
        vm
          ..setShouldBeInvoiced(false)
          ..setShouldBeInvoiced(true);
        await fetchedClient('c1', [...device, ...billed(0, 37)]);
        expect(vm.draft.shouldBeInvoiced, isTrue);
      });

      test('3 in 4 agreeing turn it on, labelled with the evidence', () async {
        final vm = vendorVm()..setClientId('c1');
        await clientAnswers('c1', billed(3, 1));
        expect(vm.draft.shouldBeInvoiced, isTrue);
        expect(
          vm.valueSources[ExpenseSourcedField.shouldBeInvoiced],
          const SourcedValue(
            ExpenseValueSource.history,
            history: HistoryEvidence(
              kind: HistoryEvidenceKind.billed,
              name: 'Acme',
              count: 3,
              outOf: 4,
            ),
          ),
        );
      });

      test('a client whose expenses are mostly not billed turns it off, over '
          'the company default', () async {
        final vm = vendorVm()
          ..seedCompanyDefaults(Company(markExpensesInvoiceable: true));
        expect(vm.draft.shouldBeInvoiced, isTrue);
        vm.setClientId('c1');
        await clientAnswers('c1', billed(1, 9));
        expect(vm.draft.shouldBeInvoiced, isFalse);
        expect(
          vm.valueSources[ExpenseSourcedField.shouldBeInvoiced]?.history?.kind,
          HistoryEvidenceKind.notBilled,
        );

        // A client with no clear history puts the company default back.
        vm.setClientId('c2');
        await clientAnswers('c2', billed(2, 0, clientId: 'c2'));
        expect(vm.draft.shouldBeInvoiced, isTrue);
        expect(vm.valueSources[ExpenseSourcedField.shouldBeInvoiced], isNull);
      });

      test(
        'a client with no history while a save is out leaves the '
        'prediction standing, so a later one still puts the default back',
        () async {
          final sync = _HeldSync(
            db,
            (_) => const SyncRowResult(
              outcome: SyncRowOutcome.validationFailed,
              statusCode: 422,
              message: 'Rejected',
            ),
          );
          final vm = ExpenseEditViewModel(
            repo: repo,
            companyId: 'co',
            history: lookup(),
            sync: sync,
            connectivity: ConnectivityWatcher.fixed(online: true),
          )..seedCompanyDefaults(Company(markExpensesInvoiceable: true));
          addTearDown(vm.dispose);
          vm.setClientId('c1');
          await clientAnswers('c1', billed(1, 9));
          expect(vm.draft.shouldBeInvoiced, isFalse);

          // Mid-save the switch can't move: it still holds the prediction.
          final saving = vm.save();
          await sync.entered.future;
          vm.setClientId('c2');
          await clientAnswers('c2', billed(2, 0, clientId: 'c2'));
          expect(vm.draft.shouldBeInvoiced, isFalse);
          sync.release();
          expect(await saving, isNull);

          vm.setClientId('c3');
          await clientAnswers('c3', const []);
          expect(vm.draft.shouldBeInvoiced, isTrue);
          expect(vm.valueSources[ExpenseSourcedField.shouldBeInvoiced], isNull);
        },
      );

      test('below the threshold nothing moves: under 3 expenses, or under 3 '
          'in 4 agreeing', () async {
        final few = vendorVm()..setClientId('c1');
        await clientAnswers('c1', billed(2, 0));
        expect(few.draft.shouldBeInvoiced, isFalse);
        expect(few.billablePrediction, isNull);

        clients.clear();
        final split = vendorVm()..setClientId('c1');
        await clientAnswers('c1', billed(5, 3));
        expect(split.draft.shouldBeInvoiced, isFalse);
        expect(
          split.valueSources[ExpenseSourcedField.shouldBeInvoiced],
          isNull,
        );
      });

      test('the user\'s own choice wins, then and after', () async {
        final vm = vendorVm()
          ..setShouldBeInvoiced(false)
          ..setClientId('c1');
        await clientAnswers('c1', billed(4, 0));
        expect(vm.draft.shouldBeInvoiced, isFalse);

        clients.clear();
        final later = vendorVm()..setClientId('c1');
        await clientAnswers('c1', billed(4, 0));
        expect(later.draft.shouldBeInvoiced, isTrue);
        later.setShouldBeInvoiced(false);
        later.setClientId('c2');
        await clientAnswers('c2', billed(4, 0, clientId: 'c2'));
        expect(later.draft.shouldBeInvoiced, isFalse);
        expect(
          later.valueSources[ExpenseSourcedField.shouldBeInvoiced],
          isNull,
        );
      });

      test(
        'a late answer about a client the user moved on from is dropped',
        () async {
          final vm = vendorVm()
            ..setClientId('c1')
            ..setClientId('c2');
          await clientAnswers('c2', billed(0, 4, clientId: 'c2'));
          await clientAnswers('c1', billed(4, 0));
          expect(vm.draft.shouldBeInvoiced, isFalse);
          expect(
            vm
                .valueSources[ExpenseSourcedField.shouldBeInvoiced]
                ?.history
                ?.kind,
            HistoryEvidenceKind.notBilled,
          );
        },
      );

      test('a saved expense and a clone keep theirs', () async {
        final saved = Expense.fromApi(
          const ExpenseApi(id: 'e1', updatedAt: 1, shouldBeInvoiced: false),
        );
        final edit = vendorVm(existing: saved)..setClientId('c1');
        final clone = vendorVm(cloneFrom: saved.copyWith(id: ''))
          ..setClientId('c1');
        await clientAnswers('c1', billed(4, 0));
        expect(edit.draft.shouldBeInvoiced, isFalse);
        expect(clone.draft.shouldBeInvoiced, isFalse);
      });

      test('a form opened on a client ("New expense" from it) predicts once '
          'the company defaults are in', () async {
        final vm = vendorVm(
          cloneFrom: emptyExpense().copyWith(clientId: 'c1', vendorId: 'v1'),
        )..seedCompanyDefaults(Company(markExpensesInvoiceable: false));
        await clientAnswers('c1', billed(4, 0));
        await answer('v1', history(['travel', 'travel']));
        expect(vm.draft.shouldBeInvoiced, isTrue);
        expect(vm.draft.categoryId, 'travel');
      });
    });
  });

  group('save', () {
    test('a create enqueues exactly one outbox row', () async {
      final vm = createVm()
        ..setVendorId('v1')
        ..setAmount('50');

      expect(await vm.save(), isNotNull);
      expect(await pendingOutboxCount(), 1);
    });

    test('an edit of an existing expense enqueues an update', () async {
      final existing = Expense.fromApi(
        const ExpenseApi(id: 'e1', vendorId: 'v1', updatedAt: 1700000000),
      );
      final vm = editVm(existing)..setAmount('75');

      expect(await vm.save(), isNotNull);
      expect(await pendingOutboxCount(), 1);
    });
  });

  group('amount parsing', () {
    test('a dot-decimal amount', () {
      final vm = createVm()..setAmount('12.34');

      expect(vm.draft.amount, Decimal.parse('12.34'));
    });

    test('a comma-decimal amount when the locale uses commas', () {
      final vm = createVm(commaDecimal: true)..setAmount('12,34');

      expect(vm.draft.amount, Decimal.parse('12.34'));
    });

    test('unparseable input falls back to zero rather than throwing', () {
      final vm = createVm()..setAmount('not a number');

      expect(vm.draft.amount, Decimal.zero);
    });
  });

  test('mileage sets the amount, converted too, and one line of the notes', () {
    final vm = ExpenseEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    vm
      ..setPublicNotes('Site visit')
      ..setInvoiceCurrencyId('2')
      ..setExchangeRate('2')
      ..applyMileage(amount: Decimal.fromInt(10), note: '20 km × 0.5')
      ..applyMileage(amount: Decimal.fromInt(15), note: '30 km × 0.5');
    expect(vm.draft.amount, Decimal.fromInt(15));
    expect(vm.draft.foreignAmount, Decimal.fromInt(30));
    expect(vm.draft.publicNotes, 'Site visit\n30 km × 0.5');
  });

  group('selectClient (the Client field and Trip to client)', () {
    Currency currency(String id, String rate) => Currency(
      id: id,
      name: id,
      code: id,
      symbol: '',
      precision: 2,
      thousandSeparator: ',',
      decimalSeparator: '.',
      swapCurrencySymbol: false,
      exchangeRate: Decimal.parse(rate),
    );
    final currencies = {'1': currency('1', '1'), '9': currency('9', '1.35')};
    Client client(String currencyId) => Client.fromApi(
      ClientApi.fromJson({
        'id': 'c1',
        'name': 'Acme',
        'currency_id': currencyId,
      }),
    );

    test('seeds the invoice currency and exchange rate from the client', () {
      final vm = createVm()
        ..setCurrencyId('1')
        ..setAmount('100');
      vm.selectClient(client('9'), currencies: currencies);
      expect(vm.draft.clientId, 'c1');
      expect(vm.draft.invoiceCurrencyId, '9');
      expect(vm.draft.exchangeRate, Decimal.parse('1.35'));
      expect(vm.draft.foreignAmount, Decimal.parse('135'));
    });

    test('never over an invoice currency already picked; null clears', () {
      final vm = createVm()
        ..setCurrencyId('1')
        ..setInvoiceCurrencyId('1');
      vm.selectClient(client('9'), currencies: currencies);
      expect(vm.draft.invoiceCurrencyId, '1');
      vm.selectClient(null, currencies: currencies);
      expect(vm.draft.clientId, '');
    });
  });

  group('currency conversion', () {
    test('setting an invoice currency recomputes the foreign amount from the '
        'current rate', () {
      final vm = createVm()
        ..setAmount('100')
        ..setExchangeRate('2')
        ..setInvoiceCurrencyId('2');

      expect(vm.draft.foreignAmount, Decimal.parse('200'));
    });

    test('clearing the invoice currency resets rate to 1 and foreign to 0', () {
      final vm = createVm()
        ..setAmount('100')
        ..setInvoiceCurrencyId('2')
        ..setExchangeRate('2');
      expect(vm.draft.foreignAmount, Decimal.parse('200'));

      vm.setInvoiceCurrencyId('');

      expect(vm.draft.invoiceCurrencyId, isEmpty);
      expect(vm.draft.exchangeRate, Decimal.one);
      expect(vm.draft.foreignAmount, Decimal.zero);
    });

    test('editing the amount keeps the foreign amount in step', () {
      final vm = createVm()
        ..setInvoiceCurrencyId('2')
        ..setExchangeRate('1.5')
        ..setAmount('200');

      expect(vm.draft.foreignAmount, Decimal.parse('300'));
    });

    test(
      'the foreign amount is left alone when no invoice currency is set',
      () {
        // Seed a non-zero foreign amount first, otherwise "left alone" and
        // "recomputed to zero" are indistinguishable — the field's default is
        // already zero.
        final vm = createVm()
          ..setInvoiceCurrencyId('2')
          ..setAmount('50')
          ..setExchangeRate('3');
        expect(vm.draft.foreignAmount, Decimal.parse('150'));

        // Clearing the currency resets it; from there, editing amount/rate
        // must NOT start recomputing again.
        vm.setInvoiceCurrencyId('');
        vm
          ..setExchangeRate('2')
          ..setAmount('100');

        expect(vm.draft.foreignAmount, Decimal.zero);
      },
    );

    test('editing the foreign amount back-computes the rate (the opposite '
        'direction)', () {
      final vm = createVm()
        ..setAmount('100')
        ..setInvoiceCurrencyId('2')
        ..setForeignAmount('250');

      expect(vm.draft.exchangeRate, Decimal.parse('2.5'));
      expect(vm.draft.foreignAmount, Decimal.parse('250'));
    });

    test('a back-computed rate that does not terminate is capped at 10 dp', () {
      final vm = createVm()
        ..setAmount('3')
        ..setInvoiceCurrencyId('2')
        ..setForeignAmount('1');

      expect(vm.draft.exchangeRate, Decimal.parse('0.3333333333'));
    });

    test('a zero amount leaves the rate untouched (no division by zero)', () {
      final vm = createVm()
        ..setExchangeRate('2')
        ..setForeignAmount('50');

      expect(vm.draft.exchangeRate, Decimal.parse('2'));
    });

    test('a zero exchange rate falls back to 1', () {
      // parseDecimal(zeroIsNull: true) → null → the `?? Decimal.one` default,
      // so a cleared rate field can never zero out the conversion.
      final vm = createVm()..setExchangeRate('0');

      expect(vm.draft.exchangeRate, Decimal.one);
    });

    test('comma-decimal rates parse too', () {
      final vm = createVm(commaDecimal: true)
        ..setAmount('100')
        ..setInvoiceCurrencyId('2')
        ..setExchangeRate('1,5');

      expect(vm.draft.exchangeRate, Decimal.parse('1.5'));
      expect(vm.draft.foreignAmount, Decimal.parse('150'));
    });
  });

  group('draftIsNonEmpty drives the discard prompt', () {
    test('a fresh create is empty', () {
      expect(createVm().draftIsNonEmpty(), isFalse);
    });

    test('a non-zero amount marks it dirty', () {
      expect((createVm()..setAmount('1')).draftIsNonEmpty(), isTrue);
    });

    test('a picked vendor marks it dirty', () {
      expect((createVm()..setVendorId('v1')).draftIsNonEmpty(), isTrue);
    });

    test('an amount typed then cleared reads as empty again', () {
      final vm = createVm()..setAmount('10');
      expect(vm.draftIsNonEmpty(), isTrue);

      vm.setAmount('');

      expect(vm.draftIsNonEmpty(), isFalse);
    });

    // The hand-kept field list this replaced had none of these three, so a
    // new expense holding only them left without the Discard prompt.
    test('a typed number, a picked assignee or a changed date marks it '
        'dirty', () {
      expect((createVm()..setNumber('EXP-9')).draftIsNonEmpty(), isTrue);
      expect((createVm()..setAssignedUserId('u1')).draftIsNonEmpty(), isTrue);
      expect(
        (createVm()..setDate(Date(2020, 3, 14))).draftIsNonEmpty(),
        isTrue,
      );
    });

    test('a form opened on a staged draft is dirty from the start', () {
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        cloneFrom: emptyExpense().copyWith(vendorId: 'v1'),
      );
      expect(vm.draftIsNonEmpty(), isTrue);
    });
  });

  test('resetToEmpty clears the draft', () {
    final vm = createVm()
      ..setVendorId('v1')
      ..setAmount('99');

    vm.resetToEmpty();

    expect(vm.draftIsNonEmpty(), isFalse);
    expect(vm.draft.amount, Decimal.zero);
  });

  // A new expense takes the company's Expense Settings (React `Create.tsx`,
  // admin-portal's `ExpenseEntity` constructor). The server applies none of
  // them to a manual create, so without this every one of those toggles was
  // inert.
  group('the company Expense Settings defaults', () {
    const everything = Company(
      expenseInclusiveTaxes: true,
      calculateExpenseTaxByAmount: true,
      markExpensesInvoiceable: true,
      invoiceExpenseDocuments: true,
    );

    test('seed an untouched new expense without dirtying it', () {
      final vm = createVm()..seedCompanyDefaults(everything);
      expect(vm.draft.usesInclusiveTaxes, isTrue);
      expect(vm.draft.calculateTaxByAmount, isTrue);
      expect(vm.draft.shouldBeInvoiced, isTrue);
      expect(vm.draft.invoiceDocuments, isTrue);
      expect(vm.draft.paymentDate, isNull);
      expect(vm.isDirty, isFalse);
    });

    test('never over a switch the user touched', () {
      final vm = createVm()
        ..setUsesInclusiveTaxes(false)
        ..setShouldBeInvoiced(true)
        ..seedCompanyDefaults(const Company(expenseInclusiveTaxes: true));
      expect(vm.draft.usesInclusiveTaxes, isFalse);
      // The company says "not invoiceable"; the user already said yes.
      expect(vm.draft.shouldBeInvoiced, isTrue);
    });

    test('the inclusive mode never once an amount was typed in the other '
        'mode', () {
      final vm = createVm()
        ..setAmount('120')
        ..seedCompanyDefaults(const Company(expenseInclusiveTaxes: true));
      expect(vm.draft.usesInclusiveTaxes, isFalse);
    });

    test('tax-by-amount never once a tax was entered by rate', () {
      final vm = createVm()
        ..setTaxRate1('10')
        ..seedCompanyDefaults(const Company(calculateExpenseTaxByAmount: true));
      expect(vm.draft.calculateTaxByAmount, isFalse);
    });

    test('are a no-op on an existing expense', () {
      final existing = Expense.fromApi(
        const ExpenseApi(id: 'e1', updatedAt: 1700000000),
      );
      final vm = editVm(existing)
        ..seedCompanyDefaults(
          const Company(markExpensesInvoiceable: true, markExpensesPaid: true),
        );
      expect(vm.draft.shouldBeInvoiced, isFalse);
      expect(vm.draft.paymentDate, isNull);
      expect(vm.isDirty, isFalse);
    });

    test('mark paid fills the payment date from the expense date and the '
        'default payment type, still clean', () {
      final vm = createVm()
        ..seedCompanyDefaults(
          const Company(
            markExpensesPaid: true,
            settings: CompanySettings(defaultExpensePaymentTypeId: '4'),
          ),
        );
      expect(vm.draft.paymentDate, vm.draft.date);
      expect(vm.draft.paymentTypeId, '4');
      expect(vm.isDirty, isFalse);
    });

    test("'0' is the server's \"no default payment type\"", () {
      final vm = createVm()
        ..seedCompanyDefaults(
          const Company(
            markExpensesPaid: true,
            settings: CompanySettings(defaultExpensePaymentTypeId: '0'),
          ),
        );
      expect(vm.draft.paymentDate, isNotNull);
      expect(vm.draft.paymentTypeId, isEmpty);
    });

    test('a seeded payment date follows the expense date', () {
      final vm = createVm()
        ..seedCompanyDefaults(const Company(markExpensesPaid: true))
        ..setDate(Date(2026, 9, 1));
      expect(vm.draft.paymentDate, Date(2026, 9, 1));
    });

    test('survive a discard, including the payment date following', () {
      final vm = createVm()
        ..seedCompanyDefaults(
          const Company(expenseInclusiveTaxes: true, markExpensesPaid: true),
        )
        ..setUsesInclusiveTaxes(false)
        ..unmarkPaid()
        ..resetToEmpty();
      expect(vm.draft.usesInclusiveTaxes, isTrue);
      expect(vm.draft.paymentDate, isNotNull);
      expect(vm.isDirty, isFalse);

      vm.setDate(Date(2026, 9, 1));
      expect(vm.draft.paymentDate, Date(2026, 9, 1));
    });
  });

  // A receipt back-dated to last week was paid last week far more often than
  // today, so "Mark paid" takes the expense's date — and keeps following it
  // until the user sets the payment date themselves.
  group('mark paid', () {
    test('takes the expense date, not today', () {
      final vm = createVm()
        ..setDate(Date(2026, 9, 1))
        ..markPaid();
      expect(vm.draft.paymentDate, Date(2026, 9, 1));
    });

    test('falls back to today when the expense has no date', () {
      final vm = createVm()
        ..setDate(null)
        ..markPaid();
      expect(vm.draft.paymentDate, Date.today());
    });

    test('fills the default payment type, never over a picked one', () {
      expect(
        (createVm()..markPaid(defaultPaymentTypeId: '4')).draft.paymentTypeId,
        '4',
      );
      expect(
        (createVm()
              ..setPaymentTypeId('2')
              ..markPaid(defaultPaymentTypeId: '4'))
            .draft
            .paymentTypeId,
        '2',
      );
    });

    test('the payment date follows the expense date until the user edits '
        'it', () {
      final vm = createVm()
        ..markPaid()
        ..setDate(Date(2026, 8, 3));
      expect(vm.draft.paymentDate, Date(2026, 8, 3));

      vm
        ..setPaymentDate(Date(2026, 8, 10))
        ..setDate(Date(2026, 8, 1));
      expect(vm.draft.paymentDate, Date(2026, 8, 10));
    });

    test("an existing expense's stored payment date never follows", () {
      final existing = Expense.fromApi(
        const ExpenseApi(
          id: 'e1',
          date: '2026-08-03',
          paymentDate: '2026-08-03',
          updatedAt: 1700000000,
        ),
      );
      final vm = editVm(existing)..setDate(Date(2026, 8, 1));
      expect(vm.draft.paymentDate, Date(2026, 8, 3));

      // Nor after a discard restores the stored record.
      vm
        ..resetToEmpty()
        ..setDate(Date(2026, 8, 1));
      expect(vm.draft.paymentDate, Date(2026, 8, 3));
    });

    test('unmark clears the whole triple, and a date change after it sets '
        'no payment date', () {
      final vm = createVm()
        ..markPaid(defaultPaymentTypeId: '4')
        ..setTransactionReference('REF-1')
        ..unmarkPaid()
        ..setDate(Date(2026, 8, 1));
      expect(vm.draft.paymentDate, isNull);
      expect(vm.draft.paymentTypeId, isEmpty);
      expect(vm.draft.transactionReference, isEmpty);
    });
  });

  group('documents (invoiceninja/app#173)', () {
    Future<List<OutboxRow>> all() =>
        (db.select(db.outbox)..orderBy([(o) => OrderingTerm.asc(o.id)])).get();

    Future<List<OutboxRow>> uploads() async => [
      for (final r in await all())
        if (r.mutationKind == MutationKind.documentUpload.wireName) r,
    ];

    List<Object?> pathsOf(List<OutboxRow> rows) => [
      for (final r in rows) jsonDecode(r.payload)['local_path'],
    ];

    test('make a new form dirty — leaving asks before dropping them', () {
      final vm = createVm();
      addTearDown(vm.dispose);
      expect(vm.isDirty, isFalse);
      vm.addDocuments([BytesUploadSource(Uint8List(1), 'a.pdf')]);
      expect(vm.isDirty, isTrue);
    });

    test('a create queues one upload per file against its tmp_ id, behind '
        'the create', () async {
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [
          fileUploadSource('/x/a.pdf'),
          fileUploadSource('/x/b.jpg'),
        ],
      )..setVendorId('v1');
      addTearDown(vm.dispose);

      final saved = await vm.save();
      expect(saved!.id, startsWith('tmp_'));

      final queued = await all();
      expect(queued.map((r) => r.mutationKind), [
        MutationKind.create.wireName,
        MutationKind.documentUpload.wireName,
        MutationKind.documentUpload.wireName,
      ]);
      // The outbox holds an upload behind its record's create and rewrites
      // the temp id once the create lands — so all three name the same id.
      expect(queued.map((r) => r.entityId).toSet(), {saved.id});
      expect(pathsOf(queued.skip(1).toList()), ['/x/a.pdf', '/x/b.jpg']);
      expect(vm.documents, isEmpty, reason: 'saved for good');
    });

    test('an existing expense takes none and queues none — its documents '
        'live on the detail screen', () async {
      final existing = Expense.fromApi(
        const ExpenseApi(id: 'e1', vendorId: 'v1', updatedAt: 1700000000),
      );
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        existing: existing,
        initialDocuments: [fileUploadSource('/x/a.pdf')],
      );
      addTearDown(vm.dispose);
      expect(vm.documents, isEmpty);
      vm.addDocuments([fileUploadSource('/x/b.pdf')]);
      expect(vm.documents, isEmpty);

      vm.setAmount('75');
      await vm.save();
      expect((await all()).map((r) => r.mutationKind), [
        MutationKind.update.wireName,
      ]);
    });

    test('Discard, remove and leaving unsaved hand their files back; a save '
        'hands back none', () async {
      final discarded = <String>[];
      Future<void> discard(Iterable<String> paths) async =>
          discarded.addAll(paths);

      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [fileUploadSource('/x/a.pdf')],
        discardFiles: discard,
      );
      vm.resetToEmpty();
      expect(discarded, ['/x/a.pdf']);
      expect(vm.documents, isEmpty);

      final b = fileUploadSource('/x/b.pdf');
      vm.addDocuments([b, fileUploadSource('/x/c.pdf')]);
      vm.removeDocument(b);
      expect(discarded, ['/x/a.pdf', '/x/b.pdf']);

      vm.dispose();
      expect(discarded, ['/x/a.pdf', '/x/b.pdf', '/x/c.pdf']);

      discarded.clear();
      final saving = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [fileUploadSource('/x/d.pdf')],
        discardFiles: discard,
      )..setVendorId('v1');
      await saving.save();
      saving.dispose();
      expect(discarded, isEmpty, reason: 'the outbox owns them now');
    });

    group('an expense for each (invoiceninja/invoiceninja#2505)', () {
      late List<String> discarded;
      ExpenseEditViewModel three({List<UploadSource> later = const []}) =>
          ExpenseEditViewModel(
            repo: repo,
            companyId: 'co',
            initialDocuments: [
              for (final n in ['a', 'b', 'c']) fileUploadSource('/x/$n.pdf'),
            ],
            laterReceipts: later,
            discardFiles: (paths) async => discarded.addAll(paths),
          );
      List<String> names(List<UploadSource> files) => [
        for (final f in files) f.fileName,
      ];
      setUp(() => discarded = []);

      test('keeps one here and sets the rest aside, in order', () {
        final vm = three(later: [fileUploadSource('/x/d.pdf')]);
        addTearDown(vm.dispose);
        expect(vm.canSeparateReceipts, isTrue);
        vm.separateReceipts();
        expect(names(vm.documents), ['a.pdf']);
        expect(names(vm.laterReceipts), ['b.pdf', 'c.pdf', 'd.pdf']);
        expect(vm.canSeparateReceipts, isFalse);
        expect(discarded, isEmpty);
        vm.joinReceipts();
        expect(names(vm.documents), ['a.pdf', 'b.pdf', 'c.pdf', 'd.pdf']);
        expect(vm.laterReceipts, isEmpty);
      });

      test('Save uploads its own; the rest are still unsaved work until the '
          'next form takes them', () async {
        final vm = three()..separateReceipts();
        await vm.save();
        expect(pathsOf(await uploads()), ['/x/a.pdf']);
        expect(vm.isDirty, isTrue);
        expect(names(vm.takeLaterReceipts()), ['b.pdf', 'c.pdf']);
        expect(vm.isDirty, isFalse);
        vm.dispose();
        expect(discarded, isEmpty);
      });

      test('Discard, and leaving, hand the rest back', () {
        final vm = three()
          ..separateReceipts()
          ..resetToEmpty();
        expect(discarded.toSet(), {'/x/a.pdf', '/x/b.pdf', '/x/c.pdf'});
        expect(vm.isDirty, isFalse);
        vm.dispose();
        discarded.clear();
        (three()..separateReceipts()).dispose();
        expect(discarded.toSet(), {'/x/a.pdf', '/x/b.pdf', '/x/c.pdf'});
      });
    });

    test('registers as the share target while open, for its own company, '
        'and only in create mode', () {
      bool Function(List<UploadSource>)? target;
      String? targetCompany;
      var unregistered = 0;
      VoidCallback register(
        String companyId,
        bool Function(List<UploadSource>) attach,
      ) {
        targetCompany = companyId;
        target = attach;
        return () => unregistered++;
      }

      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        registerShareTarget: register,
      );
      expect(targetCompany, 'co');
      expect(target!([fileUploadSource('/x/shared.pdf')]), isTrue);
      expect(vm.documents.map((s) => s.fileName), ['shared.pdf']);
      vm.dispose();
      expect(unregistered, 1);

      target = null;
      final edit = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        existing: Expense.fromApi(
          const ExpenseApi(id: 'e1', vendorId: 'v1', updatedAt: 1700000000),
        ),
        registerShareTarget: register,
      );
      addTearDown(edit.dispose);
      expect(target, isNull);
    });

    group('a file shared in while the save is still out', () {
      ExpenseEditViewModel holding(_HeldSync sync) => ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [fileUploadSource('/x/a.pdf')],
        sync: sync,
        connectivity: ConnectivityWatcher.fixed(online: true),
      )..setVendorId('v1');

      test('follows the record when the save lands', () async {
        final sync = _HeldSync(
          db,
          (_) => const SyncRowResult(outcome: SyncRowOutcome.success),
        );
        final vm = holding(sync);
        addTearDown(vm.dispose);
        final saving = vm.save();
        await sync.entered.future;

        expect(vm.addDocuments([fileUploadSource('/x/late.pdf')]), isTrue);
        sync.release();
        final saved = await saving;

        final queued = await uploads();
        expect(pathsOf(queued), ['/x/a.pdf', '/x/late.pdf']);
        expect(queued.map((r) => r.entityId).toSet(), {saved!.id});
        expect(vm.documents, isEmpty);
      });

      test('stays on the form when the save is rejected, for the next '
          'attempt', () async {
        final sync = _HeldSync(
          db,
          (_) => const SyncRowResult(
            outcome: SyncRowOutcome.validationFailed,
            statusCode: 422,
            message: 'Rejected',
          ),
        );
        final vm = holding(sync);
        addTearDown(vm.dispose);
        final saving = vm.save();
        await sync.entered.future;

        vm.addDocuments([fileUploadSource('/x/late.pdf')]);
        sync.release();
        expect(await saving, isNull);

        expect(pathsOf(await uploads()), ['/x/a.pdf']);
        expect(vm.documents.map((s) => s.fileName), ['a.pdf', 'late.pdf']);
      });

      test('is queued behind an unconfirmed create — and after that the form '
          'takes no more', () async {
        final sync = _HeldSync(
          db,
          (rowId) => SyncRowResult(
            outcome: SyncRowOutcome.unconfirmed,
            unconfirmedRowId: rowId,
            unconfirmedMutationKind: 'create',
          ),
        );
        final vm = holding(sync);
        addTearDown(vm.dispose);
        final saving = vm.save();
        await sync.entered.future;

        vm.addDocuments([fileUploadSource('/x/late.pdf')]);
        sync.release();
        await saving;

        expect(vm.unconfirmedRowId, isNotNull);
        expect(pathsOf(await uploads()), ['/x/a.pdf', '/x/late.pdf']);
        expect(vm.acceptsDocuments, isFalse);
        expect(vm.addDocuments([fileUploadSource('/x/more.pdf')]), isFalse);
        expect(vm.documents, hasLength(2));
      });
    });

    test('a dispose while the create is being written still queues the '
        'files, and hands none back', () async {
      final discarded = <String>[];
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [fileUploadSource('/x/a.pdf')],
        discardFiles: (paths) async => discarded.addAll(paths),
      )..setVendorId('v1');

      final saving = vm.save();
      vm.dispose(); // a sign-out, or the `/new` route re-keyed
      await saving;

      expect(pathsOf(await uploads()), ['/x/a.pdf']);
      expect(discarded, isEmpty);
    });

    test('a reset while a save is out hands no file back — that save\'s rows '
        'name them', () async {
      final discarded = <String>[];
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [fileUploadSource('/x/a.pdf')],
        discardFiles: (paths) async => discarded.addAll(paths),
      )..setVendorId('v1');
      addTearDown(vm.dispose);

      final saving = vm.save();
      vm.resetToEmpty();
      await saving;

      expect(discarded, isEmpty);
      expect(pathsOf(await uploads()), ['/x/a.pdf']);
    });

    test('a file removed after a failed attempt is handed back once the next '
        'attempt drops its row', () async {
      final discarded = <String>[];
      final vm = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [
          fileUploadSource('/x/a.pdf'),
          fileUploadSource('/x/b.jpg'),
        ],
        discardFiles: (paths) async => discarded.addAll(paths),
        sync: _ScriptedSync(db, [
          SyncRowOutcome.validationFailed,
          SyncRowOutcome.success,
        ]),
        connectivity: ConnectivityWatcher.fixed(online: true),
      )..setVendorId('v1');
      addTearDown(vm.dispose);
      await vm.save();

      // The ✕: handed back, but a row still names it, so the real
      // `SharedIntakeFiles.delete` keeps it.
      vm.removeDocument(vm.documents.first);
      expect(discarded, ['/x/a.pdf']);

      await vm.save();
      expect(discarded, ['/x/a.pdf', '/x/a.pdf']);
    });

    test('an edit form re-sending a failed create moves the earlier '
        'attempt\'s uploads behind it', () async {
      final first = ExpenseEditViewModel(
        repo: repo,
        companyId: 'co',
        initialDocuments: [fileUploadSource('/x/a.pdf')],
      )..setVendorId('v1');
      final saved = (await first.save())!;
      first.dispose();
      for (final row in await all()) {
        await db.outboxDao.markDead(id: row.id, error: 'rejected');
      }
      final failedCreate = (await all()).firstWhere(
        (r) => r.mutationKind == MutationKind.create.wireName,
      );

      // Reopened from the Outbox: an edit form over the failed record.
      final edit =
          ExpenseEditViewModel(repo: repo, companyId: 'co', existing: saved)
            ..applyFailedSync(
              rowId: failedCreate.id,
              errors: const {},
              entityId: saved.id,
              recreate: true,
            );
      addTearDown(edit.dispose);
      expect(await edit.save(), isNotNull);

      final create = (await all()).lastWhere(
        (r) =>
            r.mutationKind == MutationKind.create.wireName &&
            r.state == 'pending',
      );
      final queued = await uploads();
      expect(pathsOf(queued), ['/x/a.pdf']);
      expect(queued.single.state, 'pending');
      expect(queued.single.id, greaterThan(create.id));
    });

    group('after the server rejects the create', () {
      ExpenseEditViewModel rejectedOnce(SyncRowOutcome first) =>
          ExpenseEditViewModel(
            repo: repo,
            companyId: 'co',
            initialDocuments: [
              fileUploadSource('/x/a.pdf'),
              fileUploadSource('/x/b.jpg'),
            ],
            sync: _ScriptedSync(db, [first, SyncRowOutcome.success]),
            connectivity: ConnectivityWatcher.fixed(online: true),
          )..setVendorId('v1');

      test('the files stay on the form, every one still removable', () async {
        final vm = rejectedOnce(SyncRowOutcome.validationFailed);
        addTearDown(vm.dispose);

        expect(await vm.save(), isNull);
        expect(vm.documents.map((s) => s.fileName), ['a.pdf', 'b.jpg']);
        expect(vm.isDirty, isTrue);
      });

      for (final (label, first, killUploads) in [
        ('a 422 killed them', SyncRowOutcome.validationFailed, true),
        (
          'a transient failure left them pending',
          SyncRowOutcome.serverError,
          false,
        ),
      ]) {
        test('the re-save queues each file once, behind the re-sent create '
            '($label)', () async {
          final vm = rejectedOnce(first);
          addTearDown(vm.dispose);
          await vm.save();
          if (killUploads) {
            // The engine's cascade when the create 422s.
            for (final row in await all()) {
              await db.outboxDao.markDead(id: row.id, error: 'rejected');
            }
          }

          expect(await vm.save(), isNotNull);

          final create = (await all()).lastWhere(
            (r) =>
                r.mutationKind == MutationKind.create.wireName &&
                r.state == 'pending',
          );
          final queued = await uploads();
          expect(queued, hasLength(2), reason: 'no duplicates');
          expect(queued.every((r) => r.state == 'pending'), isTrue);
          expect(queued.every((r) => r.id > create.id), isTrue);
          expect(pathsOf(queued), ['/x/a.pdf', '/x/b.jpg']);
          expect(vm.documents, isEmpty, reason: 'saved for good');
        });
      }

      test('a receipt set aside before the re-save is not sent, nor its file '
          'thrown away', () async {
        final discarded = <String>[];
        final vm = ExpenseEditViewModel(
          repo: repo,
          companyId: 'co',
          initialDocuments: [
            for (final n in ['a', 'b', 'c']) fileUploadSource('/x/$n.jpg'),
          ],
          discardFiles: (paths) async => discarded.addAll(paths),
          sync: _ScriptedSync(db, [
            SyncRowOutcome.validationFailed,
            SyncRowOutcome.success,
          ]),
          connectivity: ConnectivityWatcher.fixed(online: true),
        )..setVendorId('v1');
        await vm.save();
        expect(await uploads(), hasLength(3));

        vm.separateReceipts();
        await vm.save();
        expect(pathsOf(await uploads()), ['/x/a.jpg']);
        expect(vm.takeLaterReceipts(), hasLength(2));
        expect(discarded, isEmpty);
        vm.dispose();
      });

      test('a file removed before the re-save is not sent', () async {
        final vm = rejectedOnce(SyncRowOutcome.validationFailed);
        addTearDown(vm.dispose);
        await vm.save();
        vm.removeDocument(vm.documents.first);

        await vm.save();
        expect(pathsOf(await uploads()), ['/x/b.jpg']);
      });

      test(
        'the banner\'s Discard deletes the rows with the record, yet the '
        'next Save still uploads every file — under the new temp id',
        () async {
          final vm = rejectedOnce(SyncRowOutcome.validationFailed);
          addTearDown(vm.dispose);
          await vm.save();
          final firstTemp = vm.recoveryTempId!;
          // What the banner's Discard does to a record the server never saw:
          // its rows go with it (the ghost path), and the form forgets them.
          await db.outboxDao.deleteAllForEntity(
            companyId: 'co',
            entityType: 'expense',
            entityId: firstTemp,
          );
          vm.clearFailedSync();

          final saved = await vm.save();
          expect(saved!.id, isNot(firstTemp));
          final queued = await uploads();
          expect(queued.map((r) => r.entityId).toSet(), {saved.id});
          expect(pathsOf(queued), ['/x/a.pdf', '/x/b.jpg']);
        },
      );
    });
  });

  // docs/invoice-task-lines.md § New Expense on the Add items sheet.
  group('entered from inside an invoice', () {
    Currency currency(String id, String rate) => Currency(
      id: id,
      name: id,
      code: id,
      symbol: '',
      precision: 2,
      thousandSeparator: ',',
      decimalSeparator: '.',
      swapCurrencySymbol: false,
      exchangeRate: Decimal.parse(rate),
    );
    final currencies = {'1': currency('1', '1'), '3': currency('3', '0.8')};

    ExpenseEditViewModel seeded() {
      final vm = createVm()
        ..seedCompanyDefaults(const Company(markExpensesInvoiceable: false))
        ..seedForInvoice(clientId: 'c1');
      addTearDown(vm.dispose);
      return vm;
    }

    test('it is the client\'s and will be invoiced, over the company\'s '
        'default, and the form is still clean', () {
      final vm = seeded();
      expect(vm.draft.clientId, 'c1');
      expect(vm.draft.shouldBeInvoiced, isTrue);
      expect(vm.isDirty, isFalse);
    });

    test('it converts into the currency the invoice bills in', () {
      final vm = seeded()
        ..setAmount('100')
        ..convertForInvoice(
          invoiceCurrencyId: '3',
          companyCurrencyId: '1',
          currencies: currencies,
        );
      expect(vm.draft.invoiceCurrencyId, '3');
      expect(vm.draft.exchangeRate, Decimal.parse('0.8'));
      expect(vm.draft.foreignAmount, Decimal.parse('80'));
    });

    test('one currency, a blank one or an unknown one converts nothing, and '
        'takes back an earlier conversion', () {
      for (final to in ['1', '', '99']) {
        final vm = seeded()
          ..setAmount('100')
          ..convertForInvoice(
            invoiceCurrencyId: '3',
            companyCurrencyId: '1',
            currencies: currencies,
          )
          ..convertForInvoice(
            invoiceCurrencyId: to,
            companyCurrencyId: '1',
            currencies: currencies,
          );
        expect(vm.draft.invoiceCurrencyId, '', reason: to);
        expect(vm.draft.foreignAmount, Decimal.zero, reason: to);
        expect(vm.draft.exchangeRate, Decimal.one, reason: to);
      }
    });
  });
}
