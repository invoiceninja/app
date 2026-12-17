import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/company_repository.dart'
    show kCompanyWireName;
import 'package:admin/data/services/assistant/assistant_account_reader.dart';
import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/bank_feed_providers.dart';
import 'package:admin/domain/billing/peppol_sending_status.dart';
import 'package:admin/domain/dashboard/needs_attention.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/list_status_tabs.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_constants.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// Where "Not for me" is remembered: `company_user.settings`, so it follows
/// the user to their other devices (docs/user-settings-storage.md).
const String kAssistantDismissedPath = 'flutter_assistant.dismissed';

/// `review_account` and `feature_usage`: the account looked over on this
/// device, and what could help with it (docs/ai-assistant.md § The account
/// review). The checks and what they come to are `assistant_account_review`'s;
/// here is what this user may be told, and what each finding's button does.
Map<String, AssistantDeviceHandler> assistantAccountTools(
  BuildContext? Function() contextOf,
) => {
  'review_account': (companyId, call, {required stopped}) async {
    final (:services, :session, :me) = _ready(contextOf);
    if (services == null || session == null || me == null) return _notReady;
    final company = await services.company.get(companyId);
    if (company == null) return _notReady;
    final facts = await AssistantAccountReader(services.db).review(
      companyId,
      sees: _lists(me),
      taskRate: (company.settings.defaultTaskRate ?? 0) > 0,
      dismissed: assistantDismissed(
        await services.userSettings.getSettings(companyId),
      ),
      setup: me.isAdmin || me.isOwner
          ? assistantSetupFacts(
              company,
              session: session,
              hasLogo:
                  (me.logoUrl ?? '').isNotEmpty ||
                  // On its way.
                  (await services.db.outboxDao
                          .watchLogoUploads(
                            companyId: companyId,
                            companyWireName: kCompanyWireName,
                          )
                          .first)
                      .isNotEmpty,
              gateways: [
                for (final g in await services.db.companyGatewayDao.active(
                  companyId: companyId,
                ))
                  g.testMode,
              ],
              banks: await services.bankAccounts
                  .watchAll(companyId: companyId)
                  .first,
            )
          : null,
    );
    final l10n = _l10n(contextOf);
    if (l10n == null) return _notReady;
    return AssistantDeviceAnswered(
      reviewAccountAnswer(
        companyId,
        facts,
        l10n,
        session: session,
        can: services.assistant.abilities,
        offersSuggestions: services.assistant.offers('feature_usage'),
      ),
    );
  },
  'feature_usage': (companyId, call, {required stopped}) async {
    final (:services, :session, :me) = _ready(contextOf);
    if (services == null || session == null || me == null) return _notReady;
    final company = await services.company.get(companyId);
    if (company == null) return _notReady;
    final reader = AssistantAccountReader(services.db);
    final settings = await services.userSettings.getSettings(companyId);
    final isAdmin = me.isAdmin || me.isOwner;
    final countryId = company.settings.countryId ?? '';
    final facts = await reader.usage(
      companyId,
      sees: _lists(me),
      creates: {
        for (final type in kQuickCreateEntities)
          if (me.moduleEnabled(type) && me.can(createPermissionFor(type))) type,
      },
      isAdmin: isAdmin,
      remindersOn: assistantRemindersOn(company, session),
      canConnectBanks: bankFeedProvidersFor(session).isNotEmpty,
      canSendEInvoices:
          isAdmin &&
          !(company.settings.enableEInvoice ?? false) &&
          isPeppolCountryAllowed(countryId, isHosted: session.isHosted),
      peppolCountries: kPeppolClientClassifications.keys.toSet(),
      dismissed: assistantDismissed(settings),
      serverCount: (type, filters) => _serverCount(services, type, filters),
    );
    final suggested = suggestFeatures(facts);
    final coverage = facts.sees.contains(EntityType.invoice)
        ? await reader.invoiceCoverage(companyId)
        : null;
    final l10n = _l10n(contextOf);
    if (l10n == null) return _notReady;
    return AssistantDeviceAnswered(
      AssistantFindingsAnswer(
        companyId: companyId,
        findings: suggested,
        fixes: {
          for (final f in suggested)
            f.check: assistantSuggestionFix(
              f,
              l10n,
              session: session,
              makesRecurring:
                  services.assistant.abilities.mayCreateRecurring &&
                  services.assistant.offers('make_invoice_recurring'),
            ),
        },
        suggestions: true,
        // None here proves nothing of an account that may not all be.
        isNew: coverage != null && coverage.complete && coverage.checked == 0,
        coverage: coverage,
      ),
    );
  },
};

