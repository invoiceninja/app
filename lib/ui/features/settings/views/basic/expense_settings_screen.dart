import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart';
import 'package:admin/ui/features/expenses/view_models/mileage_vehicles_controller.dart';
import 'package:admin/ui/features/expenses/widgets/edit/mileage_dialog.dart'
    show mileageCompanyAddress;
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_vehicles_section.dart';
import 'package:admin/ui/features/payments/widgets/payment_type_picker_field.dart';
import 'package:admin/ui/features/settings/view_models/expense_settings_view_model.dart';
import 'package:admin/ui/features/settings/widgets/expense_mailbox_recipe.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/segmented_choice_field.dart';
import 'package:admin/ui/features/settings/widgets/settings_company_scoped_host.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/features/settings/widgets/settings_page_scaffold.dart';
import 'package:admin/ui/features/settings/widgets/settings_switch_tile.dart';
import 'package:admin/ui/features/settings/widgets/settings_text_field.dart';
import 'package:admin/ui/features/settings/widgets/tax_worked_example.dart';
import 'package:admin/utils/formatting.dart';

/// Searchable label keys rendered by this screen. Aggregated into
/// `kSettingsSearchCatalog['expense_settings']` so the in-app search surfaces
/// these fields. `search_catalog_consistency_test` verifies every key here
/// appears as a `context.tr('…')` reference in this file.
const kExpenseSettingsSearchKeys = <String>[
  'default_markup',
  'should_be_invoiced',
  'mark_paid',
  'default_expense_payment_type',
  'convert_currency',
  'add_documents_to_invoice',
  'notify_vendor_when_paid',
  'expense_mailbox_active',
  'expense_mailbox',
  'inbound_mailbox_allow_company_users',
  'inbound_mailbox_allow_vendors',
  'inbound_mailbox_allow_clients',
  'inbound_mailbox_whitelist',
  'inbound_mailbox_blacklist',
  'inbound_mailbox_allow_unknown',
  'enter_taxes',
  'inclusive_taxes',
  'configure_categories',
  'mileage',
  // Rendered by the Mileage card's MileageVehiclesSection.
  'add_vehicle',
  'trips_start_from',
];

/// Settings → Expense Settings. Company-only page (like Product Settings): all
/// fields are top-level `company.*` expense flags (`mark_expenses_*`,
/// `notify_vendor_when_paid`, the inbound-mailbox block, the expense-tax pair)
/// except `settings.defaultExpensePaymentTypeId`, which is written at company
/// scope here. The per-client/group override for that one key lives in Online
/// Payments → Defaults (which is cascade-aware) — so this screen carries no
/// scope selector and is hidden from the sidebar in client/group scope via
/// `clientEditable: false` in the settings catalog.
class ExpenseSettingsScreen extends StatelessWidget {
  const ExpenseSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    return SettingsCompanyScopedHost<ExpenseSettingsViewModel>(
      companyOnlyTitleKey: 'expense_settings',
      create: (companyId) {
        final formatter = services.formatterIfReady(companyId);
        final vm = ExpenseSettingsViewModel(
          repo: services.company,
          companyId: companyId,
          userSettings: services.userSettings,
          useCommaAsDecimalPlace:
              formatter?.settings.useCommaAsDecimalPlace ?? false,
          formatMarkup: (m) => expenseMarkupInputText(m, formatter),
          markupNotSavedMessage: context.tr('expense_markup_not_saved'),
        );
        unawaited(vm.load());
        return vm;
      },
      builder: (context, vm) => SettingsPageScaffold<ExpenseSettingsViewModel>(
        titleKey: 'expense_settings',
        viewModel: vm,
        // An invalid default markup says why under its field.
        canSaveOverride: (host) =>
            host is! ExpenseSettingsViewModel || host.markupValid,
        body: const _ExpenseSettingsBody(),
      ),
    );
  }
}

class _ExpenseSettingsBody extends StatelessWidget {
  const _ExpenseSettingsBody();

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<ExpenseSettingsViewModel>();
    final draft = vm.draft;
    if (draft == null) return const SizedBox.shrink();

    final services = context.read<Services>();
    // Default `isHosted` to true so unknown sessions never accidentally expose
    // the mailbox config (which is meaningless on hosted).
    final isSelfHosted = !(services.auth.session.value?.isHosted ?? true);
    final formatter = services.formatterIfReady(vm.companyId);
    // The address as last saved: the recipe and the Copy button never hand
    // over a half-typed one.
    final savedMailbox = (vm.initialCompany?.expenseMailbox ?? '').trim();

