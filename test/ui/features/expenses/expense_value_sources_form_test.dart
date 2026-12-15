// docs/expense-value-sources.md: the From bank / From rule / From history
// labels under the expense form's fields, read from the device store, gone
// once the field no longer holds that value.

import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/models/domain/transaction_rule.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_amount_tax_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_identity_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_invoicing_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_value_source_label.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_checks_view.dart';

import '../billing_shared/edit/_billing_edit_harness.dart';
import '../shell/_shell_test_helpers.dart';

void main() {
  const co = kHarnessCompanyId;

  Future<void> seedLine(
    AppDatabase db, {
    String ruleId = 'r1',
    bool ruleDeleted = false,
    bool withRule = true,
  }) async {
    await db.bankTransactionDao.upsert(
      BankTransactionsCompanion.insert(
        id: 'bt1',
        companyId: co,
        updatedAt: 1,
        payload: jsonEncode({
          'id': 'bt1',
          'amount': '38.50',
          'currency_id': '1',
          'date': '2026-12-11',
          'base_type': 'DEBIT',
          'status_id': '3',
          'bank_transaction_rule_id': ruleId,
          // What the conversion sent, which the server writes over the
          // rule's: never what the labels read.
          'vendor_id': 'v1',
          'ninja_category_id': 'c1',
        }),
      ),
    );
    if (!withRule) return;
    await db.transactionRuleDao.upsert(
      TransactionRulesCompanion.insert(
        id: ruleId,
        companyId: co,
        updatedAt: 1,
        isDeleted: Value(ruleDeleted),
        payload: jsonEncode({
          'id': ruleId,
          'name': 'Coffee shops',
          'vendor_id': 'v1',
          'category_id': 'c1',
          'is_deleted': ruleDeleted,
        }),
      ),
    );
  }

  Expense fromBank() => emptyExpense().copyWith(
    id: 'e1',
    transactionId: 'bt1',
    amount: Decimal.parse('38.50'),
    currencyId: '1',
    date: Date(2026, 12, 11),
    vendorId: 'v1',
    categoryId: 'c1',
  );

  Future<(ShellFixture, ExpenseEditViewModel)> mount(
    WidgetTester tester, {
    Expense? existing,
    ExpenseHistoryLookup? history,
    Future<void> Function(AppDatabase db)? seed,
    ReceiptScanner? scanner,
  }) async {
    setWindow(tester, 1200, height: 1400);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: const [FakeCompany(id: co, name: 'Co')],
    );
    addTearDown(fixture.dispose);
    await fixture.services.statics.applyStatic(<String, dynamic>{
      'currencies': [
        {
          'id': '1',
          'name': 'US Dollar',
          'code': 'USD',
          'symbol': r'$',
          'precision': 2,
          'thousand_separator': ',',
          'decimal_separator': '.',
          'swap_currency_symbol': false,
          'exchange_rate': 1,
        },
      ],
    });
    await seed?.call(fixture.db);
    final vm = ExpenseEditViewModel(
      repo: fixture.services.expenses,
      companyId: co,
      existing: existing,
      history: history,
      bankOrigin: watchExpenseBankOriginIn(
        fixture.services,
        co,
        existing?.transactionId,
      ),
      receiptScanner: scanner,
      downloadDocument: scanner == null
          ? null
          : (_) async => Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0]),
      receiptFillContext: () async =>
          ReceiptFillContext(receiptNote: (n) => 'Receipt #$n'),
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        SingleChildScrollView(
          child: ListenableBuilder(
            listenable: vm,
            builder: (_, _) => Column(
              children: [
                ExpenseEditAmountTaxSection(vm: vm),
                ExpenseEditIdentitySection(vm: vm),
                ExpenseEditInvoicingSection(vm: vm),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return (fixture, vm);
  }

  testWidgets('a bank-made expense: amount, date and currency From bank, '
      'vendor and category From rule; an edit takes its own label away', (
    tester,
  ) async {
    final (fixture, vm) = await mount(
      tester,
      existing: fromBank(),
      seed: seedLine,
    );
    expect(find.text('From bank'), findsNWidgets(3));
    expect(find.text('From rule · Coffee shops'), findsNWidgets(2));

    vm.setAmount('40');
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(2));

    vm.setVendorId('v2');
    await settle(tester);
    expect(find.text('From rule · Coffee shops'), findsOneWidget);

    // Put back, the value is the bank's again, and so is the label.
    vm.setAmount('38.50');
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(3));
    await unmount(tester, fixture);
  });

  testWidgets('a field shows only the label it had when focus went in: '
      'none gained mid-typing, and the right one once it is left', (
    tester,
  ) async {
    final (fixture, vm) = await mount(
      tester,
      existing: fromBank().copyWith(amount: Decimal.parse('5')),
      seed: seedLine,
    );
    expect(find.text('From bank'), findsNWidgets(2));
    vm.noteReceiptFieldFocus(ReceiptFillField.amount, true);
    vm.setAmount('38.50');
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(2), reason: 'not mid-typing');
    vm.setAmount('385');
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(2));
    vm.setAmount('38.50');
    vm.noteReceiptFieldFocus(ReceiptFillField.amount, false);
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(3), reason: 'left as bank');
    await unmount(tester, fixture);
  });

  testWidgets('a receipt read on a bank-made expense keeps the date From '
      'bank, with the receipt\'s own date offered under it', (tester) async {
    const doc = Document(id: 'd1', name: 'r.jpg', type: 'jpeg');
    final (fixture, vm) = await mount(
      tester,
      existing: fromBank().copyWith(documents: const [doc]),
      seed: seedLine,
      scanner: _Scanner(
        ReceiptRead(
          scan: ReceiptScan(
            date: const ReceiptField(Date(2026, 12, 9), ReceiptConfidence.sure),
          ),
        ),
      ),
    );
    await tester.runAsync(() => vm.readSavedReceipt(doc));
    await settle(tester);
    expect(vm.offeredReceiptDate, const Date(2026, 12, 9));
    expect(find.text('From bank'), findsNWidgets(3));
    expect(find.byType(ReceiptOfferedDate), findsOneWidget);
    await unmount(tester, fixture);
  });

  testWidgets('a label stays while the user is in its field, and goes once '
      'they leave it changed', (tester) async {
    final (fixture, vm) = await mount(
      tester,
      existing: fromBank(),
      seed: seedLine,
    );
    expect(find.text('From bank'), findsNWidgets(3));
    vm.noteReceiptFieldFocus(ReceiptFillField.amount, true);
    vm.setAmount('40');
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(3));
    vm.noteReceiptFieldFocus(ReceiptFillField.amount, false);
    await settle(tester);
    expect(find.text('From bank'), findsNWidgets(2));
    await unmount(tester, fixture);
  });

  testWidgets('a screen reader hears the label with its field', (tester) async {
    final semantics = tester.ensureSemantics();
    final (fixture, _) = await mount(
      tester,
      existing: fromBank(),
      seed: seedLine,
    );
    // The label is a node inside the field's own: heard as part of it.
    final fields = [
      for (var i = 0; i < 3; i++)
        tester.getSemantics(find.text('From bank').at(i)).parent?.label,
    ];
    expect(fields, unorderedEquals(['Amount', 'Currency', 'Date']));
    final ruled = tester
        .getSemantics(find.text('From rule · Coffee shops').first)
        .parent
        ?.label;
    expect(ruled, 'Vendor');
    await unmount(tester, fixture);
    semantics.dispose();
  });

  testWidgets('a deleted rule says so, without its name', (tester) async {
    final (fixture, _) = await mount(
      tester,
      existing: fromBank(),
      seed: (db) => seedLine(db, ruleDeleted: true),
    );
    expect(find.text('From rule · a deleted rule'), findsNWidgets(2));
    await unmount(tester, fixture);
  });

  testWidgets('a rule this device lacks labels no vendor or category', (
    tester,
  ) async {
    final (fixture, _) = await mount(
      tester,
      existing: fromBank(),
      seed: (db) => seedLine(db, withRule: false),
    );
    expect(find.text('From bank'), findsNWidgets(3));
    expect(find.textContaining('From rule'), findsNothing);
    await unmount(tester, fixture);
  });

  testWidgets('an expense entered by hand shows none', (tester) async {
    final (fixture, _) = await mount(
      tester,
      existing: fromBank().copyWith(transactionId: ''),
      seed: seedLine,
    );
    expect(find.text('From bank'), findsNothing);
    expect(find.textContaining('From rule'), findsNothing);
    await unmount(tester, fixture);
  });

  List<Expense> uber(List<String> categories) => [
    for (final (i, c) in categories.indexed)
      emptyExpense().copyWith(id: 'u$i', vendorId: 'v1', categoryId: c),
  ];

  List<Expense> acme(int billed, int notBilled) => [
    for (var i = 0; i < billed + notBilled; i++)
      emptyExpense().copyWith(
        id: 'a$i',
        clientId: 'c1',
        shouldBeInvoiced: i < billed,
      ),
  ];

  ExpenseHistoryLookup lookup({
    List<Expense> vendor = const [],
    List<Expense> client = const [],
    List<TransactionRule> rules = const [],
  }) => ExpenseHistoryLookup(
    vendorExpenses: (_) async => vendor,
    clientExpenses: (_) async => client,
    rules: () async => rules,
    vendorName: (_) async => 'Uber',
    clientName: (_) async => 'Acme Corporation',
  );

  testWidgets('the vendor\'s most used category reads "From history · 7 of '
      '9 Uber expenses", until the user picks another', (tester) async {
    final (fixture, vm) = await mount(
      tester,
      history: lookup(
        vendor: uber(['c9', 'c9', 'c1', 'c9', 'c9', '', 'c9', 'c9', 'c9']),
      ),
    );
    vm.setVendorId('v1');
    await settle(tester);
    expect(vm.draft.categoryId, 'c9');
    expect(find.text('From history · 7 of 9 Uber expenses'), findsOneWidget);

    vm.setCategoryId('c8');
    await settle(tester);
    expect(find.textContaining('From history'), findsNothing);
    await unmount(tester, fixture);
  });

  testWidgets('no clear favourite reads "last used for"', (tester) async {
    final (fixture, vm) = await mount(
      tester,
      history: lookup(vendor: uber(['c1', 'c2', 'c3'])),
    );
    vm.setVendorId('v1');
    await settle(tester);
    expect(find.text('From history · last used for Uber'), findsOneWidget);
    await unmount(tester, fixture);
  });

  testWidgets('a rule with no history reads "From rule"', (tester) async {
    final rule = TransactionRule(
      id: 'r1',
      name: 'Ride share',
      appliesTo: kTransactionRuleAppliesDebit,
      matchesOnAll: false,
      autoConvert: false,
      vendorId: 'v1',
      categoryId: 'c4',
      rules: const [],
      isDeleted: false,
      updatedAt: DateTime.utc(2026),
      createdAt: DateTime.utc(2026),
      archivedAt: null,
    );
    final (fixture, vm) = await mount(tester, history: lookup(rules: [rule]));
    vm.setVendorId('v1');
    await settle(tester);
    expect(vm.draft.categoryId, 'c4');
    expect(find.text('From rule · Ride share'), findsOneWidget);
    await unmount(tester, fixture);
  });

  testWidgets('Should be invoiced from the client\'s history reads with the '
      'switch, and goes when the user flips it', (tester) async {
    final (fixture, vm) = await mount(
      tester,
      history: lookup(client: acme(12, 2)),
    );
    vm.setClientId('c1');
    await settle(tester);
    expect(vm.draft.shouldBeInvoiced, isTrue);
    const label = 'From history · 12 of 14 Acme Corporation expenses billed';
    expect(find.text(label), findsOneWidget);
    // In the switch's subtitle, so a screen reader hears it with the switch.
    expect(
      find.descendant(
        of: find.byType(SwitchListTile).first,
        matching: find.text(label),
      ),
      findsOneWidget,
    );

    vm.setShouldBeInvoiced(false);
    await settle(tester);
    expect(find.textContaining('From history'), findsNothing);
    await unmount(tester, fixture);
  });

  testWidgets('not billed, on a phone at a large text scale: the labels wrap, '
      'nothing overflows', (tester) async {
    final (fixture, vm) = await mount(
      tester,
      history: lookup(vendor: uber(['c9', 'c9', 'c9']), client: acme(1, 9)),
    );
    setWindow(tester, 360, height: 2400);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // The tax row's own overflow at this size predates the labels; only an
    // overflow drawn by a label, or the Invoicing card holding one, fails.
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    vm
      ..setVendorId('v1')
      ..setClientId('c1');
    await settle(tester);
    FlutterError.onError = previous;
    expect(
      errors.where(
        (e) =>
            e.toString().contains('expense_value_source_label.dart') ||
            e.toString().contains('expense_invoicing_card.dart'),
      ),
      isEmpty,
    );
    expect(
      find.text('From history · 9 of 10 Acme Corporation expenses not billed'),
      findsOneWidget,
    );
    expect(find.text('From history · 3 of 3 Uber expenses'), findsOneWidget);
    await unmount(tester, fixture);
  });
}

class _Scanner implements ReceiptScanner {
  _Scanner(this.read);
  final ReceiptRead read;

  @override
  Duration get timeout => const Duration(seconds: 15);

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<ReceiptRead?> scan(UploadSource source, String companyId) async =>
      read;
}
