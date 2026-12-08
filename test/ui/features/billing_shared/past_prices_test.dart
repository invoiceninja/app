// What a client was charged for a product before, from a line's menu or its
// editor (invoiceninja/invoiceninja#11016).

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/line_item_api_model.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/domain/billing/past_prices.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_edit_dialog.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/past_prices_dialog.dart';

import '../shell/_shell_test_helpers.dart';

InvoiceApi _invoice(
  String id, {
  required String date,
  String status = '2',
  List<(String, num)> lines = const [('Widget', 10)],
}) => InvoiceApi(
  id: id,
  number: 'INV-$id',
  clientId: 'c1',
  statusId: status,
  date: date,
  updatedAt: 1,
  lineItems: [
    for (final (key, cost) in lines)
      LineItemApi(productKey: key, cost: cost, quantity: 2),
  ],
);

final _all = [
  _invoice('old', date: '2026-01-05', lines: [('Widget', 8)]),
  _invoice('new', date: '2026-11-05', lines: [('Other', 1), (' widget', 12)]),
  _invoice('draft', date: '2026-12-01', status: '1', lines: [('Widget', 99)]),
  _invoice('void', date: '2026-12-01', status: '5', lines: [('Widget', 98)]),
];

void main() {
  test('what was sent, the newest first, by the product', () {
    final invoices = _all.map(Invoice.fromApi).toList();
    List<String> ids(String key, {String exceptId = ''}) => [
      for (final p in pastPrices(invoices, productKey: key, exceptId: exceptId))
        '${p.invoiceId} ${p.price}',
    ];
    expect(ids('Widget'), ['new 12', 'old 8']);
    expect(ids('Widget', exceptId: 'new'), ['old 8']);
    expect(ids('Nothing'), isEmpty);
    expect(ids(' '), isEmpty);
    expect(
      pastPrices(invoices, productKey: 'widget', limit: 1).single.price,
      Decimal.fromInt(12),
    );
  });

  Future<ShellFixture> fixtureFor(
    WidgetTester tester, {
    bool isAdmin = true,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: isAdmin, isOwner: isAdmin),
      ],
    );
    addTearDown(fixture.dispose);
    // Here already, or its currency is fetched.
    await fixture.services.clients.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const ClientApi(id: 'c1', updatedAt: 1),
    );
    for (final invoice in _all) {
      await fixture.services.invoices.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: invoice,
      );
    }
    return fixture;
  }

  PastPricesSource? sourceFor(ShellFixture f, {String clientId = 'c1'}) =>
      PastPricesSource.of(
        f.services,
        companyId: 'co1',
        clientId: clientId,
        documentId: '',
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Past the timeout of a request the fixture never answers.
    await tester.pump(const Duration(minutes: 2));
  }

  testWidgets('there are none without a client, or for a user who may not '
      'see invoices', (tester) async {
    final f = await fixtureFor(tester);
    expect(sourceFor(f), isNotNull);
    expect(sourceFor(f, clientId: ''), isNull);
    expect(sourceFor(f, clientId: 'tmp_1'), isNull);
    final staff = await fixtureFor(tester, isAdmin: false);
    expect(sourceFor(staff), isNull);
  });

  testWidgets('a price picked from the row menu is the line\'s', (
    tester,
  ) async {
    final f = await fixtureFor(tester);
    final emitted = <List<LineItem>>[];
    Widget table(PastPricesSource? source, String key) => wrapWithShell(
      f.services,
      PastPricesScope(
        source: source,
        child: LineItemTableDesktop(
          companyId: 'co1',
          items: [emptyLineItem().copyWith(productKey: key, notes: 'x')],
          onChanged: emitted.add,
          newItemFactory: emptyLineItem,
          config: const LineItemColumnConfig(),
        ),
      ),
    );
    Future<void> openMenu() async {
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await settle(tester);
    }

    await tester.pumpWidget(table(sourceFor(f), 'Widget'));
    await settle(tester);
    await openMenu();
    await tester.tap(find.text('Past Prices'));
    await settle(tester);
    expect(find.textContaining('INV-new'), findsOneWidget);
    expect(find.textContaining('INV-old'), findsOneWidget);
    expect(find.textContaining('INV-draft'), findsNothing);
    await tester.tap(find.textContaining('INV-old'));
    await settle(tester);
    expect(emitted.last.single.cost, Decimal.fromInt(8));
    await done(tester);

    // Not on a line with no product, nor where there is no client.
    await tester.pumpWidget(table(sourceFor(f), ''));
    await settle(tester);
    await openMenu();
    expect(find.text('Past Prices'), findsNothing);
    await done(tester);
    await tester.pumpWidget(table(null, 'Widget'));
    await settle(tester);
    await openMenu();
    expect(find.text('Past Prices'), findsNothing);
    await done(tester);
  });

  testWidgets('a price typed over and then picked back is the one picked', (
    tester,
  ) async {
    final f = await fixtureFor(tester);
    var items = [
      emptyLineItem().copyWith(
        productKey: 'Widget',
        notes: 'x',
        cost: Decimal.fromInt(8),
      ),
    ];
    await tester.pumpWidget(
      wrapWithShell(
        f.services,
        PastPricesScope(
          source: sourceFor(f),
          child: StatefulBuilder(
            builder: (context, setState) => LineItemTableDesktop(
              companyId: 'co1',
              items: items,
              onChanged: (next) => setState(() => items = next),
              newItemFactory: emptyLineItem,
              config: const LineItemColumnConfig(),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    Finder cell(String text) => find.byWidgetPredicate(
      (w) => w is EditableText && w.controller.text == text,
    );
    await tester.enterText(cell('8'), '120');
    await tester.pump(const Duration(milliseconds: 400));
    expect(items.single.cost, Decimal.fromInt(120));

    await tester.tap(find.byIcon(Icons.more_vert).first);
    await settle(tester);
    await tester.tap(find.text('Past Prices'));
    await settle(tester);
    await tester.tap(find.textContaining('INV-old'));
    await settle(tester);
    expect(items.single.cost, Decimal.fromInt(8));
    expect(cell('8'), findsOneWidget);
    expect(cell('120'), findsNothing);
    await done(tester);
  });

  testWidgets('the line editor has it beside the price', (tester) async {
    final f = await fixtureFor(tester);
    LineItem? saved;
    await tester.pumpWidget(
      wrapWithShell(
        f.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await showLineItemEditDialog(
              context,
              initial: emptyLineItem().copyWith(productKey: 'Widget'),
              config: const LineItemColumnConfig(),
              pastPrices: sourceFor(f),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.byTooltip('Past Prices'));
    await settle(tester);
    await tester.tap(find.textContaining('INV-new'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(saved!.cost, Decimal.fromInt(12));
    await done(tester);
  });

  testWidgets('a product never charged says so, or that it could not look', (
    tester,
  ) async {
    final f = await fixtureFor(tester);
    await tester.pumpWidget(
      wrapWithShell(
        f.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => sourceFor(f)!.pick(context, 'Nothing'),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byType(ListTile), findsNothing);
    expect(
      find.text("Couldn't load").evaluate().length +
          find.text("Not found on this client's invoices").evaluate().length,
      1,
    );
    await done(tester);
  });
}
