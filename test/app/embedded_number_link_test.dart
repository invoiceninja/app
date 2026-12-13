// Beta feedback (2026-12-13): "When clicked on invoice number inside a client
// it opens the full window invoice card, not like in the old UI."
//
// Every in-cell link opens its record full width (`goEntityFullDetail`,
// `?view=full`). A row's own Number in a list embedded in a record's tab now
// opens the record as a tap on the row does (`goEntityRecord`): the
// slide-over panel, over the list narrowed to the tab's rows.

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/router.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/list/deep_link_filter_intent.dart';
import 'package:admin/ui/core/list/embedded_list_scope.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

void main() {
  late Uri landed;
  late Object? landedExtra;

  Future<void> tapLink(
    WidgetTester tester, {
    required String basePath,
    EntityType? embeddedRows,
  }) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme', isAdmin: true)],
    );
    addTearDown(fixture.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) {
            Widget link = Builder(
              builder: (ctx) => TextButton(
                onPressed: () => goEntityFullDetail(ctx, basePath, 'r1'),
                child: const Text('0042'),
              ),
            );
            if (embeddedRows != null) {
              link = EmbeddedListScope(
                entityType: embeddedRows,
                standaloneIntent: () => ListFilterIntent(
                  extraFilters: const {
                    'client_id': {'c1'},
                  },
                  handover: true,
                ),
                child: link,
              );
            }
            return Scaffold(body: link);
          },
        ),
        GoRoute(
          path: '/:entity/:id',
          builder: (context, state) {
            landed = state.uri;
            landedExtra = state.extra;
            return const Scaffold(body: Text('record'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const SizedBox(), router: router),
    );
    await tester.pump();
    await tester.tap(find.text('0042'));
    await tester.pump();
    await tester.pump();
    expect(find.text('record'), findsOneWidget);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('a row\'s Number in a client\'s Invoices tab opens the panel, '
      'over the client\'s invoices', (tester) async {
    await tapLink(
      tester,
      basePath: '/invoices',
      embeddedRows: EntityType.invoice,
    );
    expect(landed.path, '/invoices/r1');
    expect(landed.queryParameters['view'], isNull);
    expect((landedExtra as ListFilterIntent?)?.extraFilters, {
      'client_id': {'c1'},
    });
    await unmount(tester);
  });

  testWidgets('the Number on the Invoices list itself still opens full width', (
    tester,
  ) async {
    await tapLink(tester, basePath: '/invoices');
    expect(landed.path, '/invoices/r1');
    expect(landed.queryParameters['view'], 'full');
    await unmount(tester);
  });

  testWidgets('a link to another entity in the tab still opens full width', (
    tester,
  ) async {
    await tapLink(
      tester,
      basePath: '/recurring_invoices',
      embeddedRows: EntityType.invoice,
    );
    expect(landed.path, '/recurring_invoices/r1');
    expect(landed.queryParameters['view'], 'full');
    expect(landedExtra, isNull);
    await unmount(tester);
  });
}