    return SettingsFormShell(
      subtitle: context.tr('expense_settings_subtitle'),
      sections: [
        _BillingExpensesSection(vm: vm, formatter: formatter),
        // Untitled: "Settings" under the Expense Settings title said nothing.
        FormSection(
          title: null,
          children: [
            SettingsSwitchTile(
              label: context.tr('should_be_invoiced'),
              help: context.tr('should_be_invoiced_help'),
              value: draft.markExpensesInvoiceable,
              onChanged: (v) => vm.updateCompany(
                (c) => c.copyWith(markExpensesInvoiceable: v),
              ),
            ),
            SettingsSwitchTile(
              label: context.tr('mark_paid'),
              help: context.tr('mark_paid_help'),
              value: draft.markExpensesPaid,
              onChanged: (v) =>
                  vm.updateCompany((c) => c.copyWith(markExpensesPaid: v)),
            ),
            // Default expense payment type only matters once expenses can be
            // marked paid — same gating as the old admin-portal.
            if (draft.markExpensesPaid)
              _DefaultPaymentTypePicker(vm: vm, services: services),
            SettingsSwitchTile(
              label: context.tr('convert_currency'),
              help: context.tr('convert_expense_currency_help'),
              value: draft.convertExpenseCurrency,
              onChanged: (v) => vm.updateCompany(
                (c) => c.copyWith(convertExpenseCurrency: v),
              ),
            ),
            SettingsSwitchTile(
              label: context.tr('add_documents_to_invoice'),
              help: context.tr('add_documents_to_invoice_help'),
              value: draft.invoiceExpenseDocuments,
              onChanged: (v) => vm.updateCompany(
                (c) => c.copyWith(invoiceExpenseDocuments: v),
              ),
            ),
            SettingsSwitchTile(
              label: context.tr('notify_vendor_when_paid'),
              help: context.tr('notify_vendor_when_paid_help'),
              value: draft.notifyVendorWhenPaid,
              onChanged: (v) =>
                  vm.updateCompany((c) => c.copyWith(notifyVendorWhenPaid: v)),
            ),
            // Inbound-mailbox config. Self-hosted only (meaningless on hosted).
            // Rendered inline in this section — not a separate card — so the
            // master toggle reads as one row instead of a card header that
            // duplicates its own label. Matches React's single-card layout.
            if (isSelfHosted) ...[
              SettingsSwitchTile(
                label: context.tr('expense_mailbox_active'),
                help: context.tr('expense_mailbox_active_help'),
                value: draft.expenseMailboxActive,
                onChanged: (v) => vm.updateCompany(
                  (c) => c.copyWith(expenseMailboxActive: v),
                ),
              ),
              if (draft.expenseMailboxActive) ...[
                SettingsTextField(
                  key: const ValueKey('expense_mailbox'),
                  labelText: context.tr('expense_mailbox'),
                  helperText: context.tr('expense_mailbox_help'),
                  helperMaxLines: 2,
                  initialValue: draft.expenseMailbox,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  onChanged: (v) =>
                      vm.updateCompany((c) => c.copyWith(expenseMailbox: v)),
                  // Only while the field still shows the saved address: a
                  // Copy beside a half-typed one would copy something else.
                  suffix:
                      mailboxRecipeAddress(
                            saved: savedMailbox,
                            typed: draft.expenseMailbox,
                          ) ==
                          null
                      ? null
                      : IconButton(
                          tooltip: context.tr('copy'),
                          icon: const Icon(Icons.copy_outlined, size: 18),
                          onPressed: () =>
                              copyToClipboard(context, savedMailbox),
                        ),
                ),
                // Once the address is saved: a recipe built on a half-typed
                // one would send the user's mail nowhere.
                if (mailboxRecipeAddress(
                      saved: savedMailbox,
                      typed: draft.expenseMailbox,
                    )
                    case final address?)
                  ExpenseMailboxRecipe(address: address),
                SettingsSwitchTile(
                  label: context.tr('inbound_mailbox_allow_company_users'),
                  help: context.tr('inbound_mailbox_allow_company_users_help'),
                  value: draft.inboundMailboxAllowCompanyUsers,
                  onChanged: (v) => vm.updateCompany(
                    (c) => c.copyWith(inboundMailboxAllowCompanyUsers: v),
                  ),
                ),
                // Mail a user forwards comes from their own address; the
                // server drops it unless a senders setting lets it in.
                switch (mailboxForwardVerdict(
                  allowCompanyUsers: draft.inboundMailboxAllowCompanyUsers,
                  allowUnknown: draft.inboundMailboxAllowUnknown,
                  allowList: draft.inboundMailboxWhitelist,
                  bannedList: draft.inboundMailboxBlacklist,
                  userEmail: services.auth.session.value?.userEmail ?? '',
                )) {
                  MailboxForwardVerdict.accepted => const SizedBox.shrink(),
                  MailboxForwardVerdict.notLetIn => _CompanySendersWarning(
                    message: context.tr('mailbox_company_senders_off', {
                      'label': context.tr(
                        'inbound_mailbox_allow_company_users',
                      ),
                      'allow': context.tr('inbound_mailbox_whitelist'),
                    }),
                  ),
                  MailboxForwardVerdict.banned => _CompanySendersWarning(
                    message: context.tr('mailbox_sender_banned', {
                      'banned': context.tr('inbound_mailbox_blacklist'),
                    }),
                  ),
                },
                SettingsSwitchTile(
                  label: context.tr('inbound_mailbox_allow_vendors'),
                  help: context.tr('inbound_mailbox_allow_vendors_help'),
                  value: draft.inboundMailboxAllowVendors,
                  onChanged: (v) => vm.updateCompany(
                    (c) => c.copyWith(inboundMailboxAllowVendors: v),
                  ),
                ),
                SettingsSwitchTile(
                  label: context.tr('inbound_mailbox_allow_clients'),
                  help: context.tr('inbound_mailbox_allow_clients_help'),
                  value: draft.inboundMailboxAllowClients,
                  onChanged: (v) => vm.updateCompany(
                    (c) => c.copyWith(inboundMailboxAllowClients: v),
                  ),
                ),
                SettingsTextField(
                  key: const ValueKey('inbound_mailbox_whitelist'),
                  labelText: context.tr('inbound_mailbox_whitelist'),
                  helperText: context.tr('inbound_mailbox_whitelist_help'),
                  helperMaxLines: 2,
                  initialValue: draft.inboundMailboxWhitelist,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  onChanged: (v) => vm.updateCompany(
                    (c) => c.copyWith(inboundMailboxWhitelist: v),
                  ),
                ),
                SettingsTextField(
                  key: const ValueKey('inbound_mailbox_blacklist'),
                  labelText: context.tr('inbound_mailbox_blacklist'),
                  helperText: context.tr('inbound_mailbox_blacklist_help'),
                  helperMaxLines: 2,
                  initialValue: draft.inboundMailboxBlacklist,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  onChanged: (v) => vm.updateCompany(
                    (c) => c.copyWith(inboundMailboxBlacklist: v),
                  ),
                ),
                SettingsSwitchTile(
                  label: context.tr('inbound_mailbox_allow_unknown'),
                  help: context.tr('inbound_mailbox_allow_unknown_help'),
                  value: draft.inboundMailboxAllowUnknown,
                  onChanged: (v) => vm.updateCompany(
                    (c) => c.copyWith(inboundMailboxAllowUnknown: v),
                  ),
                ),
              ],
            ],
          ],
        ),
        FormSection(
          title: context.tr('tax_settings'),
          children: [
            // Two short choices: one tap, both visible (radios only where a
            // translation won't fit). A company field, so the plain control.
            SegmentedChoiceField<bool>(
              label: context.tr('enter_taxes'),
              value: draft.calculateExpenseTaxByAmount,
              options: [
                (value: false, label: context.tr('by_rate')),
                (value: true, label: context.tr('by_amount')),
              ],
              onChanged: (v) => vm.updateCompany(
                (c) => c.copyWith(calculateExpenseTaxByAmount: v),
              ),
            ),
            SettingsSwitchTile(
              label: context.tr('inclusive_taxes'),
              // The same worked example as Tax Settings' inclusive choice,
              // for the state the switch is in; both formulas until the
              // company formatter has loaded.
              help:
                  taxWorkedExample(
                    context,
                    formatter,
                    inclusive: draft.expenseInclusiveTaxes,
                  ) ??
                  '${context.tr('exclusive')}: 100 + 10% = 100 + 10\n'
                      '${context.tr('inclusive')}: 100 + 10% = 90.91 + 9.09',
              value: draft.expenseInclusiveTaxes,
              onChanged: (v) =>
                  vm.updateCompany((c) => c.copyWith(expenseInclusiveTaxes: v)),
            ),
          ],
        ),
        // The user's own vehicles (`flutter_mileage`), saved as they change:
        // not company fields, so the page's Save is not theirs.
        FormSection(
          title: context.tr('mileage'),
          children: [
            _MileageVehiclesCard(
              key: ValueKey('mileage-${vm.companyId}'),
              companyId: vm.companyId,
              companyAddress: formatter == null
                  ? ''
                  : mileageCompanyAddress(
                      formatter,
                      vm.initialCompany?.settings,
                    ),
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: () => context.go('/settings/expense_categories'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            icon: const Icon(Icons.category_outlined, size: 18),
            label: Text(context.tr('configure_categories')),
          ),
        ),
      ],
    );
  }
}

/// "Billing expenses": the user's own default markup, which every way of
/// putting an expense on an invoice starts from. Not the company's: a synced
/// setting of this user's for this company (`ExpenseMarkupDefault`), saved
/// with the page.
class _BillingExpensesSection extends StatelessWidget {
  const _BillingExpensesSection({required this.vm, required this.formatter});

