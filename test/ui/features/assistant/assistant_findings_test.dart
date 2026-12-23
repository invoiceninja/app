import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/bank_account_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/quote_repository.dart';
import 'package:admin/data/repositories/recurring_invoice_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/list_status_tabs.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/answers/findings_answer.dart';
import 'package:admin/ui/features/assistant/tools/account_tools.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';

import '../../../_localization_helper.dart';
import '../reports/_report_screen_harness.dart' show reportTestFormatter;

/// What "Not for me" wrote.
class _UserSettings implements UserSettingsRepository {
  final patches = <Map<String, Object?>>[];

  /// Nothing can be saved.
  bool fails = false;

  @override
  Future<Map<String, dynamic>?> getSettings(String companyId) async => null;

  @override
  Future<bool> patchSettings({
    required String companyId,
    required Map<String, Object?> patch,
  }) async {
    patches.add({'company': companyId, ...patch});
    return !fails;
  }

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Written implements Services {
  @override
  final _UserSettings userSettings = _UserSettings();
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Auth implements AuthRepository {
  @override
  final ValueNotifier<AuthSession?> session = ValueNotifier(null);
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Assistant implements AssistantController {
  @override
  AssistantAbilities get abilities => const AssistantAbilities();
  @override
  bool offers(String tool) => tool == 'feature_usage';
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

/// The app's services, signed in as whoever a test says.
class _SignedIn implements Services {
  _SignedIn(this._app);
  final Services _app;
  @override
  final _Auth auth = _Auth();
  @override
  final _Assistant assistant = _Assistant();
  @override
  CompanyRepository get company => _app.company;
  @override
  AppDatabase get db => _app.db;
  @override
  BankAccountRepository get bankAccounts => _app.bankAccounts;
  @override
  UserSettingsRepository get userSettings => _app.userSettings;
  @override
  QuoteRepository get quotes => _app.quotes;
  @override
  ExpenseRepository get expenses => _app.expenses;
  @override
  TaskRepository get tasks => _app.tasks;
  @override
  RecurringInvoiceRepository get recurringInvoices => _app.recurringInvoices;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

AuthSession _session({
  bool admin = true,
  String permissions = '',
  String plan = 'pro',
  bool hosted = true,
  int modules = 0xFFFFFF,
  int trialDaysLeft = -1,
}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: hosted,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: 'co1',
  plan: plan,
  planExpires: '2099-01-01',
  trialDaysLeft: trialDaysLeft,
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

AssistantFindingsAnswer _answer({
  List<AssistantFinding>? findings,
  List<AssistantCheck> passed = const [
    AssistantCheck.logo,
    AssistantCheck.address,
  ],
  List<AssistantCheck> unproven = const [],
  AssistantGap gap = AssistantGap.sync,
  bool offersSuggestions = false,
  AssistantCoverage? coverage,
  List<AssistantFinding> notForThem = const [],
}) {
  final found =
      findings ??
      [
        AssistantFinding(
          AssistantCheck.overdue,
          tally: AssistantTally(
            3,
            amounts: {'1': Decimal.parse('9840'), '3': Decimal.fromInt(1250)},
          ),
        ),
        const AssistantFinding(AssistantCheck.onlinePayments),
        const AssistantFinding(
          AssistantCheck.clientEmails,
          tally: AssistantTally(3),
          name: 'Acme',
          others: 2,
        ),
      ];
  return AssistantFindingsAnswer(
    companyId: 'co1',
    findings: found,
    fixes: {
      for (final f in found)
        f.check: AssistantOpenFix(
          'view',
          AssistantLink(title: f.check.id, route: '/${f.check.id}'),
        ),
    },
    passed: passed,
    unproven: unproven,
    gap: gap,
    notForThem: notForThem,
    offersSuggestions: offersSuggestions,
    coverage: coverage,
    suggestions: found.isNotEmpty && found.first.check.isSuggestion,
  );
}

void main() {
  final l10n = bundledLocalization();

  test('every check has its words', () {
    for (final check in AssistantCheck.values) {
      for (final count in [1, 2]) {
        final f = AssistantFinding(check, tally: AssistantTally(count));
        for (final key in [
          f.titleKey,
          f.whyKey,
          if (!check.isSuggestion) check.nameKey,
        ]) {
          final text = l10n.lookup(key, const {'count': '2', 'client': 'Acme'});
          expect(text, isNot(key), reason: 'no string for $key');
          expect(text, isNot(contains(':')), reason: key);
        }
      }
    }
    for (final section in AssistantFindingSection.values) {
      final key = 'assistant_findings_${section.name}';
      expect(l10n.lookup(key), isNot(key));
    }
  });

  group('each finding\'s button', () {
    AssistantLink linkOf(AssistantFinding f, {AuthSession? session}) =>
        assistantFindingLink(
          f,
          l10n,
          session: session ?? _session(),
          today: const Date(2026, 12, 6),
        );

    test('opens the list on exactly that, or the one record', () {
      for (final (check, route, tab) in [
        (AssistantCheck.overdue, '/invoices', 'overdue'),
        (AssistantCheck.drafts, '/invoices', 'draft'),
        (AssistantCheck.failedPayments, '/payments', 'failed'),
        (AssistantCheck.unapplied, '/payments', 'unapplied'),
        (AssistantCheck.credits, '/credits', 'unapplied'),
        (AssistantCheck.tasks, '/tasks', 'uninvoiced'),
        (AssistantCheck.expenses, '/expenses', 'pending'),
        (AssistantCheck.pausedRecurring, '/recurring_invoices', 'paused'),
        (AssistantCheck.expiredQuotes, '/quotes', 'expired'),
        (AssistantCheck.clientEmails, '/clients', 'outstanding'),
      ]) {
        final many = linkOf(
          AssistantFinding(check, tally: const AssistantTally(2)),
        );
        expect(many.route, route, reason: check.id);
        expect(many.list!.filters, {
          kBadgeModeFilterKey: {tab},
        });
        // Failed ones are deleted by the server as they fail.
        expect(
          many.list!.states,
          check == AssistantCheck.failedPayments
              ? {EntityState.active, EntityState.deleted}
              : isNull,
        );
        // A tab the list really has.
        final type = EntityType.values.firstWhere(
          (t) =>
              route == '/${t.name}s' ||
              (t == EntityType.recurringInvoice &&
                  route == '/recurring_invoices'),
        );
        expect(
          [for (final s in kListStatusTabs[type]!) s.modeId],
          contains(tab),
          reason: check.id,
        );
        final one = linkOf(
          AssistantFinding(check, tally: const AssistantTally(1, onlyId: 'x')),
        );
        expect(one.route, '$route/x');
        expect(one.list, isNull);
      }
      final soon = linkOf(
        const AssistantFinding(
          AssistantCheck.expiringQuotes,
          tally: AssistantTally(2),
        ),
      );
      expect(soon.list!.filters, {
        'client_status': {'sent'},
        'due_date_range': {'due_date,2026-12-06,2026-12-13'},
      });
    });

    test('a client with only a draft isn\'t on the list of those who owe', () {
      AssistantLink of(List<bool> owe) => linkOf(
        reviewAccount(
          AssistantAccountFacts(
            sees: const {EntityType.invoice, EntityType.client},
            clientsWithoutEmail: [
              for (final (i, owes) in owe.indexed)
                (id: 'c$i', name: 'Acme', owes: owes),
            ],
          ),
        ).findings.single,
      );
      expect(of([true, true]).list!.filters, {
        kBadgeModeFilterKey: {'outstanding'},
      });
      expect(of([true, false]).route, '/clients');
      expect(of([true, false]).list!.filters, isEmpty);
      expect(of([false]).route, '/clients/c0');
    });

    test('a deleted client\'s invoices are only on its own page', () {
      AssistantLink of(Set<String> ids) => linkOf(
        AssistantFinding(
          AssistantCheck.deletedClients,
          tally: AssistantTally(ids.length, onlyId: 'inv'),
          ids: ids,
        ),
      );
      expect(of({'c1'}).route, '/clients/c1');
      final several = of({'c1', 'c2'});
      expect(several.route, '/clients');
      expect(several.list!.states, {EntityState.deleted});
    });

    test('a setting\'s is on its page, the company\'s own, in the catalog', () {
      for (final check in [
        AssistantCheck.onlinePayments,
        AssistantCheck.testPayments,
        AssistantCheck.reminders,
        AssistantCheck.logo,
        AssistantCheck.address,
        AssistantCheck.taxNumber,
        AssistantCheck.bankConnections,
        AssistantCheck.useOnlinePayments,
        AssistantCheck.useReminders,
        AssistantCheck.useBankFeeds,
        AssistantCheck.useEInvoicing,
      ]) {
        final link = linkOf(AssistantFinding(check));
        expect(link.route, startsWith('/settings/'), reason: check.id);
        expect(link.companyOnly, isTrue);
        final field = link.revealKey;
        if (field == null) continue;
        final found = kSettingsSearchCatalog.entries.any(
          (s) => s.value.any(
            (t) =>
                link.route ==
                    [
                      kSettingsSectionsBySlug[s.key]!.route,
                      if (t.path.isNotEmpty) t.path,
                    ].join('/') &&
                t.keys.contains(field),
          ),
        );
        expect(found, isTrue, reason: '${check.id}: $field');
      }
    });

    test('what the plan lacks is named, and still linked', () {
      final free = _session(plan: '');
      expect(
        linkOf(
          const AssistantFinding(AssistantCheck.useReminders),
          session: free,
        ).plan,
        PlanTier.pro,
      );
      for (final check in [
        AssistantCheck.useBankFeeds,
        AssistantCheck.useEInvoicing,
      ]) {
        expect(
          linkOf(AssistantFinding(check), session: _session()).plan,
          PlanTier.enterprise,
        );
      }
      expect(
        linkOf(
          const AssistantFinding(AssistantCheck.useBankFeeds),
          session: _session(hosted: false, plan: ''),
        ).plan,
        isNull,
      );
    });

    // A hosted trial is a Pro trial, and the server connects and syncs a bank
    // only for a paid Enterprise plan (`NordigenController`,
    // `BankTransactionSync`), so the screen keeps Connect from a trial and
    // the link says why.
    test('a hosted trial is told bank feeds need Enterprise', () {
      final trial = _session(trialDaysLeft: 5);
      expect(trial.hasEnterpriseAccess, isTrue);
      for (final check in [
        AssistantCheck.useBankFeeds,
        AssistantCheck.bankConnections,
      ]) {
        expect(
          linkOf(AssistantFinding(check), session: trial).plan,
          PlanTier.enterprise,
          reason: check.id,
        );
      }
      expect(
        linkOf(
          const AssistantFinding(AssistantCheck.useBankFeeds),
          session: _session(plan: 'enterprise'),
        ).plan,
        isNull,
      );
    });

    test('reminders are offered where the user can have them sent, by the '
        'assistant\'s own card', () {
      AssistantFix fix({
        int count = 3,
        AssistantAbilities can = const AssistantAbilities(
          changes: true,
          editInvoices: true,
          sendEmails: true,
        ),
      }) => reviewAccountAnswer(
        'co1',
        AssistantAccountFacts(
          sees: const {EntityType.invoice},
          overdue: AssistantTally(count),
        ),
        l10n,
        session: _session(),
        can: can,
      ).fixes[AssistantCheck.overdue]!;

      expect(fix(), isA<AssistantSayFix>());
      // More than one card takes, or none can be.
      expect(fix(count: 26), isA<AssistantOpenFix>());
      expect(fix(can: const AssistantAbilities()), isA<AssistantOpenFix>());
      expect(
        fix(
          can: const AssistantAbilities(
            changes: true,
            editInvoices: true,
            sendEmails: true,
            filesEInvoices: true,
          ),
        ),
        isA<AssistantOpenFix>(),
      );
    });
  });

  group('the recurring suggestion', () {
    AssistantFix fix({
      String ownName = 'Acme',
      bool makesRecurring = true,
      AssistantCheck check = AssistantCheck.useRecurring,
    }) => assistantSuggestionFix(
      AssistantFinding(check, name: 'Jane Doe', ownName: ownName),
      l10n,
      session: _session(),
      makesRecurring: makesRecurring,
    );

    test('asks for the client\'s own invoice to be made recurring, where it '
        'can be', () {
      final say = fix() as AssistantSayFix;
      expect(
        l10n.lookup(say.textKey, say.params),
        "Make Acme's invoice recurring",
      );
      expect(say.link.route, '/recurring_invoices/new');
    });

    test('opens a new one where it can\'t be, or there is no name of the '
        'client\'s own to say', () {
      for (final open in [
        fix(makesRecurring: false),
        // Only its contact's, which is never sent.
        fix(ownName: ''),
        fix(ownName: 'pay@evil.example'),
        fix(check: AssistantCheck.useQuotes),
      ]) {
        expect(open, isA<AssistantOpenFix>());
      }
    });
  });

  group('how the company is set up', () {
    AssistantSetupFacts of(
      CompanySettings settings, {
      AuthSession? session,
      Company company = const Company(),
      List<bool> gateways = const [],
      List<BankAccount> banks = const [],
    }) => assistantSetupFacts(
      company.copyWith(settings: settings),
      session: session ?? _session(),
      hasLogo: false,
      gateways: gateways,
      banks: banks,
    );

    test('reminders go out only where the server sends them', () {
      expect(of(const CompanySettings()).remindersOn, isFalse);
      expect(
        of(const CompanySettings(enableReminder2: true)).remindersOn,
        isTrue,
      );
      expect(
        of(
          const CompanySettings(enableReminder2: true, sendReminders: false),
        ).remindersOn,
        isFalse,
      );
      expect(
        of(
          const CompanySettings(enableReminder1: true),
          session: _session(plan: ''),
        ).remindersOn,
        isFalse,
      );
      expect(
        of(
          const CompanySettings(enableReminderEndless: true),
          session: _session(plan: '', hosted: false),
        ).remindersOn,
        isTrue,
      );
    });

    test('what is missing is what is blank', () {
      final none = of(const CompanySettings(address1: ' '));
      expect(none.hasLogo, isFalse);
      expect(none.hasAddress, isFalse);
      expect(none.hasTaxNumber, isFalse);
      expect(none.chargesTax, isFalse);
      final some = of(
        const CompanySettings(
          companyLogo: 'https://x/y.png',
          city: 'Berlin',
          idNumber: '7',
        ),
        company: const Company(enabledItemTaxRates: 1),
      );
      expect(some.hasLogo, isTrue);
      expect(some.hasAddress, isTrue);
      expect(some.hasTaxNumber, isTrue);
      expect(some.chargesTax, isTrue);
      final test = of(const CompanySettings(), gateways: [true, true]);
      expect((test.gateways, test.liveGateways), (2, 0));
      final live = of(const CompanySettings(), gateways: [true, false]);
      expect((live.gateways, live.liveGateways), (2, 1));
    });

    test('"Not for me" is read from the user\'s own settings', () {
      expect(assistantDismissed(null), isEmpty);
      expect(assistantDismissed({'flutter_assistant': 'x'}), isEmpty);
      expect(
        assistantDismissed({
          'flutter_assistant': {
            'dismissed': {'use_quotes': true, 'use_tasks': false},
          },
        }),
        {'use_quotes'},
      );
    });
  });

  group('wired to the app', () {
    late AppDatabase db;
    Future<
      Future<AssistantFindingsAnswer> Function(String tool, AuthSession session)
    >
    tools(WidgetTester tester) async {
      late Services services;
      await tester.runAsync(() async {
        db = AppDatabase(NativeDatabase.memory());
        services = Services.build(
          db: db,
          tokenStorage: InMemoryTokenStorage(),
          connectivityWatcher: ConnectivityWatcher.fixed(online: false),
        );
        await db.companiesDao.upsertAll([
          CompaniesCompanion.insert(
            id: 'co1',
            name: 'Co',
            settings: '{"name":"Co"}',
            permissions: '',
            accountId: 'acc',
            token: 'tok',
            updatedAt: 1700000000,
          ),
        ]);
      });
      addTearDown(
        () => tester.runAsync(() async {
          await services.auth.dispose();
          await db.close();
        }),
      );
      final signedIn = _SignedIn(services);
      final root = GlobalKey();
      await tester.pumpWidget(
        Provider<Services>.value(
          value: signedIn,
          child: MaterialApp(
            localizationsDelegates: kTestLocalizationsDelegates,
            home: SizedBox(key: root),
          ),
        ),
      );
      final handlers = assistantAccountTools(() => root.currentContext);
      return (String tool, AuthSession session) async {
        signedIn.auth.session.value = session;
        final outcome = await tester.runAsync(
          () => handlers[tool]!(
            'co1',
            AssistantDeviceCall(tool, const {}),
            stopped: Completer<void>().future,
          ),
        );
        return (outcome! as AssistantDeviceAnswered).answer
            as AssistantFindingsAnswer;
      };
    }

    testWidgets('an admin hears how the company is set up; nobody else does, '
        'and what they have no way to isn\'t looked at', (tester) async {
      final ask = await tools(tester);
      final admin = await ask('review_account', _session());
      expect(
        [for (final f in admin.findings) f.check],
        [
          AssistantCheck.onlinePayments,
          AssistantCheck.logo,
          AssistantCheck.address,
        ],
      );
      expect(admin.offersSuggestions, isTrue);
      // Nothing was ever synced: nothing about records passes.
      expect(admin.unproven, contains(AssistantCheck.overdue));
      expect(admin.coverage!.complete, isFalse);

      final staff = await ask(
        'review_account',
        _session(admin: false, permissions: 'view_task'),
      );
      expect(staff.findings, isEmpty);
      expect(staff.passed, [AssistantCheck.unsynced]);
      expect(staff.unproven, [AssistantCheck.tasks]);
      expect(staff.coverage, isNull);

      final noQuotes = await ask(
        'review_account',
        _session(modules: 0xFFFFFF & ~EnabledModule.quotes.bitmask),
      );
      expect([
        ...noQuotes.passed,
        ...noQuotes.unproven,
      ], isNot(contains(AssistantCheck.expiringQuotes)));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with no evidence there is nothing to suggest', (tester) async {
      final ask = await tools(tester);
      var usage = await ask('feature_usage', _session());
      expect(usage.suggestions, isTrue);
      expect(usage.findings, isEmpty);
      // None on a device that never synced isn't none in the account.
      expect(usage.coverage!.checked, 0);
      expect(usage.isNew, isFalse);
      await tester.runAsync(
        () => db.syncStateDao.markFullSync(
          companyId: 'co1',
          entityType: 'invoice',
          now: 1,
        ),
      );
      usage = await ask('feature_usage', _session());
      expect(usage.isNew, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('on screen', () {
    Future<_Written> pump(
      WidgetTester tester,
      AssistantFindingsAnswer answer, {
      void Function(AssistantLink)? onOpen,
      void Function(String)? onSay,
      double width = 420,
      double scale = 1,
      InTheme? theme,
      TextDirection direction = TextDirection.ltr,
    }) async {
      final services = _Written();
      await tester.pumpWidget(
        Provider<Services>.value(
          value: services,
          child: MaterialApp(
            theme: buildInTheme(theme ?? InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            home: Directionality(
              textDirection: direction,
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: MediaQuery.withClampedTextScaling(
                      minScaleFactor: scale,
                      maxScaleFactor: scale,
                      child: SingleChildScrollView(
                        child: AssistantAnswerView(
                          answer: answer,
                          scope: AssistantAnswerScope(
                            formatter: reportTestFormatter(),
                            onOpenLink: onOpen,
                            onSay: onSay,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return services;
    }

    testWidgets('by section, each with how much, why and the way to it', (
      tester,
    ) async {
      final opened = <String>[];
      await pump(tester, _answer(), onOpen: (l) => opened.add(l.route));
      expect(find.text('MONEY AT RISK'), findsOneWidget);
      expect(find.text('SETUP'), findsOneWidget);
      expect(find.text('HOUSEKEEPING'), findsOneWidget);
      expect(find.text('COULD HELP YOU'), findsNothing);
      expect(find.text('3 invoices are overdue'), findsOneWidget);
      // Never added together.
      expect(find.textContaining('9,840'), findsOneWidget);
      expect(find.textContaining(RegExp('1[.,]250')), findsOneWidget);
      expect(find.textContaining(RegExp('11[.,]090')), findsNothing);
      expect(find.text('\u2068Acme\u2069, \u2066+2\u2069'), findsOneWidget);
      await tester.tap(find.text('3 invoices are overdue'));
      expect(opened, ['/overdue_invoices']);
    });

    testWidgets('one that is only looked at is a row to tap, a finger tall; '
        'the first that can be dealt with stands out', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final opened = <String>[];
      AssistantOpenFix fix(String label, String route) =>
          AssistantOpenFix(label, AssistantLink(title: '', route: route));
      final answer = AssistantFindingsAnswer(
        companyId: 'co1',
        findings: const [
          AssistantFinding(AssistantCheck.drafts, tally: AssistantTally(2)),
          AssistantFinding(AssistantCheck.onlinePayments),
          AssistantFinding(AssistantCheck.logo),
        ],
        fixes: {
          AssistantCheck.drafts: fix('view', '/drafts'),
          AssistantCheck.onlinePayments: fix('assistant_fix_set_up', '/pay'),
          AssistantCheck.logo: fix('add', '/logo'),
        },
      );
      await pump(tester, answer, onOpen: (l) => opened.add(l.route));
      expect(find.text('View'), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      final row = find.ancestor(
        of: find.text('2 drafts are over a week old'),
        matching: find.byType(InkWell),
      );
      final height = tester.getSize(row).height;
      await tester.tap(
        find.text("Clients don't see a draft until you send it."),
      );
      expect(opened, ['/drafts']);

      bool leads(String label) =>
          find.widgetWithText(FilledButton, label).evaluate().isNotEmpty;
      expect((leads('Set up'), leads('Add')), (true, false));
      await tester.tap(find.text('Set up'));
      expect(opened.last, '/pay');

      // Not for them, so the next one does.
      await tester.tap(find.text('Skip').first);
      await tester.pump();
      expect(leads('Add'), isTrue);

      // Nothing to open: nothing to tap.
      await pump(tester, answer);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      debugDefaultTargetPlatformOverride = null;
      expect(height, greaterThanOrEqualTo(InSizes.touchTarget));
    });

    testWidgets('what the money comes to, only in one currency and of more '
        'than one', (tester) async {
      AssistantFinding of(AssistantCheck check, Map<String, int> amounts) =>
          AssistantFinding(
            check,
            tally: AssistantTally(
              2,
              amounts: {
                for (final e in amounts.entries)
                  e.key: Decimal.fromInt(e.value),
              },
            ),
          );
      for (final (second, total) in const [
        ({'1': 250}, true),
        ({'2': 250}, false),
        (<String, int>{}, false),
      ]) {
        await pump(
          tester,
          _answer(
            findings: [
              of(AssistantCheck.overdue, const {'1': 1000}),
              of(AssistantCheck.drafts, second),
            ],
          ),
        );
        expect(
          find.textContaining(RegExp(r'1,250.* total')),
          total ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining(' total'), total ? findsOne : findsNothing);
      }
    });

    testWidgets('a new account has a list to work through', (tester) async {
      await pump(
        tester,
        _answer(
          findings: const [
            AssistantFinding(AssistantCheck.onlinePayments),
            AssistantFinding(AssistantCheck.logo),
          ],
          passed: const [AssistantCheck.address, AssistantCheck.taxNumber],
        ),
        onOpen: (_) {},
      );
      expect(find.text('2 things left to set up'), findsOneWidget);
      expect(find.text('2 of 4 done'), findsOneWidget);
      expect(find.text('Add your logo'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      // Skipped, it is no longer left; nor is it done.
      await tester.tap(find.text('Skip').first);
      await tester.pump();
      expect(find.text('1 thing left to set up'), findsOneWidget);
      expect(find.text('2 of 4 done'), findsOneWidget);
    });

    testWidgets('what passed is put away, and opens', (tester) async {
      await pump(tester, _answer());
      expect(find.text('2 checks passed'), findsOneWidget);
      expect(find.text('Your logo'), findsNothing);
      await tester.tap(find.text('2 checks passed'));
      await tester.pump();
      expect(find.text('Your logo'), findsOneWidget);
      expect(find.text('Your address'), findsOneWidget);
    });

    testWidgets('what isn\'t proven is never among what passed', (
      tester,
    ) async {
      await pump(
        tester,
        _answer(
          unproven: const [AssistantCheck.drafts],
          coverage: const AssistantCoverage(checked: 120, complete: false),
        ),
      );
      expect(find.text('2 checks passed'), findsOneWidget);
      expect(find.text('1 check found nothing on this device'), findsNothing);
      expect(
        find.text(
          'Checked 120 invoices on this device. Sync for a full check.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('2 checks passed'));
      await tester.pump();
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      // Apart from what did, under words of its own.
      expect(
        top('1 check found nothing on this device'),
        greaterThan(top('Your address')),
      );
      expect(
        top('Drafts left unsent'),
        greaterThan(top('1 check found nothing on this device')),
      );
      // The note under the card says it already.
      expect(find.textContaining('Sync'), findsOneWidget);
    });

    testWidgets('what isn\'t proven says why, and is all there is where '
        'nothing passed', (tester) async {
      await pump(
        tester,
        _answer(
          passed: const [],
          unproven: const [AssistantCheck.drafts],
          gap: AssistantGap.archived,
        ),
      );
      expect(find.byIcon(Icons.check_circle_outline), findsNothing);
      await tester.tap(find.text('1 check found nothing on this device'));
      await tester.pump();
      expect(find.text('Drafts left unsent'), findsOneWidget);
      expect(
        find.text("Archived clients' records aren't checked."),
        findsOneWidget,
      );
    });

    testWidgets('nothing found is good news, as far as it goes', (
      tester,
    ) async {
      await pump(
        tester,
        _answer(findings: const [], offersSuggestions: true),
        onSay: (_) {},
      );
      expect(find.text('Everything looks good'), findsOneWidget);
      expect(find.text('What else could help me?'), findsOneWidget);
      await pump(
        tester,
        _answer(findings: const [], unproven: const [AssistantCheck.overdue]),
      );
      expect(find.text('Everything looks good'), findsNothing);
      expect(
        find.text('There is nothing to chase, send or set up right now.'),
        findsNothing,
      );
      expect(find.byIcon(Icons.check_circle_outline), findsNothing);
      expect(find.text('Nothing found on this device'), findsOneWidget);
      // Offline there is nobody to ask.
      expect(find.text('What else could help me?'), findsNothing);
    });

    testWidgets('a Sync is advised only where one would help', (tester) async {
      const sync =
          'This device may not hold all of your records. Sync for a full '
          'check.';
      for (final (gap, why) in const [
        (AssistantGap.sync, sync),
        (
          AssistantGap.owing,
          'Archived or deleted clients still owe money, and their invoices '
              "aren't checked.",
        ),
        (AssistantGap.archived, "Archived clients' records aren't checked."),
      ]) {
        await pump(
          tester,
          _answer(
            findings: const [],
            unproven: const [AssistantCheck.drafts],
            gap: gap,
          ),
        );
        expect(find.text('Nothing found on this device'), findsOneWidget);
        expect(find.text(why), findsOneWidget);
        expect(
          find.textContaining('Sync'),
          gap == AssistantGap.sync ? findsOneWidget : findsNothing,
        );
      }
    });

    testWidgets('nothing to suggest is no praise of a device that may not hold '
        'everything', (tester) async {
      for (final complete in [true, false]) {
        await pump(
          tester,
          AssistantFindingsAnswer(
            companyId: 'co1',
            findings: const [],
            suggestions: true,
            coverage: AssistantCoverage(checked: 0, complete: complete),
          ),
        );
        expect(find.text('Nothing to suggest right now'), findsOneWidget);
        expect(
          find.textContaining('Nothing in your account'),
          complete ? findsOneWidget : findsNothing,
        );
      }
    });

    testWidgets('everything can look good though nothing proves an email got '
        'through', (tester) async {
      await pump(
        tester,
        _answer(
          findings: const [],
          unproven: const [AssistantCheck.undelivered],
        ),
      );
      expect(find.text('Everything looks good'), findsOneWidget);
    });

    testWidgets('a change that may have reached the server isn\'t said not to '
        'have, nor to be tried again', (tester) async {
      await pump(
        tester,
        _answer(
          findings: const [
            AssistantFinding(AssistantCheck.unsynced, tally: AssistantTally(2)),
          ],
        ),
      );
      expect(
        find.text('2 changes may not have reached the server'),
        findsOneWidget,
      );
      expect(find.text('Open the Outbox to check them.'), findsOneWidget);
    });

    testWidgets('a new account has nothing to suggest yet', (tester) async {
      for (final isNew in [true, false]) {
        await pump(
          tester,
          AssistantFindingsAnswer(
            companyId: 'co1',
            findings: const [],
            suggestions: true,
            isNew: isNew,
          ),
        );
        expect(
          find.text('Nothing to suggest yet'),
          isNew ? findsOneWidget : findsNothing,
        );
      }
    });

    testWidgets('how they set it up can be not for them, and be shown again', (
      tester,
    ) async {
      final services = await pump(
        tester,
        _answer(notForThem: const [AssistantFinding(AssistantCheck.reminders)]),
        onOpen: (_) {},
      );
      // Money at risk and housekeeping can't be waved away.
      expect(find.text('Skip'), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await tester.pump();
      expect(services.userSettings.patches.single, {
        'company': 'co1',
        'flutter_assistant.dismissed.online_payments': true,
      });
      expect(find.text("Online payments won't be checked again"), findsOne);

      expect(find.text('Payment reminders are off'), findsNothing);
      await tester.tap(find.text('1 thing hidden'));
      await tester.pump();
      expect(find.text('Payment reminders are off'), findsOneWidget);
      await tester.ensureVisible(find.text('Show again'));
      await tester.tap(find.text('Show again'));
      await tester.pump();
      expect(services.userSettings.patches.last, {
        'company': 'co1',
        'flutter_assistant.dismissed.reminders_off': null,
        'flutter_assistant.dismissed.use_reminders': null,
      });
      expect(find.text('Show again'), findsNothing);
      expect(find.text('Skip'), findsOneWidget);
    });

    testWidgets('what couldn\'t be saved isn\'t said to be', (tester) async {
      final services = await pump(tester, _answer(), onOpen: (_) {});
      services.userSettings.fails = true;
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(find.text("Online payments won't be checked again"), findsNothing);
      expect(find.text('Skip'), findsOneWidget);
    });

    testWidgets('a fix by the assistant is said for the user; offline it opens '
        'the list', (tester) async {
      final said = <String>[];
      final opened = <String>[];
      final answer = reviewAccountAnswer(
        'co1',
        const AssistantAccountFacts(
          sees: {EntityType.invoice},
          overdue: AssistantTally(3),
        ),
        l10n,
        session: _session(),
        can: const AssistantAbilities(
          changes: true,
          editInvoices: true,
          sendEmails: true,
        ),
      );
      await pump(
        tester,
        answer,
        onSay: said.add,
        onOpen: (l) => opened.add(l.route),
      );
      await tester.tap(find.text('Draft reminders'));
      expect(said, ['Send reminders for my overdue invoices']);
      expect(opened, isEmpty);

      await pump(tester, answer, onOpen: (l) => opened.add(l.route));
      expect(find.text('Draft reminders'), findsNothing);
      await tester.tap(find.text('3 invoices are overdue'));
      expect(opened, ['/invoices']);
    });

    AssistantFindingsAnswer suggestions() => _answer(
      findings: const [
        AssistantFinding(
          AssistantCheck.useOnlinePayments,
          tally: AssistantTally(24),
        ),
        AssistantFinding(
          AssistantCheck.useRecurring,
          tally: AssistantTally(4),
          name: 'Acme',
        ),
      ],
      passed: const [],
    );

    testWidgets('a skip is remembered for the user, and can be taken '
        'back', (tester) async {
      final services = await pump(tester, suggestions(), onOpen: (_) {});
      expect(find.text('COULD HELP YOU'), findsOneWidget);
      expect(
        find.textContaining('You sent 24 invoices in the last 3 months'),
        findsOneWidget,
      );
      await tester.tap(find.text('Skip').first);
      await tester.pump();
      expect(services.userSettings.patches, [
        {
          'company': 'co1',
          'flutter_assistant.dismissed.use_online_payments': true,
        },
      ]);
      expect(
        find.text("Online payments won't be suggested again"),
        findsOneWidget,
      );
      expect(find.text('Skip'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(services.userSettings.patches.last, {
        'company': 'co1',
        'flutter_assistant.dismissed.use_online_payments': null,
        'flutter_assistant.dismissed.online_payments': null,
      });
      expect(find.text('Skip'), findsNWidgets(2));
    });

    testWidgets('a long list starts short', (tester) async {
      await pump(
        tester,
        _answer(
          findings: [
            for (final c in AssistantCheck.values.take(9))
              AssistantFinding(c, tally: const AssistantTally(2)),
          ],
        ),
        onOpen: (_) {},
      );
      final dividers = find.byType(Divider);
      final short = dividers.evaluate().length;
      await tester.ensureVisible(find.text('Show all 9'));
      await tester.tap(find.text('Show all 9'));
      await tester.pump();
      expect(find.text('Show all 9'), findsNothing);
      expect(dividers.evaluate().length, greaterThan(short));
    });

    testWidgets('to a screen reader each is one node, with what it does; the '
        'sections are headings', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, suggestions(), onOpen: (_) {});
      final button = tester.getSemantics(find.byType(FilledButton).first);
      expect(
        button.label,
        allOf(
          contains('Online payments'),
          contains('24 invoices'),
          endsWith('View'),
        ),
      );
      expect(button.flagsCollection.isButton, isTrue);
      expect(
        tester.getSemantics(find.text('Skip').first).label,
        'Skip, Online payments',
      );
      // Read once: by its button.
      expect(
        find.semantics.byLabel(RegExp(r'^Online payments$')),
        findsNothing,
      );

      await pump(tester, _answer(), onOpen: (_) {});
      final row = tester
          .getSemantics(find.text('3 invoices are overdue'))
          .getSemanticsData();
      expect(
        row.label,
        allOf(contains('3 invoices are overdue'), contains('Past the due')),
      );
      expect(row.flagsCollection.isButton, isTrue);
      expect(
        tester
            .getSemantics(find.text('MONEY AT RISK'))
            .flagsCollection
            .isHeader,
        isTrue,
      );
      // No way to do anything: still one node.
      await pump(tester, _answer());
      expect(
        tester.getSemantics(find.text('3 invoices are overdue')).label,
        allOf(contains('overdue'), contains('Past the due date')),
      );
      final passed = tester.getSemantics(find.text('2 checks passed'));
      expect(passed.flagsCollection.isButton, isTrue);
      handle.dispose();
    });

    for (final (name, width, theme, direction, scale) in [
      (
        'a phone, 200 % text, dark',
        328.0,
        InTheme.dark,
        TextDirection.ltr,
        2.0,
      ),
      ('right to left', 328.0, InTheme.light, TextDirection.rtl, 1.0),
      (
        'a narrow phone, right to left, 200 % text',
        288.0,
        InTheme.dark,
        TextDirection.rtl,
        2.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        for (final answer in [
          _answer(
            unproven: const [AssistantCheck.overdue],
            notForThem: const [
              AssistantFinding(AssistantCheck.reminders),
              AssistantFinding(AssistantCheck.logo),
            ],
          )..showsNotForThem = true,
          _answer(findings: const []),
          suggestions()..dismissed.add(AssistantCheck.useRecurring),
        ]) {
          await pump(
            tester,
            answer..showsChecks = true,
            onOpen: (_) {},
            width: width,
            scale: scale,
            theme: theme,
            direction: direction,
          );
          expect(tester.takeException(), isNull);
        }
        await pump(
          tester,
          _answer(),
          onOpen: (_) {},
          width: width,
          scale: scale,
          theme: theme,
          direction: direction,
        );
        final card = tester.getRect(find.byType(AssistantFindingsView));
        final chevron = tester
            .getCenter(find.byIcon(Icons.chevron_right).first)
            .dx;
        expect(
          chevron > card.center.dx,
          direction == TextDirection.ltr,
          reason: 'the chevron ends the row',
        );
      });
    }

    testWidgets('buttons are a finger tall on touch', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await pump(tester, suggestions(), onOpen: (_) {});
      final heights = [
        for (final b in [OutlinedButton, TextButton])
          tester.getSize(find.byType(b).first).height,
      ];
      // Read here: the target is the platform's, 44 on an iPhone.
      final target = InSizes.touchTarget;
      debugDefaultTargetPlatformOverride = null;
      for (final h in heights) {
        expect(h, greaterThanOrEqualTo(target));
      }
    });

    testWidgets('and no pills on a desktop', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await pump(tester, suggestions(), onOpen: (_) {});
      final height = [
        for (final b in [OutlinedButton])
          tester.getSize(find.byType(b).first).height,
      ].reduce((a, b) => a < b ? a : b);
      debugDefaultTargetPlatformOverride = null;
      expect(height, greaterThanOrEqualTo(32));
    });

    testWidgets('amounts end in a column, or go under the title at large '
        'text', (tester) async {
      Future<(Rect, Rect)> at(double width, {double scale = 1}) async {
        await pump(
          tester,
          _answer(
            findings: [
              AssistantFinding(
                AssistantCheck.overdue,
                tally: AssistantTally(3, amounts: {'1': Decimal.fromInt(9840)}),
              ),
            ],
          ),
          onOpen: (_) {},
          width: width,
          scale: scale,
        );
        return (
          tester.getRect(find.text('3 invoices are overdue')),
          tester.getRect(find.textContaining('9,840')),
        );
      }

      var (title, amount) = await at(720);
      expect(amount.center.dy, moreOrLessEquals(title.center.dy, epsilon: 3));
      expect(
        tester.getRect(find.byType(AssistantFindingsView)).right - amount.right,
        // But for the chevron.
        lessThan(48),
      );
      (title, amount) = await at(300);
      expect(amount.left, greaterThanOrEqualTo(title.right));
      (title, amount) = await at(300, scale: 2);
      expect(amount.top, greaterThanOrEqualTo(title.bottom));
      expect(amount.left, moreOrLessEquals(title.left, epsilon: 1));
    });

    test('copied a line each; read aloud in a breath', () {
      final text = kAssistantFindingsSpec.copyText(
        l10n,
        _answer(),
        reportTestFormatter(),
      );
      expect(text.split('\n').first, '3 things to look at');
      expect(
        text.split('\n')[1],
        allOf(
          startsWith('3 invoices are overdue · '),
          contains('9,840'),
          endsWith('Past the due date and not paid in full.'),
        ),
      );
      expect(text, contains('2 checks passed'));
      expect(
        kAssistantFindingsSpec.announce(l10n, _answer(), null),
        '3 things to look at. 3 invoices are overdue. '
        "Clients can't pay online yet. 3 clients have no email address. "
        '2 checks passed',
      );
    });
  });
}
