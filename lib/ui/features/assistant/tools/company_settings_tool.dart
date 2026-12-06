import 'package:decimal/decimal.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/payment_term.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_settings_answer.dart';
import 'package:admin/domain/assistant/assistant_settings_topics.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/count_labels.dart';
import 'package:admin/ui/features/group_settings/group_setting_overrides.dart';
import 'package:admin/ui/features/group_settings/group_settings_overview.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/advanced/templates_reminders/widgets/reminders_summary.dart';
import 'package:admin/ui/features/settings/widgets/settings_search_result.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/notes_html.dart';

/// `get_settings`: how the company is set up, from what this device holds
/// (docs/ai-assistant.md § Tools run on the device). Admins and owners only,
/// and only the settings listed in [kAssistantSettings].
Map<String, AssistantDeviceHandler> assistantCompanySettingsTools(
  BuildContext? Function() contextOf,
) => {
  'get_settings': (companyId, call, {required stopped}) async {
    const notReady = AssistantDeviceRefused('The app is not ready yet.');
    final services = contextOf()?.read<Services>();
    if (services == null) return notReady;
    final session = services.auth.session.value;
    final me = session?.currentCompany;
    if (me == null || !(me.isAdmin || me.isOwner)) {
      return const AssistantDeviceRefused(
        'Only an admin or the owner of this company can have its settings '
        'read here.',
      );
    }
    final company = await services.company.get(companyId);
    if (company == null) return notReady;
    final terms = await services.paymentTerms
        .watchAll(companyId: companyId)
        .first;
    final gateways = await services.db.companyGatewayDao
        .watchActiveCount(companyId: companyId)
        .first;
    // Loads the catalogs the ids are named from, too.
    final formatter = await services.formatterFor(companyId);
    final context = contextOf();
    if (context == null || !context.mounted) return notReady;
    final l10n = Localization.of(context);
    if (l10n == null) return notReady;
    return AssistantDeviceAnswered(
      companySettingsAnswer(
        [
          for (final id in call.input['topics']! as List)
            AssistantSettingsTopic.byId(id)!,
        ],
        l10n,
        company: company,
        // The company's, whatever the user is editing: so are the values.
        scope: settingsSearchScopeOf(
          context,
          level: SettingsLevelController(),
          company: company,
          activeGatewayCount: gateways,
        ),
        session: session,
        statics: services.statics,
        terms: terms,
        formatter: formatter,
      ),
    );
  },
};

/// The settings of [topics] that [scope]'s user has a page for, in the order
/// the topics were asked.
AssistantSettingsAnswer companySettingsAnswer(
  List<AssistantSettingsTopic> topics,
  Localization l10n, {
  required Company company,
  required SettingsSearchScope scope,
  AuthSession? session,
  StaticsRepository? statics,
  List<PaymentTerm> terms = const [],
  Formatter? formatter,
}) {
  final read = AssistantSettingsReader(
    l10n: l10n,
    company: company,
    scope: scope,
    statics: statics,
    terms: terms,
    formatter: formatter,
  );
  final settings = <AssistantSetting>[];
  final seen = <AssistantSettingSpec>{};
  for (final topic in topics) {
    for (final spec in kAssistantSettings) {
      if (!spec.topics.contains(topic) || !seen.add(spec)) continue;
      if (!spec.isShownTo(scope)) continue;
      final value = spec.value(read);
      if (value == null) continue;
      settings.add(
        AssistantSetting(
          AssistantLink(
            title: spec.title(l10n),
            crumb: [
              l10n.lookup('settings'),
              l10n.lookup(spec.sectionDef.titleKey),
              if (spec.tab.titleKey case final key?) l10n.lookup(key),
            ].join(' › '),
            route: spec.route,
            revealKey: spec.tab.revealAs[spec.field] ?? spec.field,
            plan: planGateFor(session, settingsSlug: spec.section),
            companyOnly: true,
          ),
          value.isEmpty ? l10n.lookup('assistant_not_set') : value,
          said: spec.staysOnScreen && value.isNotEmpty
              ? 'Set; its text is only on the user\'s screen.'
              : null,
        ),
      );
    }
  }
  return AssistantSettingsAnswer(
    settings,
    note: settings.isEmpty
        ? 'That part of the app is turned off for this company.'
        : null,
  );
}

