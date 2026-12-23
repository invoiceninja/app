// The Item cell's product list shows each product's price, so two products
// with one name can be told apart (invoiceninja/app#269): the figure a pick
// fills in, and only with Show Product Details on.

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart';

import '../shell/_shell_test_helpers.dart';

List<LineItem> _items = const [];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// The table with its list open on two products called Service, at 80 and 120
/// (cost 30 and 40).
Future<void> _open(
  WidgetTester tester, {
  required bool details,
  bool vendorDoc = false,
}) async {
  _items = [emptyLineItem()];
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fixture = await buildFixture(
    companies: const [
      FakeCompany(id: 'co1', name: 'Co', settings: {'currency_id': '1'}),
    ],
  );
  addTearDown(fixture.dispose);
  // US dollars: `money` is blank for a currency the statics don't hold.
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
  await fixture.db.productDao.upsertAll([
    for (final (id, price, cost) in [('p1', 80, 30), ('p2', 120, 40)])
      ProductsCompanion.insert(
        id: id,
        companyId: 'co1',
        productKey: 'Service',
        notes: '',
        price: '$price',
        cost: '$cost',
        quantity: '1',
        updatedAt: 1,
        payload: jsonEncode({
          'id': id,
          'product_key': 'Service',
          'notes': '',
          'price': price,
          'cost': cost,
          'updated_at': 1,
        }),
      ),
  ]);
  await fixture.db
      .update(fixture.db.companies)
      .write(CompaniesCompanion(showProductDetails: Value(details)));
  await fixture.services.formatterFor('co1');
  await tester.pumpWidget(
    wrapWithShell(
      fixture.services,
      StatefulBuilder(
        builder: (context, setState) => LineItemTableDesktop(
          companyId: 'co1',
          items: _items,
          onChanged: (next) => setState(() => _items = next),
          newItemFactory: emptyLineItem,
          config: const LineItemColumnConfig(),
          vendorDoc: vendorDoc,
        ),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byType(EditableText).first);
  await _settle(tester);
  await tester.enterText(find.byType(EditableText).first, 'Serv');
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('two products with one name show their prices', (tester) async {
    await _open(tester, details: true);
    expect(find.text('Service'), findsNWidgets(2));
    expect(find.text(r'$80.00'), findsOneWidget);
    expect(find.text(r'$120.00'), findsOneWidget);
    await _close(tester);
  }, variant: desktop);

  testWidgets('a vendor document shows the cost, which is what it fills', (
    tester,
  ) async {
    await _open(tester, details: true, vendorDoc: true);
    expect(find.text(r'$30.00'), findsOneWidget);
    expect(find.text(r'$40.00'), findsOneWidget);
    expect(find.text(r'$80.00'), findsNothing);
    await _close(tester);
  }, variant: desktop);

  testWidgets('no price with Show Product Details off', (tester) async {
    await _open(tester, details: false);
    expect(find.text('Service'), findsNWidgets(2));
    expect(find.text(r'$80.00'), findsNothing);
    await _close(tester);
  }, variant: desktop);
}
