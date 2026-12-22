import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/document_capture.dart'
    show openAppSettingsPage;

/// Says what will show ([help]), then raises the system's prompt. Continue is
/// the only button: App Review refuses an explainer that offers a way round
/// the prompt, and the switch itself undoes it. Whether
/// notifications are allowed after it (docs/tracking-reminders.md § Permission
/// is asked when a reminder is turned on, never at launch).
Future<bool> askForNotifications(
  BuildContext context,
  LocalNotifications notifications, {
  required String help,
}) async {
  final go = await showDialog<bool>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    barrierDismissible: false,
    builder: (dialog) => AlertDialog(
      title: Text(dialog.tr('reminders_as_notifications')),
      content: Text(help),
      actions: [
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          autofocus: true,
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(dialog.tr('continue')),
        ),
      ],
    ),
  );
  return go == true && await notifications.requestPermission();
}

/// The system's prompt while it still asks ("Not now" in the explainer never
/// asked it: iOS and macOS show no switch until it has); refused for good, its
/// settings, where it is undone. True when they are allowed now.
Future<bool> openNotificationSettings(
  LocalNotifications notifications, {
  Future<bool> Function()? androidPage,
}) async {
  if (await notifications.requestPermission()) return true;
  if (defaultTargetPlatform == TargetPlatform.android) {
    // The notification page; else the app's own, one tap from it.
    if (!(await androidPage?.call() ?? false)) await openAppSettingsPage();
    return false;
  }
  final url = notificationSettingsUrl(defaultTargetPlatform);
  if (url == null) return false;
  try {
    await launchUrl(url);
  } catch (_) {
    // Nowhere better to send them: the line says what is off.
  }
  return false;
}

/// Where a refused notification permission is switched back on, for the
/// platforms a URL reaches; Android goes through the timer notification's
/// channel ([TimerNotificationBridge.openSettings]), the others ask nothing.
@visibleForTesting
Uri? notificationSettingsUrl(TargetPlatform platform) => switch (platform) {
  TargetPlatform.iOS => Uri.parse('app-settings:'),
  TargetPlatform.macOS => Uri.parse(
    'x-apple.systempreferences:com.apple.preference.notifications',
  ),
  TargetPlatform.windows => Uri.parse('ms-settings:notifications'),
  _ => null,
};