/// What a [AssistantSettingSpec] reads its value from.
class AssistantSettingsReader {
  AssistantSettingsReader({
    required this.l10n,
    required this.company,
    required this.scope,
    required StaticsRepository? statics,
    required List<PaymentTerm> terms,
    required this.formatter,
  }) : _settings = company.settings.toJson(),
       _lookups = SettingOverrideLookups(
         statics: statics,
         designs: null,
         terms: terms,
         gateways: null,
         formatter: formatter,
         groupSettings: null,
       );

  final Localization l10n;
  final Company company;
  final SettingsSearchScope scope;
  final Formatter? formatter;
  final Map<String, dynamic> _settings;
  final SettingOverrideLookups _lookups;

  String tr(String key) => l10n.lookup(key);

  /// [key] as its page shows it, [unset] when the company has none; empty for
  /// not set at all.
  String setting(String key, {Object? unset}) {
    final stored = _settings[key];
    final value = stored == null || stored == '' ? unset : stored;
    return value == null ? '' : settingValueText(l10n, key, value, _lookups);
  }

  bool isOn(String key) => _settings[key] == true;

  String onOff(bool on) => tr(on ? 'enabled' : 'disabled');

  /// Terms, a footer: its lines, whole.
  String notes(String key) => plainTextFromHtml('${_settings[key] ?? ''}');

  /// "Enabled · 7 Days · After the due date · Late Fee Percent 5%", "Off".
  String reminder(String key) {
    final settings = company.settings;
    final summary = reminderSummaryFor(key, settings);
    // The server sends none at all without this.
    if (!summary.on || settings.sendReminders == false) return tr('off');
    final (amount, percent) = switch (key) {
      'reminder1' => (settings.lateFeeAmount1, settings.lateFeePercent1),
      'reminder2' => (settings.lateFeeAmount2, settings.lateFeePercent2),
      'reminder3' => (settings.lateFeeAmount3, settings.lateFeePercent3),
      _ => (null, null),
    };
    return [
      tr('enabled'),
      if (summary.days case final days?) dayCountText(l10n, days),
      if (summary.scheduleKey case final schedule?) tr(schedule),
      if (summary.frequencyKey case final frequency?) tr(frequency),
      if (amount != null && amount > 0 && formatter != null)
        '${tr('late_fee_amount')} '
            '${formatter!.money(Decimal.parse('$amount'))}',
      if (percent != null && percent > 0)
        '${tr('late_fee_percent')} ${_rate(percent)}',
    ].join(' · ');
  }

  /// Whether the company's invoices or their lines have taxes typed on them.
  int get taxSlots => company.enabledTaxRates > 0
      ? company.enabledTaxRates
      : company.enabledItemTaxRates;

  /// "VAT 20%", of the [slot]th default tax; null where there is no such slot.
  String? defaultTax(int slot) {
    if (slot > taxSlots) return null;
    final s = company.settings;
    final (name, rate) = switch (slot) {
      1 => (s.taxName1, s.taxRate1),
      2 => (s.taxName2, s.taxRate2),
      _ => (s.taxName3, s.taxRate3),
    };
    return name == null || name.isEmpty ? '' : '$name ${_rate(rate ?? 0)}';
  }

  String _rate(double rate) =>
      '${rateInputText(rate, useCommaAsDecimalPlace: company.useCommaAsDecimalPlace, blankZero: false)}%';

  String rateCount(int count) => count == 0 ? tr('off') : '$count';
}

/// One setting the assistant may read: where it is, and how it reads.
class AssistantSettingSpec {
  AssistantSettingSpec(
    this.topics, {
    required this.section,
    this.path = '',
    required this.field,
    this.key,
    this.titleKeys,
    required this.value,
    this.staysOnScreen = false,
  });

