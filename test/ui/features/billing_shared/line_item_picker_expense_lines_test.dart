import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_result.dart';

import '../shell/_shell_test_helpers.dart';

/// The Add items sheet's Expense lines strip: shown while expenses are
/// picked, with how they become lines (remembered on the device) and the
/// markup they are billed at (from the user's default, changeable here).
void main() {
  Future<({ShellFixture fixture, Future<LineItemPickerResult?> result})>
  openPicker(
    WidgetTester tester, {
    String? defaultMarkup,
    String? rememberedLines,
    Size size = const Size(1200, 900),
    Future<void> Function(ShellFixture fixture)? seed,
  }) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: _server(),
    );
    addTearDown(fixture.dispose);
    if (seed != null) {
      await seed(fixture);
    } else {
      await _expense(fixture, 'e1', 'Flight', amount: 412, date: '2026-12-03');
      await _expense(fixture, 'e2', 'Taxi', amount: 38.2, date: '2026-12-04');
    }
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
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Future<LineItemPickerResult?> result;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showDialog<LineItemPickerResult>(
              context: context,
              builder: (_) => Dialog(
                // A phone's sheet is the screen's width.
                insetPadding: size.width < 600
                    ? EdgeInsets.zero
                    : const EdgeInsets.all(40),
                child: SizedBox(
                  width: size.width < 600 ? size.width : 720,
                  child: LineItemPickerBody(
                    companyId: 'co1',
                    clientId: '',
                    showTasksAndExpenses: true,
                    invoiceInclusive: false,
                    excludedTaskIds: const {},
                    excludedExpenseIds: const {},
                    formatter: null,
                    maxHeight: size.height * 0.9,
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.textContaining('Expenses').first);
    await _settle(tester);
    return (fixture: fixture, result: result);
  }

  Future<void> pickBoth(WidgetTester tester) async {
    await tester.tap(find.text('Flight'));
    await _settle(tester);
    await tester.tap(find.text('Taxi'));
    await _settle(tester);
  }

  FilledButton addButton(WidgetTester tester) => tester.widget<FilledButton>(
    find.ancestor(of: find.text('Add'), matching: find.byType(FilledButton)),
  );

  testWidgets('the strip shows only while expenses are picked, starts at the '
      'default markup, and a grouping is remembered', (tester) async {
    final opened = await openPicker(tester, defaultMarkup: '10');
    expect(find.byKey(const Key('expense_lines_button')), findsNothing);

    await pickBoth(tester);
    expect(find.byKey(const Key('expense_lines_button')), findsOneWidget);
    expect(find.text('2 expenses → 2 lines'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('expense_markup_field')))
          .controller!
          .text,
      '10',
    );

    await tester.tap(find.byKey(const Key('expense_lines_button')));
    await _settle(tester);
    // Each choice says how many headings it prints: two dates.
    expect(find.text('2 headings'), findsNWidgets(1));
    await tester.tap(find.byKey(const Key('expense_lines_by_date')));
    await _settle(tester);
    expect(
      opened.fixture.services.devicePrefs.read(
        DevicePrefKeys.invoiceExpenseLines,
      ),
      'by_date',
    );

    await tester.tap(find.text('Add'));
    await _settle(tester);
    final lines = (await opened.result)!.lineItems;
    // One line per expense, each its own, headed by its date, at the
    // markup, rounded to the currency.
    expect(lines.map((l) => l.expenseId), ['e1', 'e2']);
    expect(lines.map((l) => l.cost), [
      Decimal.parse('453.2'),
      Decimal.parse('42.02'),
    ]);
    expect(lines[0].notes, contains('2026-12-03'));
    expect(lines[1].notes, contains('2026-12-04'));
    await _disposeTree(tester);
  });

  testWidgets('a remembered grouping comes back; no default is no markup', (
    tester,
  ) async {
    final opened = await openPicker(tester, rememberedLines: 'by_date');
    await pickBoth(tester);
    expect(find.text('Grouped by date'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await _settle(tester);
    final lines = (await opened.result)!.lineItems;
    expect(lines.map((l) => l.cost), [
      Decimal.parse('412'),
      Decimal.parse('38.2'),
    ]);
    expect(lines[0].notes, contains('2026-12-03'));
    await _disposeTree(tester);
  });

  testWidgets('an invalid markup says why and holds Add back', (tester) async {
    await openPicker(tester, defaultMarkup: '10');
    await pickBoth(tester);
    expect(addButton(tester).onPressed, isNotNull);

    await tester.enterText(find.byKey(const Key('expense_markup_field')), '-5');
    await _settle(tester);
    expect(find.text('Enter a percent from 0 to 1000.'), findsOneWidget);
    expect(addButton(tester).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('expense_markup_field')), '');
    await _settle(tester);
    expect(find.text('2 expenses → 2 lines'), findsOneWidget);
    expect(addButton(tester).onPressed, isNotNull);
    await _disposeTree(tester);
  });

  for (final size in const [Size(1200, 900), Size(390, 844)]) {
    testWidgets('the strip fits at twice the text size, ${size.width} wide', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openPicker(tester, defaultMarkup: '10', size: size);
      await pickBoth(tester);
      expect(find.byKey(const Key('expense_lines_button')), findsOneWidget);
      if (size.width < 600) {
        await tester.tap(find.byKey(const Key('expense_lines_button')));
        await _settle(tester);
      }
      expect(tester.takeException(), isNull);
      await _disposeTree(tester);
    });
  }

  testWidgets('an archived category is named, and a nameless vendor is never '
      'headed by its id', (tester) async {
    Future<void> seed(ShellFixture f) async {
      await f.db.expenseCategoryDao.upsert(
        ExpenseCategoriesCompanion.insert(
          id: 'c_old',
          companyId: 'co1',
          updatedAt: 1,
          payload: '{}',
          name: const Value('Travel'),
          archivedAt: const Value(1),
        ),
      );
      await f.db.vendorDao.upsert(
        VendorsCompanion.insert(
          id: 'v_blank',
          companyId: 'co1',
          updatedAt: 1,
          payload: '{}',
          name: '',
          number: '',
          idNumber: '',
          vatNumber: '',
          city: '',
          countryId: '',
          currencyId: '',
          phone: '',
          displayName: '',
        ),
      );
      await _expense(
        f,
        'e1',
        'Flight',
        amount: 412,
        date: '2026-12-03',
        categoryId: 'c_old',
        vendorId: 'v_blank',
      );
      await _expense(f, 'e2', 'Taxi', amount: 38.2, date: '2026-12-04');
    }

    for (final (grouping, headings) in const [
      ('by_category', ['Travel', 'Uncategorized']),
      ('by_vendor', ['Unnamed vendor', 'No vendor']),
    ]) {
      final opened = await openPicker(
        tester,
        rememberedLines: grouping,
        seed: seed,
      );
      await pickBoth(tester);
      await tester.tap(find.text('Add'));
      await _settle(tester);
      final lines = (await opened.result)!.lineItems;
      expect(lines.map((l) => l.expenseId), ['e1', 'e2'], reason: grouping);
      for (final (i, heading) in headings.indexed) {
        expect(
          lines[i].notes,
          startsWith('<div class="project-header">$heading</div>'),
          reason: grouping,
        );
      }
      expect(lines.any((l) => l.notes.contains('v_blank')), isFalse);
      await _disposeTree(tester);
    }
  });

  testWidgets('right to left, the phone strip keeps "+10%" together and its '
      'arrow turns', (tester) async {
    final fixture = await buildFixture(
      companies: [FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Directionality(
          textDirection: TextDirection.rtl,
          child: ExpenseLinesStrip(
            grouping: ExpenseLineGrouping.byDate,
            expenseCount: 2,
            headingCountFor: (_) => 2,
            onGroupingChanged: (_) {},
            markupText: '10',
            onMarkupChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Grouped by date · \u2066+10%\u2069'), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('the phone sheet says each expense is marked invoiced only on '
      'an invoice', (tester) async {
    final fixture = await buildFixture(
      companies: [FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The server links an expense line's expense only on an invoice's save
    // (BaseRepository::save → linkEntities), never a quote's or credit's.
    for (final linksExpenses in [true, false]) {
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          Material(
            child: ExpenseLinesStrip(
              grouping: ExpenseLineGrouping.perExpense,
              expenseCount: 2,
              headingCountFor: (_) => 0,
              onGroupingChanged: (_) {},
              markupText: '',
              onMarkupChanged: (_) {},
              linksExpenses: linksExpenses,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('expense_lines_button')));
      await _settle(tester);
      expect(
        find.textContaining('marked invoiced'),
        linksExpenses ? findsOneWidget : findsNothing,
        reason: 'linksExpenses: $linksExpenses',
      );
      await _disposeTree(tester);
    }
  });

  testWidgets('on a phone one control opens a sheet with both choices', (
    tester,
  ) async {
    final opened = await openPicker(
      tester,
      defaultMarkup: '10',
      size: const Size(390, 844),
    );
    await pickBoth(tester);
    // One control, carrying both: no inline markup box.
    expect(find.byKey(const Key('expense_markup_field')), findsNothing);
    expect(find.text('One per expense · +10%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('expense_lines_button')));
    await _settle(tester);
    expect(
      find.byKey(const Key('expense_lines_radio_by_vendor')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('expense_markup_field')), findsOneWidget);

    await tester.tap(find.byKey(const Key('expense_lines_radio_by_vendor')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('expense_markup_field')), '5');
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const Key('expense_lines_done')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('expense_lines_done')));
    await _settle(tester);

    expect(find.text('Grouped by vendor · +5%'), findsOneWidget);
    expect(
      opened.fixture.services.devicePrefs.read(
        DevicePrefKeys.invoiceExpenseLines,
      ),
      'by_vendor',
    );
    expect(tester.takeException(), isNull);
    await _disposeTree(tester);
  });
}

http.Client _server() => MockClient((request) async {
  if (request.method == 'GET' &&
      request.url.queryParameters.containsKey('client_status')) {
    return http.Response(
      jsonEncode({
        'data': <Object>[],
        'meta': {
          'pagination': {
            'total': 0,
            'count': 0,
            'per_page': 50,
            'current_page': 1,
            'total_pages': 1,
          },
        },
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
  throw http.ClientException('offline (test fixture)');
});

Future<void> _expense(
  ShellFixture f,
  String id,
  String notes, {
  required num amount,
  required String date,
  String categoryId = '',
  String vendorId = '',
}) => f.db.expenseDao.upsert(
  ExpensesCompanion.insert(
    id: id,
    companyId: 'co1',
    updatedAt: 1,
    invoiceId: const Value(''),
    shouldBeInvoiced: const Value(true),
    categoryId: Value(categoryId),
    vendorId: Value(vendorId),
    payload: jsonEncode({
      'id': id,
      'category_id': categoryId,
      'vendor_id': vendorId,
      'public_notes': notes,
      'should_be_invoiced': true,
      'invoice_id': '',
      'amount': amount,
      'date': date,
      'updated_at': 1,
    }),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