const _notReady = AssistantDeviceRefused('The app is not ready yet.');

({Services? services, AuthSession? session, AuthCompany? me}) _ready(
  BuildContext? Function() contextOf,
) {
  final services = contextOf()?.read<Services>();
  final session = services?.auth.session.value;
  return (services: services, session: session, me: session?.currentCompany);
}

Localization? _l10n(BuildContext? Function() contextOf) {
  final context = contextOf();
  return context == null || !context.mounted ? null : Localization.of(context);
}

/// The lists [me] has, as the sidebar decides.
Set<EntityType> _lists(AuthCompany me) => {
  for (final type in const [
    EntityType.invoice,
    EntityType.client,
    EntityType.payment,
    EntityType.credit,
    EntityType.quote,
    EntityType.recurringInvoice,
    EntityType.task,
    EntityType.project,
    EntityType.expense,
    EntityType.transaction,
  ])
    if (me.moduleEnabled(type) && me.mayBrowse(type)) type,
};

/// How many of [type] the server has; null when it doesn't say soon.
Future<int?> _serverCount(
  Services services,
  EntityType type,
  Map<String, String> filters,
) async {
  final count = switch (type) {
    EntityType.quote => services.quotes.api.count,
    EntityType.expense => services.expenses.api.count,
    EntityType.task => services.tasks.api.count,
    EntityType.recurringInvoice => services.recurringInvoices.api.count,
    _ => null,
  };
  try {
    return await count?.call(filters: filters).timeout(_kCountTimeout);
  } catch (_) {
    return null;
  }
}

const Duration _kCountTimeout = Duration(seconds: 8);

/// Whether the server emails about an overdue invoice by itself, by the
/// company's own settings: `ReminderJob` sends none without `send_reminders`,
/// none that isn't enabled, and on hosted none for a free plan.
bool assistantRemindersOn(Company company, AuthSession session) {
  final s = company.settings;
  return s.sendReminders != false &&
      [
        s.enableReminder1,
        s.enableReminder2,
        s.enableReminder3,
        s.enableReminderEndless,
      ].contains(true) &&
      session.hasProAccess;
}

/// How [company] is set up. [gateways] says of each whether it is in test
/// mode.
AssistantSetupFacts assistantSetupFacts(
  Company company, {
  required AuthSession session,
  required bool hasLogo,
  required List<bool> gateways,
  List<BankAccount> banks = const [],
}) {
  final s = company.settings;
  bool has(String? value) => (value ?? '').trim().isNotEmpty;
  return AssistantSetupFacts(
    remindersOn: assistantRemindersOn(company, session),
    gateways: gateways.length,
    liveGateways: gateways.where((test) => !test).length,
    hasLogo: hasLogo || has(s.companyLogo),
    hasAddress: has(s.address1) || has(s.address2) || has(s.city),
    chargesTax:
        company.calculateTaxes ||
        company.enabledTaxRates > 0 ||
        company.enabledItemTaxRates > 0,
    hasTaxNumber: has(s.vatNumber) || has(s.idNumber),
    bankConnections: banks.where((b) => b.integrationType.isNotEmpty).length,
    lostBankConnections: banks.where((b) => b.needsReconnect).length,
  );
}

/// What the user said is not for them, of their [settings].
Set<String> assistantDismissed(Map<String, dynamic>? settings) {
  final assistant = settings?['flutter_assistant'];
  final dismissed = assistant is Map ? assistant['dismissed'] : null;
  return {
    if (dismissed is Map)
      for (final e in dismissed.entries)
        if (e.value == true) '${e.key}',
  };
}

