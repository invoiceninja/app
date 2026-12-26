import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_invoke.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_result.dart';

import '../shell/_shell_test_helpers.dart';

/// New Expense on the Add items sheet's Expenses tab
/// (docs/invoice-task-lines.md): a part bought for the job goes on the
/// invoice without leaving it.
void main() {
  final shot = GlobalKey();

  setUpAll(() async {
    if (Platform.environment['SHOTS'] == null) return;
    final flutter = Platform.environment['FLUTTER_ROOT'];
    for (final (family, path) in [
      ('Inter Tight', 'assets/fonts/InterTight.ttf'),
      (
        'MaterialIcons',
        '$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ),
    ]) {
      final bytes = File(path).readAsBytesSync();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  Future<({ShellFixture fixture, Future<LineItemPickerResult?> result})> open(
    WidgetTester tester, {
    bool isAdmin = true,
    String permissions = '',
    Size size = const Size(1200, 900),
    http.Client? client,
    bool seedOne = false,
  }) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          isAdmin: isAdmin,
          isOwner: isAdmin,
          permissions: permissions,
        ),
      ],
      plan: 'enterprise',
      online: client != null,
      httpClient: client,
    );
    addTearDown(fixture.dispose);
    if (seedOne) {
      await _flight(fixture);
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Future<LineItemPickerResult?> result;
    final narrow = size.width < 600;
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: wrapWithShell(
          fixture.services,
          _themed(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => result = showDialog<LineItemPickerResult>(
                  context: context,
                  builder: (_) => Dialog(
                    insetPadding: narrow
                        ? EdgeInsets.zero
                        : const EdgeInsets.all(40),
                    child: SizedBox(
                      width: narrow ? size.width : 720,
                      child: LineItemPickerBody(
                        companyId: 'co1',
                        clientId: 'c1',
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
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await _settle(tester);
    await tester.tap(find.textContaining('Expenses').first);
    await _settle(tester);
    return (fixture: fixture, result: result);
  }

  final newExpense = find.byKey(const Key('picker_new_expense'));

  Future<void> fill(WidgetTester tester, String amount, String notes) async {
    await tester.enterText(_field('Amount'), amount);
    await tester.ensureVisible(_field('Description'));
    await tester.enterText(_field('Description'), notes);
    await _settle(tester);
  }

  /// `SHOTS=<dir>` writes what the test shows, to look at.
  Future<void> capture(WidgetTester tester, String name) async {
    final dir = Platform.environment['SHOTS'];
    if (dir == null) return;
    await tester.runAsync(() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  for (final (name, size) in [
    ('desktop', const Size(1200, 900)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('$name: a new expense is ticked, the sheet stays open, and Add '
        'bills it', (tester) async {
      final opened = await open(tester, size: size, seedOne: true);
      await capture(tester, '$name-1-sheet');
      // At the start of its row, under the tabs' own edge.
      expect(
        tester.getTopLeft(newExpense).dx -
            tester.getTopLeft(find.byType(LineItemPickerBody)).dx,
        lessThan(24),
      );
      await tester.tap(newExpense);
      await _settle(tester);
      await capture(tester, '$name-2-form');
      // Nothing in it leads away from the invoice.
      // What the device had is listed offline, with the way to try again.
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Receipt'), findsOneWidget);
      expect(find.text('Split into expenses'), findsNothing);
      expect(find.text('Tax Settings'), findsNothing);

      await fill(tester, '45.50', 'Kitchen tap');
      await capture(tester, '$name-3-filled');
      await tester.tap(find.text('Save'));
      await _settle(tester);
      await capture(tester, '$name-4-ticked');
      expect(tester.takeException(), isNull);

      expect(find.byType(LineItemPickerBody), findsOneWidget);
      expect(find.text('Kitchen tap'), findsOneWidget);
      final rows = await opened.fixture.db
          .select(opened.fixture.db.expenses)
          .get();
      final saved =
          jsonDecode(rows.singleWhere((r) => r.id != 'e1').payload)
              as Map<String, dynamic>;
      expect(saved['client_id'], 'c1');
      expect(saved['should_be_invoiced'], isTrue);

      await tester.tap(find.text('Add'));
      await _settle(tester);
      final line = (await opened.result)!.lineItems.single;
      expect(line.expenseId, startsWith('tmp_'));
      expect(line.cost, Decimal.parse('45.5'));
      expect(line.notes, 'Kitchen tap');
      await _disposeTree(tester);
    });
  }

  testWidgets('online the line carries the id the server gave', (tester) async {
    final posted = <Map<String, dynamic>>[];
    final opened = await open(tester, client: _server(posted));
    await tester.tap(newExpense);
    await _settle(tester);
    await fill(tester, '20', 'Sealant');
    await tester.tap(find.text('Save'));
    await _settle(tester, times: 40);

    expect(posted.single['client_id'], 'c1');
    expect(posted.single['should_be_invoiced'], isTrue);
    await tester.tap(find.text('Add'));
    await _settle(tester);
    expect((await opened.result)!.lineItems.single.expenseId, 'real1');
    await _disposeTree(tester);
  });

  testWidgets('a filter that hides the new expense is cleared', (tester) async {
    await open(tester, seedOne: true);
    await tester.enterText(find.byType(TextField).first, 'boiler');
    await tester.pump(const Duration(milliseconds: 500));
    await _settle(tester);
    // Offered where nothing matched, which is when it is wanted.
    await tester.tap(newExpense);
    await _settle(tester);
    await fill(tester, '9', 'Washer');
    await tester.tap(find.text('Save'));
    await _settle(tester);
    expect(find.text('Washer'), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('untouched, Cancel closes it at once; a typed amount asks', (
    tester,
  ) async {
    final opened = await open(tester);
    await tester.tap(newExpense);
    await _settle(tester);
    await tester.tap(find.text('Cancel').last);
    await _settle(tester);
    expect(_field('Amount'), findsNothing);

    await tester.tap(newExpense);
    await _settle(tester);
    await tester.enterText(_field('Amount'), '12');
    await _settle(tester);
    await tester.tap(find.text('Cancel').last);
    await _settle(tester);
    expect(_field('Amount'), findsOneWidget);
    await tester.tap(find.text('Discard').last);
    await _settle(tester);
    expect(_field('Amount'), findsNothing);
    expect(
      await opened.fixture.db.select(opened.fixture.db.expenses).get(),
      isEmpty,
    );
    await _disposeTree(tester);
  });

  testWidgets('an expense that synced after its line was added is not offered '
      'again', (tester) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
    );
    addTearDown(fixture.dispose);
    await _flight(fixture);
    await fixture.db.idRemapDao.remember(
      tempId: 'tmp_a',
      realId: 'e1',
      entityType: 'expense',
      now: 1,
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    Future<void> openWith(List<LineItem> lines) async {
      unawaited(
        openLineItemPicker(
          context,
          companyId: 'co1',
          clientId: '',
          showTasksAndExpenses: true,
          invoiceInclusive: false,
          readLineItems: () => lines,
          readProjectId: () => '',
          readClientId: () => '',
          isCreate: true,
          replaceLineItems: (_) {},
          setProjectId: (_) {},
          setClientId: (_) {},
          registerSourceClientIds: (_, _) {},
          readEInvoice: () => null,
          setEInvoice: (_) {},
        ),
      );
      await _settle(tester);
      await tester.tap(find.textContaining('Expenses').first);
      await _settle(tester);
    }

    await openWith([emptyLineItem().copyWith(expenseId: 'tmp_a')]);
    expect(newExpense, findsOneWidget);
    expect(find.text('Flight'), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('without create rights there is no New Expense', (tester) async {
    await open(
      tester,
      isAdmin: false,
      permissions: 'view_expense,create_invoice',
    );
    expect(newExpense, findsNothing);
    await _disposeTree(tester);
  });
}

Future<void> _flight(ShellFixture fixture) => fixture.db.expenseDao.upsert(
  ExpensesCompanion.insert(
    id: 'e1',
    companyId: 'co1',
    updatedAt: 1,
    invoiceId: const Value(''),
    shouldBeInvoiced: const Value(true),
    payload: jsonEncode({
      'id': 'e1',
      'public_notes': 'Flight',
      'should_be_invoiced': true,
      'invoice_id': '',
      'amount': 412,
      'date': '2026-12-03',
      'updated_at': 1,
    }),
  ),
);

/// The app's own theme, for the pictures.
Widget _themed(Widget child) =>
    Theme(data: buildInTheme(InTheme.light), child: child);

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

http.Client _server(List<Map<String, dynamic>> posted) =>
    MockClient((request) async {
      const headers = {'content-type': 'application/json'};
      if (request.method == 'POST' && request.url.path.endsWith('/expenses')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        posted.add(body);
        return http.Response(
          jsonEncode({
            'data': {...body, 'id': 'real1', 'updated_at': 5, 'invoice_id': ''},
          }),
          200,
          headers: headers,
        );
      }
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
          headers: headers,
        );
      }
      throw http.ClientException('offline (test fixture)');
    });

Future<void> _settle(WidgetTester tester, {int times = 12}) async {
  for (var i = 0; i < times; i++) {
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
