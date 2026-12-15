// A create form opens with the caret in its first field, so a keyboard user
// can type straight away (invoiceninja/app#250) — on a pointer device, only
// on create, and, where the form opens on a client, in the next field to
// fill instead. `docs/create-form-focus.md`.
//
// Against a real `Services` graph and local database; the harness is
// `test/_support/record_screen_harness.dart`. `flutter test` runs as Android,
// a touch platform, so the desktop cases pin macOS.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/api/tax_rate_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/features/bank_accounts/views/bank_account_edit_screen.dart';
import 'package:admin/ui/features/clients/views/client_edit_screen.dart';
import 'package:admin/ui/features/credits/views/credit_edit_screen.dart';
import 'package:admin/ui/features/expense_categories/views/expense_category_edit_screen.dart';
import 'package:admin/ui/features/expenses/views/expense_edit_screen.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/views/invoice_edit_screen.dart';
import 'package:admin/ui/features/payment_links/views/payment_link_edit_screen.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';
import 'package:admin/ui/features/payments/views/payment_edit_screen.dart';
import 'package:admin/ui/features/products/views/product_edit_screen.dart';
import 'package:admin/ui/features/projects/views/project_edit_screen.dart';
import 'package:admin/ui/features/purchase_orders/views/purchase_order_edit_screen.dart';
import 'package:admin/ui/features/quotes/views/quote_edit_screen.dart';
import 'package:admin/ui/features/recurring_expenses/views/recurring_expense_edit_screen.dart';
import 'package:admin/ui/features/recurring_invoices/views/recurring_invoice_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/group_settings_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/invoice_design/design_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/payment_terms_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/schedules_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/tags_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/task_statuses_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/tax_rates_edit_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/user_management/views/user_edit_screen.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/views/task_edit_screen.dart';
import 'package:admin/ui/features/tokens/views/token_edit_screen.dart';
import 'package:admin/ui/features/transaction_rules/views/transaction_rule_edit_screen.dart';
import 'package:admin/ui/features/transactions/views/transaction_edit_screen.dart';
import 'package:admin/ui/features/vendors/views/vendor_edit_screen.dart';
import 'package:admin/ui/features/webhooks/views/webhook_edit_screen.dart';

import '../../../_support/record_screen_harness.dart';

const _acme = 'Acme Corporation';
const _wayne = 'Wayne Supplies';

Future<void> _seed(Services services) async {
  await services.clients.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: const ClientApi(
      id: 'c1',
      name: _acme,
      displayName: _acme,
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  );
  await services.vendors.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: const VendorApi(
      id: 'v1',
      name: _wayne,
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  );
}

/// The label of the field holding the caret, read off its `LabeledField`;
/// null when no text field has focus.
String? _focusedField() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  var inText = false;
  String? label;
  if (context.widget is EditableText) inText = true;
  context.visitAncestorElements((e) {
    final w = e.widget;
    if (w is EditableText) inText = true;
    if (inText && w is LabeledField) {
      label = w.label;
      return false;
    }
    return true;
  });
  return inText ? label : null;
}

final _desktop = TargetPlatformVariant.only(TargetPlatform.macOS);
final _touch = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Opens [screen] and expects the caret in the field labelled [field], or in
/// no field at all when [field] is null.
void _expectFocus(
  String description, {
  required Widget Function() screen,
  required String? field,
  TargetPlatformVariant? variant,
  Future<void> Function(Services services)? stage,
  Future<void> Function(WidgetTester tester, RecordScreen screen)? then,
}) {
  recordScreenTest(
    description,
    seed: (services) async {
      await _seed(services);
      await stage?.call(services);
    },
    // As `main.dart` provides it, for the settings screens' scope banner.
    screen: () => Builder(
      builder: (context) => ChangeNotifierProvider.value(
        value: context.read<Services>().settingsLevel,
        child: screen(),
      ),
    ),
    ready: () => find.byType(EditableText),
    variant: variant ?? _desktop,
    size: const Size(1400, 1600),
    body: (tester, screen) async {
      await screen.quiet();
      expect(_focusedField(), field);
      await then?.call(tester, screen);
    },
  );
}

/// A focused picker leaves its list closed: [option] is on no row.
Future<void> Function(WidgetTester, RecordScreen) _listStaysClosed(
  String option,
) => (tester, screen) async {
  expect(find.text(option), findsNothing);
};

