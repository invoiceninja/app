import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/services/timer_notification_bridge.dart';
import 'package:admin/l10n/localization.dart';

/// The one moment that introduces Android's timer notification
/// (docs/timer-everywhere.md): the first timer started in the app on a phone
/// that hasn't allowed notifications (Android 13+ asks) explains what will
/// show, and Continue raises the system's prompt. Asked once per device —
/// Not now leaves it to Device Settings.
///
/// Returns whether it was shown. [enabled] is Device Settings → Running timer
/// → Timer notification.
Future<bool> offerTimerNotification(
  BuildContext context, {
  required TimerNotificationBridge bridge,
  required DevicePrefsStore prefs,
  required bool enabled,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  if (!enabled || !timerSurfaceShipped()) return false;
  if (prefs.read(DevicePrefKeys.timerNotificationOffered) ?? false) {
    return false;
  }
  final state = await bridge.state();
  if (state == null) return false;
  // Allowed already: nothing to ask, now or later.
  await prefs.write(DevicePrefKeys.timerNotificationOffered, true);
  if (state.permitted || !context.mounted) return false;
  final go = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    builder: (context) => const TimerNotificationOfferSheet(),
  );
  if (go == true) await bridge.requestPermission();
  return true;
}

/// "Keep your timer in sight": a preview of the notification, then Not now
/// and Continue side by side.
class TimerNotificationOfferSheet extends StatelessWidget {
  const TimerNotificationOfferSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.inTheme;
    return Padding(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 40, color: tokens.accentInk),
          const SizedBox(height: InSpacing.sm),
          Semantics(
            header: true,
            headingLevel: 1,
            child: Text(
              context.tr('timer_notification_offer_title'),
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: InSpacing.sm),
          Text(
            context.tr('timer_notification_offer_body'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
          SizedBox(height: InSpacing.lg(context)),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(context.tr('not_now')),
              ),
              SizedBox(width: InSpacing.md(context)),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(context.tr('continue')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
