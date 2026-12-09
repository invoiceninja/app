import 'dart:async';
import 'dart:typed_data';

/// FOSS stub: no crash reporting — F-Droid tags Sentry as a tracker, so the
/// FOSS build leaves it out entirely and just runs the app.
Future<void> runWithCrashReporting({
  required String dsn,
  required String release,
  required bool Function() shouldSend,
  required String Function(String) redact,
  required FutureOr<void> Function() appRunner,
}) async {
  await appRunner();
}

/// FOSS stub: nothing to record a breadcrumb in.
void addNavigationBreadcrumb({required String from, required String to}) {}

/// FOSS stub: nowhere to send a hang or crash report, so it is never sent and the
/// caller keeps it (the native side caps how many it keeps).
Future<bool> captureAppHang({
  required String message,
  required bool fatal,
  required DateTime? timestamp,
  required Map<String, String> tags,
  required Map<String, Object?> details,
  required List<String> fingerprint,
  Uint8List? minidump,
  String? minidumpFileName,
  String contextName = 'app_hang',
  bool minidumpIsCrash = false,
}) async => false;