/// The account review over [facts].
AssistantFindingsAnswer reviewAccountAnswer(
  String companyId,
  AssistantAccountFacts facts,
  Localization l10n, {
  AuthSession? session,
  AssistantAbilities can = const AssistantAbilities(),
  bool offersSuggestions = false,
  Date? today,
}) {
  final review = reviewAccount(facts);
  return AssistantFindingsAnswer(
    companyId: companyId,
    findings: review.findings,
    notForThem: review.notForThem,
    fixes: {
      for (final f in [...review.findings, ...review.notForThem])
        f.check: _fix(f, l10n, session: session, can: can, today: today),
    },
    passed: review.passed,
    unproven: review.unproven,
    gap: review.gap ?? AssistantGap.sync,
    coverage: facts.coverageOf(AssistantReview.readsOf(facts)),
    offersSuggestions: offersSuggestions,
  );
}

AssistantFix _fix(
  AssistantFinding f,
  Localization l10n, {
  required AuthSession? session,
  required AssistantAbilities can,
  Date? today,
}) {
  final open = AssistantOpenFix(switch (f.check) {
    AssistantCheck.onlinePayments => 'assistant_fix_payments',
    AssistantCheck.reminders => 'assistant_fix_set_up',
    AssistantCheck.logo => 'assistant_fix_logo',
    AssistantCheck.address => 'assistant_fix_address',
    AssistantCheck.taxNumber => 'add',
    AssistantCheck.bankConnections => 'reconnect',
    _ => 'view',
  }, assistantFindingLink(f, l10n, session: session, today: today));
  return f.check == AssistantCheck.overdue &&
          can.mayEmail &&
          // More than a card takes are gone through on their list.
          f.count <= kAssistantMaxIds
      ? AssistantSayFix(
          'assistant_draft_reminders',
          'assistant_fix_remind_text',
          otherwise: open,
        )
      : open;
}

/// What a suggestion's button does: the page it is set up on, or, of recurring
/// invoices, the question that has the client's own made one ([makesRecurring]).
AssistantFix assistantSuggestionFix(
  AssistantFinding f,
  Localization l10n, {
  AuthSession? session,
  bool makesRecurring = false,
}) {
  final open = AssistantOpenFix(
    'assistant_fix_set_up',
    assistantFindingLink(f, l10n, session: session),
  );
  final client = assistantQuotable(f.ownName);
  return f.check == AssistantCheck.useRecurring &&
          makesRecurring &&
          client.isNotEmpty
      ? AssistantSayFix(
          'assistant_fix_set_up',
          'assistant_fix_recurring',
          params: {'client': client},
          otherwise: open,
        )
      : open;
}

