import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/expense_category_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_notes_section.dart';

import '../../../_support/record_screen_harness.dart';

/// Under blank public notes, an expense that will be invoiced offers what its
/// invoice line will say; Use puts it in the field, and nothing else does.
void _notesTest(
  String description, {
  bool shouldBeInvoiced = true,
  String invoiceId = '',
  String publicNotes = '',
  required Future<void> Function(
    WidgetTester tester,
    RecordScreen screen,
    ExpenseEditViewModel vm,
  )
  body,
}) {
  late Services services;
  late ExpenseEditViewModel vm;
  recordScreenTest(
    description,
    seed: (s) async {
      services = s;
      await s.vendors.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: const VendorApi(id: 'v1', name: 'City Parking'),
      );
      await s.expenseCategories.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: const ExpenseCategoryApi(id: 'cat1', name: 'Parking'),
      );
    },
    screen: () {
      vm = ExpenseEditViewModel(
        repo: services.expenses,
        companyId: 'co1',
        existing: Expense.fromApi(
          ExpenseApi(
            id: 'e1',
            amount: '20',
            vendorId: 'v1',
            categoryId: 'cat1',
            invoiceId: invoiceId,
            publicNotes: publicNotes,
            shouldBeInvoiced: shouldBeInvoiced,
          ),
        ),
      );
      return Scaffold(
        body: ListenableBuilder(
          listenable: vm,
          builder: (_, _) => ExpenseEditNotesSection(vm: vm),
        ),
      );
    },
    ready: () => find.byType(ExpenseEditNotesSection),
    body: (tester, screen) async {
      addTearDown(vm.dispose);
      await body(tester, screen, vm);
    },
  );
}

final _suggestion = find.text('Parking (City Parking)');

void main() {
  _notesTest(
    'offered under blank notes, written only by Use, then gone',
    body: (tester, screen, vm) async {
      await screen.untilFound(_suggestion, 'the suggestion');
      expect(find.text('Suggested from this expense'), findsOneWidget);
      expect(vm.draft.publicNotes, '');

      await tester.tap(find.text('Use'));
      await tester.pump();
      expect(vm.draft.publicNotes, 'Parking (City Parking)');
      expect(find.text('Use'), findsNothing);
      // Now the field's own text.
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'Parking (City Parking)',
      );
    },
  );

  for (final (why, should, invoice, notes) in [
    ('not to be invoiced', false, '', ''),
    ('already invoiced', true, 'i1', ''),
    ('notes of its own', true, '', 'Garage'),
  ]) {
    _notesTest(
      'not offered: $why',
      shouldBeInvoiced: should,
      invoiceId: invoice,
      publicNotes: notes,
      body: (tester, screen, vm) async {
        await screen.quiet();
        expect(_suggestion, findsNothing);
        expect(find.text('Use'), findsNothing);
      },
    );
  }
}
