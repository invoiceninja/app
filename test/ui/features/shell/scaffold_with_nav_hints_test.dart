import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/ui/features/shell/scaffold_with_nav.dart';

import '../../../_localization_helper.dart';
import '_shell_test_helpers.dart';

/// The bar shown while ⌘ / Ctrl is held lists the assistant's chord only
/// where the assistant is offered, and follows the answer.
void main() {
  AuthSession session({required bool available}) => AuthSession(
    baseUrl: 'https://example.com',
    isHosted: true,
    accountId: 'acc',
    userId: 'u1',
    currentCompanyId: 'c1',
    companies: [
      AuthCompany(
        id: 'c1',
        name: 'Acme Co',
        displayName: 'Acme Co',
        permissions: '',
        isAdmin: false,
        isOwner: false,
        assistant: available
            ? const AssistantAvailability(
                available: true,
                consentVersion: 1,
                toolsHash: 'h',
              )
            : AssistantAvailability.missing,
      ),
    ],
  );

  testWidgets('the assistant\'s chord is in the hint bar only while the '
      'assistant is offered', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
      closeStreamsSynchronously: true,
    );
    addTearDown(fixture.dispose);
    final live = ValueNotifier<AuthSession?>(session(available: false));
    final assistant = AssistantController(
      session: live,
      prefs: DevicePrefsStore(null),
      api: ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(null),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      ),
      loadClients: (_, _) async => {},
      saveAvailability: (_, _) async {},
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
    );
    addTearDown(assistant.dispose);

    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              ScaffoldWithNav(navigationShell: shell),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => const SizedBox.expand(),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    final history = NavHistoryController.fromRouter(
      router: router,
      session: fixture.services.auth.session,
    );
    addTearDown(history.dispose);

    final hintBar = fixture.services.shortcutHints;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: fixture.services),
          ChangeNotifierProvider<NavHistoryController>.value(value: history),
          ChangeNotifierProvider<AssistantController>.value(value: assistant),
        ],
        child: MaterialApp.router(
          theme: ThemeData.light().copyWith(
            extensions: <ThemeExtension<dynamic>>[InTheme.light],
          ),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final def = kShortcutCatalog.singleWhere(
      (d) => d.id == ShortcutActionIds.openAssistant,
    );
    bool listed() => hintBar.activeHints.any((h) => h.labelKey == def.labelKey);

    expect(hintBar.activeHints, isNotEmpty);
    expect(listed(), isFalse);

    live.value = session(available: true);
    expect(listed(), isTrue);

    live.value = session(available: false);
    expect(listed(), isFalse);

    expect(tester.takeException(), isNull);
    // Unmount before the fixture closes its database.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    live.value = session(available: true);
    expect(tester.takeException(), isNull);
  });
}
