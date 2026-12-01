// Company Details at group / client scope (invoiceninja/invoiceninja#13499):
// a group or a client overrides the company's name, address, logo and terms,
// so the page opens on the scope's own sparse draft — Details, Address, Logo
// and Defaults — and leaves out what only the company has (Size, Industry,
// the Documents tab). An edit lands in the group's settings, never the
// company's, and a logo goes to the group's or client's own record.

import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/group_setting_api_model.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/data/services/group_settings_api.dart';
import 'package:admin/data/services/statics_service.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/group_settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/company_details_screen.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/company_details_shell.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/logo_screen.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../../../_localization_helper.dart';

class _StubCompanyRepo extends CompanyRepository {
  _StubCompanyRepo({required super.db, required super.api});

  @override
  Stream<Company?> watchCompany(String companyId) =>
      Stream<Company?>.value(const Company(id: 'co-A'));

  @override
  Future<void> refresh(String companyId) async {}
}

class _Throws {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeCompaniesApi extends _Throws implements CompaniesApi {}

class _FakeClientsApi extends _Throws implements ClientsApi {}

class _FakeGroupSettingsApi extends _Throws implements GroupSettingsApi {}

class _FakeApiClient extends _Throws implements ApiClient {}

class _FakeAuth extends _Throws implements AuthRepository {
  @override
  ValueListenable<AuthSession?> get session => ValueNotifier(
    const AuthSession(
      baseUrl: 'https://example.test',
      isHosted: false,
      accountId: 'acct',
      companies: [],
      currentCompanyId: 'co-A',
      plan: 'pro',
    ),
  );
}

class _FakeServices extends _Throws implements Services {
  _FakeServices({
    required this.db,
    required this.settingsLevel,
    required this.statics,
  }) : company = _StubCompanyRepo(db: db, api: _FakeCompaniesApi()),
       clients = ClientRepository(db: db, api: _FakeClientsApi()),
       groupSettings = GroupSettingRepository(
         db: db,
         api: _FakeGroupSettingsApi(),
       );

  @override
  final AppDatabase db;
  @override
  final SettingsLevelController settingsLevel;
  @override
  final StaticsRepository statics;
  @override
  final CompanyRepository company;
  @override
  final ClientRepository clients;
  @override
  final GroupSettingRepository groupSettings;
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();

  @override
  Future<Formatter> formatterFor(String companyId) =>
      Future.error(StateError('not stubbed'));

