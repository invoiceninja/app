import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';

/// The create-draft staging carries whether the seed is a clone.
///
/// A clone and a prefilled new record ("New expense" from a vendor) both reach
/// the create screen through this one slot, and they must be told apart: a new
/// expense takes the company's Expense Settings defaults, a clone copies its
/// source. Losing the flag would compile, run, and silently apply "mark paid"
/// or "invoiceable" over a cloned expense's own values.
void main() {
  late AppDatabase db;
  late Services services;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    services = Services.build(
      db: db,
      tokenStorage: InMemoryTokenStorage(),
      connectivityWatcher: ConnectivityWatcher.fixed(online: false),
    );
  });
  tearDown(() async {
    await services.auth.dispose();
    await db.close();
  });

  test('a clone round-trips its flag, once', () {
    final draft = emptyExpense().copyWith(vendorId: 'v1');
    services.stageCreateDraft('/expenses', draft, isClone: true);

    final seed = services.takeCreateSeed<Expense>('/expenses');
    expect(seed?.draft, draft);
    expect(seed?.isClone, isTrue);

    // One-shot: the slot is cleared, flag included.
    expect(services.takeCreateSeed<Expense>('/expenses'), isNull);
  });

  test(
    'receipts for later expenses are staged once, and go with the stage',
    () {
      void stage() => services.stageCreateDraft(
        '/expenses',
        emptyExpense(),
        attachments: [fileUploadSource('/x/a.pdf')],
        laterReceipts: [fileUploadSource('/x/b.pdf')],
      );
      stage();
      expect(services.takeLaterReceipts().single.fileName, 'b.pdf');
      expect(services.takeLaterReceipts(), isEmpty);

      stage();
      services.stageCreateDraft('/expenses', emptyExpense());
      expect(services.takeLaterReceipts(), isEmpty);

      stage();
      services.clearStagedCreateDraft();
      expect(services.takeLaterReceipts(), isEmpty);
    },
  );

  test('a prefill is not a clone, and a later prefill does not inherit a '
      'stale flag', () {
    services.stageCreateDraft('/expenses', emptyExpense(), isClone: true);
    services.stageCreateDraft(
      '/expenses',
      emptyExpense().copyWith(vendorId: 'v1'),
    );

    expect(services.takeCreateSeed<Expense>('/expenses')?.isClone, isFalse);
  });

  test('takeCreateDraft still hands back the bare draft', () {
    final draft = emptyExpense().copyWith(clientId: 'c1');
    services.stageCreateDraft('/expenses', draft, isClone: true);

    expect(services.takeCreateDraft<Expense>('/expenses'), draft);
  });

  test('a seed staged for another route or type is not taken', () {
    services.stageCreateDraft('/expenses', emptyExpense(), isClone: true);

    expect(services.takeCreateSeed<Expense>('/recurring_expenses'), isNull);
    expect(services.takeCreateSeed<String>('/expenses'), isNull);
    // Still there for the right reader.
    expect(services.takeCreateSeed<Expense>('/expenses')?.isClone, isTrue);
  });

  test('attachments ride with the seed, once, and only with a draft', () {
    final receipt = fileUploadSource('/x/shared_intake/u1/receipt.pdf');
    services.stageCreateDraft(
      '/expenses',
      emptyExpense(),
      attachments: [receipt],
    );

    final seed = services.takeCreateSeed<Expense>('/expenses');
    expect(seed?.attachments, [receipt]);
    // One-shot, attachments included.
    expect(services.takeCreateSeed<Expense>('/expenses'), isNull);

    // A blank create carries none.
    services.stageCreateDraft('/expenses', null, attachments: [receipt]);
    expect(services.takeCreateSeed<Expense>('/expenses'), isNull);
  });

  test('clearStagedCreateDraft forgets a seed no screen took — sign-out must '
      'not hand the next account the last one\'s shared receipt', () {
    services.stageCreateDraft(
      '/expenses',
      emptyExpense(),
      attachments: [fileUploadSource('/x/shared_intake/u1/receipt.pdf')],
    );
    services.clearStagedCreateDraft();
    expect(services.takeCreateSeed<Expense>('/expenses'), isNull);
  });

  test('and so does a company switch: the other company\'s New form must not '
      'open on it', () {
    services.stageCreateDraft('/expenses', emptyExpense());
    services.auth.onActiveCompanyChanged!('co2');
    expect(services.takeCreateSeed<Expense>('/expenses'), isNull);

    // A receipt just shared into the app goes on to its form.
    services.stageCreateDraft(
      '/expenses',
      emptyExpense(),
      attachments: [fileUploadSource('/x/shared_intake/u1/receipt.pdf')],
    );
    services.auth.onActiveCompanyChanged!('co3');
    expect(services.takeCreateSeed<Expense>('/expenses'), isNotNull);
  });

  // "Add to invoice" (invoiceninja/app#207): an existing record's draft,
  // staged for its edit route. `test/app/edit_draft_handoff_test.dart` covers
  // the route side.
  group('edit hand-off', () {
    test('is taken once, and only by that record\'s editor', () {
      services.stageEditDraft('/invoices', 'i1', 'draft');

      expect(services.takeEditDraft<String>('/invoices', 'i2'), isNull);
      expect(services.takeEditDraft<String>('/quotes', 'i1'), isNull);
      expect(services.takeEditDraft<int>('/invoices', 'i1'), isNull);
      expect(services.takeEditDraft<String>('/invoices', 'i1'), 'draft');
      expect(services.takeEditDraft<String>('/invoices', 'i1'), isNull);
    });

    test('bumps only its own record\'s generation, and the shared tick', () {
      final tick = services.seedGenTick.value;
      services.stageEditDraft('/invoices', 'i1', 'draft');

      expect(services.editSeedGenFor('/invoices', 'i1'), 1);
      expect(services.editSeedGenFor('/invoices', 'i2'), 0);
      expect(services.seedGenFor('/invoices'), 0);
      expect(services.seedGenTick.value, tick + 1);
    });

    test('leaves the create seed alone, and the create seed leaves it', () {
      services.stageEditDraft('/invoices', 'i1', 'edit');
      services.stageCreateDraft('/invoices', 'create');

      expect(services.takeCreateDraft<String>('/invoices'), 'create');
      expect(services.takeEditDraft<String>('/invoices', 'i1'), 'edit');
    });

    test('is forgotten at sign-out', () {
      services.stageEditDraft('/invoices', 'i1', 'draft');
      services.clearStagedCreateDraft();
      expect(services.takeEditDraft<String>('/invoices', 'i1'), isNull);
    });
  });
}
