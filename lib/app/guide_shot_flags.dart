import 'package:flutter/foundation.dart';

/// The switches behind the user guide's screenshot hooks
/// (`guide_shot_hooks.dart`), in a leaf so core widgets and `Services` can
/// read them without importing the hooks.
///
/// **Capture builds only**: [enabled] is [defined], the compile-time constant
/// `--dart-define=GUIDE_SHOTS=true` that only the guide's capture tool passes
/// (`tools/guide_shots`, kept out of this repo). Every other build — store,
/// release, demo and an ordinary debug run — has it false, so whatever it
/// guards compiles out (docs/in-app-help.md).
abstract final class GuideShotFlags {
  /// The capture build's define.
  static const bool defined = bool.fromEnvironment('GUIDE_SHOTS');

  static bool _debugEnabled = false;

  /// Whether the hooks act: a capture build. A test may turn them on in a
  /// debug build only (`kDebugMode` is constant-false in release, so they
  /// stay compiled out there).
  static bool get enabled => defined || (kDebugMode && _debugEnabled);

  @visibleForTesting
  static set debugEnabled(bool value) => _debugEnabled = value;

  /// Held true, the app reports itself offline (`GuideShotConnectivity`).
  static final ValueNotifier<bool> stayOffline = ValueNotifier(false);

  /// The record tab strips on screen (`EntityDetailTabs`), newest last, so the
  /// screenshot tool can ask one for a tab and hear whether it had it.
  static final List<GuideTabStrip> tabStrips = [];

  /// Adds [strip] while it is mounted; nothing outside a capture build.
  static void addTabStrip(GuideTabStrip strip) {
    if (enabled) tabStrips.add(strip);
  }

  static void removeTabStrip(GuideTabStrip strip) => tabStrips.remove(strip);

  /// The record tab a capture URL asks for (`?tab=<EntityDetailTab.id>`), or
  /// null — always null outside a capture build.
  static String? tabFromQuery(Uri uri) {
    if (!enabled) return null;
    final tab = uri.queryParameters['tab'];
    return tab == null || tab.isEmpty ? null : tab;
  }
}

/// A record tab strip the screenshot tool can drive.
abstract interface class GuideTabStrip {
  /// The ids of its tabs, in order (null for a tab without one).
  List<String?> get tabIds;

  /// Shows the tab [id]; false when the strip has no such tab.
  bool selectTabById(String id);
}