  @override
  Formatter? formatterIfReady(String companyId) => null;
}

Widget _host(Services services) {
  final router = GoRouter(
    initialLocation: '/settings/company_details',
    routes: [
      GoRoute(
        path: '/settings/company_details',
        builder: (_, _) => const CompanyDetailsShell(),
        routes: [
          GoRoute(
            path: ':tab',
            builder: (_, state) =>
                CompanyDetailsShell(initialTab: state.pathParameters['tab']),
          ),
        ],
      ),
    ],
  );
  return MaterialApp.router(
    theme: buildInTheme(InTheme.light),
    localizationsDelegates: kTestLocalizationsDelegates,
    supportedLocales: kTestSupportedLocales,
    routerConfig: router,
    builder: (_, child) => MultiProvider(
      providers: [
        Provider<Services>.value(value: services),
        ChangeNotifierProvider<SettingsLevelController>.value(
          value: services.settingsLevel,
        ),
      ],
      child: child ?? const SizedBox.shrink(),
    ),
  );
}

void main() {
  late AppDatabase db;
  late StaticsRepository statics;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    statics = StaticsRepository(
      db: db,
      service: StaticsService(_FakeApiClient()),
    );
    await db.companiesDao.upsertAll([
      CompaniesCompanion.insert(
        id: 'co-A',
        name: 'Acme',
        settings: jsonEncode({'name': 'Acme', 'invoice_terms': 'Net 30'}),
        permissions: '',
        accountId: 'acct',
        token: 'tok',
        updatedAt: 1700000000,
      ),
    ]);
  });

  tearDown(() async => db.close());

  Future<_FakeServices> pump(
    WidgetTester tester,
    SettingsLevelController level,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = _FakeServices(
      db: db,
      settingsLevel: level,
      statics: statics,
    );
    await tester.runAsync(
      () => services.groupSettings.applyUpdateResponse(
        companyId: 'co-A',
        serverResponse: const GroupSettingApi(
          id: 'g1',
          name: 'Europe',
          settings: {'currency_id': '3'},
          updatedAt: 1700000000,
        ),
      ),
    );
    await tester.pumpWidget(_host(services));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    return services;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    // Drift's `markAsClosed` schedules a zero-duration timer on unsubscribe;
    // only a pump with a real duration fires it before the invariant check.
    await tester.pump(const Duration(milliseconds: 1));
  }

  String tabLabel(Tab tab) => tab.text!;

  testWidgets('company scope keeps all five tabs, Size and Industry', (
    tester,
  ) async {
    await pump(tester, SettingsLevelController());
    expect(tester.takeException(), isNull);
    expect(tester.widgetList<Tab>(find.byType(Tab)).map(tabLabel), [
      'Details',
      'Address',
      'Logo',
      'Defaults',
      'Documents',
    ]);
    expect(find.text('Size'), findsWidgets);
    expect(find.text('Industry'), findsWidgets);
    await unmount(tester);
  });

  testWidgets('group scope: the four overridable tabs, no Size / Industry, '
      "and an edit lands in the group's draft", (tester) async {
    final level = SettingsLevelController()
      ..setLevel(SettingsLevel.group, targetId: 'g1', targetName: 'Europe');
    await pump(tester, level);
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('settings-company-only-at-scope')),
      findsNothing,
    );
    expect(tester.widgetList<Tab>(find.byType(Tab)).map(tabLabel), [
      'Details',
      'Address',
      'Logo',
      'Defaults',
    ]);
    expect(find.byType(CompanyDetailsScreen), findsOneWidget);
    expect(find.text('Size'), findsNothing);
    expect(find.text('Industry'), findsNothing);

    final host = Provider.of<SettingsDraftHost>(
      tester.element(find.byType(CompanyDetailsScreen)),
      listen: false,
    );
    expect(host, isA<GroupSettingsDraftViewModel>());
    // Name is inherited until the override is ticked.
    expect(host.isOverridden('name'), isFalse);
    final nameRow = find.ancestor(
      of: find.widgetWithText(TextField, 'Name').first,
      matching: find.byType(Row),
    );
    await tester.tap(
      find.descendant(of: nameRow.first, matching: find.byType(Checkbox)),
    );
    await tester.pump();
    expect(host.isOverridden('name'), isTrue);
    await tester.enterText(
      find.widgetWithText(TextField, 'Name').first,
      'Acme Europe',
    );
    await tester.pump();
    expect(host.draftSettings.name, 'Acme Europe');
    expect(host.draft, isNull, reason: 'no company draft at group scope');

    await tester.runAsync(host.save);
    final rows = await tester.runAsync(() => db.select(db.outbox).get());
    final update = rows!.singleWhere(
      (r) => r.mutationKind == MutationKind.update.wireName,
    );
    expect(update.entityType, 'group');
    expect(update.entityId, 'g1');
    final settings =
        (jsonDecode(update.payload) as Map<String, dynamic>)['settings']
            as Map<String, dynamic>;
    expect(settings['name'], 'Acme Europe');
    expect(settings['currency_id'], '3', reason: 'other overrides kept');
    expect(settings.containsKey('invoice_terms'), isFalse);
    await unmount(tester);
  });

  testWidgets('client scope drops the Documents tab too', (tester) async {
    final level = SettingsLevelController()
      ..setLevel(SettingsLevel.client, targetId: 'c1', targetName: 'Acme');
    await pump(tester, level);
    expect(tester.takeException(), isNull);
    expect(
      tester.widgetList<Tab>(find.byType(Tab)).map(tabLabel),
      isNot(contains('Documents')),
    );
    expect(find.text('Size'), findsNothing);
    await unmount(tester);
  });

  group('uploadScopedLogo', () {
    final logo = BytesUploadSource(Uint8List.fromList([1, 2, 3]), 'logo.png');

    Future<OutboxRow> upload(SettingsLevelController level) async {
      final services = _FakeServices(
        db: db,
        settingsLevel: level,
        statics: statics,
      );
      await uploadScopedLogo(
        services,
        level: level,
        companyId: 'co-A',
        source: logo,
      );
      return (await db.select(db.outbox).get()).single;
    }

    test('group scope queues a logo_upload against the group', () async {
      final row = await upload(
        SettingsLevelController()
          ..setLevel(SettingsLevel.group, targetId: 'g1'),
      );
      expect(row.mutationKind, MutationKind.logoUpload.wireName);
      expect(row.entityType, 'group');
      expect(row.entityId, 'g1');
    });

    test('client scope queues a logo_upload against the client', () async {
      final row = await upload(
        SettingsLevelController()
          ..setLevel(SettingsLevel.client, targetId: 'c1'),
      );
      expect(row.mutationKind, MutationKind.logoUpload.wireName);
      expect(row.entityType, 'client');
      expect(row.entityId, 'c1');
    });

    test("company scope keeps the company's upload_logo update", () async {
      final row = await upload(SettingsLevelController());
      expect(row.mutationKind, MutationKind.update.wireName);
      expect(row.entityId, 'co-A');
      expect(row.payload, contains('"_action":"upload_logo"'));
    });
  });

  test('a logo echo reaches a dirty group draft unless the user changed '
      'the logo', () async {
    final repo = GroupSettingRepository(db: db, api: _FakeGroupSettingsApi());
    Future<void> echo(Map<String, dynamic> settings) =>
        repo.applyUpdateResponse(
          companyId: 'co-A',
          serverResponse: GroupSettingApi(
            id: 'g1',
            name: 'Europe',
            settings: settings,
            updatedAt: 1700000000,
          ),
        );
    await echo(const {'name': 'Acme Europe'});
    final vm = GroupSettingsDraftViewModel(
      repo: repo,
      db: db,
      companyId: 'co-A',
      groupId: 'g1',
    );
    addTearDown(vm.dispose);
    await vm.load();
    for (var i = 0; i < 100 && !vm.isLoaded; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    vm.updateSettings((s) => s.copyWith(website: 'https://eu.example.com'));

    await echo(const {
      'name': 'Acme Europe',
      'company_logo': 'https://cdn.example.com/eu.png',
    });
    for (var i = 0; i < 100 && vm.initialSettings.companyLogo == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(vm.draftSettings.companyLogo, 'https://cdn.example.com/eu.png');
    expect(vm.draftSettings.website, 'https://eu.example.com');
    expect(vm.isDirty, isTrue);
  });
}