  final ExpenseSettingsViewModel vm;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final hint = TextStyle(color: tokens.ink3, fontSize: 13);
    return FormSection(
      title: context.tr('billing_expenses'),
      children: [
        ExpenseMarkupField(
          key: const ValueKey('default_markup'),
          label: context.tr('default_markup'),
          text: vm.markupText,
          onChanged: vm.setMarkupText,
          formatter: formatter,
          width: 200,
        ),
        Text(context.tr('default_markup_help'), style: hint),
        ExpenseLinesNote(text: context.tr('default_markup_scope')),
      ],
    );
  }
}

/// Company-scope picker for `default_expense_payment_type_id`. A plain
/// [SearchableDropdownField] — not the cascade-aware `Overridable*` variant —
/// because this screen is company-only. Online Payments → Defaults keeps the
/// overridable picker for the same key, since that screen is cascade-aware and
/// is where per-client/group overrides are set.
class _DefaultPaymentTypePicker extends StatelessWidget {
  const _DefaultPaymentTypePicker({required this.vm, required this.services});

  final ExpenseSettingsViewModel vm;
  final Services services;

  @override
  Widget build(BuildContext context) {
    final currentId = vm.settings.defaultExpensePaymentTypeId;
    final errs = vm.fieldErrors['default_expense_payment_type_id'];
    final errorText = (errs != null && errs.isNotEmpty) ? errs.first : null;
    return HiddenPaymentTypesBuilder(
      companyId: vm.companyId,
      builder: (context, hidden) {
        final types = PaymentTypeOptions.of(context, hidden: hidden);
        return SearchableDropdownField<PaymentType>(
          // `default_expense_payment_type`, not `default_payment_type` — the
          // latter is the *invoice* default that Online Payments → Defaults
          // edits.
          label: context.tr('default_expense_payment_type'),
          items: types.items,
          initialValue: types.byId(currentId),
          displayString: types.displayString,
          idOf: (p) => p.id,
          searchTextOf: types.searchTextOf,
          idleExcludes: types.idleExcludes,
          idleResults: types.items.length,
          optionTrailingBuilder: types.trailingFor(currentId),
          errorText: errorText,
          onChanged: (item) => vm.updateSettings(
            (s) => s.copyWith(defaultExpensePaymentTypeId: item?.id),
          ),
        );
      },
    );
  }
}

