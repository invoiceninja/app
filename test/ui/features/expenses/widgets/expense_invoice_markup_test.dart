import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/expense_category_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_markup_removal.dart';
import 'package:admin/ui/features/expenses/widgets/expense_actions.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/views/invoice_edit_screen.dart';
import 'package:admin/ui/features/projects/widgets/project_actions.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

/// One-tap Invoice expense: no dialog, so it bills at the user's default
/// markup and says so, with a Remove that takes the markup back off; and it
/// lays the expenses out as last chosen on this device. With no default it
/// is what it always was.
Expense _expense(
  String id,
  String amount,
  String date, {
  String clientId = '',
}) => Expense.fromApi(
  ExpenseApi(
    id: id,
    amount: amount,
    date: date,
    clientId: clientId,
    publicNotes: 'Expense $id',
    shouldBeInvoiced: true,
  ),
);

/// JPY (no decimals) and USD, as `/api/v1/statics` has them.
Future<void> _seedCurrencies(Services services) =>
    services.statics.applyStatic(<String, dynamic>{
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
        {
          'id': '11',
          'name': 'Japanese Yen',
          'code': 'JPY',
          'symbol': '¥',
          'precision': 0,
          'thousand_separator': ',',
          'decimal_separator': '.',
          'swap_currency_symbol': false,
          'exchange_rate': 1,
        },
      ],
    });

