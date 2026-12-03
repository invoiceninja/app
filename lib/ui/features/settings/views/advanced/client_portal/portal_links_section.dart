import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/overridable_number_field.dart';

/// How many days an invitation link lasts before it asks for an emailed
/// code, when the user first turns the check on.
const int kDefaultPortalLinkOtpDays = 30;

/// "Portal Links" — what a link alone can open
/// (docs/viewing-the-portal-as-a-contact.md): whether a contact's own link
/// signs them in (`enable_portal_key_login`), and after how many days an
/// invitation link asks for an emailed code (`portal_link_otp_after_days`).
///
/// Both are company settings the server reads off the company alone, and an
/// older server stores both keys and ignores them — a switch there would
/// promise a protection that isn't applied. So the Authorization tab lists
/// this section only at company scope and only once the server is known to
/// enforce them ([showsPortalLinks]); it is left out of the list rather than
/// rendered empty, which would still cost a section gap.
class PortalLinksSection extends StatelessWidget {
  const PortalLinksSection({super.key});

  /// Whether the section belongs on the page: company scope, and a server
  /// with `temporary_url` ([PortalAccessApi.support] is `true`).
  static bool showsPortalLinks({
    required bool isCompanyScope,
    required bool? supported,
  }) => isCompanyScope && supported == true;

  @override
  Widget build(BuildContext context) {
    final host = context.watch<SettingsDraftHost>();
    final settings = host.settings;
    final keyLogin = settings.enablePortalKeyLogin ?? false;
    final otpDays = settings.portalLinkOtpAfterDays ?? 0;
    final otpOn = otpDays > 0;
    // The server refuses a client contact's key login while the COMPANY
    // requires the portal password (`ContactKeyLogin` reads the company's
    // own settings), so the company value decides, never a cascade.
    final passwordOn =
        host.companyContext?.settings.enableClientPortalPassword ??
        settings.enableClientPortalPassword ??
        false;
    final tokens = context.inTheme;

    final String keyLoginHelp;
    if (!keyLogin) {
      keyLoginHelp = context.tr('contact_link_sign_in_off_help');
    } else if (passwordOn) {
      keyLoginHelp = context.tr('contact_link_sign_in_password_help');
    } else {
      keyLoginHelp = context.tr('contact_link_sign_in_on_help');
    }

    return FormSection(
      title: context.tr('portal_links'),
      children: [
        SwitchListTile(
          title: Text(context.tr('contact_link_sign_in')),
          subtitle: Text(
            keyLoginHelp,
            style: keyLogin && !passwordOn
                ? TextStyle(color: tokens.warning)
                : null,
          ),
          value: keyLogin,
          contentPadding: EdgeInsets.zero,
          onChanged: (on) => _setKeyLogin(context, host, on),
        ),
        SwitchListTile(
          title: Text(context.tr('email_code_older_links')),
          subtitle: Text(context.tr('email_code_older_links_help')),
          value: otpOn,
          contentPadding: EdgeInsets.zero,
          // Off is an explicit 0, not a null: at company scope a typed null
          // is left out of the save and the stored value comes back.
          onChanged: (on) => host.updateSettings(
            (s) => s.copyWith(
              portalLinkOtpAfterDays: on ? kDefaultPortalLinkOtpDays : 0,
            ),
          ),
        ),
        if (otpOn)
          OverridableNumberField(
            label: context.tr('email_code_after_days'),
            apiKey: 'portal_link_otp_after_days',
            integerOnly: true,
            // At least a day while the check is on: an emptied or zeroed
            // field would otherwise turn it off from under the switch.
            write: (s, v) {
              final days = int.tryParse(v ?? '') ?? 0;
              return s.copyWith(portalLinkOtpAfterDays: days < 1 ? 1 : days);
            },
          ),
      ],
    );
  }

  /// Turning link sign-in on always asks — it is the one setting here that
  /// lowers protection — whatever the Confirm-actions preference says
  /// ([showConfirmActionDialog] reads no preference). Off needs no question.
  Future<void> _setKeyLogin(
    BuildContext context,
    SettingsDraftHost host,
    bool on,
  ) async {
    if (on) {
      final confirmed = await showConfirmActionDialog(
        context,
        title: context.tr('allow_contact_link_sign_in'),
        message: context.tr('allow_contact_link_sign_in_warning'),
        destructive: true,
      );
      if (!confirmed) return;
    }
    host.updateSettings((s) => s.copyWith(enablePortalKeyLogin: on));
  }
}
