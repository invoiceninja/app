// A list going off stage and back — a sidebar branch switch, which flips
// `TickerMode` on the list leaving and the list arriving — rebuilds none of
// its rows, and still pauses its watches while hidden.
//
// The list scaffold used to depend on `TickerMode`, so each flip rebuilt the
// whole list and cleared its row cache: about 11,000 widgets for one switch
// between two lists already open (docs/performance-tracking.md § A branch
// switch rebuilt both lists).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/ui/features/invoices/views/invoice_list_screen.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_list_tile.dart';

import '../../../../benchmark/workloads.dart';
import '../../../_localization_helper.dart';
import '../../../_support/record_screen_harness.dart' show seedUsd;
import '../../features/shell/_shell_test_helpers.dart';

const _co = 'co1';

void main() {
  testWidgets('off stage and back rebuilds no row, and a write while hidden '
      'lands once the list is shown', (tester) async {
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
    Future<void> settle([int rounds = 6]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final onStage = ValueNotifier<bool>(true);
    addTearDown(onStage.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: fixture.services,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: ValueListenableBuilder<bool>(
            valueListenable: onStage,
            builder: (context, enabled, child) =>
                TickerMode(enabled: enabled, child: child!),
            child: const InvoiceListScreen(),
          ),
        ),
      ),
    );
    final tiles = find.byType(InvoiceListTile);
    for (var i = 0; i < 200 && tiles.evaluate().isEmpty; i++) {
      await settle(1);
    }
    expect(tiles, findsWidgets, reason: 'the list drew no rows');
    await settle();

    var tileBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is InvoiceListTile) tileBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    onStage.value = false;
    await settle();
    onStage.value = true;
    await settle();
    expect(tileBuilds, 0, reason: 'a stage flip rebuilt the rows');

    // Hidden, the list stops watching; shown, it catches up once. The row
    // edited is the first one drawn, so its tile is on screen to redraw.
    final firstId = tester.widget<InvoiceListTile>(tiles.first).invoice.id;
    onStage.value = false;
    await settle();
    final invoice = await tester.runAsync(
      () => fixture.services.invoices.watch(companyId: _co, id: firstId).first,
    );
    expect(invoice, isNotNull);
    await tester.runAsync(
      () => fixture.services.invoices.save(
        companyId: _co,
        invoice: invoice!.copyWith(poNumber: 'PO-STAGE-FLIP'),
      ),
    );
    await settle();
    onStage.value = true;
    await settle(10);
    expect(tileBuilds, greaterThan(0), reason: 'the write never landed');

    debugOnRebuildDirtyWidget = null;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    await tester.runAsync(
      () => fixture.dispose().timeout(const Duration(seconds: 30)),
    );
  });
}
