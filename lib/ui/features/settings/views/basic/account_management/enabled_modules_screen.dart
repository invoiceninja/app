import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/sidebar_menu_controller.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/company_settings_gate.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';

/// Account Management → Enabled Modules. One toggle per
/// [kEnabledModulesOrder] entry — value flows through XOR on
/// `company.enabled_modules`. Each toggle saves immediately (no Save button)
/// to keep the interaction simple; per-toggle in-flight state guards against
/// rapid taps stepping on each other.
class AccountManagementEnabledModulesScreen extends StatefulWidget {
  const AccountManagementEnabledModulesScreen({super.key});

  @override
  State<AccountManagementEnabledModulesScreen> createState() =>
      _AccountManagementEnabledModulesScreenState();
}

class _AccountManagementEnabledModulesScreenState
    extends State<AccountManagementEnabledModulesScreen> {
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // This tab edits the WHOLE company (updateCompany PUTs the entire
    // serialized row), but it binds to the cached Drift row instead of the
    // VM seam. After a full sync the SMTP / expense / task-invoicing /
    // payment-conversion columns hold table defaults (they're absent from the
    // login envelope + _persistAndActivate insert), so a toggle PUT would
    // clobber the user's real server values. Re-hydrate the canonical company
    // on mount, mirroring SettingsDraftViewModel.kickRefresh (repo.refresh =>
    // GET /companies/{id} => applyUpdateResponse). refresh() swallows its own
    // errors, so the screen still renders from cache when offline.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final services = context.read<Services>();
      final companyId = services.auth.session.value?.currentCompanyId;
      if (companyId == null || companyId.isEmpty) return;
      unawaited(services.company.refresh(companyId));
    });
  }

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return CompanySettingsGate(
      companyId: companyId,
      builder: (context, ready) => StreamBuilder<Company?>(
        stream: services.company.watchCompany(companyId),
        builder: (context, snapshot) {
          final company = snapshot.data;
          if (company == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return SettingsFormShell(
            sections: [
              if (!ready) const CompanySettingsLockedBanner(),
              FormSection(
                // Not `enabled_modules`: the card holds every module with its
                // switch, on or off (invoiceninja/app#82).
                title: context.tr('modules'),
                spacing: 0,
                children: [
                  for (final module in kEnabledModulesOrder)
                    EnabledModuleTile(
                      module: module,
                      menu: services.sidebarMenu,
                      enabled: isModuleEnabled(company.enabledModules, module),
                      // Gated on `ready`: the canonical company must be fetched
                      // before a toggle PUTs the whole row (else cached
                      // server-only defaults clobber the server).
                      onChanged: (!ready || _saving)
                          ? null
                          : () => _onToggle(company, module),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _onToggle(Company company, EnabledModule module) async {
    final services = context.read<Services>();
    setState(() => _saving = true);
    try {
      await services.company.updateCompany(
        draft: company.copyWith(
          enabledModules: toggleModule(company.enabledModules, module),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      Notify.error(context, context.tr('error_refresh_page'), error: e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

/// One module's switch. On, but its row hidden in this device's main menu, it
/// says so with Show in menu, since the menu shows nothing for it
/// (invoiceninja/app#245). Otherwise it has no second line: a subtitle that
/// draws nothing still makes a `ListTile` two lines tall.
class EnabledModuleTile extends StatelessWidget {
  const EnabledModuleTile({
    required this.module,
    required this.menu,
    required this.enabled,
    required this.onChanged,
    super.key,
  });

  final EnabledModule module;
  final SidebarMenuController menu;
  final bool enabled;

  /// Null disables the switch.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final ids = {
      for (final type in EntityType.values)
        if (moduleForEntityType(type) == module) type.name,
    };
    return ListenableBuilder(
      listenable: menu,
      builder: (context, _) {
        final hidden = enabled && ids.any(menu.isHidden);
        final onChanged = this.onChanged;
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr(module.labelKey)),
          subtitle: hidden
              ? Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: InSpacing.sm,
                  children: [
                    Text(context.tr('hidden_in_main_menu')),
                    TextButton(
                      key: ValueKey('show_in_menu_${module.labelKey}'),
                      onPressed: () => menu.showEntries(ids),
                      child: Text(context.tr('show_in_menu')),
                    ),
                  ],
                )
              : null,
          value: enabled,
          onChanged: onChanged == null ? null : (_) => onChanged(),
        );
      },
    );
  }
}
