// The keyboard in the desktop line-item table (invoiceninja/app#236, #238):
// Enter picks the highlighted product and moves on to what is left to enter;
// Tab keeps the name as typed, as in React, and still works after Escape has
// closed the list. Up and down move between the lines' prices, quantities
// and discounts, as in a spreadsheet.

import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart';

import '../shell/_shell_test_helpers.dart';

List<LineItem> _items = const [];

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  @override
  Widget build(BuildContext context) => LineItemTableDesktop(
    companyId: 'co1',
    items: _items,
    onChanged: (next) => setState(() => _items = next),
    newItemFactory: emptyLineItem,
    config: const LineItemColumnConfig(),
  );
}

LineItem _line(String key, {String notes = ''}) => emptyLineItem().copyWith(
  productKey: key,
  notes: notes,
  cost: Decimal.fromInt(10),
  quantity: Decimal.one,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _pump(WidgetTester tester, List<LineItem> items) async {
  _items = items;
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fixture = await buildFixture(
    companies: const [
      FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
    ],
  );
  addTearDown(fixture.dispose);
  await tester.runAsync(
    () => fixture.db.productDao.upsertAll([
      for (final (id, key) in [('p1', 'Advice'), ('p2', 'Widgetry')])
        ProductsCompanion.insert(
          id: id,
          companyId: 'co1',
          productKey: key,
          notes: '',
          price: '0',
          cost: '0',
          quantity: '1',
          updatedAt: 1,
          payload: jsonEncode({
            'id': id,
            'product_key': key,
            'notes': '',
            'updated_at': 1,
          }),
        ),
    ]),
  );
  await tester.pumpWidget(wrapWithShell(fixture.services, const _Host()));
  await _settle(tester);
}

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}

/// The cells of the table in reading order, five to a row: Item, Description,
/// Unit Cost, Quantity, Tax.
Finder get _cells => find.byType(EditableText);

int _focusedCell(WidgetTester tester) => tester
    .widgetList<EditableText>(_cells)
    .toList()
    .indexWhere((e) => e.focusNode.hasPrimaryFocus);

String _textOf(WidgetTester tester, int cell) =>
    tester.widget<EditableText>(_cells.at(cell)).controller.text;

Future<void> _type(WidgetTester tester, int cell, String text) async {
  await tester.tap(_cells.at(cell));
  await _settle(tester);
  await tester.enterText(_cells.at(cell), text);
  await _settle(tester);
}