  /// The company's own words (terms, a footer), which the model is never sent:
  /// only whether there are any.
  final bool staysOnScreen;

  final Set<AssistantSettingsTopic> topics;

  /// The page it is changed on: its section and tab in the settings search's
  /// catalog, and the label it has there.
  final String section;
  final String path;
  final String field;

  /// The `company.settings` key it reads; null for one that reads the company
  /// itself or several of them.
  final String? key;

  /// What it is called, where its page's label needs the page around it.
  final List<String>? titleKeys;

  /// Its value in words, empty for "Not set"; null where the company has no
  /// such setting.
  final String? Function(AssistantSettingsReader read) value;

  String title(Localization l10n) => [
    for (final k
        in titleKeys ??
            (key == null ? null : settingOverrideLabelKeys(key!)) ??
            [field])
      l10n.lookup(k),
  ].join(' · ');

  SettingsSectionDef get sectionDef => kSettingsSectionsBySlug[section]!;

  SettingsSearchTab get tab =>
      kSettingsSearchCatalog[section]!.firstWhere((t) => t.path == path);

  String get route =>
      path.isEmpty ? sectionDef.route : '${sectionDef.route}/$path';

  /// Whether its page has it for this user, as the settings search decides.
  bool isShownTo(SettingsSearchScope scope) =>
      scope.allowsSection(sectionDef) &&
      scope.allowsTab(tab) &&
      tab.keyGates[field]?.call(scope) != false;
}

AssistantSettingSpec _of(
  Set<AssistantSettingsTopic> topics,
  String key, {
  required String section,
  String path = '',
  String? field,
  List<String>? titleKeys,
  Object? unset,
  bool Function(AssistantSettingsReader read)? when,
  String Function(AssistantSettingsReader read)? value,
  bool staysOnScreen = false,
}) => AssistantSettingSpec(
  topics,
  section: section,
  path: path,
  field: field ?? settingOverrideLabelKeys(key)!.last,
  key: key,
  titleKeys: titleKeys,
  staysOnScreen: staysOnScreen,
  value: (read) => when != null && !when(read)
      ? null
      : value?.call(read) ?? read.setting(key, unset: unset),
);

const _terms = {AssistantSettingsTopic.paymentTerms};
const _invoices = {AssistantSettingsTopic.invoices};
const _quotes = {AssistantSettingsTopic.quotes};
const _numbering = {AssistantSettingsTopic.numbering};
const _reminders = {AssistantSettingsTopic.reminders};
const _payments = {AssistantSettingsTopic.onlinePayments};
const _taxes = {AssistantSettingsTopic.taxes};
const _localization = {AssistantSettingsTopic.localization};
const _portal = {AssistantSettingsTopic.clientPortal};
const _emails = {AssistantSettingsTopic.emails};

