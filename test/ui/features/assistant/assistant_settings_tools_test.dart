import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/app/entity_modules.dart';
import 'package:admin/app/router.dart' show buildRouter;
import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/ui/features/assistant/tools/settings_tools.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';

import '../../../_localization_helper.dart';

const _allModules = 0xFFFFFF;

AuthSession _session({
  bool admin = true,
  String permissions = '',
  String plan = 'pro',
  int modules = _allModules,
}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: 'co1',
  plan: plan,
  planExpires: '2099-01-01',
  companies: [
    AuthCompany(
      id: 'co1',
      name: 'Co',
      displayName: 'Co',
      permissions: permissions,
      isAdmin: admin,
      isOwner: false,
      enabledModules: modules,
    ),
  ],
);

void main() {
  // The settings search asks the platform what it can do.
  TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = bundledLocalization();

  AssistantLinksAnswer find(
    String query, {
    AuthSession? session,
    bool cascade = false,
  }) {
    final s = session ?? _session();
    final me = s.currentCompany!;
    return findSettingAnswer(
      query,
      l10n,
      scope: SettingsSearchScope(
        enabledModules: me.enabledModules,
        isAdminOrOwner: me.isAdmin,
        isCascade: cascade,
        isHosted: true,
      ),
      session: s,
    );
  }

  AssistantLink first(String query) => find(query).links.first;

  group('find_setting', () {
    test('the footer: its tab, its breadcrumb and the field to flash', () {
      final link = first('invoice footer');
      expect(link.title, 'Invoice Footer');
      expect(link.crumb, 'Settings › Company Details › Defaults');
      expect(link.route, '/settings/company_details/defaults');
      expect(l10n.lookup(link.revealKey!), 'Invoice Footer');
      expect(link.plan, isNull);
    });

    test('a whole page has no field to flash', () {
      final link = first('email settings');
      expect(link.title, 'Email Settings');
      expect(link.crumb, 'Settings');
      expect(link.revealKey, isNull);
    });

    test('the words people put around a setting don\'t hide it', () {
      for (final (query, route) in [
        ('where do I change the invoice footer', 'company_details/defaults'),
        ('payment reminders', 'templates_and_reminders'),
        ('reminders', 'templates_and_reminders'),
        if (kRemindersShipped)
          ('remind me to start a timer', 'device_settings/time_tracking'),
        ('time tracking reminders', 'device_settings/time_tracking'),
        ('default payment terms', 'online_payments/defaults'),
        ('dark mode', 'device_settings'),
        ('change my password', 'user_details/password'),
        ('smtp', 'email_settings'),
        ('company logo', 'company_details/logo'),
      ]) {
        expect(first(query).route, '/settings/$route', reason: query);
      }
    });

    test('at most three, each named by a label, never a page\'s help text', () {
      for (final query in ['number format', 'time zone', 'invoice', 'a']) {
        final links = find(query).links;
        expect(links.length, inInclusiveRange(1, kAssistantMaxLinks));
        for (final link in links) {
          expect(link.title.length, lessThan(61), reason: query);
        }
      }
    });

    test('no match: Settings, and the model is told to try another word', () {
      for (final query in ['zebra', 'invoice zebra', '🦓']) {
        final answer = find(query);
        expect(answer.isFallback, isTrue, reason: query);
        expect(answer.links.single.route, '/settings');
        expect(answer.note, contains('one other word'));
        expect(answer.modelRows, isEmpty);
      }
    });

    test('a user who can\'t change the company\'s settings is told so, and '
        'still taken there', () {
      final staff = _session(admin: false, permissions: 'view_all');
      final answer = find('invoice footer', session: staff);
      expect(answer.links.first.route, '/settings/company_details/defaults');
      expect(answer.note, contains('only an admin'));
      // Their own settings are theirs.
      expect(find('dark mode', session: staff).note, isNull);
      expect(
        find('change my password', session: staff).links.first.route,
        '/settings/user_details/password',
      );
      expect(find('invoice footer').note, isNull);
    });

    test('a page they can\'t open at all is never linked, and why is said', () {
      final answer = find('system logs', session: _session(admin: false));
      expect(answer.isFallback, isTrue);
      expect(answer.note, contains('Only an admin'));
      expect([for (final l in answer.links) l.route], ['/settings']);
      // An admin gets it.
      expect(first('system logs').route, '/settings/system_logs');
    });

    test('a page of a module that is off leads to where it is turned on', () {
      final off = find('kanban', session: _session(modules: 0));
      expect(off.isFallback, isTrue);
      expect(off.note, contains('turned off'));
      expect(
        off.links.single.route,
        '/settings/account_management/enabled_modules',
      );
      // Someone who can't turn it on is told who can.
      final staff = find('kanban', session: _session(modules: 0, admin: false));
      expect(staff.note, contains('An admin can turn it on'));
      expect(staff.links.single.route, '/settings');
    });

    test('a page the plan lacks is marked with the plan, and still linked', () {
      final free = _session(plan: '');
      final link = find('email settings', session: free).links.first;
      expect(link.plan, PlanTier.pro);
      expect(link.route, '/settings/email_settings');
      expect(
        find('email settings', session: free).modelRows.first['needs_plan'],
        'pro',
      );
      expect(first('email settings').plan, isNull);
    });

    test('a page only the company has is marked, so that opening it leaves a '
        'client\'s settings', () {
      expect(first('danger zone').companyOnly, isTrue);
      expect(first('invoice footer').companyOnly, isFalse);
      final off = find('kanban', session: _session(modules: 0));
      expect(off.links.single.companyOnly, isTrue);
    });

    test('while a client\'s settings are edited, a module that is off is not '
        'turned on for everybody', () {
      for (final query in ['kanban', 'should be invoiced']) {
        final off = find(query, session: _session(modules: 0), cascade: true);
        expect(off.isFallback, isTrue, reason: query);
        expect([for (final l in off.links) l.route], ['/settings']);
      }
      // The company's own page, before why it is off.
      expect(
        find(
          'should be invoiced',
          session: _session(modules: 0),
          cascade: true,
        ).note,
        contains('whole company'),
      );
      final screen = openScreenAnswer(
        AssistantScreen.quotes,
        l10n,
        session: _session(modules: 0),
        editingCompany: false,
      );
      expect(screen.links, isEmpty);
    });

    test('while a client\'s settings are edited, a company page is not one of '
        'them', () {
      final answer = find('danger zone', cascade: true);
      expect(answer.isFallback, isTrue);
      expect(answer.note, contains('whole company'));
      expect(first('danger zone').route, contains('danger_zone'));
    });
  });

  group('open_screen', () {
    AssistantLinksAnswer open(AssistantScreen screen, [AuthSession? session]) =>
        openScreenAnswer(screen, l10n, session: session ?? _session());

    test('every screen has a name, and a route the router knows', () {
      final router = buildRouter(
        isAuthenticated: () => true,
        postLoginRoute: () => '/clients',
        refreshListenable: ValueNotifier<int>(0),
        registry: EntityRegistry({
          for (final m in [...kWiredEntityModules, ...kDisabledEntityModules])
            m.type: m.toHandlers(DisabledEntityDispatcher(m.type)),
        }, branchOrder: kBranchOrder),
      );
      addTearDown(router.dispose);
      for (final screen in AssistantScreen.values) {
        final link = open(screen).links.single;
        expect(link.title, isNot(screen.id), reason: 'no name: ${screen.id}');
        expect(
          router.configuration.findMatch(Uri.parse(link.route)).isError,
          isFalse,
          reason: screen.id,
        );
      }
      // A list's name is the sidebar's.
      for (final screen in AssistantScreen.values) {
        if (screen.entity case final type?) {
          final module = kWiredEntityModules.firstWhere((m) => m.type == type);
          expect(module.routePath, screen.route);
          expect(module.labelKey, screen.id);
        }
      }
    });

    test('recurring invoices', () {
      final answer = open(AssistantScreen.recurringInvoices);
      expect(answer.isFallback, isFalse);
      expect(answer.links.single.route, '/recurring_invoices');
      expect(answer.modelRows, [
        {'title': 'Recurring Invoices'},
      ]);
    });

    test('a module that is off, a list they may not see, a plan they lack', () {
      final off = open(AssistantScreen.quotes, _session(modules: 0));
      expect(off.note, contains('turned off'));
      expect(off.links.single.route, contains('enabled_modules'));

      final hidden = open(AssistantScreen.invoices, _session(admin: false));
      expect(hidden.links, isEmpty);
      expect(hidden.note, contains('may not see'));
      expect(hidden.modelMeta['note'], hidden.note);

      final free = open(AssistantScreen.reports, _session(plan: ''));
      expect(free.links.single.plan, PlanTier.pro);
      expect(open(AssistantScreen.reports).links.single.plan, isNull);
    });
  });

  testWidgets('wired to the app, both answer in its words', (tester) async {
    late AppDatabase db;
    late Services services;
    await tester.runAsync(() async {
      db = AppDatabase(NativeDatabase.memory());
      services = Services.build(
        db: db,
        tokenStorage: InMemoryTokenStorage(),
        connectivityWatcher: ConnectivityWatcher.fixed(online: false),
      );
    });
    final root = GlobalKey();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<SettingsLevelController>.value(
            value: services.settingsLevel,
          ),
          ChangeNotifierProvider(create: (_) => SettingsRevealController()),
        ],
        child: MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: SizedBox(key: root),
        ),
      ),
    );
    final handlers = assistantSettingsTools(() => root.currentContext);
    Future<AssistantLinksAnswer> run(
      String tool,
      Map<String, Object?> input,
    ) async {
      final outcome = await tester.runAsync(
        () => handlers[tool]!(
          'co1',
          AssistantDeviceCall(tool, input),
          stopped: Completer<void>().future,
        ),
      );
      return (outcome! as AssistantDeviceAnswered).answer
          as AssistantLinksAnswer;
    }

    final found = await run('find_setting', {'query': 'invoice footer'});
    expect(found.links.first.route, '/settings/company_details/defaults');
    final opened = await run('open_screen', {'screen': 'clients'});
    expect(opened.links.single.title, 'Clients');

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await services.auth.dispose();
      await db.close();
    });
  });
}
