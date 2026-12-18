// The one-time "Contact links now ask to sign in" notice
// (docs/viewing-the-portal-as-a-contact.md).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/portal_links_notice_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/services/portal_access_api.dart';
import 'package:admin/ui/core/dialogs/automatic_dialogs.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/advanced/client_portal/portal_links_notice_host.dart';

import '../../../../../../_localization_helper.dart';
import '../../../../../../_support/fake_portal_access_api.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueNotifier<AuthSession?> _session;
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeCompanyRepo implements CompanyRepository {
  CompanySettings settings = const CompanySettings();
  @override
  Future<Company?> get(String companyId) async =>
      Company(id: companyId, settings: settings);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  _FakeServices({
    required this.auth,
    required this.portalAccess,
    required this.portalLinksNotice,
    required this.company,
  });
  @override
  final AuthRepository auth;
  @override
  final PortalAccessApi portalAccess;
  @override
  final PortalLinksNoticeController portalLinksNotice;
  @override
  final CompanyRepository company;
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  final SettingsLevelController settingsLevel = SettingsLevelController();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

AuthSession _session({bool admin = true, String companyId = 'co'}) =>
    AuthSession(
      baseUrl: 'https://test',
      isHosted: false,
      accountId: 'a',
      currentCompanyId: companyId,
      companies: [
        AuthCompany(
          id: companyId,
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: admin,
          isOwner: false,
        ),
      ],
    );

void main() {
  late FakePortalAccessApi api;
  late _FakeCompanyRepo repo;
  late PortalLinksNoticeController notice;
  late ValueNotifier<AuthSession?> session;
  late _FakeServices services;

  setUp(() {
    AutomaticDialogs.resetForTest();
    api = FakePortalAccessApi(supported: true);
    repo = _FakeCompanyRepo();
    notice = PortalLinksNoticeController(prefs: DevicePrefsStore(null));
    session = ValueNotifier(_session());
    services = _FakeServices(
      auth: _FakeAuth(session),
      portalAccess: api,
      portalLinksNotice: notice,
      company: repo,
    );
  });

  final title = find.text('Contact Links Now Ask to Sign In');

  Future<GoRouter> pump(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          // Inside a route, as in the shell: it opens a dialog and reads the
          // route it is on.
          builder: (_, _) =>
              const PortalLinksNoticeHost(child: Scaffold(body: Text('home'))),
        ),
        GoRoute(
          path: kPortalLinksSettingsPath,
          builder: (_, _) => const Scaffold(body: Text('portal links page')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    return router;
  }

  /// Past the settle and into the first quiet check.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  }

  testWidgets('an admin on a server that enforces it, with link sign-in '
      'off, is told once; Not Now remembers it', (tester) async {
    await pump(tester);
    await settle(tester);
    expect(title, findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(notice.isSeen('co'), isTrue);
    expect(api.probes, 1);
  });

  testWidgets('the server is not asked until the notice is about to show', (
    tester,
  ) async {
    await pump(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(api.probes, 0);
    await settle(tester);
    expect(api.probes, 1);
    expect(title, findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
  });

  testWidgets('a launch that is never quiet asks the server nothing', (
    tester,
  ) async {
    await pump(tester);
    // A dialog of the user's own stays up, so no check is ever quiet, past
    // the give-up.
    unawaited(
      showDialog<void>(
        context: tester.element(find.text('home')),
        builder: (_) => const AlertDialog(content: Text('busy')),
      ),
    );
    await tester.pump();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    expect(find.text('busy'), findsOneWidget);
    expect(title, findsNothing);
    expect(api.probes, 0);
  });

  testWidgets('stands down for a launch another automatic dialog already '
      'had, and shows nothing more that launch', (tester) async {
    AutomaticDialogs.noteShown();
    await pump(tester);
    await settle(tester);
    await tester.pump(const Duration(seconds: 70));
    expect(title, findsNothing);
    expect(notice.isSeen('co'), isFalse, reason: 'told on a later launch');
    // The support probe is a POST: a launch the notice cannot show on sends
    // none. Asked at every sign-in, it went out on every such launch.
    expect(api.probes, 0);
  });

  testWidgets('it settles before the mobile-app promo, so a launch it opens '
      'is one the promo stands down for', (tester) async {
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 3100));
    await tester.pump();
    expect(title, findsOneWidget);
    expect(AutomaticDialogs.shownThisLaunch, isTrue);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
  });

  testWidgets('Review Setting opens the Portal Links page at company scope', (
    tester,
  ) async {
    services.settingsLevel.setLevel(
      SettingsLevel.client,
      targetId: 'c1',
      targetName: 'Client',
    );
    await pump(tester);
    await settle(tester);
    await tester.tap(find.text('Review Setting'));
    await tester.pumpAndSettle();
    expect(find.text('portal links page'), findsOneWidget);
    expect(services.settingsLevel.isCompany, isTrue);
    expect(notice.isSeen('co'), isTrue);
  });

  testWidgets('a wide window reads it in a few lines, not one', (tester) async {
    tester.view
      ..physicalSize = const Size(1440, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester);
    await settle(tester);
    // No wider than its title, 768 in the test's font; the body alone ran the
    // window's width.
    expect(
      tester.getSize(find.textContaining('portal link and')).width,
      lessThan(800),
    );
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
  });

  testWidgets('not shown once seen', (tester) async {
    await notice.markSeen('co');
    await pump(tester);
    await settle(tester);
    expect(title, findsNothing);
  });

  testWidgets('not shown to a user who is not an admin', (tester) async {
    session.value = _session(admin: false);
    await pump(tester);
    await settle(tester);
    expect(title, findsNothing);
  });

  for (final supported in [false, null]) {
    testWidgets('not shown when support is $supported', (tester) async {
      api.supported = supported;
      await pump(tester);
      await settle(tester);
      expect(title, findsNothing);
      expect(notice.isSeen('co'), isFalse, reason: 'asked again next time');
    });
  }

  testWidgets('a company that already turned it on is not told, and never '
      'will be', (tester) async {
    repo.settings = const CompanySettings(enablePortalKeyLogin: true);
    await pump(tester);
    await settle(tester);
    expect(title, findsNothing);
    expect(notice.isSeen('co'), isTrue);
    // Nothing to tell, so nothing to ask the server.
    expect(api.probes, 0);
  });
}
