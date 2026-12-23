// A new expense's empty Currency field says the company's own currency,
// which is what the server saves for a blank one, and stays a placeholder:
// the draft is untouched and a vendor's currency can still fill it.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_identity_section.dart';
import 'package:admin/ui/features/recurring_expenses/view_models/recurring_expense_edit_view_model.dart';
import 'package:admin/ui/features/recurring_expenses/widgets/edit/recurring_expense_edit_identity_section.dart';

import '../../billing_shared/edit/_billing_edit_harness.dart';
import '../../shell/_shell_test_helpers.dart';

void main() {
  Map<String, Object?> currency(String id, String code, String name) => {
    'id': id,
    'name': name,
    'code': code,
    'symbol': r'$',
    'precision': 2,
    'thousand_separator': ',',
    'decimal_separator': '.',
    'swap_currency_symbol': false,
    'exchange_rate': 1,
  };

  Future<ShellFixture> fixtureWithCurrencies(WidgetTester tester) async {
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: const [FakeCompany(id: kHarnessCompanyId, name: 'Co')],
    );
    addTearDown(fixture.dispose);
    await fixture.services.statics.applyStatic(<String, dynamic>{
      'currencies': [
        currency('1', 'USD', 'US Dollar'),
        currency('9', 'CAD', 'Canadian Dollar'),
      ],
    });
    return fixture;
  }

  /// The placeholder and the text of the one text field on screen.
  (String?, String) field(WidgetTester tester) {
    final f = tester.widget<TextField>(find.byType(TextField));
    return (f.decoration?.hintText, f.controller?.text ?? '');
  }

  testWidgets('an expense', (tester) async {
    final fixture = await fixtureWithCurrencies(tester);
    final vm = ExpenseEditViewModel(
      repo: fixture.services.expenses,
      companyId: kHarnessCompanyId,
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        ListenableBuilder(
          listenable: vm,
          builder: (_, _) => ExpenseCurrencyPicker(vm: vm),
        ),
      ),
    );
    await settle(tester);

    expect(field(tester), ('USD · US Dollar', ''));
    expect(vm.draft.currencyId, isEmpty);
    expect(vm.isDirty, isFalse);

    vm.setCurrencyId('9');
    await settle(tester);
    expect(field(tester).$2, 'CAD · Canadian Dollar');
    await unmount(tester, fixture);
  });

  testWidgets('a recurring expense', (tester) async {
    final fixture = await fixtureWithCurrencies(tester);
    final vm = RecurringExpenseEditViewModel(
      repo: fixture.services.recurringExpenses,
      companyId: kHarnessCompanyId,
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, RecurringExpenseCurrencyPicker(vm: vm)),
    );
    await settle(tester);

    expect(field(tester), ('USD · US Dollar', ''));
    expect(vm.draft.currencyId, isEmpty);
    await unmount(tester, fixture);
  });
}