/// Under Allow Company Senders when nothing would let a forwarded receipt in:
/// mail a user forwards comes from their own address.
class _CompanySendersWarning extends StatelessWidget {
  const _CompanySendersWarning({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: tokens.warning,
          ),
        ),
        const SizedBox(width: InSpacing.xs),
        Expanded(
          child: Text(
            message,
            style: TextStyle(color: tokens.warning, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

/// Expense Settings' Mileage card: the user's vehicles for this company,
/// read from and written to `company_user.settings` as they change.
class _MileageVehiclesCard extends StatefulWidget {
  const _MileageVehiclesCard({
    super.key,
    required this.companyId,
    required this.companyAddress,
  });

  final String companyId;
  final String companyAddress;

  @override
  State<_MileageVehiclesCard> createState() => _MileageVehiclesCardState();
}

class _MileageVehiclesCardState extends State<_MileageVehiclesCard> {
  MileageVehiclesController? _controller;
  Formatter? _formatter;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final services = context.read<Services>();
    final companyId = widget.companyId;
    final Formatter formatter;
    try {
      formatter = await services.formatterFor(companyId);
    } catch (_) {
      return;
    }
    Map<String, dynamic>? settings;
    try {
      settings = await services.userSettings.getSettings(companyId);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _formatter = formatter;
      _controller = MileageVehiclesController(
        settings: settings,
        rememberedName: context.tr('my_vehicle'),
        fallbackUnit: MileageUnit.forCountry(formatter.settings.countryId),
        write: (patch) => services.userSettings.patchSettings(
          companyId: companyId,
          patch: patch,
        ),
        updates: services.userSettings.watchSettings(companyId),
      );
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final formatter = _formatter;
    if (controller == null || formatter == null) {
      return const SizedBox(height: 56);
    }
    return MileageVehiclesSection(
      controller: controller,
      formatter: formatter,
      companyAddress: widget.companyAddress,
    );
  }
}
