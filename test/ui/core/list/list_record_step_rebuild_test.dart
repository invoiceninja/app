// Opening another record beside the wide list redraws only the rows whose
// highlight (or the divider above it) moved — not the list.
//
// Three things used to redraw every row: the list builder's fresh screen
// widget on each navigation (`ListWidgetMemo`), the list State depending on
// go_router's page state through the route-intent read, and a row cache keyed
// on which row was selected rather than whether this one is
// (docs/performance-tracking.md § Opening a record rebuilt the whole list).

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/ui/core/detail/standing_card.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_list_tile.dart';

import '../../../../benchmark/workloads.dart';
import '../../../_localization_helper.dart';
import '../../../_support/record_screen_harness.dart' show seedUsd;
import '../../features/shell/_shell_test_helpers.dart';

const _co = 'co1';

void main() {
  testWidgets('stepping to another record redraws a few rows, never the list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late ShellFixture fixture;
    await tester.runAsync(() async {
      fixture = await buildFixture(
        companies: const [FakeCompany(id: _co, name: 'Acme Ltd')],
        currentCompanyId: _co,
        closeStreamsSynchronously: true,
      );
      await seedUsd(fixture.services, companyId: _co);
      for (var i = 0; i < 20; i++) {
        await fixture.services.clients.applyUpdateResponse(
          companyId: _co,
          serverResponse: ClientApi.fromJson(clientJson(i)),
        );
      }
      for (var i = 0; i < 30; i++) {
        await fixture.services.invoices.applyUpdateResponse(
          companyId: _co,
          serverResponse: InvoiceApi.fromJson(invoiceJson(i)),
        );
      }
    });
    final services = fixture.services;
    final router = buildRouter(
      isAuthenticated: () => true,
      postLoginRoute: () => '/invoices',
      refreshListenable: ValueNotifier<int>(0),
      registry: services.entityRegistry,
      initialLocation: '/invoices',
    );
    final history = NavHistoryController.fromRouter(
      router: router,
      session: services.auth.session,
    );
    Future<void> settle([int rounds = 8]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<NavHistoryController>.value(value: history),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    final tiles = find.byType(InvoiceListTile);
    for (var i = 0; i < 200 && tiles.evaluate().isEmpty; i++) {
      await settle(1);
    }
    expect(tiles, findsWidgets, reason: 'the list drew no rows');

    // A record open beside the list, so the step below changes no width.
    tester.widget<InvoiceListTile>(tiles.at(0)).onTap();
    await settle();
    expect(find.byType(StandingCard), findsOneWidget);
    final drawn = tiles.evaluate().length;
    expect(drawn, greaterThan(8), reason: 'too few rows to tell');

    var tileBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is InvoiceListTile) tileBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    final next = tester.widget<InvoiceListTile>(tiles.at(4));
    next.onTap();
    await settle();
    expect(
      find.descendant(
        of: find.byKey(ValueKey('detail:/invoices:${next.invoice.id}')),
        matching: find.byType(StandingCard),
      ),
      findsOneWidget,
    );
    // The row left, the row arrived, and the rows above each (their
    // divider): four at most.
    expect(tileBuilds, inInclusiveRange(1, 4), reason: 'of $drawn rows');

    // A keyboard step (J) reads the selection in a key handler. Read with a
    // dependency, it rebuilt the whole State on every later step — the next
    // step then redrew every row, which only this order of steps shows.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await settle();
    final afterKey = tester.widget<InvoiceListTile>(tiles.at(5));
    expect(
      find.descendant(
        of: find.byKey(ValueKey('detail:/invoices:${afterKey.invoice.id}')),
        matching: find.byType(StandingCard),
      ),
      findsOneWidget,
      reason: 'J moved to the next row',
    );
    tileBuilds = 0;
    final again = tester.widget<InvoiceListTile>(tiles.at(2));
    again.onTap();
    await settle();
    expect(tileBuilds, inInclusiveRange(1, 4), reason: 'after a J step');

    debugOnRebuildDirtyWidget = null;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    router.dispose();
    history.dispose();
    await tester.runAsync(
      () => fixture.dispose().timeout(const Duration(seconds: 30)),
    );
  });
}