void main() {
  Future<ShellFixture> pump(
    WidgetTester tester,
    Future<void> Function(BuildContext context, Services services) onTap, {
    String? defaultMarkup,
    String? rememberedLines,
    Map<String, Object?> companySettings = const {},
    Future<void> Function(ShellFixture fixture)? seed,
    bool realEditor = false,
    Size size = const Size(1400, 1000),
    bool rtl = false,
    bool tapGo = true,
    bool homeToasts = false,
  }) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          isAdmin: true,
          isOwner: true,
          settings: companySettings,
        ),
      ],
    );
    addTearDown(fixture.dispose);
    if (seed != null) await seed(fixture);
    await fixture.db.userSettingsDao.upsert(
      UserSettingsCompanion(
        companyId: const Value('co1'),
        userId: const Value('u1'),
        updatedAt: const Value(0),
        extraJson: Value(
          jsonEncode({
            if (defaultMarkup != null)
              'flutter_expense_billing': {'markup': defaultMarkup},
          }),
        ),
        tableColumnsJson: const Value('{}'),
      ),
    );
    if (rememberedLines != null) {
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.invoiceExpenseLines,
        rememberedLines,
      );
    }
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: Builder(
              builder: (context) => Stack(
                children: [
                  Scaffold(
                    body: TextButton(
                      onPressed: () => onTap(context, context.read<Services>()),
                      child: const Text('go'),
                    ),
                  ),
                  // Only where the test stays on this page: a second host would
                  // draw every toast twice.
                  if (homeToasts)
                    Positioned.fill(
                      child: ToastHost(
                        controller: context.read<Services>().toasts,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/invoices/:id/edit',
          builder: (context, state) => Stack(
            children: [
              InvoiceEditScreen(existingId: state.pathParameters['id']),
              Positioned.fill(
                child: ToastHost(controller: context.read<Services>().toasts),
              ),
            ],
          ),
        ),
        GoRoute(
          path: '/invoices/new',
          // The toast host, as `main.dart` lays it over every page.
          builder: (context, _) => Stack(
            children: [
              if (realEditor)
                const InvoiceEditScreen()
              else
                const Scaffold(body: Text('new invoice')),
              Positioned.fill(
                child: ToastHost(controller: context.read<Services>().toasts),
              ),
            ],
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const SizedBox(), router: router),
    );
    if (tapGo) {
      await tester.tap(find.text('go'));
      await _settle(tester);
    }
    return fixture;
  }

  Future<void> invoiceOne(BuildContext context, Services services) =>
      ExpenseActions.dispatch(
        context,
        services,
        'co1',
        _expense('e1', '412', '2026-12-03'),
        ExpenseAction.invoiceExpense,
      );

  Invoice takeDraft(ShellFixture f) =>
      f.services.takeCreateSeed<Invoice>('/invoices')!.draft;

  testWidgets('the default markup is built into the price, and the toast '
      'says so', (tester) async {
    final fixture = await pump(tester, invoiceOne, defaultMarkup: '10');
    final draft = takeDraft(fixture);
    expect(draft.lineItems.single.expenseId, 'e1');
    expect(draft.lineItems.single.cost, Decimal.parse('453.2'));
    expect(find.textContaining('Added with your 10% markup'), findsOneWidget);
    expect(find.text('REMOVE'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('an expense with no public notes says what it was', (
    tester,
  ) async {
    final fixture = await pump(
      tester,
      (context, services) => ExpenseActions.dispatch(
        context,
        services,
        'co1',
        Expense.fromApi(
          const ExpenseApi(
            id: 'e1',
            amount: '412',
            vendorId: 'v1',
            categoryId: 'cat1',
            shouldBeInvoiced: true,
          ),
        ),
        ExpenseAction.invoiceExpense,
      ),
      seed: (f) async {
        await f.services.vendors.applyUpdateResponse(
          companyId: 'co1',
          serverResponse: const VendorApi(id: 'v1', name: 'City Parking'),
        );
        await f.services.expenseCategories.applyUpdateResponse(
          companyId: 'co1',
          serverResponse: const ExpenseCategoryApi(id: 'cat1', name: 'Parking'),
        );
      },
    );
    expect(takeDraft(fixture).lineItems.single.notes, 'Parking (City Parking)');
    await _dispose(tester);
  });

  testWidgets('Remove takes the markup back off the open invoice', (
    tester,
  ) async {
    final fixture = await pump(tester, invoiceOne, defaultMarkup: '10');
    final draft = takeDraft(fixture);
    // The invoice editor that opens on the draft ties itself to it, as
    // `InvoiceEditScreen` does.
    final vm = InvoiceEditViewModel(
      repo: fixture.services.invoices,
      companyId: 'co1',
      clientRequiredMessage: '',
      crossClientLineItemsMessage: '',
      partialInvalidMessage: '',
      cloneFrom: draft,
    );
    addTearDown(vm.dispose);
    ExpenseMarkupRemoval.bindEditor(draft, vm);

    await tester.tap(find.text('REMOVE'));
    await _settle(tester);
    expect(vm.draft.lineItems.single.cost, Decimal.parse('412'));
    await _dispose(tester);
  });

  testWidgets('Remove leaves a price the user has changed since', (
    tester,
  ) async {
    final fixture = await pump(tester, invoiceOne, defaultMarkup: '10');
    final draft = takeDraft(fixture);
    final vm = InvoiceEditViewModel(
      repo: fixture.services.invoices,
      companyId: 'co1',
      clientRequiredMessage: '',
      crossClientLineItemsMessage: '',
      partialInvalidMessage: '',
      cloneFrom: draft,
    );
    addTearDown(vm.dispose);
    ExpenseMarkupRemoval.bindEditor(draft, vm);
    vm.updateLineItemAt(
      0,
      vm.draft.lineItems.single.copyWith(cost: Decimal.fromInt(500)),
    );

    await tester.tap(find.text('REMOVE'));
    await _settle(tester);
    expect(vm.draft.lineItems.single.cost, Decimal.fromInt(500));
    await _dispose(tester);
  });

  testWidgets('Remove once the editor is gone says so', (tester) async {
    await pump(tester, invoiceOne, defaultMarkup: '10');
    // No editor took the draft (the stand-in page), as after a save.
    await tester.tap(find.text('REMOVE'));
    await _settle(tester);
    expect(
      find.textContaining('The invoice is no longer open here'),
      findsOneWidget,
    );
    await _dispose(tester);
  });

  testWidgets('⌘Z / Ctrl+Z on it says so too, never nothing', (tester) async {
    final fixture = await pump(tester, invoiceOne, defaultMarkup: '10');
    expect(fixture.services.toasts.runNewestUndo(), isTrue);
    await _settle(tester);
    expect(
      find.textContaining('The invoice is no longer open here'),
      findsOneWidget,
    );
    await _dispose(tester);
  });

  testWidgets('the markup is rounded to the client group\'s currency, not '
      'the company\'s', (tester) async {
    // A yen company; the client's group bills in dollars.
    final fixture = await pump(
      tester,
      (context, services) => ExpenseActions.dispatch(
        context,
        services,
        'co1',
        _expense('e1', '100.50', '2026-12-03', clientId: 'c1'),
        ExpenseAction.invoiceExpense,
      ),
      defaultMarkup: '10',
      companySettings: const {'currency_id': '11'},
      seed: (f) async {
        await _seedCurrencies(f.services);
        await f.db.groupSettingDao.upsertAll([
          GroupSettingsCompanion.insert(
            id: 'G1',
            companyId: 'co1',
            name: 'Dollar clients',
            updatedAt: 1,
            payload: jsonEncode({
              'id': 'G1',
              'name': 'Dollar clients',
              'settings': {'currency_id': '1'},
            }),
          ),
        ]);
        await f.db.clientDao.upsertAll([
          ClientsCompanion.insert(
            id: 'c1',
            companyId: 'co1',
            updatedAt: 1,
            payload: jsonEncode({
              'id': 'c1',
              'name': 'Acme',
              'group_settings_id': 'G1',
              'settings': <String, Object?>{},
            }),
            name: 'Acme',
            number: '',
            email: '',
            displayName: 'Acme',
            balance: '0',
          ),
        ]);
      },
    );
    final draft = takeDraft(fixture);
    expect(draft.lineItems.single.cost, Decimal.parse('110.55'));
    expect(find.textContaining('110.55'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('Invoice project bills its expenses at the default markup, '
      'laid out as remembered, and offers Remove', (tester) async {
    final fixture = await pump(
      tester,
      (context, services) => ProjectActions.invoiceProjects(
        context,
        services,
        'co1',
        [Project.fromApi(const ProjectApi(id: 'p1', name: 'Site'))],
      ),
      defaultMarkup: '10',
      rememberedLines: 'by_date',
      seed: (f) => f.db.expenseDao.upsert(
        ExpensesCompanion.insert(
          id: 'e1',
          companyId: 'co1',
          updatedAt: 1,
          invoiceId: const Value(''),
          projectId: const Value('p1'),
          shouldBeInvoiced: const Value(true),
          payload: jsonEncode({
            'id': 'e1',
            'project_id': 'p1',
            'public_notes': 'Flight',
            'should_be_invoiced': true,
            'invoice_id': '',
            'amount': 412,
            'date': '2026-12-03',
            'updated_at': 1,
          }),
        ),
      ),
    );
    final line = takeDraft(fixture).lineItems.single;
    expect(line.expenseId, 'e1');
    expect(line.cost, Decimal.parse('453.2'));
    expect(line.notes, contains('project-header'));
    expect(find.textContaining('Added with your 10% markup'), findsOneWidget);
    expect(find.text('REMOVE'), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('end to end: the real invoice editor takes the draft, and '
      'Remove takes the markup off its line', (tester) async {
    await pump(tester, invoiceOne, defaultMarkup: '10', realEditor: true);
    bool showsCost(String digits) => find
        .byWidgetPredicate(
          (w) =>
              (w is EditableText && w.controller.text.contains(digits)) ||
              (w is Text && (w.data ?? '').contains(digits)),
        )
        .evaluate()
        .isNotEmpty;
    expect(showsCost('453.2'), isTrue);

    await tester.tap(find.text('REMOVE'));
    await _settle(tester);
    expect(showsCost('453.2'), isFalse);
    expect(showsCost('412'), isTrue);
    await _dispose(tester);
  });

  testWidgets('Add to invoice (one expense) lands its line, markup and '
      'heading in the real editor', (tester) async {
    await pump(
      tester,
      (context, services) => ExpenseActions.dispatch(
        context,
        services,
        'co1',
        _expense('e1', '412', '2026-12-03', clientId: 'c1'),
        ExpenseAction.addToInvoice,
      ),
      defaultMarkup: '10',
      rememberedLines: 'by_category',
      seed: _seedInvoice,
    );
    // The dialog: pick the invoice; the markup starts at the default.
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    await tester.tap(find.text('Add To Invoice').last);
    await _settle(tester);

    expect(find.byType(InvoiceEditScreen), findsOneWidget);
    expect(_shows('453.2'), isTrue, reason: 'the marked-up price');
    expect(_shows('Uncategorized'), isTrue, reason: 'the heading');
    expect(_shows('Expense e1'), isTrue);
    await _dispose(tester);
  });

  for (final lines in ['per_expense', 'by_category']) {
    for (final (typed, bulk) in [
      ('Parking at the site', false),
      ('Parking at the site', true),
      ('', false),
    ]) {
      testWidgets('Add to invoice, $lines, ${bulk ? 'bulk' : 'one'}: '
          '${typed.isEmpty ? 'a cleared description' : 'a typed one'} is what '
          'the line says', (tester) async {
        final expense = _expense('e1', '412', '2026-12-03', clientId: 'c1');
        await pump(
          tester,
          (context, services) => bulk
              ? ExpenseActions.addExpensesToInvoice(context, services, 'co1', [
                  expense,
                ])
              : ExpenseActions.dispatch(
                  context,
                  services,
                  'co1',
                  expense,
                  ExpenseAction.addToInvoice,
                ),
          rememberedLines: lines,
          seed: _seedInvoice,
          size: const Size(1400, 1600),
        );
        await tester.enterText(
          find.byKey(const ValueKey('expense_line_e1')),
          typed,
        );
        await _settle(tester);
        await tester.tap(find.byType(TextField).first);
        await _settle(tester);
        await tester.tap(find.textContaining('INV-0143').last);
        await _settle(tester);
        await tester.tap(find.text('Add To Invoice').last);
        await _settle(tester);

        expect(find.byType(InvoiceEditScreen), findsOneWidget);
        expect(_shows('412'), isTrue, reason: 'the line is there');
        expect(_shows('Expense e1'), isFalse, reason: 'its own notes');
        if (typed.isNotEmpty) expect(_shows(typed), isTrue);
        await _dispose(tester);
      });
    }
  }

  testWidgets('Add to invoice with the expense already on it holds Add back '
      'and says so', (tester) async {
    await pump(
      tester,
      (context, services) => ExpenseActions.dispatch(
        context,
        services,
        'co1',
        _expense('e1', '412', '2026-12-03', clientId: 'c1'),
        ExpenseAction.addToInvoice,
      ),
      seed: (f) => _seedInvoice(f, withExpense: 'e1'),
      homeToasts: true,
    );
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    expect(
      find.text('This expense is already on this invoice.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add To Invoice').last);
    await _settle(tester);
    expect(find.byType(InvoiceEditScreen), findsNothing);
    // Still open: Add added nothing.
    expect(
      find.text('This expense is already on this invoice.'),
      findsOneWidget,
    );
    await _dispose(tester);
  });

  testWidgets('on a phone the markup toast also says what the others would '
      'have, and names no amounts across two currencies', (tester) async {
    Expense inCurrency(String id, String currencyId) => Expense.fromApi(
      ExpenseApi(
        id: id,
        amount: '10',
        currencyId: currencyId,
        shouldBeInvoiced: true,
        publicNotes: id,
      ),
    );
    await pump(
      tester,
      (context, _) => ExpenseActions.invoiceExpenses(context, [
        inCurrency('e1', '1'),
        inCurrency('e2', '3'),
        // Already invoiced: skipped.
        Expense.fromApi(
          const ExpenseApi(id: 'e3', invoiceId: 'i9', shouldBeInvoiced: true),
        ),
      ]),
      defaultMarkup: '10',
      size: const Size(390, 844),
    );
    expect(find.text('Added with your 10% markup.'), findsOneWidget);
    expect(find.textContaining('→'), findsNothing);
    expect(find.textContaining('2 of 3'), findsOneWidget);
    expect(
      find.textContaining(
        _strings('expense_currency_mismatch').split(' ').take(3).join(' '),
      ),
      findsOneWidget,
    );
    await _dispose(tester);
  });

  testWidgets('right to left: the amounts are isolated and the arrow turns', (
    tester,
  ) async {
    await pump(
      tester,
      invoiceOne,
      defaultMarkup: '10',
      rtl: true,
      companySettings: const {'currency_id': '1'},
      seed: (f) => _seedCurrencies(f.services),
    );
    final message = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((t) => t.contains('Added with your'));
    expect(message, contains('←'));
    expect(message, isNot(contains('→')));
    expect(
      RegExp('\u2066[^\u2069]*412[^\u2069]*\u2069').hasMatch(message),
      isTrue,
    );
    expect(
      RegExp('\u2066[^\u2069]*453[^\u2069]*\u2069').hasMatch(message),
      isTrue,
    );
    await _dispose(tester);
  });

  testWidgets('with no default: no markup and nothing to say', (tester) async {
    final fixture = await pump(tester, invoiceOne);
    final draft = takeDraft(fixture);
    expect(draft.lineItems.single.cost, Decimal.parse('412'));
    expect(draft.lineItems.single.notes, 'Expense e1');
    expect(find.textContaining('markup'), findsNothing);
    expect(find.text('REMOVE'), findsNothing);
    await _dispose(tester);
  });

  testWidgets('several expenses: laid out as last chosen on the device', (
    tester,
  ) async {
    final fixture = await pump(
      tester,
      (context, _) => ExpenseActions.invoiceExpenses(context, [
        _expense('e2', '38.20', '2026-12-04'),
        _expense('e1', '412', '2026-12-03'),
      ]),
      rememberedLines: 'by_date',
    );
    final lines = takeDraft(fixture).lineItems;
    // One line each, in date order, each under its date.
    expect(lines.map((l) => l.expenseId), ['e1', 'e2']);
    expect(lines[0].notes, contains('project-header'));
    expect(lines[1].notes, contains('project-header'));
    await _dispose(tester);
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}

/// Invoice INV-0143 for client c1, holding [withExpense]'s line when given.
Future<void> _seedInvoice(ShellFixture f, {String? withExpense}) async {
  await f.db.clientDao.upsertAll([
    ClientsCompanion.insert(
      id: 'c1',
      companyId: 'co1',
      updatedAt: 1,
      payload: jsonEncode({
        'id': 'c1',
        'name': 'Acme',
        'settings': <String, Object?>{},
      }),
      name: 'Acme',
      number: '',
      email: '',
      displayName: 'Acme',
      balance: '0',
    ),
  ]);
  await f.db.invoiceDao.upsert(
    InvoicesCompanion.insert(
      id: 'i1',
      companyId: 'co1',
      updatedAt: 1,
      clientId: const Value('c1'),
      number: const Value('INV-0143'),
      statusId: const Value('1'),
      payload: jsonEncode({
        'id': 'i1',
        'number': 'INV-0143',
        'client_id': 'c1',
        'status_id': '1',
        'line_items': [
          if (withExpense != null)
            {
              'expense_id': withExpense,
              'notes': 'Already here',
              'cost': 5,
              'quantity': 1,
            },
        ],
      }),
    ),
  );
}

/// Whether the screen shows [text] in a label or a field.
bool _shows(String text) => find
    .byWidgetPredicate(
      (w) =>
          (w is EditableText && w.controller.text.contains(text)) ||
          (w is Text &&
              (w.data ?? w.textSpan?.toPlainText() ?? '').contains(text)) ||
          (w is RichText && w.text.toPlainText().contains(text)),
    )
    .evaluate()
    .isNotEmpty;

String _strings(String key) => pendingStrings()[key] ?? enStrings()[key]!;
