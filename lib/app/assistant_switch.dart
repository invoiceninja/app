import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/request_scope.dart';

/// The company setting that turns the AI assistant on. The app does not model
/// it, so it is read from and written to the raw settings, which a save sends
/// back whole.
const kAssistantCompanySetting = 'enable_ai_assistant';

/// How long a change of the switch waits for the server's answer.
const kAssistantSwitchTimeout = Duration(seconds: 15);

/// What came of changing the company's switch.
enum AssistantSwitchResult {
  /// The server has it.
  saved,

  /// It waits in the outbox: offline, or slow.
  queued,

  /// The save failed, which the app's own notice says.
  failed,

  /// The server took the save and left the switch as it was.
  refused,
}

/// Turns the AI assistant on or off for [companyId]: a save of its settings
/// like any other, waited for, so nobody is asked for their consent before the
/// server would take it.
///
/// A company is saved whole, so the server's copy is read first ([fetchFirst],
/// which throws where that can't be) unless the caller waited for it already
/// (`CompanySettingsGate`). Settings this device still has to send stay as the
/// user left them, as in any other save of the company.
Future<AssistantSwitchResult> saveAssistantSwitch({
  required CompanyRepository company,
  required SyncRepository sync,
  required String companyId,
  required bool on,
  required bool fetchFirst,
}) async {
  if (fetchFirst) {
    // In this company's scope: after a switch, nothing is read under the
    // other company's token.
    await RequestScope(companyId).run(() => company.fetchCanonical(companyId));
  }
  final current = await company.get(companyId);
  if (current == null || !company.isCanonicalFetched(companyId)) {
    throw StateError('The company is not here to save');
  }
  bool isOn(Map<String, dynamic> settings) =>
      settings[kAssistantCompanySetting] == true;
  // On there already (another admin, another device): nothing to save, unless
  // that is only what this device still has to send.
  if (isOn(current.rawSettings) != on ||
      await company.hasUnacceptedEdit(companyId)) {
    final rowId = await company.enqueueUpdate(
      draft: current.copyWith(
        rawSettings: {...current.rawSettings, kAssistantCompanySetting: on},
      ),
    );
    // This save, not whether any is left: one that failed before stays in the
    // outbox until the user deals with it.
    final sent = await sync.awaitRow(
      rowId: rowId,
      companyId: companyId,
      timeout: kAssistantSwitchTimeout,
      callerWillDisplayFailure: false,
    );
    if (sent.outcome != SyncRowOutcome.success) {
      return sent.outcome == SyncRowOutcome.timeout
          ? AssistantSwitchResult.queued
          : AssistantSwitchResult.failed;
    }
  }
  final stored = await company.get(companyId);
  return stored != null && isOn(stored.rawSettings) == on
      ? AssistantSwitchResult.saved
      : AssistantSwitchResult.refused;
}
