import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/advanced/invoice_design/bodies/general_settings_body.dart';
import 'package:admin/ui/features/settings/views/advanced/invoice_design/invoice_design_shell.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

/// Invoice Design in a client's settings has one tab, General. The shell used
/// to pad it with a second, blank one whose URL no route matches: going to it
/// (a tap, a swipe) threw "Bad state: No element"
/// (beta feedback, 2026-12-06).
void main() {
  testWidgets('at client scope: General alone, with no tab strip', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Acme')],
      closeStreamsSynchronously: true,
    );
    addTearDown(fixture.dispose);
    final services = fixture.services;
    await tester.runAsync(
      () => services.clients.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: const ClientApi(id: 'c1', name: 'Client'),
      ),
    );
    final level = SettingsLevelController()
      ..setLevel(SettingsLevel.client, targetId: 'c1', targetName: 'Client');
    addTearDown(level.dispose);
    final router = GoRouter(
      initialLocation: '/settings/invoice_design',
      routes: [
        GoRoute(
          path: '/settings/invoice_design',
          builder: (_, _) => const InvoiceDesignShell(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<SettingsLevelController>.value(value: level),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    for (
      var i = 0;
      i < 100 && find.byType(GeneralSettingsBody).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }

    expect(find.byType(GeneralSettingsBody), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(Tab), findsNothing);

    // A swipe, the other way to the next tab, stays here.
    await tester.fling(
      find.byType(GeneralSettingsBody),
      const Offset(-600, 0),
      2000,
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(router.state.uri.path, '/settings/invoice_design');
    expect(find.byType(GeneralSettingsBody), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });
}
