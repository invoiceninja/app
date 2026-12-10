import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/services/barcode_scanner.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';

import '../shell/_shell_test_helpers.dart';

/// Scanning a barcode with the phone's camera in Add Items
/// (invoiceninja/invoiceninja#2579, docs/barcode-scanning.md): the code is
/// searched as typed text, and the one product it names is ticked.
void main() {
  Future<void> pumpPicker(
    WidgetTester tester, {
    BarcodeScanner? scanner,
  }) async {
    final fixture = (await tester.runAsync(() async {
      final fixture = await buildFixture(
        companies: [
          FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
        ],
        closeStreamsSynchronously: true,
      );
      await _seedProducts(fixture);
      return fixture;
    }))!;
    addTearDown(() => tester.runAsync(fixture.dispose));
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final body = LineItemPickerBody(
      companyId: 'co1',
      clientId: '',
      showTasksAndExpenses: false,
      invoiceInclusive: false,
      excludedTaskIds: const {},
      excludedExpenseIds: const {},
      formatter: null,
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: scanner == null
              ? body
              : Provider<BarcodeScanner>.value(value: scanner, child: body),
        ),
      ),
    );
    await _settle(tester);
  }

  bool ticked(WidgetTester tester, String key) => tester
      .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, key))
      .value!;

  Future<void> scan(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Scan a barcode'));
    // The product search is debounced.
    await tester.pump(const Duration(milliseconds: 500));
    await _settle(tester);
  }

  testWidgets('no scanner, no scan button', (tester) async {
    await pumpPicker(tester);
    expect(find.byTooltip('Scan a barcode'), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('a device that cannot scan shows no button', (tester) async {
    await pumpPicker(tester, scanner: _FakeScanner(null, supported: false));
    expect(find.byTooltip('Scan a barcode'), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('a code kept in a custom field ticks its product', (
    tester,
  ) async {
    await pumpPicker(tester, scanner: _FakeScanner('4006381333931'));
    await scan(tester);

    expect(find.widgetWithText(TextField, '4006381333931'), findsOneWidget);
    expect(ticked(tester, 'Pencil'), isTrue);
    await _disposeTree(tester);
  });

  testWidgets('a code that is a product key ticks it, whatever the case', (
    tester,
  ) async {
    await pumpPicker(tester, scanner: _FakeScanner('pen-01'));
    await scan(tester);

    expect(ticked(tester, 'PEN-01'), isTrue);
    await _disposeTree(tester);
  });

  testWidgets('a code only part of a product is searched, not ticked', (
    tester,
  ) async {
    // Both products' fields contain "4006", neither is it.
    await pumpPicker(tester, scanner: _FakeScanner('4006'));
    await scan(tester);

    expect(ticked(tester, 'Pencil'), isFalse);
    expect(ticked(tester, 'PEN-01'), isFalse);
    await _disposeTree(tester);
  });

  testWidgets('an unknown code offers to create the product', (tester) async {
    await pumpPicker(tester, scanner: _FakeScanner('999'));
    await scan(tester);

    expect(find.text('Create "999"'), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('backing out of the scanner changes nothing', (tester) async {
    await pumpPicker(tester, scanner: _FakeScanner(null));
    await scan(tester);

    expect(ticked(tester, 'Pencil'), isFalse);
    expect(find.widgetWithText(TextField, 'Pencil'), findsNothing);
    await _disposeTree(tester);
  });
}

class _FakeScanner implements BarcodeScanner {
  _FakeScanner(this.code, {this.supported = true});

  final String? code;
  final bool supported;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<String?> scan({required String title}) async => code;
}

Future<void> _seedProducts(ShellFixture fixture) =>
    fixture.db.productDao.upsertAll([
      for (final (id, key, barcode) in [
        ('p1', 'Pencil', '4006381333931'),
        ('p2', 'PEN-01', '40063813'),
      ])
        ProductsCompanion.insert(
          id: id,
          companyId: 'co1',
          productKey: key,
          notes: '',
          price: '0',
          cost: '0',
          quantity: '1',
          customValue1: Value(barcode),
          updatedAt: 1,
          // The row renders the decoded payload, not the columns.
          payload: jsonEncode({
            'id': id,
            'product_key': key,
            'custom_value1': barcode,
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

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
