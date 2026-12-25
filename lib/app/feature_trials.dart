import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';

/// The Debug Panel's New features switches, for trying a feature on a server
/// that already has it before the app offers it to everyone. Each is off until
/// turned on, survives a restart, and is forgotten by a sign-out.
///
/// The panel offers them only where the server has these features
/// (`AssistantController.serverKnowsAssistant`), so on any other server they
/// can't be found, let alone turned on.
class FeatureTrials {
  FeatureTrials({required DevicePrefsStore prefs})
    : assistant = DevicePref<bool>(
        prefs,
        DevicePrefKeys.trialAssistant,
        fallback: false,
      ),
      gallery = DevicePref<bool>(
        prefs,
        DevicePrefKeys.trialGallery,
        fallback: false,
      );

  /// The whole AI assistant: shown on a self-hosted server, and proposing
  /// changes in new chats (docs/ai-assistant.md).
  final DevicePref<bool> assistant;

  /// The template gallery, read from its preview site until the public one is
  /// live (docs/template-gallery.md).
  final DevicePref<bool> gallery;
}
