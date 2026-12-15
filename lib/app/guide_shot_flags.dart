import 'package:flutter/foundation.dart';

import 'package:admin/app/env.dart';

/// The switches behind the user guide's screenshot hooks
/// (`guide_shot_hooks.dart`), in a leaf so core widgets and `Services` can
/// read them without importing the hooks. **Demo builds only**: [enabled] is
/// `Env.isDemoBuild`, a compile-time constant, so every other build compiles
/// out whatever it guards.
abstract final class GuideShotFlags {
  static bool _debugEnabled = false;

  /// Whether the hooks act: a demo build. A test may turn them on in a debug
  /// build only (`kDebugMode` is constant-false in release, so they stay
  /// compiled out there).
  static bool get enabled => Env.isDemoBuild || (kDebugMode && _debugEnabled);

  @visibleForTesting
  static set debugEnabled(bool value) => _debugEnabled = value;

  /// Held true, the app reports itself offline (`GuideShotConnectivity`).
  static final ValueNotifier<bool> stayOffline = ValueNotifier(false);

  /// A record tab the screenshot tool asks the strip on screen to show
  /// (`EntityDetailTabs`); bumped with [requestTab].
  static final ValueNotifier<({String id, int seq})?> requestedTab =
      ValueNotifier(null);

  /// Asks the record on screen for the tab [id]. Nothing outside a demo build.
  static void requestTab(String id) {
    if (!enabled) return;
    requestedTab.value = (id: id, seq: (requestedTab.value?.seq ?? 0) + 1);
  }

  /// The record tab a demo URL asks for (`?tab=<EntityDetailTab.id>`), or
  /// null — always null outside a demo build.
  static String? tabFromQuery(Uri uri) {
    if (!enabled) return null;
    final tab = uri.queryParameters['tab'];
    return tab == null || tab.isEmpty ? null : tab;
  }
}
