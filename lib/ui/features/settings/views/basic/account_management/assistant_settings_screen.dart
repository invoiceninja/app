import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/assistant_switch.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/company_settings_gate.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/ui/features/settings/widgets/settings_screen_scaffold.dart';
import 'package:admin/ui/features/settings/widgets/settings_switch_tile.dart';

/// Searchable labels on the AI assistant page.
const kAssistantSettingsSearchKeys = <String>['assistant'];

/// Account Management → Integrations → AI assistant: an admin turns the
/// assistant on for the company (docs/ai-assistant.md). Each person still
/// agrees for themselves before first use.
class AssistantSettingsScreen extends StatefulWidget {
  const AssistantSettingsScreen({super.key});

  @override
  State<AssistantSettingsScreen> createState() =>
      _AssistantSettingsScreenState();
}

class _AssistantSettingsScreenState extends State<AssistantSettingsScreen> {
  bool _saving = false;

  /// The company last fetched for the page.
  String? _fetched;

  /// The company's row, watched once per company — not a new Drift stream
  /// (and query) on every rebuild.
  Stream<Company?>? _company;
  String? _companyFor;

  Stream<Company?> _companyStream(Services services, String companyId) {
    if (_companyFor != companyId || _company == null) {
      _companyFor = companyId;
      _company = services.company.watchCompany(companyId);
    }
    return _company!;
  }

  static bool _isAdmin(Services services) {
    final company = services.auth.session.value?.currentCompany;
    return company?.isAdmin == true || company?.isOwner == true;
  }

  static bool _isOn(Company company) =>
      company.rawSettings[kAssistantCompanySetting] == true;

  Future<void> _set(Company company, bool on) async {
    if (_saving) return;
    setState(() => _saving = true);
    final assistant = context.read<AssistantController>();
    try {
      // The page waited for the server's copy of the company.
      final result = await assistant.setForCompany(on: on, fetchFirst: false);
      if (!mounted) return;
      if (result == AssistantSwitchResult.refused) {
        Notify.error(context, context.tr('assistant_not_offered'));
      } else if (on &&
          result == AssistantSwitchResult.saved &&
          assistant.companyId == company.id &&
          assistant.entry.offersShortcut) {
        // Straight on to the admin's own consent, and the chat.
        showAssistant(context, assistant);
      } else if (result != AssistantSwitchResult.failed) {
        Notify.success(context, context.tr('saved_settings'));
      }
    } catch (e) {
      if (!mounted) return;
      Notify.error(context, context.tr('error_refresh_page'), error: e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    // Follows a company switch: the page always shows the active company.
    return ValueListenableBuilder(
      valueListenable: services.auth.session,
      builder: (context, session, _) => _body(context, services, session),
    );
  }

  Widget _body(BuildContext context, Services services, AuthSession? session) {
    final companyId = session?.currentCompanyId;
    // Where the assistant can't be offered (another plan, not in the beta,
    // the server's setup), the switch would save and change nothing: say
    // so instead.
    // Only what the page reads: not every notification of the controller
    // (activity, connectivity) rebuilds it.
    final (entry, reason) = context
        .select<
          AssistantController?,
          (AssistantEntry?, AssistantUnavailableReason?)
        >((c) => (c?.entry, c?.unavailableReason));
    // Hidden only for this browser or this account's standing, the company
    // switch still matters (an admin may want it off for everyone).
    const companyWide = {
      AssistantUnavailableReason.webOrigin,
      AssistantUnavailableReason.flagged,
      AssistantUnavailableReason.unverified,
    };
    final offered =
        entry == AssistantEntry.optIn ||
        entry == AssistantEntry.consent ||
        entry == AssistantEntry.chat ||
        entry == AssistantEntry.updateApp ||
        companyWide.contains(reason);
    // The page follows a company switch: fetch the new company once, as
    // initState did the first.
    if (companyId != null && companyId.isNotEmpty && companyId != _fetched) {
      _fetched = companyId;
      // After the frame: never a fetch started from inside build.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(services.company.refresh(companyId)),
      );
    }
    if (!offered) {
      return SettingsScreenScaffold(
        titleKey: 'assistant',
        body: SettingsFormShell(
          sections: [
            FormSection(
              title: context.tr('assistant'),
              children: [
                Text(
                  context.tr(
                    entry == AssistantEntry.upsell
                        ? 'assistant_plan'
                        : 'assistant_not_offered',
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return SettingsScreenScaffold(
      titleKey: 'assistant',
      body: (companyId == null || companyId.isEmpty)
          ? const Center(child: CircularProgressIndicator())
          : CompanySettingsGate(
              companyId: companyId,
              builder: (context, ready) => StreamBuilder<Company?>(
                key: ValueKey(companyId),
                stream: _companyStream(services, companyId),
                builder: (context, snapshot) {
                  final company = snapshot.data;
                  if (company == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return SettingsFormShell(
                    sections: [
                      FormSection(
                        title: context.tr('assistant'),
                        children: [
                          SettingsSwitchTile(
                            label: context.tr('assistant_enable'),
                            help: context.tr('assistant_optin_body', {
                              'company': company.displayName,
                            }),
                            value: _isOn(company),
                            enabled: ready && !_saving && _isAdmin(services),
                            onChanged: (on) => _set(company, on),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
    );
  }
}
