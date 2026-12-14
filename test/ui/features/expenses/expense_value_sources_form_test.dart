// docs/expense-value-sources.md: the From bank / From rule / From history
// labels under the expense form's fields, read from the device store, gone
// once the field no longer holds that value.

import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_amount_tax_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_identity_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_value_source_label.dart';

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
    Future<String?> Function(String vendorId)? categoryForVendor,
    Future<void> Function(AppDatabase db)? seed,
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
      categoryForVendor: categoryForVendor,
      bankOrigin: watchExpenseBankOriginIn(
        fixture.services,
        co,
        existing?.transactionId,
      ),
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

  testWidgets('the vendor\'s last category reads From history, until the '
      'user picks another', (tester) async {
    final (fixture, vm) = await mount(
      tester,
      categoryForVendor: (_) async => 'c9',
    );
    vm.setVendorId('v1');
    await settle(tester);
    expect(vm.draft.categoryId, 'c9');
    expect(
      find.text('From history · last used for this vendor'),
      findsOneWidget,
    );

    vm.setCategoryId('c8');
    await settle(tester);
    expect(find.textContaining('From history'), findsNothing);
    await unmount(tester, fixture);
  });
}