Future<void> _enter(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await _settle(tester);
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('Tab keeps the typed name and goes to the description', (
    tester,
  ) async {
    await _pump(tester, [_line('')]);
    await _type(tester, 0, 'Widget');
    expect(find.text('Widgetry'), findsOneWidget, reason: 'the list is open');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _settle(tester);
    expect(_items.first.productKey, 'Widget');
    expect(_focusedCell(tester), 1);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Tab through a blank Item cell picks nothing', (tester) async {
    await _pump(tester, [_line('')]);
    await tester.tap(_cells.first);
    await _settle(tester);
    expect(find.text('Advice'), findsOneWidget, reason: 'the list is open');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _settle(tester);
    expect(_textOf(tester, 0), '');
    expect(_focusedCell(tester), 1);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Tab still moves on after Escape closed the list', (
    tester,
  ) async {
    await _pump(tester, [_line('')]);
    await _type(tester, 0, 'Widget');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(find.text('Widgetry'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _settle(tester);
    expect(_items.first.productKey, 'Widget');
    expect(_focusedCell(tester), 1);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Enter picks the product, then asks for the quantity', (
    tester,
  ) async {
    await _pump(tester, [_line('', notes: 'Filled in')]);
    await _type(tester, 0, 'Widget');
    await _enter(tester);
    expect(_items.first.productKey, 'Widgetry');
    expect(_focusedCell(tester), 3);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Enter on a line with no description asks for that first', (
    tester,
  ) async {
    await _pump(tester, [_line('')]);
    await _type(tester, 0, 'Widget');
    await _enter(tester);
    expect(_items.first.productKey, 'Widgetry');
    expect(_focusedCell(tester), 1);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('after Escape, Enter keeps the typed name and moves on', (
    tester,
  ) async {
    await _pump(tester, [_line('', notes: 'Filled in')]);
    await _type(tester, 0, 'Widget');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    await _enter(tester);
    expect(_items.first.productKey, 'Widget');
    expect(_focusedCell(tester), 3);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Enter runs along the numbers, then to the next line, and never '
      'picks a product nobody chose', (tester) async {
    await _pump(tester, [
      _line('Mine', notes: 'One'),
      _line('Yours', notes: 'Two'),
    ]);
    await tester.tap(_cells.at(2));
    await _settle(tester);
    await _enter(tester);
    expect(_focusedCell(tester), 3, reason: 'cost, then quantity');
    await _enter(tester);
    expect(_focusedCell(tester), 5, reason: "then the next line's item");
    // Its list is open on a product; this Enter only means "next".
    await _enter(tester);
    expect(_items.map((i) => i.productKey), ['Mine', 'Yours']);
    expect(_focusedCell(tester), 8);
    await _enter(tester);
    expect(_focusedCell(tester), 10, reason: 'the blank row');
    await _enter(tester);
    expect(_textOf(tester, 10), '', reason: 'the first product is not picked');
    expect(_focusedCell(tester), 10);
    expect(_items, hasLength(2));
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Enter from the blank row keeps the line and starts another', (
    tester,
  ) async {
    await _pump(tester, [_line('Mine', notes: 'One')]);
    await tester.enterText(_cells.at(7), '25');
    await tester.tap(_cells.at(8));
    await tester.pump();
    await _enter(tester);
    expect(_items, hasLength(2));
    expect(_items.last.cost, Decimal.fromInt(25));
    expect(_focusedCell(tester), 10);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('an arrow then Enter picks from a cell nothing was typed in', (
    tester,
  ) async {
    await _pump(tester, [_line('', notes: 'Filled in')]);
    await tester.tap(_cells.first);
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    await _enter(tester);
    expect(_items.first.productKey, 'Widgetry');
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('↑ / ↓ move to the same amount on the line above or below', (
    tester,
  ) async {
    await _pump(tester, [_line('Advice'), _line('Widgetry')]);
    // Five cells a row: Item, Description, Unit Cost, Quantity, Tax.
    await tester.tap(_cells.at(3));
    await _settle(tester);
    expect(_focusedCell(tester), 3);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    expect(_focusedCell(tester), 8, reason: "the second line's quantity");
    final second = tester.widget<EditableText>(_cells.at(8)).controller;
    expect(
      second.selection,
      TextSelection(baseOffset: 0, extentOffset: second.text.length),
      reason: 'selected, so typing replaces it',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    expect(_focusedCell(tester), 13, reason: 'the new line, at the bottom');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    expect(_focusedCell(tester), 13, reason: 'nothing below it');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await _settle(tester);
    expect(_focusedCell(tester), 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await _settle(tester);
    expect(_focusedCell(tester), 3, reason: 'nothing above the first line');

    // The price column too.
    await tester.tap(_cells.at(2));
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    expect(_focusedCell(tester), 7);
    await _teardown(tester);
  }, variant: desktop);

  testWidgets('Shift with an arrow, or an arrow in the description, stays', (
    tester,
  ) async {
    await _pump(tester, [_line('Advice'), _line('Widgetry')]);
    await tester.tap(_cells.at(3));
    await _settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await _settle(tester);
    expect(_focusedCell(tester), 3, reason: 'Shift selects in the field');

    await tester.tap(_cells.at(1));
    await _settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _settle(tester);
    expect(_focusedCell(tester), 1, reason: 'a description can have lines');
    await _teardown(tester);
  }, variant: desktop);
}
