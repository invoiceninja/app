import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/core/widgets/picker_catalog.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';

import '../shell/_shell_test_helpers.dart';

/// Add Items lists every product, not only the 50 newest the first page
/// brings, and asks for them once a session.
void main() {
  setUp(PickerCatalog.reset);

  testWidgets('every page is fetched once, and a nameless product is last', (
    tester,
  ) async {
    final asked = <int>[];
    // Three pages, newest first: the oldest product is the first by name.
    List<Map<String, Object?>> page(int n) => [
      for (var i = 0; i < 50; i++)
        {
          'id': 'p$n-$i',
          'product_key': n == 1 && i == 0
              ? ''
              : n == 3 && i == 49
              ? 'Aardvark'
              : 'Product $n-$i',
          'notes': n == 1 && i == 0 ? 'Nameless' : '',
          'updated_at': 100 - n,
          'created_at': 1,
        },
    ];
    final client = MockClient((request) async {
      if (request.url.path != '/api/v1/products') {
        throw http.ClientException('offline (test fixture)');
      }
      final n = int.parse(request.url.queryParameters['page'] ?? '1');
      asked.add(n);
      // What changed since the last fetch: nothing.
      final delta = request.url.queryParameters.containsKey('updated_at');
      return http.Response(
        jsonEncode({
          'data': delta || n > 3 ? const <Object>[] : page(n),
          'meta': {
            'pagination': {
              'total': 150,
              'count': 50,
              'per_page': 50,
              'current_page': n,
              'total_pages': 3,
            },
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final fixture = (await tester.runAsync(
      () => buildFixture(
        companies: [
          FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
        ],
        closeStreamsSynchronously: true,
        online: true,
        httpClient: client,
      ),
    ))!;
    addTearDown(() => tester.runAsync(fixture.dispose));
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<void> open() async {
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          Scaffold(
            body: LineItemPickerBody(
              key: UniqueKey(),
              companyId: 'co1',
              clientId: '',
              showTasksAndExpenses: false,
              invoiceInclusive: false,
              excludedTaskIds: const {},
              excludedExpenseIds: const {},
              formatter: null,
            ),
          ),
        ),
      );
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await open();
    // A page as long as a full one is followed by another, and the app's own
    // start asks for page 1 too.
    expect(asked.where((n) => n > 1), [2, 3, 4]);
    // The first by name came on the last page, and leads; the product with no
    // name, which text order puts first, does not.
    final rows = find.byType(CheckboxListTile);
    expect(
      find.descendant(of: rows.first, matching: find.text('Aardvark')),
      findsOneWidget,
    );

    asked.clear();
    await open();
    expect(asked.where((n) => n > 1), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
