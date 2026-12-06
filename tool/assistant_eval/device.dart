import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/ui/features/assistant/tools/settings_tools.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';

import '../../test/_localization_helper.dart';

/// The tools the app answers itself, as it would for an admin with every
/// module, in English.
class EvalDevice implements AssistantDevicePort {
  final _l10n = bundledLocalization();

  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) async => switch (call.tool) {
    'find_setting' => AssistantDeviceAnswered(
      findSettingAnswer(
        '${call.input['query']}',
        _l10n,
        scope: const SettingsSearchScope(
          enabledModules: 0xFFFFFF,
          isAdminOrOwner: true,
          isCascade: false,
          isHosted: true,
        ),
      ),
    ),
    'open_screen' => AssistantDeviceAnswered(
      openScreenAnswer(AssistantScreen.byId(call.input['screen'])!, _l10n),
    ),
    _ => const AssistantDeviceRefused('This app version cannot run it.'),
  };
}