/// Where [f] is dealt with: its one record, the list narrowed to it, or the
/// page it is set up on.
AssistantLink assistantFindingLink(
  AssistantFinding f,
  Localization l10n, {
  AuthSession? session,
  Date? today,
}) {
  AssistantLink list(
    String path, {
    String? tab,
    Map<String, Set<String>> filters = const {},
    Set<EntityState>? states,
    String? sort,
  }) => switch (f.tally.onlyId) {
    final id? => AssistantLink(title: l10n.lookup(path), route: '/$path/$id'),
    null => AssistantLink(
      title: l10n.lookup(path),
      route: '/$path',
      list: AssistantListView(
        filters: {
          if (tab != null) kBadgeModeFilterKey: {tab},
          ...filters,
        },
        states: states,
        sortField: sort,
      ),
    ),
  };
  AssistantLink create(String path) =>
      AssistantLink(title: l10n.lookup(path), route: '/$path/new');
  AssistantLink setting(String section, String field, {String path = ''}) =>
      _settingLink(section, field, l10n, path: path, session: session);

  final now = today ?? Date.today();
  return switch (f.check) {
    AssistantCheck.overdue => list('invoices', tab: 'overdue'),
    AssistantCheck.drafts => list('invoices', tab: 'draft'),
    AssistantCheck.undelivered => list('invoices', tab: 'unpaid'),
    // Nearly every one of them is deleted: the server does that as it fails.
    AssistantCheck.failedPayments => list(
      'payments',
      tab: 'failed',
      states: const {EntityState.active, EntityState.deleted},
    ),
    AssistantCheck.unapplied => list('payments', tab: 'unapplied'),
    AssistantCheck.credits => list('credits', tab: 'unapplied'),
    AssistantCheck.tasks => list('tasks', tab: 'uninvoiced'),
    AssistantCheck.expenses => list('expenses', tab: 'pending'),
    AssistantCheck.pausedRecurring => list('recurring_invoices', tab: 'paused'),
    AssistantCheck.endingRecurring => list('recurring_invoices', tab: 'active'),
    AssistantCheck.expiredQuotes => list('quotes', tab: 'expired'),
    // As the dashboard's own list of them.
    AssistantCheck.expiringQuotes => list(
      'quotes',
      filters: {
        'client_status': const {'sent'},
        'due_date_range': {
          'due_date,${now.toIso()},${now.addDays(kAttentionSoonDays).toIso()}',
        },
      },
      sort: 'due_date',
    ),
    // Only a deleted client's own page shows its invoices.
    AssistantCheck.deletedClients =>
      f.ids.length == 1
          ? AssistantLink(
              title: l10n.lookup('clients'),
              route: '/clients/${f.ids.single}',
            )
          : AssistantLink(
              title: l10n.lookup('clients'),
              route: '/clients',
              list: const AssistantListView(states: {EntityState.deleted}),
            ),
    // One with only a draft owes nothing yet: just the whole list has it.
    AssistantCheck.clientEmails => list(
      'clients',
      tab: f.onTab ? 'outstanding' : null,
    ),
    AssistantCheck.unsynced => AssistantLink(
      title: l10n.lookup('outbox'),
      route: '/sync/outbox',
    ),
    AssistantCheck.onlinePayments || AssistantCheck.useOnlinePayments =>
      setting('online_payments', 'add_gateway'),
    AssistantCheck.testPayments => setting(
      'online_payments',
      'company_gateways',
    ),
    AssistantCheck.reminders || AssistantCheck.useReminders => setting(
      'templates_and_reminders',
      'first_reminder',
    ),
    AssistantCheck.logo => setting('company_details', 'logo', path: 'logo'),
    AssistantCheck.address => setting(
      'company_details',
      'address1',
      path: 'address',
    ),
    AssistantCheck.taxNumber => setting('company_details', 'vat_number'),
    AssistantCheck.bankConnections ||
    AssistantCheck.useBankFeeds => _settingLink(
      'bank_accounts',
      'connect_accounts',
      l10n,
      // Connecting a bank is paid Enterprise, not a trial
      // (`canConnectBankFeeds`); the page itself is everyone's.
      plan: session == null || canConnectBankFeeds(session)
          ? null
          : PlanTier.enterprise,
      reveals: false,
    ),
    AssistantCheck.useEInvoicing => setting('e_invoice', 'e_invoice_type'),
    AssistantCheck.useRecurring => create('recurring_invoices'),
    AssistantCheck.useExpenses => create('expenses'),
    AssistantCheck.useTasks => create('tasks'),
    AssistantCheck.useQuotes => create('quotes'),
  };
}

/// The setting [field] on its page, by the settings search's catalog. Always
/// the company's own: so is what was checked.
AssistantLink _settingLink(
  String section,
  String field,
  Localization l10n, {
  String path = '',
  AuthSession? session,
  PlanTier? plan,
  bool reveals = true,
}) {
  final def = kSettingsSectionsBySlug[section]!;
  final tab = kSettingsSearchCatalog[section]!.firstWhere(
    (t) => t.path == path,
  );
  return AssistantLink(
    title: l10n.lookup(field),
    crumb: [
      l10n.lookup('settings'),
      l10n.lookup(def.titleKey),
      if (tab.titleKey case final key?) l10n.lookup(key),
    ].join(' › '),
    route: path.isEmpty ? def.route : '${def.route}/$path',
    revealKey: reveals ? tab.revealAs[field] ?? field : null,
    plan: plan ?? planGateFor(session, settingsSlug: section),
    companyOnly: true,
  );
}
