import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/overridable_switch_field.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';

/// Quotes tab — field labels surfaced by the in-app search.
const kWorkflowSettingsQuotesSearchKeys = <String>[
  'auto_convert_quote_label',
  'auto_archive_quote_label',
  'use_quote_terms_label',
  'show_is_optional_in_quotes',
];

/// Whether the server has `show_is_optional_in_quotes`: the company's
/// settings carry the key, or the server is a release that has it
/// ([ServerFeatures.optionalQuoteItemsSetting]). The key alone is not enough:
/// the server sends a company's stored settings, not its defaults, so a
/// company that has not saved them since the upgrade lacks it — and then it
/// reads as off, the server's default ([optionalQuoteItemsOptedIn]).
bool optionalQuoteItemsSettingSupported(
  Company? company, {
  required String? serverVersion,
}) =>
    (company?.rawSettings.containsKey('show_is_optional_in_quotes') ?? false) ||
    ServerFeatures.supports(
      serverVersion,
      ServerFeatures.optionalQuoteItemsSetting,
    );

/// Whether resolved settings (`SettingsRepository.resolved`, a raw map) opt
/// into optional quote items. The server sends a boolean, though some send
/// `1` / `"1"` / `"true"`.
bool optionalQuoteItemsOptedIn(Map<String, dynamic> settings) {
  final v = settings['show_is_optional_in_quotes'];
  return v == true || v == 1 || v == '1' || v == 'true';
}

/// Quote-side workflow toggles. Two cascade-aware booleans (`settings.*`) and
/// one top-level `Company` field (`use_quote_terms_on_conversion`) that only
/// renders at company scope.
class WorkflowSettingsQuotesBody extends StatelessWidget {
  const WorkflowSettingsQuotesBody({super.key});

  @override
  Widget build(BuildContext context) {
    final host = context.watch<SettingsDraftHost>();
    final scope = context.watch<SettingsLevelController>();
    final isCompanyScope = scope.isCompany;

    return SettingsFormShell(
      sections: [
        FormSection(
          title: context.tr('quote_workflow'),
          children: [
            OverridableSwitchField(
              label: context.tr('auto_convert_quote_label'),
              apiKey: 'auto_convert_quote',
              subtitle: context.tr('auto_convert_quote_help_detailed'),
            ),
            OverridableSwitchField(
              label: context.tr('auto_archive_quote_label'),
              apiKey: 'auto_archive_quote',
              subtitle: context.tr('auto_archive_quote_help_detailed'),
            ),
            if (optionalQuoteItemsSettingSupported(
              host.companyContext,
              serverVersion: context.read<Services>().serverVersion.value,
            ))
              OverridableSwitchField(
                label: context.tr('show_is_optional_in_quotes'),
                apiKey: 'show_is_optional_in_quotes',
                subtitle: context.tr('show_is_optional_in_quotes_help'),
              ),
            if (isCompanyScope)
              SwitchListTile(
                title: Text(context.tr('use_quote_terms_label')),
                subtitle: Text(context.tr('use_quote_terms_help_detailed')),
                value: host.draft?.useQuoteTermsOnConversion ?? false,
                onChanged: (v) => host.updateCompany(
                  (c) => c.copyWith(useQuoteTermsOnConversion: v),
                ),
                contentPadding: EdgeInsets.zero,
              ),
          ],
        ),
      ],
    );
  }
}