/// What the assistant may read of the company's settings, in the order it is
/// shown; of one that [AssistantSettingSpec.staysOnScreen], only whether it is
/// set. Nothing that is a secret, a key or a login, a bank detail, a
/// person's or the company's own address or email, or code — whatever its
/// page: one that is in doubt is not here
/// (`assistant_company_settings_test`).
final List<AssistantSettingSpec> kAssistantSettings = [
  // When an invoice falls due, how long a quote stands.
  _of(_terms, 'payment_terms', section: 'online_payments', path: 'defaults'),
  _of(
    {..._terms, ..._quotes},
    'valid_until',
    section: 'online_payments',
    path: 'defaults',
    when: (r) => r.scope.allowsTab(_workflowQuotes),
  ),

  // Invoices.
  for (final (topic, key) in const [
    (_invoices, 'invoice_terms'),
    (_invoices, 'invoice_footer'),
    (_quotes, 'quote_terms'),
    (_quotes, 'quote_footer'),
  ])
    _of(
      topic,
      key,
      section: 'company_details',
      path: 'defaults',
      value: (r) => r.notes(key),
      staysOnScreen: true,
    ),
  _of(
    _invoices,
    'lock_invoices',
    section: 'workflow_settings',
    value: (r) => r.setting(
      'lock_invoices',
      unset: r.company.settings.eInvoiceType == 'VERIFACTU'
          ? 'when_sent'
          : 'off',
    ),
  ),
  _of(
    _invoices,
    'auto_email_invoice',
    section: 'workflow_settings',
    titleKeys: const ['recurring_invoices', 'auto_email_invoice'],
    unset: true,
  ),
  _of(
    _invoices,
    'auto_archive_invoice',
    section: 'workflow_settings',
    unset: false,
  ),

  // Quotes.
  _of(
    _quotes,
    'auto_convert_quote',
    section: 'workflow_settings',
    path: 'quotes',
    unset: true,
  ),
  _of(
    _quotes,
    'auto_archive_quote',
    section: 'workflow_settings',
    path: 'quotes',
    unset: false,
  ),

  // Numbers.
  for (final (module, path) in const [
    ('invoice', 'invoices'),
    ('quote', 'quotes'),
  ])
    for (final part in const ['pattern', 'counter'])
      _of(
        _numbering,
        '${module}_number_$part',
        section: 'generated_numbers',
        path: path,
        unset: part == 'counter' ? 1 : null,
        // A quote counted with the invoices has no count of its own.
        when: (r) =>
            module != 'quote' ||
            part != 'counter' ||
            !r.isOn('shared_invoice_quote_counter'),
      ),
  _of(
    _numbering,
    'counter_padding',
    section: 'generated_numbers',
    // As its page shows it: the digits themselves.
    value: (r) => '1'.padLeft(r.company.settings.counterPadding ?? 4, '0'),
  ),
  _of(
    _numbering,
    'counter_number_applied',
    section: 'generated_numbers',
    unset: 'when_saved',
  ),
  _of(
    _numbering,
    'reset_counter_frequency_id',
    section: 'generated_numbers',
    unset: 0,
  ),
  _of(
    _numbering,
    'reset_counter_date',
    section: 'generated_numbers',
    when: (r) =>
        (r.company.settings.resetCounterFrequencyId ?? 0) != 0 &&
        (r.company.settings.resetCounterDate ?? '').isNotEmpty,
    value: (r) =>
        r.formatter?.date(r.company.settings.resetCounterDate) ??
        r.company.settings.resetCounterDate!,
  ),

  // Reminders.
  for (final (id, label) in const [
    ('reminder1', 'first_reminder'),
    ('reminder2', 'second_reminder'),
    ('reminder3', 'third_reminder'),
    ('reminder_endless', 'endless_reminder'),
  ])
    AssistantSettingSpec(
      _reminders,
      section: 'templates_and_reminders',
      field: label,
      value: (r) => r.reminder(id),
    ),
  AssistantSettingSpec(
    {..._reminders, ..._quotes},
    section: 'templates_and_reminders',
    field: 'quote_reminder1',
    value: (r) => r.scope.allowsTab(_workflowQuotes)
        ? r.reminder('quote_reminder1')
        : null,
  ),
  _of(
    {..._reminders, ..._emails},
    'entity_send_time',
    section: 'email_settings',
    when: (r) => (r.company.settings.entitySendTime ?? 0) > 0,
  ),

  // Online payments: whether there are any, never through whom.
  AssistantSettingSpec(
    _payments,
    section: 'online_payments',
    field: 'company_gateways',
    titleKeys: const ['online_payments'],
    value: (r) => r.onOff(true),
  ),
  AssistantSettingSpec(
    _payments,
    section: 'online_payments',
    field: 'add_gateway',
    titleKeys: const ['online_payments'],
    value: (r) => r.onOff(false),
  ),
  _of(_payments, 'auto_bill', section: 'online_payments', unset: 'off'),
  _of(
    _payments,
    'auto_bill_standard_invoices',
    section: 'online_payments',
    unset: false,
  ),
  _of(
    _payments,
    'auto_bill_date',
    section: 'online_payments',
    unset: 'on_due_date',
    when: (r) =>
        (r.company.settings.autoBill ?? 'off') != 'off' ||
        r.isOn('auto_bill_standard_invoices'),
  ),
  for (final key in const [
    'client_initiated_payments',
    'client_portal_allow_under_payment',
    'client_portal_allow_over_payment',
  ])
    _of(_payments, key, section: 'online_payments', unset: false),
  _of(
    _payments,
    'payment_type_id',
    section: 'online_payments',
    path: 'defaults',
    value: (r) => switch (r.company.settings.paymentTypeId) {
      // The server's "none".
      null || '' || '0' => '',
      final id => r.setting('payment_type_id', unset: id),
    },
  ),

  // Taxes.
  AssistantSettingSpec(
    _taxes,
    section: 'tax_settings',
    field: 'calculate_taxes',
    value: (r) => r.company.calculateTaxes ? r.onOff(true) : null,
  ),
  for (var slot = 1; slot <= 3; slot++)
    AssistantSettingSpec(
      _taxes,
      section: 'tax_settings',
      field: 'invoice_tax_rates',
      titleKeys: const ['default_tax_rate'],
      value: (r) => r.company.calculateTaxes ? null : r.defaultTax(slot),
    ),
  _of(
    _taxes,
    'inclusive_taxes',
    section: 'tax_settings',
    when: (r) => !r.company.calculateTaxes && r.taxSlots > 0,
    value: (r) => r.tr(r.isOn('inclusive_taxes') ? 'inclusive' : 'exclusive'),
  ),
  AssistantSettingSpec(
    _taxes,
    section: 'tax_settings',
    field: 'invoice_tax_rates',
    value: (r) => r.company.calculateTaxes
        ? null
        : r.rateCount(r.company.enabledTaxRates),
  ),
  AssistantSettingSpec(
    _taxes,
    section: 'tax_settings',
    field: 'invoice_item_tax_rates',
    value: (r) => r.rateCount(r.company.enabledItemTaxRates),
  ),

  // Localization.
  for (final key in const [
    'currency_id',
    'language_id',
    'timezone_id',
    'date_format_id',
  ])
    _of(_localization, key, section: 'localization'),
  AssistantSettingSpec(
    _localization,
    section: 'localization',
    field: 'first_month_of_the_year',
    value: (r) => switch (int.tryParse(r.company.firstMonthOfYear)) {
      final m? when m >= 1 && m <= 12 => r.tr(_months[m - 1]),
      _ => r.tr(_months.first),
    },
  ),

  // The client portal.
  for (final (key, path, unset) in const [
    ('enable_client_portal', '', true),
    ('client_portal_enable_uploads', '', false),
    ('enable_client_portal_password', 'authorization', false),
    ('show_accept_invoice_terms', 'authorization', false),
    ('require_invoice_signature', 'authorization', false),
    ('show_accept_quote_terms', 'authorization', false),
    ('require_quote_signature', 'authorization', false),
  ])
    _of(_portal, key, section: 'client_portal', path: path, unset: unset),

  // Emails: what goes out, never from or to whom.
  _of(_emails, 'pdf_email_attachment', section: 'email_settings', unset: false),
  _of(
    _emails,
    'document_email_attachment',
    section: 'email_settings',
    unset: false,
  ),
  for (final (key, unset) in const [
    ('client_online_payment_notification', true),
    ('client_manual_payment_notification', true),
    ('send_email_on_mark_paid', false),
  ])
    _of(_emails, key, section: 'online_payments', path: 'emails', unset: unset),
];

/// The quotes' own page, shown where the company uses quotes.
final SettingsSearchTab _workflowQuotes =
    kSettingsSearchCatalog['workflow_settings']!.firstWhere(
      (t) => t.path == 'quotes',
    );

const _months = [
  ...['january', 'february', 'march', 'april', 'may', 'june'],
  ...['july', 'august', 'september', 'october', 'november', 'december'],
];
