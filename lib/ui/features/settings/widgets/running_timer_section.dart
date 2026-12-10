import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// The Running timer card's search keys, every one rendered on both
/// platforms or gated by [runningTimerSectionShown] and its own platform
/// below (`settings_search_catalog`).
const kRunningTimerSearchKeys = <String>['running_timer', 'still_on_it_after'];

/// The iPhone's rows.
const kRunningTimerIPhoneSearchKeys = <String>[
  'live_activity',
  'live_activity_help',
  'lock_screen_task_names',
  'show_task_names',
  'hide_task_names',
];

/// Android's rows.
const kRunningTimerAndroidSearchKeys = <String>[
  'timer_notification',
  'timer_notification_help',
];

/// Whether [RunningTimerSection] renders: only once this platform's timer
/// outside the app has shipped (`timerSurfaceShipped`).
bool runningTimerSectionShown() => timerSurfaceShipped();

/// Whether the iPhone's rows render — the Live Activity, names on the Lock
/// Screen, Animate the Icon. Android has a notification instead, which follows
/// the system's sensitive-content setting and never animates.
bool runningTimerIsIPhone() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Device Settings → Running timer (docs/timer-everywhere.md): the timer on
/// the Lock Screen, in the Dynamic Island and on the watch (iPhone), or in the
/// status bar and on the Lock Screen (Android) — whether it shows, whether it
/// names the task on a locked phone, and when it asks "Still on it?".
class RunningTimerSection extends StatelessWidget {
  const RunningTimerSection({super.key});

  @override
  Widget build(BuildContext context) {
    if (!runningTimerSectionShown()) return const SizedBox.shrink();
    final services = context.read<Services>();
    final enabled = services.timerEverywhere;
    final names = services.timerLockScreenNames;
    final stillOnIt = services.timerStillOnItAfter;
    final iPhone = runningTimerIsIPhone();
    return ListenableBuilder(
      listenable: Listenable.merge([enabled, names, stillOnIt]),
      builder: (context, _) => FormSection(
        title: context.tr('running_timer'),
        flush: true,
        children: withSettingDividers([
          SettingRow.toggle(
            icon: const Icon(Icons.timer_outlined),
            title: iPhone
                ? context.tr('live_activity')
                : context.tr('timer_notification'),
            subtitle: iPhone
                ? context.tr('live_activity_help')
                : context.tr('timer_notification_help'),
            value: enabled.value,
            onChanged: enabled.set,
          ),
          if (enabled.value) ...[
            if (iPhone)
              _LockScreenNamesRow(showNames: names.value, onChanged: names.set)
            else
              SettingBlock(
                child: Text(
                  context.tr('task_names_follow_android'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            SettingRow(
              icon: const Icon(Icons.help_outline),
              title: context.tr('still_on_it_after'),
              control: InSegmented<StillOnItAfter>(
                segments: [
                  for (final v in StillOnItAfter.values)
                    InSegment(
                      value: v,
                      label: v.after == null
                          ? context.tr('never')
                          : context.tr('hours_short_count', {
                              'count': '${v.after!.inHours}',
                            }),
                    ),
                ],
                selected: StillOnItAfter.parse(stillOnIt.value),
                onChanged: (v) => stillOnIt.set(v.stored),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Task names on the Lock Screen: hidden by default (decision D2), shown one
/// tap away. Two choices, so both stay in view.
class _LockScreenNamesRow extends StatelessWidget {
  const _LockScreenNamesRow({required this.showNames, required this.onChanged});

  final bool showNames;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget option(bool value, String title, String help) => RadioListTile<bool>(
      value: value,
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(title),
      subtitle: Text(help),
    );
    return SettingRow(
      icon: const Icon(Icons.lock_outline),
      title: context.tr('lock_screen_task_names'),
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          RadioGroup<bool>(
            groupValue: showNames,
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                option(
                  false,
                  context.tr('hide_task_names'),
                  context.tr('hide_task_names_help'),
                ),
                option(
                  true,
                  context.tr('show_task_names'),
                  context.tr('show_task_names_help'),
                ),
              ],
            ),
          ),
          Text(
            context.tr('task_names_hidden_app_lock'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
