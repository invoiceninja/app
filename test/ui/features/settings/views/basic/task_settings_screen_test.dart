import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/client_settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/view_models/task_settings_view_model.dart';
import 'package:admin/ui/features/settings/views/basic/task_settings_screen.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/overridable_dropdown_field.dart';
import 'package:admin/ui/features/settings/widgets/overridable_field.dart';
import 'package:admin/ui/features/settings/widgets/settings_screen_scaffold.dart';

import '../../../../../_localization_helper.dart';

/// Regression guard for the client-scope mis-target bug: Task Settings used
/// `SettingsCompanyScopedHost` directly, so at client scope its cascade
/// `Overridable*` fields wrote to the *company* settings instead of the
/// client's override blob. The fix routes the screen through
/// `CascadeSettingsScaffold`, which swaps to a `ClientSettingsDraftViewModel`
/// at client scope. These tests pin the host the body binds to at each scope.

class _FakeCompaniesApi implements CompaniesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeClientsApi implements ClientsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Company repo stub: `watchCompany` returns a controller stream (never
/// emits in these tests — the host type is read from the always-present
/// scaffold chrome, above the loading spinner) and `refresh` is a no-op so
/// no `CompaniesApi` call is made.
class _StubCompanyRepo extends CompanyRepository {
  _StubCompanyRepo({required super.db, required super.api});
  final _controllers = <String, StreamController<Company?>>{};
  @override
  Stream<Company?> watchCompany(String companyId) => _controllers
      .putIfAbsent(companyId, StreamController<Company?>.broadcast)
      .stream;
  @override
  Future<void> refresh(String companyId) async {}

  /// Push a company through `watchCompany`'s stream so the body renders
  /// instead of sitting on the loading spinner. Call *after* `pumpWidget`
  /// (the controllers are broadcast, so they don't replay to a late listener).
  void emit(String companyId, Company? company) => _controllers
      .putIfAbsent(companyId, StreamController<Company?>.broadcast)
      .add(company);
}

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueNotifier<AuthSession?> _session;
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices({
    required this.auth,
    required this.company,
    required this.clients,
    required this.db,
    required this.settingsLevel,
    required this.unsavedChangesGuard,
    String? serverVersion,
  }) : serverVersion = ValueNotifier<String?>(serverVersion);
  @override
  final AuthRepository auth;
  @override
  final CompanyRepository company;
  @override
  final ClientRepository clients;
  @override
  final AppDatabase db;
  @override
  final SettingsLevelController settingsLevel;
  @override
  final UnsavedChangesGuard unsavedChangesGuard;
  @override
  final ValueNotifier<String?> serverVersion;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// A session whose company has every module on — Tasks included, which the
/// Chrome extension card needs.
AuthSession _sessionWithTasks(String companyId) => AuthSession(
  baseUrl: 'https://example.test',
  isHosted: false,
  accountId: 'acct',
  companies: [
    AuthCompany(
      id: companyId,
      name: 'Acme',
      displayName: 'Acme',
      permissions: '',
      isAdmin: true,
      isOwner: true,
      enabledModules: 0x7fffffff,
    ),
  ],
  currentCompanyId: companyId,
);

AuthSession _sessionWith(String companyId, {bool isHosted = false}) =>
    AuthSession(
      baseUrl: 'https://example.test',
      isHosted: isHosted,
      accountId: 'acct',
      companies: const [],
      currentCompanyId: companyId,
    );

void main() {
  late AppDatabase db;
  late _StubCompanyRepo companyRepo;
  late ClientRepository clientRepo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    companyRepo = _StubCompanyRepo(db: db, api: _FakeCompaniesApi());
    clientRepo = ClientRepository(db: db, api: _FakeClientsApi());
  });
  tearDown(() async {
    await db.close();
  });

  Widget host(Services services) => MaterialApp(
    theme: buildInTheme(InTheme.light),
    localizationsDelegates: kTestLocalizationsDelegates,
    supportedLocales: kTestSupportedLocales,
    home: MultiProvider(
      providers: [
        Provider<Services>.value(value: services),
        ChangeNotifierProvider<SettingsLevelController>.value(
          value: services.settingsLevel,
        ),
      ],
      child: const TaskSettingsScreen(),
    ),
  );

  // Read the SettingsDraftHost the body is bound to, from the scaffold chrome
  // (present regardless of load state, so we don't have to wait out the
  // loading spinner's infinite animation).
  SettingsDraftHost hostOf(WidgetTester tester) {
    final ctx = tester.element(find.byType(SettingsScreenScaffold));
    return Provider.of<SettingsDraftHost>(ctx, listen: false);
  }

  testWidgets('at company scope, binds to the company TaskSettingsViewModel', (
    tester,
  ) async {
    final services = _FakeServices(
      auth: _FakeAuth(ValueNotifier(_sessionWith('co-A'))),
      company: companyRepo,
      clients: clientRepo,
      db: db,
      settingsLevel: SettingsLevelController(),
      unsavedChangesGuard: UnsavedChangesGuard(),
    );

    await tester.pumpWidget(host(services));
    await tester.pump();

    expect(hostOf(tester), isA<TaskSettingsViewModel>());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'at client scope, binds to the client override VM (not the company)',
    (tester) async {
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co-A',
          name: 'Acme',
          settings: '{}',
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
          enabledModules: const Value(32767),
        ),
      ]);
      final level = SettingsLevelController()
        ..setLevel(
          SettingsLevel.client,
          targetId: 'client-1',
          targetName: 'Client One',
        );
      final services = _FakeServices(
        auth: _FakeAuth(ValueNotifier(_sessionWith('co-A'))),
        company: companyRepo,
        clients: clientRepo,
        db: db,
        settingsLevel: level,
        unsavedChangesGuard: UnsavedChangesGuard(),
      );

      await tester.pumpWidget(host(services));
      await tester.pump();

      // Before the fix this was a company-scoped TaskSettingsViewModel, so
      // edits PUT the company. It must now be the client-scoped VM.
      final bound = hostOf(tester);
      expect(bound, isA<ClientSettingsDraftViewModel>());
      expect(bound, isNot(isA<TaskSettingsViewModel>()));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  // "Task Rounding Direction" (`round_tasks`) labelled the Enabled / Disabled
  // dropdown, while the real direction was a bare "Direction" below it. React
  // labels its up / down toggle with it; the on / off field reads "Rounding".
  testWidgets(
    'Task Rounding Direction labels the direction, not the on / off',
    (tester) async {
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co-A',
          name: 'Acme',
          settings: '{"task_round_to_nearest": 900}',
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
          enabledModules: const Value(32767),
        ),
      ]);
      final level = SettingsLevelController()
        ..setLevel(
          SettingsLevel.client,
          targetId: 'client-1',
          targetName: 'Client One',
        );
      final services = _FakeServices(
        auth: _FakeAuth(ValueNotifier(_sessionWith('co-A'))),
        company: companyRepo,
        clients: clientRepo,
        db: db,
        settingsLevel: level,
        unsavedChangesGuard: UnsavedChangesGuard(),
      );

      await tester.pumpWidget(host(services));
      await tester.pumpAndSettle();

      final onOff = find.byKey(const ValueKey('round-enable-true'));
      expect(onOff, findsOneWidget);
      final onOffField = find
          .ancestor(of: onOff, matching: find.byType(OverridableField))
          .first;
      expect(
        find.descendant(of: onOffField, matching: find.text('Rounding')),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: onOffField,
          matching: find.text('Task Rounding Direction'),
        ),
        findsNothing,
      );
      final direction = tester.widget<OverridableDropdownField<bool>>(
        find.byWidgetPredicate(
          (w) =>
              w is OverridableDropdownField<bool> &&
              w.apiKey == 'task_round_up',
        ),
      );
      expect(direction.label, 'Task Rounding Direction');
      expect(direction.helperText, 'Round task times up or down.');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  // Fix 5: with the company's rounding turned off, a client must still be able
  // to opt into a per-client rounding override. The override checkbox now
  // lives on the always-visible enable dropdown (it used to live on the
  // granularity dropdown, which is hidden while rounding is off).
  testWidgets(
    'at client scope with company rounding off, the rounding override is '
    'reachable',
    (tester) async {
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co-A',
          name: 'Acme',
          // No task_round_to_nearest → rounding is inherited "off".
          settings: '{}',
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
          enabledModules: const Value(32767),
        ),
      ]);
      final level = SettingsLevelController()
        ..setLevel(
          SettingsLevel.client,
          targetId: 'client-1',
          targetName: 'Client One',
        );
      final services = _FakeServices(
        auth: _FakeAuth(ValueNotifier(_sessionWith('co-A'))),
        company: companyRepo,
        clients: clientRepo,
        db: db,
        settingsLevel: level,
        unsavedChangesGuard: UnsavedChangesGuard(),
      );

      await tester.pumpWidget(host(services));
      await tester.pumpAndSettle();

      // The enable dropdown renders even with rounding off, wrapped in an
      // OverridableField that exposes the task_round_to_nearest checkbox.
      final enableDropdown = find.byKey(const ValueKey('round-enable-false'));
      expect(enableDropdown, findsOneWidget);
      final roundingCheckbox = find.descendant(
        of: find
            .ancestor(
              of: enableDropdown,
              matching: find.byType(OverridableField),
            )
            .first,
        matching: find.byType(Checkbox),
      );
      expect(
        roundingCheckbox,
        findsOneWidget,
        reason:
            'the rounding override must be reachable when company '
            'rounding is off',
      );

      // Opting in registers the override on the client (not a no-op).
      await tester.ensureVisible(roundingCheckbox);
      await tester.pump();
      await tester.tap(roundingCheckbox);
      await tester.pump();
      expect(hostOf(tester).isOverridden('task_round_to_nearest'), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  // invoiceninja/app#55: the Configure Statuses button used to hang off
  // the bottom of the Rounding card, which has nothing to do with statuses —
  // and since `/settings/task_statuses` has no settings-sidebar row, that
  // button is the screen's only entry point. It belongs in the Tasks card,
  // below Show Task Billable.
  testWidgets('Configure Statuses lives in the Tasks card, not Rounding', (
    tester,
  ) async {
    final services = _FakeServices(
      auth: _FakeAuth(ValueNotifier(_sessionWith('co-A'))),
      company: companyRepo,
      clients: clientRepo,
      db: db,
      settingsLevel: SettingsLevelController(),
      unsavedChangesGuard: UnsavedChangesGuard(),
    );

    await tester.pumpWidget(host(services));
    await tester.pump();
    companyRepo.emit('co-A', const Company(id: 'co-A', name: 'Acme'));
    await tester.pumpAndSettle();

    final l10n = bundledLocalization();
    final button = find.widgetWithText(
      OutlinedButton,
      l10n.lookup('configure_statuses'),
    );
    expect(button, findsOneWidget);

    // Its nearest FormSection ancestor must be the Tasks card. `.first` is
    // the innermost ancestor, i.e. the section that actually holds it.
    final section = tester.widget<FormSection>(
      find.ancestor(of: button, matching: find.byType(FormSection)).first,
    );
    expect(
      section.title,
      l10n.lookup('tasks'),
      reason: 'Configure Statuses must sit in the Tasks card, not Rounding',
    );

    // …and directly below Show Task Billable, with nothing else after it.
    expect(section.children.last, isA<Align>());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('Configure Statuses is hidden at client scope', (tester) async {
    final level = SettingsLevelController()
      ..setLevel(
        SettingsLevel.client,
        targetId: 'client-1',
        targetName: 'Client One',
      );
    final services = _FakeServices(
      auth: _FakeAuth(ValueNotifier(_sessionWith('co-A'))),
      company: companyRepo,
      clients: clientRepo,
      db: db,
      settingsLevel: level,
      unsavedChangesGuard: UnsavedChangesGuard(),
    );

    await tester.pumpWidget(host(services));
    await tester.pumpAndSettle();

    // Task statuses are a company-level list — the button is company-scope
    // only, and moving it between cards must not change that.
    expect(
      find.text(bundledLocalization().lookup('configure_statuses')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  // `default_task_description`: an older self-hosted server keeps the
  // company's value but drops a client's or a group's, so the field is
  // offered at those scopes only where the server keeps it.
  group('Default Task Description', () {
    Finder field() =>
        find.text(bundledLocalization().lookup('default_task_description'));

    Future<void> pumpAt(
      WidgetTester tester, {
      required bool client,
      String? serverVersion,
      bool isHosted = false,
    }) async {
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co-A',
          name: 'Acme',
          settings: '{}',
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
          enabledModules: const Value(32767),
        ),
      ]);
      final level = SettingsLevelController();
      if (client) {
        level.setLevel(
          SettingsLevel.client,
          targetId: 'client-1',
          targetName: 'Client One',
        );
      }
      final services = _FakeServices(
        auth: _FakeAuth(
          ValueNotifier(_sessionWith('co-A', isHosted: isHosted)),
        ),
        company: companyRepo,
        clients: clientRepo,
        db: db,
        settingsLevel: level,
        unsavedChangesGuard: UnsavedChangesGuard(),
        serverVersion: serverVersion,
      );
      await tester.pumpWidget(host(services));
      await tester.pump();
      if (!client) {
        companyRepo.emit('co-A', const Company(id: 'co-A', name: 'Acme'));
      }
      await tester.pumpAndSettle();
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }

    testWidgets('at company scope on any server', (tester) async {
      await pumpAt(tester, client: false, serverVersion: '5.14.1');
      expect(field(), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('not at client scope on an older self-hosted server', (
      tester,
    ) async {
      await pumpAt(tester, client: true, serverVersion: '5.14.1');
      expect(field(), findsNothing);
      await unmount(tester);
    });

    testWidgets('at client scope from 5.14.2', (tester) async {
      await pumpAt(tester, client: true, serverVersion: '5.14.2');
      expect(field(), findsOneWidget);
      await unmount(tester);
    });

    // Hosted is not exempt: the server change may not be deployed there yet.
    testWidgets('at client scope on hosted only once it reports 5.14.2', (
      tester,
    ) async {
      await pumpAt(
        tester,
        client: true,
        isHosted: true,
        serverVersion: '5.14.1',
      );
      expect(field(), findsNothing);
      await unmount(tester);
      await pumpAt(
        tester,
        client: true,
        isHosted: true,
        serverVersion: '5.14.2',
      );
      expect(field(), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('appears when the server version lands after the first build', (
      tester,
    ) async {
      await pumpAt(tester, client: true);
      expect(field(), findsNothing);
      final services =
          tester.element(find.byType(SettingsScreenScaffold)).read<Services>()
              as _FakeServices;
      services.serverVersion.value = '5.14.2';
      await tester.pumpAndSettle();
      expect(field(), findsOneWidget);
      await unmount(tester);
    });
  });

  // docs/companion-apps.md: a link to the Chrome extension, at company scope,
  // where the extension can run — never native macOS (Apple 2.3.10).
  group('Chrome extension card', () {
    Finder card() =>
        find.text(bundledLocalization().lookup('get_the_extension'));

    Future<void> pumpAt(
      WidgetTester tester,
      TargetPlatform platform, {
      SettingsLevelController? level,
    }) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co-A',
          name: 'Acme',
          settings: '{}',
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
          enabledModules: const Value(32767),
        ),
      ]);
      final services = _FakeServices(
        auth: _FakeAuth(ValueNotifier(_sessionWithTasks('co-A'))),
        company: companyRepo,
        clients: clientRepo,
        db: db,
        settingsLevel: level ?? SettingsLevelController(),
        unsavedChangesGuard: UnsavedChangesGuard(),
      );
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(host(services));
      await tester.pump();
      companyRepo.emit('co-A', const Company(id: 'co-A', name: 'Acme'));
      await tester.pumpAndSettle();
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
    }

    testWidgets('on Windows, the last card at company scope', (tester) async {
      await pumpAt(tester, TargetPlatform.windows);
      expect(card(), findsOneWidget);
      final l10n = bundledLocalization();
      final sections = tester
          .widgetList<FormSection>(find.byType(FormSection))
          .toList();
      expect(sections.last.title, l10n.lookup('chrome_extension'));
      await unmount(tester);
    });

    testWidgets('never on native macOS', (tester) async {
      await pumpAt(tester, TargetPlatform.macOS);
      expect(
        find.text(bundledLocalization().lookup('show_task_billable')),
        findsOneWidget,
        reason: 'the body rendered',
      );
      expect(card(), findsNothing);
      expect(find.textContaining('Chrome'), findsNothing);
      await unmount(tester);
    });

    testWidgets('not at client scope', (tester) async {
      await pumpAt(
        tester,
        TargetPlatform.windows,
        level: SettingsLevelController()
          ..setLevel(
            SettingsLevel.client,
            targetId: 'client-1',
            targetName: 'Client One',
          ),
      );
      expect(
        find.byKey(const ValueKey('round-enable-false')),
        findsOneWidget,
        reason: 'the body rendered',
      );
      expect(card(), findsNothing);
      await unmount(tester);
    });
  });
}
