import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/product_dao.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';

import '../shell/_shell_test_helpers.dart';

/// "Create «filter»" in the Add-items picker (invoiceninja/ui#3384): the
/// typed text names no product, so the picker offers to make one — with a
/// price, not as a $0 catalog entry — and selects it.
void main() {
  Future<ShellFixture> pumpPicker(
    WidgetTester tester, {
    String permissions = '',
    bool isAdmin = true,
    bool vendorDoc = false,
    Future<void> Function(ShellFixture fixture)? seed,
    // Before the picker opens, which reads the company once.
    Future<void> Function(ShellFixture fixture)? seedFirst,
  }) async {
    Future<ShellFixture> build() => buildFixture(
      companies: [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          isAdmin: isAdmin,
          isOwner: isAdmin,
          permissions: permissions,
        ),
      ],
      closeStreamsSynchronously: seedFirst != null,
    );
    // Seeded first, it is built in real time: a store opened in the test's
    // fake zone never finishes a write made outside it.
    final fixture = seedFirst == null
        ? await build()
        : (await tester.runAsync(() async {
            final fixture = await build();
            await seedFirst(fixture);
            return fixture;
          }))!;
    addTearDown(
      seedFirst == null
          ? fixture.dispose
          : () => tester.runAsync(fixture.dispose),
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: LineItemPickerBody(
            companyId: 'co1',
            clientId: '',
            showTasksAndExpenses: false,
            invoiceInclusive: false,
            excludedTaskIds: const {},
            excludedExpenseIds: const {},
            formatter: null,
            vendorDoc: vendorDoc,
          ),
        ),
      ),
    );
    await _settle(tester);
    if (seed != null) {
      await tester.runAsync(() => seed(fixture));
      await _settle(tester);
    }
    return fixture;
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    // The product search is debounced.
    await tester.pump(const Duration(milliseconds: 500));
    await _settle(tester);
  }

  testWidgets('a name that matches no product offers to create it', (
    tester,
  ) async {
    await pumpPicker(tester);
    await search(tester, 'Widget');

    expect(find.text('Create "Widget"'), findsOneWidget);
    await _disposeTree(tester);
  });

  // User feedback: `s22 120hz` must find "Samsung Galaxy S22 … 120Hz Screen".
  testWidgets('every word matches, in any order, best match first', (
    tester,
  ) async {
    await pumpPicker(tester, seed: _seedProducts);
    await search(tester, '120hz s22');

    // The Samsung key holds both words, so it leads S22-SCR (which sorts
    // first by key but matches 120hz only through its notes).
    final samsung = find.text('Samsung Galaxy S22 5G OLED 120Hz Screen (TCGJ)');
    final scr = find.text('S22-SCR');
    expect(samsung, findsOneWidget);
    expect(scr, findsOneWidget);
    expect(tester.getTopLeft(samsung).dy, lessThan(tester.getTopLeft(scr).dy));
    expect(find.text('Samsung Galaxy S23 OLED 120Hz Screen'), findsNothing);
    // Not an exact name, so it can still be created.
    expect(find.text('Create "120hz s22"'), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('an exact name with extra spaces is not offered as a create', (
    tester,
  ) async {
    await pumpPicker(tester, seed: _seedProducts);
    await search(tester, 's22-scr  ');
    expect(find.textContaining('Create "'), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('without create rights there is no create row', (tester) async {
    await pumpPicker(tester, isAdmin: false, permissions: 'view_product');
    await search(tester, 'Widget');

    expect(find.byKey(const Key('picker_create_product')), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('creating asks for a price and selects the new product', (
    tester,
  ) async {
    final fixture = await pumpPicker(tester);
    await search(tester, 'Widget');

    await tester.tap(find.text('Create "Widget"'));
    await _settle(tester);
    expect(find.text('New Product'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Price'), '12.50');
    await tester.tap(find.text('Save'));
    await _settle(tester);

    final products = await tester.runAsync(
      () => fixture.services.products.watchPage(companyId: 'co1').first,
    );
    final created = products!.singleWhere((p) => p.productKey == 'Widget');
    expect(created.price.toString(), '12.5');

    // Selected straight away, and the create row is gone — the name exists.
    final row = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Widget'),
    );
    expect(row.value, isTrue);
    expect(find.text('Create "Widget"'), findsNothing);
    await _disposeTree(tester);
  });

  // Beta feedback: a purchase order buys the product, so the amount typed
  // here is its cost — and the cost is what the order's line is filled with.
  testWidgets('on a purchase order, creating asks for the cost', (
    tester,
  ) async {
    final fixture = await pumpPicker(tester, vendorDoc: true);
    await search(tester, 'Widget');

    await tester.tap(find.text('Create "Widget"'));
    await _settle(tester);
    // The sale price is offered beside the cost (beta feedback); left blank
    // it stays zero.
    expect(find.widgetWithText(TextField, 'Price'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Cost'), '7.50');
    await tester.tap(find.text('Save'));
    await _settle(tester);

    final products = await tester.runAsync(
      () => fixture.services.products.watchPage(companyId: 'co1').first,
    );
    final created = products!.singleWhere((p) => p.productKey == 'Widget');
    expect(created.cost.toString(), '7.5');
    expect(created.price.toString(), '0');
    await _disposeTree(tester);
  });

  // Beta feedback: a long item name could not be read in the picker. A row
  // gets two lines, and ticking it shows the whole name — the phone's answer
  // to a hover tooltip.
  testWidgets('ticking a row shows its whole name', (tester) async {
    await pumpPicker(tester, seed: _seedProducts);
    const name = 'Samsung Galaxy S22 5G OLED 120Hz Screen (TCGJ)';
    Text title() => tester.widget<Text>(find.text(name));

    expect(title().maxLines, 2);
    await tester.tap(find.text(name));
    await _settle(tester);
    expect(title().maxLines, isNull);
    await _disposeTree(tester);
  });

  // Beta feedback, 2026-12-06: article numbers, kept in a product's custom
  // field, are the order a quote is built in — not the items' names.
  testWidgets("Add Items can be sorted by a product's custom field, and "
      'remembers it', (tester) async {
    Future<void> seed(ShellFixture fixture) async {
      await (fixture.db.update(
        fixture.db.companies,
      )..where((c) => c.id.equals('co1'))).write(
        CompaniesCompanion(
          customFields: Value(jsonEncode({'product2': 'Article No'})),
        ),
      );
      await fixture.db.productDao.upsertAll([
        for (final (key, article) in [
          ('Assistant', '10'),
          ('Camera', '9'),
          ('Drone', ''),
          ('Editing', '100'),
        ])
          ProductsCompanion.insert(
            id: key,
            companyId: 'co1',
            productKey: key,
            notes: '',
            price: '0',
            cost: '0',
            quantity: '1',
            customValue2: Value(article),
            updatedAt: 1,
            payload: jsonEncode({
              'id': key,
              'product_key': key,
              'custom_value2': article,
              'updated_at': 1,
            }),
          ),
      ]);
    }

    List<String> listed() {
      final keys = ['Assistant', 'Camera', 'Drone', 'Editing'];
      keys.sort(
        (a, b) => tester
            .getTopLeft(find.text(a))
            .dy
            .compareTo(tester.getTopLeft(find.text(b)).dy),
      );
      return keys;
    }

    final fixture = await pumpPicker(tester, seedFirst: seed);
    expect(listed(), ['Assistant', 'Camera', 'Drone', 'Editing']);

    await tester.tap(find.byKey(const Key('picker_sort')));
    await _settle(tester);
    await tester.tap(find.text('Article No').last);
    await _settle(tester);
    // As numbers, and a product without one last.
    expect(listed(), ['Camera', 'Assistant', 'Editing', 'Drone']);
    expect(
      fixture.services.devicePrefs.read(DevicePrefKeys.productPickerSort),
      ProductFieldIds.custom2,
    );
    await _disposeTree(tester);
  });
}

Future<void> _seedProducts(ShellFixture fixture) =>
    fixture.db.productDao.upsertAll([
      for (final (id, key, notes) in [
        ('p1', 'S22-SCR', 'OLED 120Hz panel'),
        ('p2', 'Samsung Galaxy S22 5G OLED 120Hz Screen (TCGJ)', ''),
        ('p3', 'Samsung Galaxy S23 OLED 120Hz Screen', ''),
      ])
        ProductsCompanion.insert(
          id: id,
          companyId: 'co1',
          productKey: key,
          notes: notes,
          price: '0',
          cost: '0',
          quantity: '1',
          updatedAt: 1,
          // The row renders the decoded payload, not the columns.
          payload: jsonEncode({
            'id': id,
            'product_key': key,
            'notes': notes,
            'updated_at': 1,
          }),
        ),
    ]);

/// `pumpAndSettle` never settles over a live Drift watch stream — step the
/// clock instead, letting the real async work run between frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Tear the subtree down inside the test body so the Drift watches' close
/// timers fire before the binding's end-of-test `!timersPending` check (see
/// `entity_list_pull_to_refresh_test.dart`).
Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
