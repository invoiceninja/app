import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/line_item_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/core/widgets/add_to_invoice_dialog.dart';

import '../../../_localization_helper.dart'
    show kTestLocalizationsDelegates, kTestSupportedLocales;
import '../../features/shell/_shell_test_helpers.dart';

/// The Add To Invoice dialog, opened for expenses (the Expenses list's bulk
/// action): how they become lines, remembered on the device, and the markup,
/// from the user's default and changeable for this bill.
Expense _expense(String id, String date, {String currencyId = ''}) =>
    Expense.fromApi(
      ExpenseApi(
        id: id,
        amount: '100',
        date: date,
        clientId: 'c1',
        currencyId: currencyId,
        shouldBeInvoiced: true,
      ),
    );

void main() {
  Future<
    ({
      ShellFixture fixture,
      Future<AddExpensesToInvoiceChoice?> Function() result,
    })
  >
  open(
    WidgetTester tester, {
    String? defaultMarkup,
    List<String> onInvoice = const [],
    List<Expense>? expenses,
    bool rtl = false,
    Size size = const Size(1200, 1000),
    double textScale = 1,
  }) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          isAdmin: true,
          isOwner: true,
          settings: const {'currency_id': '1'},
        ),
      ],
      online: true,
      httpClient: MockClient((_) async {
        throw http.ClientException('offline (test fixture)');
      }),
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
    await fixture.services.vendors.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const VendorApi(id: 'v1', name: 'City Parking'),
    );
    await fixture.db.invoiceDao.upsert(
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
            for (final id in onInvoice)
              {'expense_id': id, 'cost': 5, 'quantity': 1},
          ],
        }),
      ),
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    Future<AddExpensesToInvoiceChoice?>? result;
    Widget app(Widget child) => rtl
        // The dialog is a route: the direction has to be above the navigator.
        ? Provider<Services>.value(
            value: fixture.services,
            child: MaterialApp(
              theme: buildInTheme(InTheme.light),
              localizationsDelegates: kTestLocalizationsDelegates,
              supportedLocales: kTestSupportedLocales,
              builder: (_, nav) =>
                  Directionality(textDirection: TextDirection.rtl, child: nav!),
              home: Scaffold(body: child),
            ),
          )
        : wrapWithShell(fixture.services, child);
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final services = context.read<Services>();
              final formatter = await services.formatterFor('co1');
              if (!context.mounted) return;
              result = showAddExpensesToInvoiceDialog(
                context,
                services: services,
                companyId: 'co1',
                clientId: 'c1',
                formatter: formatter,
                expenses:
                    expenses ??
                    [
                      _expense('e1', '2026-12-03'),
                      _expense('e2', '2026-12-04'),
                    ],
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    return (fixture: fixture, result: () => result!);
  }

  PrimaryButtonState primary(WidgetTester tester) => PrimaryButtonState(
    tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Add To Invoice').last,
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed !=
        null,
  );

  testWidgets('both choices: grouping remembered, markup from the default and '
      'changeable here', (tester) async {
    final opened = await open(tester, defaultMarkup: '10');
    expect(find.text('Expense lines'), findsOneWidget);
    expect(
      find.byKey(const Key('expense_lines_radio_by_date')),
      findsOneWidget,
    );
    expect(
      find.text(
        "Added to each expense's price. Your default is 10%, set in Expense "
        'Settings.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('expense_markup_field')))
          .controller!
          .text,
      '10',
    );

    await tester.tap(find.byKey(const Key('expense_lines_radio_by_date')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('expense_markup_field')), '15');
    await _settle(tester);

    // Pick the invoice.
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    expect(primary(tester).enabled, isTrue);

    await tester.tap(find.text('Add To Invoice').last);
    await _settle(tester);
    final choice = await opened.result();
    expect(choice!.invoice.id, 'i1');
    expect(choice.markup, Decimal.fromInt(15));
    expect(
      opened.fixture.services.devicePrefs.read(
        DevicePrefKeys.invoiceExpenseLines,
      ),
      'by_date',
    );
    await _dispose(tester);
  });

  testWidgets('each line says what it will read: typed text comes back, a '
      'cleared one blank, an untouched one not at all', (tester) async {
    Expense e(String id, String notes) => Expense.fromApi(
      ExpenseApi(
        id: id,
        amount: '100',
        clientId: 'c1',
        vendorId: 'v1',
        publicNotes: notes,
        shouldBeInvoiced: true,
      ),
    );
    final opened = await open(
      tester,
      size: const Size(1200, 1600),
      expenses: [e('e1', ''), e('e2', 'Courier'), e('e3', '')],
    );
    TextField field(String id) => tester.widget<TextField>(
      find.descendant(
        of: find.byKey(ValueKey('expense_line_$id')),
        matching: find.byType(TextField),
      ),
    );
    expect(field('e1').controller!.text, 'City Parking');
    expect(field('e2').controller!.text, 'Courier');
    expect(find.text('Suggested'), findsNWidgets(2));

    await tester.enterText(
      find.byKey(const ValueKey('expense_line_e1')),
      'Parking at the site',
    );
    await tester.enterText(find.byKey(const ValueKey('expense_line_e3')), '');
    await _settle(tester);
    expect(find.text('Suggested'), findsNothing);

    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    await tester.tap(find.text('Add To Invoice').last);
    await _settle(tester);
    expect((await opened.result())!.descriptions, {
      'e1': 'Parking at the site',
      'e3': '',
    });
    await _dispose(tester);
  });

  testWidgets('text typed and put back is untouched again: it follows the '
      'grouping and is not sent', (tester) async {
    final opened = await open(
      tester,
      size: const Size(1200, 1600),
      expenses: [
        Expense.fromApi(
          const ExpenseApi(
            id: 'e1',
            number: '0042',
            amount: '100',
            clientId: 'c1',
            vendorId: 'v1',
            shouldBeInvoiced: true,
          ),
        ),
      ],
    );
    final field = find.byKey(const ValueKey('expense_line_e1'));
    await tester.enterText(field, 'City Parkingx');
    await _settle(tester);
    expect(find.text('Suggested'), findsNothing);
    await tester.enterText(field, 'City Parking');
    await _settle(tester);
    expect(find.text('Suggested'), findsOneWidget);
    // Under the vendor's own heading, only the number is left to say.
    await tester.tap(find.byKey(const Key('expense_lines_radio_by_vendor')));
    await _settle(tester);
    expect(find.text('City Parking'), findsNothing);

    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    await tester.tap(find.text('Add To Invoice').last);
    await _settle(tester);
    expect((await opened.result())!.descriptions, isEmpty);
    await _dispose(tester);
  });

  testWidgets('nothing to suggest: blank on its own, its number under a '
      'heading, as the line will read', (tester) async {
    await open(
      tester,
      size: const Size(1200, 1600),
      expenses: [
        Expense.fromApi(
          const ExpenseApi(
            id: 'e1',
            number: '0042',
            amount: '100',
            clientId: 'c1',
            shouldBeInvoiced: true,
          ),
        ),
      ],
    );
    String text() => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(const ValueKey('expense_line_e1')),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;
    expect(text(), '');
    await tester.tap(find.byKey(const Key('expense_lines_radio_by_date')));
    await _settle(tester);
    expect(text(), '#0042');
    await _dispose(tester);
  });

  testWidgets('many expenses: five lines, the rest behind Show all', (
    tester,
  ) async {
    await open(
      tester,
      size: const Size(1200, 3000),
      expenses: [for (var i = 0; i < 9; i++) _expense('m$i', '2026-12-03')],
    );
    expect(find.byKey(const ValueKey('expense_line_m4')), findsOneWidget);
    expect(find.byKey(const ValueKey('expense_line_m5')), findsNothing);
    await tester.tap(find.text('Show all 9'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('expense_line_m8')), findsOneWidget);
    await _dispose(tester);
  });

  test('expensesNotOnInvoice leaves out what the invoice already holds', () {
    final e1 = _expense('e1', '2026-12-03');
    final e2 = _expense('e2', '2026-12-04');
    expect(expensesNotOnInvoice([e1, e2], null), [e1, e2]);
    final invoice = Invoice.fromApi(
      const InvoiceApi(
        id: 'i1',
        lineItems: [LineItemApi(expenseId: 'e1')],
      ),
    );
    expect(expensesNotOnInvoice([e1, e2], invoice), [e2]);
  });

  testWidgets('the count, total and headings leave out an expense already on '
      'the picked invoice', (tester) async {
    await open(tester, defaultMarkup: '10', onInvoice: ['e1']);
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    // e2 alone: one expense, one date heading under By date.
    expect(find.textContaining('1 expense → 1 line'), findsOneWidget);
    // On e2's own line, and as the total.
    expect(find.textContaining('110.00'), findsNWidgets(2));
    expect(find.text('1 heading'), findsNWidgets(3));
    expect(find.text('2 headings'), findsNothing);
    await _dispose(tester);
  });

  for (final width in [390.0, 360.0]) {
    testWidgets('a ${width.toInt()} px phone at twice the text size: the '
        'choices and their headings show, nothing throws', (tester) async {
      await open(tester, size: Size(width, 844), textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('One per expense'), findsOneWidget);
      expect(
        find.byKey(const Key('expense_lines_radio_by_vendor')),
        findsOneWidget,
      );
      // The count under each choice's help, not beside it.
      expect(find.text('No headings'), findsOneWidget);
      await _dispose(tester);
    });
  }

  testWidgets('every expense already on the picked invoice: Add waits and a '
      'line says why', (tester) async {
    await open(tester, defaultMarkup: '10', onInvoice: ['e1', 'e2']);
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    expect(
      find.text('These expenses are already on this invoice.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('expense_markup_field')), findsNothing);
    expect(primary(tester).enabled, isFalse);
    await _dispose(tester);
  });

  testWidgets('expenses in two currencies: the count, with no one total', (
    tester,
  ) async {
    await open(
      tester,
      defaultMarkup: '10',
      expenses: [
        _expense('e1', '2026-12-03', currencyId: '1'),
        _expense('e2', '2026-12-04', currencyId: '3'),
      ],
    );
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    final note = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((t) => t.contains('2 expenses'));
    expect(note, startsWith('2 expenses → 2 lines.\n'));
    expect(note, isNot(contains('220')));
    expect(primary(tester).enabled, isTrue);
    await _dispose(tester);
  });

  testWidgets('right to left: the total is isolated and the arrow turns', (
    tester,
  ) async {
    await open(tester, defaultMarkup: '10', rtl: true);
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    final note = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((t) => t.contains('2 expenses'));
    expect(note, contains('2 expenses ← 2 lines'));
    expect(
      RegExp('\u2066[^\u2069]*220[^\u2069]*\u2069').hasMatch(note),
      isTrue,
    );
    await _dispose(tester);
  });

  testWidgets('an invalid markup says why and holds Add back', (tester) async {
    await open(tester);
    await tester.tap(find.byType(TextField).first);
    await _settle(tester);
    await tester.tap(find.textContaining('INV-0143').last);
    await _settle(tester);
    expect(primary(tester).enabled, isTrue);

    await tester.enterText(
      find.byKey(const Key('expense_markup_field')),
      '2000',
    );
    await _settle(tester);
    expect(find.text('Enter a percent from 0 to 1000.'), findsOneWidget);
    expect(primary(tester).enabled, isFalse);
    await _dispose(tester);
  });
}

class PrimaryButtonState {
  const PrimaryButtonState(this.enabled);
  final bool enabled;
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
