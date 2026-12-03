// Client Portal → Authorization → Portal Links
// (docs/viewing-the-portal-as-a-contact.md).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/services/portal_access_api.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/client_portal/authorization_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/client_portal/client_portal_view_model.dart';

import '../../../../../../_localization_helper.dart';
import '../../../../../../_support/fake_portal_access_api.dart';

class _FakeCompanyRepo implements CompanyRepository {
  final controller = StreamController<Company?>.broadcast();
  @override
  Stream<Company?> watchCompany(String companyId) => controller.stream;
  @override
  Future<void> refresh(String companyId) async {}
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.portalAccess);
  @override
  final PortalAccessApi portalAccess;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

const _companyId = 'co';

void main() {
  late _FakeCompanyRepo repo;
  late ClientPortalViewModel vm;
  late FakePortalAccessApi api;
  late SettingsLevelController level;

  setUp(() {
    repo = _FakeCompanyRepo();
    vm = ClientPortalViewModel(repo: repo, companyId: _companyId);
    api = FakePortalAccessApi(supported: true);
    level = SettingsLevelController();
  });
  tearDown(() async {
    vm.dispose();
    await repo.controller.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    CompanySettings settings = const CompanySettings(),
  }) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: MultiProvider(
          providers: [
            Provider<Services>.value(value: _FakeServices(api)),
            ChangeNotifierProvider<SettingsLevelController>.value(value: level),
            ChangeNotifierProvider<SettingsDraftHost>.value(value: vm),
          ],
          child: const Scaffold(body: ClientPortalAuthorizationScreen()),
        ),
      ),
    );
    await vm.load();
    repo.controller.add(Company(id: _companyId, settings: settings));
    await tester.pump();
  }

  final keyLoginTitle = find.text('Sign In With Contact Links');
  final otpTitle = find.text('Email a Code for Older Links');
  Finder switchOf(Finder title) =>
      find.ancestor(of: title, matching: find.byType(SwitchListTile));
  bool switchValue(WidgetTester tester, Finder title) =>
      tester.widget<SwitchListTile>(switchOf(title)).value;

  testWidgets('shown at company scope on a server that enforces it', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Portal Links'), findsOneWidget);
    expect(keyLoginTitle, findsOneWidget);
    expect(otpTitle, findsOneWidget);
    expect(switchValue(tester, keyLoginTitle), isFalse);
    expect(switchValue(tester, otpTitle), isFalse);
    expect(
      find.textContaining('open the sign-in page'),
      findsOneWidget,
      reason: 'the off state says what a contact link does now',
    );
  });

  for (final supported in [false, null]) {
    testWidgets('hidden when support is $supported, and appears once the '
        'server answers', (tester) async {
      api.supported = supported;
      await pump(tester);
      expect(find.text('Portal Links'), findsNothing);
      api.supported = true;
      await tester.pump();
      expect(find.text('Portal Links'), findsOneWidget);
    });
  }

  for (final scope in [SettingsLevel.client, SettingsLevel.group]) {
    testWidgets('hidden at $scope scope', (tester) async {
      level.setLevel(scope, targetId: 'x', targetName: 'X');
      await pump(tester);
      expect(find.text('Portal Links'), findsNothing);
      expect(find.text('Authentication'), findsOneWidget);
    });
  }

  testWidgets('turning link sign-in on always asks first, and Cancel '
      'leaves it off', (tester) async {
    await pump(tester);
    await tester.tap(switchOf(keyLoginTitle));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('link trackers'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(vm.settings.enablePortalKeyLogin, isNull);
    expect(switchValue(tester, keyLoginTitle), isFalse);
  });

  testWidgets('confirming turns it on, with the warning subtitle', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(switchOf(keyLoginTitle));
    await tester.pumpAndSettle();
    // The dialog's title is its confirm button's label too.
    await tester.tap(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Allow Link Sign-In'),
          )
          .last,
    );
    await tester.pumpAndSettle();
    expect(vm.settings.enablePortalKeyLogin, isTrue);
    expect(
      find.text(
        "Anyone with a contact's link can open their portal without "
        'signing in.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('turning it off needs no question', (tester) async {
    await pump(
      tester,
      settings: const CompanySettings(enablePortalKeyLogin: true),
    );
    await tester.tap(switchOf(keyLoginTitle));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(vm.settings.enablePortalKeyLogin, isFalse);
  });

  testWidgets('with the portal password on, the subtitle says client '
      'contacts still need it', (tester) async {
    await pump(
      tester,
      settings: const CompanySettings(
        enablePortalKeyLogin: true,
        enableClientPortalPassword: true,
      ),
    );
    expect(
      find.textContaining('Client contacts still need the portal password'),
      findsOneWidget,
    );
  });

  testWidgets('the email code: on writes 30 and shows the days, off writes '
      '0 and hides them', (tester) async {
    await pump(tester);
    expect(find.text('After (days)'), findsNothing);
    await tester.tap(switchOf(otpTitle));
    await tester.pump();
    expect(vm.settings.portalLinkOtpAfterDays, 30);
    expect(find.text('After (days)'), findsWidgets);

    await tester.tap(switchOf(otpTitle));
    await tester.pump();
    expect(vm.settings.portalLinkOtpAfterDays, 0);
    expect(find.text('After (days)'), findsNothing);
  });

  testWidgets('the days field never writes less than a day', (tester) async {
    await pump(
      tester,
      settings: const CompanySettings(portalLinkOtpAfterDays: 14),
    );
    final field = find.widgetWithText(TextField, 'After (days)');
    await tester.enterText(field, '0');
    await tester.pump();
    expect(vm.settings.portalLinkOtpAfterDays, 1);
    await tester.enterText(field, '45');
    await tester.pump();
    expect(vm.settings.portalLinkOtpAfterDays, 45);
  });
}
