import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/settings/settings_routes.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/settings_screen.dart';
import 'package:admin/ui/features/settings/views/settings_shell.dart';

import '../../../../shell/_shell_test_helpers.dart';

/// App Language's no-override choice read "Match system", but it never
/// followed the device: it is the user's Language (User Details → Details),
/// else the company's (`AppLocaleResolver`). It now names that language.
void main() {
  testWidgets('the no-override choice names the language it falls back to', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
      plan: 'enterprise',
      closeStreamsSynchronously: true,
      httpClient: MockClient(
        (_) async => http.Response(
          '{"data":[],"meta":{"pagination":{"total":0,"count":0,'
          '"per_page":50,"current_page":1,"total_pages":1}}}',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.db.userSettingsDao.upsert(
      UserSettingsCompanion.insert(
        companyId: 'co1',
        userId: 'u1',
        updatedAt: 0,
      ),
    );
    await fixture.db.userDao.upsert(
      UsersCompanion.insert(
        id: 'u1',
        companyId: 'co1',
        firstName: 'Ann',
        lastName: 'Lee',
        email: 'ann@example.com',
        phone: '',
        languageId: '',
        signature: '',
        payload: '{}',
        updatedAt: 0,
      ),
    );
    await fixture.services.auth.restore();
    fixture.services.refreshScheduler.stop();
    final router = GoRouter(
      initialLocation: '/settings/user_details/preferences',
      routes: [
        ShellRoute(
          builder: (context, state, child) => SettingsShell(child: child),
          routes: [
            GoRoute(
              path: '/settings',
              builder: (_, _) => const SettingsScreen(),
              routes: settingsRoutes,
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsLevelController>(
        create: (_) => SettingsLevelController(),
        child: wrapWithShell(
          fixture.services,
          Router.withConfig(config: router),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('App language'), findsWidgets);
    expect(find.text('Match system'), findsNothing);
    // No language of the user's or the company's: English.
    expect(find.text('Default (English)'), findsOneWidget);
  });
}
