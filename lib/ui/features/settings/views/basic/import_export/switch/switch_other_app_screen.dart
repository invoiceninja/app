import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_widgets.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/third_party_import_section.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/features/settings/widgets/settings_screen_scaffold.dart';

/// `/settings/import_export/switch/other`: "Another app". The fixed-format
/// importers React offers beside FreshBooks and Wave (Zoho, Invoicely,
/// Invoice2go), and the way to the column-mapped CSV import for any other.
class SwitchOtherAppScreen extends StatelessWidget {
  const SwitchOtherAppScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: context.read<Services>().auth.session,
      builder: (context, session, _) {
        final me = session?.currentCompany;
        final admin =
            me != null &&
            maySwitchImport(isAdmin: me.isAdmin, isOwner: me.isOwner);
        return SettingsScreenScaffold(
          titleKey: 'switch_another_app',
          body: SettingsFormShell(
            sections: !admin
                ? [
                    SwitchNote(
                      key: const ValueKey('switch_admins_only'),
                      icon: Icons.lock_outline,
                      text: context.tr('switch_admins_only'),
                    ),
                  ]
                : [
                    const ThirdPartyImportSection(),
                    FormSection(
                      title: context.tr('switch_any_csv_title'),
                      children: [
                        Text(
                          context.tr('switch_any_csv_body'),
                          style: TextStyle(
                            fontSize: 14,
                            color: context.inTheme.ink2,
                            height: 1.4,
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(64, 40),
                            ),
                            onPressed: () =>
                                context.go('/settings/import_export'),
                            child: Text(context.tr('switch_import_csv')),
                          ),
                        ),
                      ],
                    ),
                  ],
          ),
        );
      },
    );
  }
}