void main() {
  group('a new record puts the caret in its first field, on desktop', () {
    _expectFocus(
      'payment: Client, with its list closed until the user types',
      screen: () => const PaymentEditScreen(),
      field: 'Client',
      then: (tester, screen) async {
        expect(find.text(_acme), findsNothing);
        // The next focus the user gives it — a Tab back in — opens the list
        // as any Tab does.
        final node = FocusManager.instance.primaryFocus!;
        node.unfocus();
        await screen.quiet();
        node.requestFocus();
        await screen.untilFound(find.text(_acme), 'the list on a refocus');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await screen.quiet();
        expect(find.text(_acme), findsNothing);
        // Typing searches at once, in the field that has the caret.
        tester.testTextInput.enterText('Ac');
        await screen.untilFound(find.text(_acme), 'the client search');
        // Esc closes the list as it does for any picker.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await screen.quiet();
        expect(find.text(_acme), findsNothing);
        expect(_focusedField(), 'Client');
      },
    );
    for (final (name, build) in <(String, Widget Function())>[
      ('invoice', () => const InvoiceEditScreen()),
      ('quote', () => const QuoteEditScreen()),
      ('credit', () => const CreditEditScreen()),
      ('recurring invoice', () => const RecurringInvoiceEditScreen()),
    ]) {
      _expectFocus(
        '$name: Client',
        screen: build,
        field: 'Client',
        then: _listStaysClosed(_acme),
      );
    }
    _expectFocus(
      'purchase order: Vendor',
      screen: () => const PurchaseOrderEditScreen(),
      field: 'Vendor',
      then: _listStaysClosed(_wayne),
    );
    _expectFocus(
      'task: Client',
      screen: () => const TaskEditScreen(),
      field: 'Client',
      then: _listStaysClosed(_acme),
    );
    _expectFocus(
      'recurring expense: Amount',
      screen: () => const RecurringExpenseEditScreen(),
      field: 'Amount',
    );
    _expectFocus(
      'bank transaction: Amount',
      screen: () => const TransactionEditScreen(),
      field: 'Amount',
    );
    for (final (name, build, label) in <(String, Widget Function(), String)>[
      ('client', () => const ClientEditScreen(), 'Name'),
      ('product', () => const ProductEditScreen(), 'Product'),
      ('project', () => const ProjectEditScreen(), 'Name'),
      ('vendor', () => const VendorEditScreen(), 'Name'),
      ('tax rate', () => const TaxRatesEditScreen(), 'Name'),
      ('payment term', () => const PaymentTermsEditScreen(), 'Name'),
      ('group', () => const GroupSettingsEditScreen(), 'Name'),
      ('task status', () => const TaskStatusesEditScreen(), 'Name'),
      ('tag', () => const TagsEditScreen(), 'Name'),
      ('expense category', () => const ExpenseCategoryEditScreen(), 'Name'),
      ('bank account', () => const BankAccountEditScreen(), 'Name'),
      ('token', () => const TokenEditScreen(), 'Name'),
      ('webhook', () => const WebhookEditScreen(), 'Target'),
      ('transaction rule', () => const TransactionRuleEditScreen(), 'Name'),
      ('payment link', () => const PaymentLinkEditScreen(), 'Name'),
      ('user', () => const UserEditScreen(), 'First Name *'),
      ('design', () => const DesignEditScreen(), 'Name'),
      (
        'schedule, once its template is chosen',
        () => const SchedulesEditScreen(starter: 'monthly_statement'),
        'Name',
      ),
    ]) {
      _expectFocus('$name: $label', screen: build, field: label);
    }
  });

  group('a new record opened on a client starts at the next field', () {
    _expectFocus(
      'payment: Amount',
      screen: () => const PaymentEditScreen(),
      field: 'Amount',
      stage: (services) async => services.stageCreateDraft(
        '/payments',
        emptyPayment().copyWith(clientId: 'c1'),
      ),
    );
    _expectFocus(
      'task: Description',
      screen: () => const TaskEditScreen(),
      field: 'Description',
      stage: (services) async => services.stageCreateDraft(
        '/tasks',
        emptyTask().copyWith(clientId: 'c1'),
      ),
    );
    _expectFocus(
      'invoice: no field — the line items are the user\'s call',
      screen: () => const InvoiceEditScreen(),
      field: null,
      stage: (services) async => services.stageCreateDraft(
        '/invoices',
        emptyInvoice().copyWith(clientId: 'c1'),
      ),
    );
  });

  group('on touch nothing takes the caret, so no keyboard rises', () {
    for (final (name, build) in <(String, Widget Function())>[
      ('payment', () => const PaymentEditScreen()),
      ('invoice', () => const InvoiceEditScreen()),
      ('purchase order', () => const PurchaseOrderEditScreen()),
      ('task', () => const TaskEditScreen()),
      ('recurring expense', () => const RecurringExpenseEditScreen()),
      ('tax rate', () => const TaxRatesEditScreen()),
      // The four that autofocused before #250, on touch too.
      ('client', () => const ClientEditScreen()),
      ('product', () => const ProductEditScreen()),
      ('project', () => const ProjectEditScreen()),
      ('vendor', () => const VendorEditScreen()),
    ]) {
      _expectFocus(name, screen: build, field: null, variant: _touch);
    }
    _expectFocus(
      'payment opened on a client',
      screen: () => const PaymentEditScreen(),
      field: null,
      variant: _touch,
      stage: (services) async => services.stageCreateDraft(
        '/payments',
        emptyPayment().copyWith(clientId: 'c1'),
      ),
    );
  });

  group('an edit form takes no caret', () {
    _expectFocus(
      'payment',
      screen: () => const PaymentEditScreen(existingId: 'p1'),
      field: null,
      stage: (services) => services.payments.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: PaymentApi.fromJson(const {
          'id': 'p1',
          'number': '0042',
          'status_id': '4',
          'client_id': 'c1',
          'amount': '0.00',
          'updated_at': 1710000000,
          'created_at': 1700000000,
        }),
      ),
    );
    _expectFocus(
      'tax rate',
      screen: () => const TaxRatesEditScreen(existingId: 't1'),
      field: null,
      stage: (services) => services.taxRates.applyBundle(
        companyId: 'co1',
        bundle: const [TaxRateApi(id: 't1', name: 'VAT', rate: 20)],
      ),
    );
  });

  // Every early field of a new expense is one a receipt read fills, and a
  // field with the caret holds the read off itself (`docs/receipt-ocr.md`);
  // macOS and Windows read a dropped receipt on their own.
  _expectFocus(
    'a new expense focuses nothing: a focused Amount would keep a receipt '
    'read off it',
    screen: () => const ExpenseEditScreen(),
    field: null,
  );
}
