import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/company_details_view_model.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/address_screen.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/company_details_screen.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/defaults_screen.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/documents_screen.dart';
import 'package:admin/ui/features/settings/views/basic/company_details/logo_screen.dart';
import 'package:admin/ui/features/settings/widgets/cascade_tabbed_settings_shell.dart';
import 'package:admin/ui/features/settings/widgets/statics_warmer.dart';
import 'package:admin/ui/features/settings/widgets/tabbed_settings_shell.dart';

/// Company Details. At **company** scope it is five tabs (Details, Address,
/// Logo, Defaults, Documents) hosted by the generic [TabbedSettingsShell]. The
/// Custom Fields tab moved out to `/settings/custom_fields/company` (one home
/// for every entity's custom-field slots).
///
/// At **group / client** scope a group or a client can override the company's
/// name, address, contact details, logo and default terms — one company
/// serving several brands (invoiceninja/invoiceninja#13499); the server
/// cascades every `company.settings` key client → group → company into the
/// PDFs and emails. Those four tabs render through the cascade-aware
/// [CascadeTabbedSettingsShell], which saves to the scope's sparse settings
/// draft. Documents is company-only — `company.documents`, which no PDF reads
/// at scope — and so are Size and Industry (top-level `company.*`, gated in
/// [CompanyDetailsScreen]), matching React (`useCompanyDetailsTabs.tsx`,
/// `Details.tsx`) and admin-portal. Precedent: `localization_shell.dart`.
///
/// The statics warm-up is for the Size, Industry and Country pickers, which
/// depend on `Services.statics` — normally warmed at boot but cold on a fresh
/// login that lands here before the first `/api/v1/statics` fetch finishes.
class CompanyDetailsShell extends StatelessWidget {
  const CompanyDetailsShell({super.key, this.initialTab});

  /// The `:tab` path parameter from the route, or null when on the parent
  /// `/settings/company_details` URL (defaults to the Details tab).
  final String? initialTab;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    // Bodies are deliberately non-const — see the note on
    // `TabbedSettingsShell`'s `TabBarView`: the Size / Industry / Country
    // pickers read the statics, and a statics load must reach them.
    // `context.read` (not `watch`): `_SettingsLevelKeyed` (settings_routes.dart)
    // remounts this whole subtree on every level/target flip, so the scope is
    // fixed for this mount. Mirrors `localization_shell.dart`.
    final isCompanyScope =
        context.read<SettingsLevelController?>()?.isCompany ?? true;
    final details = TabbedSettingsTab(
      slug: '',
      labelKey: 'details',
      body: CompanyDetailsScreen(),
    );
    final address = TabbedSettingsTab(
      slug: 'address',
      labelKey: 'address',
      body: CompanyDetailsAddressScreen(),
    );
    final logo = TabbedSettingsTab(
      slug: 'logo',
      labelKey: 'logo',
      body: CompanyDetailsLogoScreen(),
    );
    final defaults = TabbedSettingsTab(
      slug: 'defaults',
      labelKey: 'defaults',
      body: CompanyDetailsDefaultsScreen(),
    );
    CompanyDetailsViewModel companyVm(String companyId) =>
        CompanyDetailsViewModel(
          repo: services.company,
          companyId: companyId,
          sendNow: () => services.sync.drainOnce(companyId: companyId),
        );
    return StaticsWarmer(
      child: isCompanyScope
          ? TabbedSettingsShell<CompanyDetailsViewModel>(
              titleKey: 'company_details',
              basePath: '/settings/company_details',
              initialTab: initialTab,
              companyVmFactory: companyVm,
              tabs: [
                details,
                address,
                logo,
                defaults,
                TabbedSettingsTab(
                  slug: 'documents',
                  labelKey: 'documents',
                  body: CompanyDetailsDocumentsScreen(),
                ),
              ],
            )
          // Group / client scope: the shell builds the scope's draft VM
          // (`resolveCascadeDraftVm`); the company factory is never called.
          : CascadeTabbedSettingsShell(
              titleKey: 'company_details',
              basePath: '/settings/company_details',
              initialTab: initialTab,
              companyVmFactory: ({required repo, required companyId}) =>
                  companyVm(companyId),
              tabs: [details, address, logo, defaults],
            ),
    );
  }
}
