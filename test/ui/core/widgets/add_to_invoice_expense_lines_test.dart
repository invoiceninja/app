import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/core/widgets/add_to_invoice_dialog.dart';

import '../../features/shell/_shell_test_helpers.dart';

/// The Add To Invoice dialog, opened for expenses (the Expenses list's bulk
/// action): how they become lines, remembered on the device, and the markup,
/// from the user's default and changeable for this bill.
Expense _expense(String id, String date) => Expense.fromApi(
  ExpenseApi(
    id: id,
    amount: '100',
    date: date,
    clientId: 'c1',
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
  open(WidgetTester tester, {String? defaultMarkup}) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async {
        throw http.ClientException('offline (test fixture)');
      }),
    );
    addTearDown(fixture.dispose);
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
        }),
      ),
    );
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<AddExpensesToInvoiceChoice?>? result;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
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
                expenses: [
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
