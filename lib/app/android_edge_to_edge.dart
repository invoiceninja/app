import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the Android window edge to edge on every API level the app runs on,
/// not only on Android 15+ where a target SDK of 35 forces it
/// (docs/android-edge-to-edge.md).
///
/// `MainActivity` calls `enableEdgeToEdge()` before the engine starts, but
/// Flutter's `PlatformPlugin` re-applies its legacy `systemUiVisibility` flags
/// on every resume unless the framework asked for
/// [SystemUiMode.edgeToEdge] — and on Android 10 those flags put the content
/// back above the navigation bar. On API 26–28 Flutter treats the mode as a
/// no-op. Insets reach the widgets as `MediaQuery.viewPadding` either way, the
/// same as on Android 15.
///
/// Not awaited by boot: a platform-channel call must never stand between
/// `main` and `runApp`.
Future<void> enableAndroidEdgeToEdge({
  bool isWeb = kIsWeb,
  TargetPlatform? platform,
}) async {
  if (isWeb || (platform ?? defaultTargetPlatform) != TargetPlatform.android) {
    return;
  }
  try {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  } catch (_) {
    // A missing channel (an embedder without the platform plugin) leaves the
    // activity's own edge-to-edge in place; nothing to report.
  }
}
