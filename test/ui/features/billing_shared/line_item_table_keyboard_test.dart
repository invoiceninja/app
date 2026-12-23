// The keyboard in the desktop line-item table (invoiceninja/app#236, #238):
// Enter picks the highlighted product and moves on to what is left to enter;
// Tab keeps the name as typed, as in React, and still works after Escape has
// closed the list. Up and down move between the lines' prices, quantities
// and discounts, as in a spreadsheet.

import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/core/widgets/focus_owner_keeper.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart';

import '../shell/_shell_test_helpers.dart';

List<LineItem> _items = const [];

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

/// The table under a [FocusOwnerKeeper], as the editor has it: the keeper
/// claims focus nobody holds, in the same frame the table moves it to the next
/// cell. Without one here, every test below passed while Enter lost the caret
/// in the app (invoiceninja/app#267).
class _HostState extends State<_Host> {
  final _page = FocusNode(debugLabel: 'page', skipTraversal: true);

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusOwnerKeeper(
    node: _page,
    child: Focus(
      focusNode: _page,
      child: LineItemTableDesktop(
        companyId: 'co1',
        items: _items,
        onChanged: (next) => setState(() => _items = next),
        newItemFactory: emptyLineItem,
        config: const LineItemColumnConfig(),
      ),
    ),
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

Future<void> _pump(
  WidgetTester tester,
  List<LineItem> items, {
  (String key, String custom1, String notes)? custom,
  bool fillProducts = false,
}) async {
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
  if (fillProducts) {
    await tester.runAsync(
      () => fixture.db
          .update(fixture.db.companies)
          .write(const CompaniesCompanion(fillProducts: Value(true))),
    );
  }
  if (custom case (final key, final custom1, final notes)) {
    await tester.runAsync(
      () => fixture.db.productDao.upsert(
        ProductsCompanion.insert(
          id: 'p3',
          companyId: 'co1',
          productKey: key,
          notes: notes,
          price: '5',
          cost: '0',
          quantity: '1',
          customValue1: Value(custom1),
          updatedAt: 1,
          payload: jsonEncode({
            'id': 'p3',
            'product_key': key,
            'notes': notes,
            'price': 5,
            'custom_value1': custom1,
            'updated_at': 1,
          }),
        ),
      ),
    );
  }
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

  // A product found by its custom value (an article number), on the blank last
  // line of the document and on its only one (invoiceninja/app#267).
  // With Auto-fill products on and a description on the product, the line is
  // filled in and only the quantity is left to enter.
  for (final blank in [true, false]) {
    for (final (fill, notes) in [
      (false, 'Steel, 20 mm'),
      (true, ''),
      (true, 'Steel, 20 mm'),
    ]) {
      testWidgets('Enter picks a product found by its custom value and moves '
          'on: ${blank ? 'the blank last line' : 'a line already there'}, '
          'auto-fill ${fill ? 'on' : 'off'}, '
          '${notes.isEmpty ? 'no description' : 'a description'}', (
        tester,
      ) async {
        await _pump(
          tester,
          blank ? [_line('Mine', notes: 'One')] : [_line('')],
          custom: ('Bolt', '4711', notes),
          fillProducts: fill,
        );
        final first = blank ? 5 : 0;
        await _type(tester, first, '4711');
        await _enter(tester);
        final filled = fill && notes.isNotEmpty;
        expect(_items.last.productKey, 'Bolt');
        expect(_items.last.notes, filled ? notes : '');
        expect(_focusedCell(tester), first + (filled ? 3 : 1));
        await _teardown(tester);
      }, variant: TargetPlatformVariant.desktop());
    }
  }

  // A barcode scanner types its code and Enter in one go. The list on screen is
  // then still the one for the empty cell, whose first product went on the
  // line.
  group('Enter before the list has caught up with the typing', () {
    Future<void> rush(
      WidgetTester tester,
      String text, {
      Future<void> Function()? then,
    }) async {
      await _pump(
        tester,
        [_line('Mine', notes: 'One')],
        custom: ('Bolt', '4711', 'Steel, 20 mm'),
        fillProducts: true,
      );
      await tester.tap(_cells.at(5));
      await _settle(tester);
      await tester.enterText(_cells.at(5), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await then?.call();
      await _settle(tester);
    }

    testWidgets('picks what was typed, and moves on', (tester) async {
      await rush(tester, '4711');
      expect(_items, hasLength(2));
      expect(_items.last.productKey, 'Bolt');
      expect(_focusedCell(tester), 8);
      await _teardown(tester);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a second Enter picks once', (tester) async {
      await rush(
        tester,
        '4711',
        then: () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(_items, hasLength(2));
      expect(_items.last.productKey, 'Bolt');
      await _teardown(tester);
    }, variant: desktop);

    testWidgets('typing on drops it', (tester) async {
      await rush(
        tester,
        '4711',
        then: () => tester.enterText(_cells.at(5), 'Widget'),
      );
      expect(_items.last.productKey, 'Widget');
      expect(_focusedCell(tester), 5);
      await _teardown(tester);
    }, variant: desktop);

    testWidgets('leaving the cell keeps the name as typed', (tester) async {
      await rush(tester, '4711', then: () => tester.tap(_cells.at(1)));
      expect(_items.last.productKey, '4711');
      expect(_focusedCell(tester), 1);
      await _teardown(tester);
    }, variant: desktop);
  });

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
