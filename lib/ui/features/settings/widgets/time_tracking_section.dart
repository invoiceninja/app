import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/activity_monitor.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/domain/tasks/time_check_prefs.dart';
import 'package:admin/domain/tasks/tracking_reminders.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/document_capture.dart'
    show openAppSettingsPage;
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// Device Settings → Time Tracking → Budget alerts: whether a task's estimate
/// or a project's budget announces itself as it is used, and at which
/// percentages (docs/budget-alerts.md). On at 80 % and 100 % until changed.
class BudgetAlertsSection extends StatelessWidget {
  const BudgetAlertsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final pref = context.read<Services>().budgetAlertsPref;
    return ValueListenableBuilder<String>(
      valueListenable: pref,
      builder: (context, raw, _) {
        final current = BudgetAlertPrefs.decode(raw);
        Future<void> save(BudgetAlertPrefs next) => pref.set(next.encode());
        return FormSection(
          title: context.tr('budget_alerts'),
          description: context.tr('budget_alerts_help'),
          flush: true,
          children: withSettingDividers([
            SettingRow.toggle(
              icon: const Icon(Icons.notifications_active_outlined),
              title: context.tr('budget_alerts_alert_me'),
              subtitle: context.tr('budget_alerts_alert_me_help'),
              value: current.enabled,
              onChanged: (on) => save(current.copyWith(enabled: on)),
            ),
            SettingRow(
              icon: const Icon(Icons.percent),
              title: context.tr('budget_alerts_at'),
              subtitle: context.tr('budget_alerts_at_help'),
              control: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in kBudgetAlertThresholdChoices)
                    FilterChip(
                      key: ValueKey('budget_alert_threshold_$t'),
                      label: Text('$t%'),
                      selected: current.thresholds.contains(t),
                      onSelected: current.enabled
                          ? (on) {
                              final next = {...current.thresholds};
                              on ? next.add(t) : next.remove(t);
                              // Never none: switching alerts off is the
                              // switch's job.
                              if (next.isEmpty) return;
                              save(current.copyWith(thresholds: next.toList()));
                            }
                          : null,
                    ),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// What settings search finds on the Time Tracking tab.
const kBudgetAlertsSearchKeys = <String>[
  'budget_alerts',
  'budget_alerts_help',
  'budget_alerts_alert_me',
  'budget_alerts_at',
];

/// Device Settings → Time Tracking → Time check (docs/time-audit.md): whether
/// the Tasks views flag overlaps, empty entries and long entries, how long is
/// long, and the issues marked "Looks right". All on this device only.
class TimeCheckSection extends StatelessWidget {
  const TimeCheckSection({super.key, this.ignoreGate = false});

  /// Shows the card before Time check ships ([kTimeCheckShipped]): for the
  /// card's own tests.
  @visibleForTesting
  final bool ignoreGate;

  @override
  Widget build(BuildContext context) {
    if (!kTimeCheckShipped && !ignoreGate) return const SizedBox.shrink();
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    return ListenableBuilder(
      listenable: Listenable.merge([
        services.timeCheckPref,
        services.timeCheckDismissedPref,
      ]),
      builder: (context, _) {
        final p = TimeCheckPrefs.decode(services.timeCheckPref.value);
        final hidden = TimeCheckDismissals.decode(
          services.timeCheckDismissedPref.value,
        ).of(companyId).length;
        Future<void> save(TimeCheckPrefs next) =>
            services.timeCheckPref.set(next.encode());
        return FormSection(
          title: context.tr('time_check'),
          description: context.tr('time_check_help'),
          flush: true,
          children: withSettingDividers([
            SettingRow.toggle(
              key: const Key('time_check_enabled'),
              icon: const Icon(Icons.fact_check_outlined),
              title: context.tr('check_my_time'),
              subtitle: context.tr('check_my_time_help'),
              value: p.enabled,
              onChanged: (on) => save(p.copyWith(enabled: on)),
            ),
            if (p.enabled)
              SettingRow(
                icon: const Icon(Icons.more_time),
                title: context.tr('flag_entries_longer_than'),
                control: InSegmented<int>(
                  key: const Key('time_check_long_hours'),
                  segments: [
                    for (final h in kTimeCheckLongChoices)
                      InSegment(value: h, label: laneDurationLabel(h * 60)),
                  ],
                  selected: p.longHours,
                  onChanged: (h) => save(p.copyWith(longHours: h)),
                ),
              ),
            if (p.enabled)
              SettingRow(
                icon: const Icon(Icons.visibility_off_outlined),
                title: context.tr('hidden'),
                subtitle: hidden == 0
                    ? context.tr('time_check_hidden_none')
                    : context.tr('time_check_hidden_count', {
                        'count': '$hidden',
                      }),
                control: hidden == 0
                    ? null
                    : TextButton(
                        key: const Key('time_check_show_again'),
                        onPressed: () => services.timeCheckDismissedPref.set(
                          TimeCheckDismissals.decode(
                            services.timeCheckDismissedPref.value,
                          ).clear(companyId).encode(),
                        ),
                        child: Text(context.tr('show_again')),
                      ),
              ),
          ]),
        );
      },
    );
  }
}

/// What settings search finds of the Time check card.
const kTimeCheckSearchKeys = <String>[
  'time_check',
  'check_my_time',
  'flag_entries_longer_than',
];

/// Device Settings → Time Tracking → Reminders: "Start tracking?" during work
/// hours with no timer running, and "Log today's time" at a chosen hour when
/// little is logged (docs/tracking-reminders.md). Both off by default; the
/// system's notification prompt comes only when one is turned on, after a
/// line saying what will show.
class TrackingRemindersSection extends StatefulWidget {
  const TrackingRemindersSection({super.key, this.ignoreGate = false});

  /// Shows the card whether or not reminders ship ([kRemindersShipped]): for
  /// the card's own tests.
  @visibleForTesting
  final bool ignoreGate;

  @override
  State<TrackingRemindersSection> createState() =>
      _TrackingRemindersSectionState();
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

class _TrackingRemindersSectionState extends State<TrackingRemindersSection> {
  /// Null until known; false once notifications have been refused.
  bool? _permitted;

  /// Back from the system settings: asks again whether they are allowed.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _recheck);
    final services = context.read<Services>();
    if (ReminderPrefs.decode(services.trackingRemindersPref.value).anyOn) {
      _recheck();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _recheck() {
    context.read<Services>().localNotifications.permitted().then((ok) {
      if (mounted) setState(() => _permitted = ok);
    });
  }

  /// The system's prompt while it still asks ("Not now" in the explainer
  /// never asked it: iOS and macOS show no switch until it has); refused
  /// for good, its settings, where it is undone.
  Future<void> _openSettings() async {
    final services = context.read<Services>();
    if (await services.localNotifications.requestPermission()) {
      if (mounted) setState(() => _permitted = true);
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      // The notification page; else the app's own, one tap from it.
      if (!await services.timerNotifications.openSettings()) {
        await openAppSettingsPage();
      }
      return;
    }
    final url = notificationSettingsUrl(defaultTargetPlatform);
    if (url == null) return;
    try {
      await launchUrl(url);
    } catch (_) {
      // Nowhere better to send them: the line says what is off.
    }
  }

  Future<void> _save(ReminderPrefs next) =>
      context.read<Services>().trackingRemindersPref.set(next.encode());

  /// Turning a reminder on: say what will show, then the system's prompt.
  Future<void> _turnOn(ReminderPrefs next) async {
    final services = context.read<Services>();
    final notifications = services.localNotifications;
    // Started before the prompt, which needs it; the host would start it
    // too once the switch is saved, and waits on this same start.
    await startTrackingNotifications(context, notifications);
    await _save(next);
    if (!mounted) return;
    if (await notifications.permitted()) {
      if (mounted) setState(() => _permitted = true);
      return;
    }
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (dialog) => AlertDialog(
        title: Text(dialog.tr('reminders_as_notifications')),
        content: Text(dialog.tr('reminders_as_notifications_help')),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(dialog.tr('not_now')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            autofocus: true,
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(dialog.tr('continue')),
          ),
        ],
      ),
    );
    final ok = go == true && await notifications.requestPermission();
    if (mounted) setState(() => _permitted = ok);
  }

  @override
  Widget build(BuildContext context) {
    // The web can't show one without a gesture to ask first.
    if (!LocalNotifications.offered && !(widget.ignoreGate && !kIsWeb)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<String>(
      valueListenable: context.read<Services>().trackingRemindersPref,
      builder: (context, raw, _) {
        final p = ReminderPrefs.decode(raw);
        final tokens = context.inTheme;
        TimeOfDay tod(int minutes) =>
            TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
        int mins(TimeOfDay t) => t.hour * 60 + t.minute;
        final narrowDays = MaterialLocalizations.of(context).narrowWeekdays;
        final firstDay = MaterialLocalizations.of(context).firstDayOfWeekIndex;
        final dayOrder = [for (var i = 0; i < 7; i++) (firstDay + i) % 7];
        return FormSection(
          title: context.tr('time_tracking_reminders'),
          description: context.tr('time_tracking_reminders_help'),
          flush: true,
          children: withSettingDividers([
            if (p.anyOn && _permitted == false)
              SettingRow(
                icon: Icon(
                  Icons.notifications_off_outlined,
                  color: tokens.warning,
                ),
                title: context.tr('reminders_notifications_off'),
                control: OutlinedButton(
                  key: const Key('reminders_open_settings'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: _openSettings,
                  child: Text(context.tr('open_settings')),
                ),
              ),
            if (!LocalNotifications.schedulesWhileClosed)
              SettingRow(
                icon: const Icon(Icons.info_outline),
                title: context.tr('reminders_while_open'),
              ),
            // Both reminders keep to the work days.
            if (p.anyOn)
              SettingRow(
                icon: const Icon(Icons.calendar_today_outlined),
                title: context.tr('work_days'),
                control: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final i in dayOrder)
                      FilterChip(
                        key: ValueKey('reminder_day_$i'),
                        label: Text(narrowDays[i]),
                        selected: p.workDays.contains(i == 0 ? 7 : i),
                        onSelected: (on) {
                          final iso = i == 0 ? 7 : i;
                          final next = {...p.workDays};
                          on ? next.add(iso) : next.remove(iso);
                          _save(p.copyWith(workDays: next));
                        },
                      ),
                  ],
                ),
              ),
            SettingRow.toggle(
              icon: const Icon(Icons.play_circle_outline),
              title: context.tr('remind_start_timer'),
              subtitle: context.tr('remind_start_timer_help'),
              value: p.startOn,
              onChanged: (on) => on
                  ? _turnOn(p.copyWith(startOn: true))
                  : _save(p.copyWith(startOn: false)),
            ),
            if (p.startOn) ...[
              SettingRow(
                icon: const Icon(Icons.schedule),
                title: context.tr('work_hours'),
                control: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 130,
                      child: InTimeField(
                        value: tod(p.workStart),
                        onChanged: (t) {
                          if (t != null) _save(p.copyWith(workStart: mins(t)));
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(context.tr('time_range_to')),
                    ),
                    SizedBox(
                      width: 130,
                      child: InTimeField(
                        value: tod(p.workEnd),
                        onChanged: (t) {
                          if (t != null) _save(p.copyWith(workEnd: mins(t)));
                        },
                      ),
                    ),
                  ],
                ),
              ),
              SettingRow(
                icon: const Icon(Icons.hourglass_empty),
                title: context.tr('after_no_timer_for'),
                subtitle: context.tr('after_no_timer_for_help'),
                control: InSegmented<int>(
                  segments: [
                    for (final m in ReminderPrefs.afterChoices)
                      InSegment(
                        value: m,
                        label: m < 60
                            ? context.tr('minutes_short_count', {'count': '$m'})
                            : context.tr('hours_short_count', {
                                'count': '${m ~/ 60}',
                              }),
                      ),
                  ],
                  selected: p.afterMinutes,
                  onChanged: (m) => _save(p.copyWith(afterMinutes: m)),
                ),
              ),
            ],
            SettingRow.toggle(
              icon: const Icon(Icons.edit_note),
              title: context.tr('remind_log_time'),
              subtitle: context.tr('remind_log_time_help'),
              value: p.logOn,
              onChanged: (on) => on
                  ? _turnOn(p.copyWith(logOn: true))
                  : _save(p.copyWith(logOn: false)),
            ),
            if (p.logOn) ...[
              SettingRow(
                icon: const Icon(Icons.notifications_none),
                title: context.tr('remind_at'),
                control: SizedBox(
                  width: 130,
                  child: InTimeField(
                    value: tod(p.logAt),
                    onChanged: (t) {
                      if (t != null) _save(p.copyWith(logAt: mins(t)));
                    },
                  ),
                ),
              ),
              SettingRow(
                icon: const Icon(Icons.timelapse),
                title: context.tr('when_today_has_less_than'),
                control: DropdownButton<int>(
                  key: const Key('reminder_less_than'),
                  value: p.lessThanMinutes ~/ 60,
                  items: [
                    for (var h = 1; h <= 12; h++)
                      DropdownMenuItem(
                        value: h,
                        child: Text(
                          context.tr('hours_short_count', {'count': '$h'}),
                        ),
                      ),
                  ],
                  onChanged: (h) {
                    if (h != null) _save(p.copyWith(lessThanMinutes: h * 60));
                  },
                ),
              ),
            ],
          ]),
        );
      },
    );
  }
}

/// What settings search finds of the Reminders card.
///
/// Not the card's title: a search for "payment reminders" or "reminders"
/// belongs to Templates & Reminders, and the fields name these well enough.
const kTrackingRemindersSearchKeys = <String>[
  'remind_start_timer',
  'remind_log_time',
  'work_days',
  'work_hours',
];

/// The idle-time choices, in minutes; 0 is Off.
const kIdleMinuteChoices = [0, 5, 10, 15, 30];

/// The stored idle threshold, in minutes: five when unset, 0 for Off.
int idleMinutesOf(String? stored) {
  final v = int.tryParse(stored ?? '');
  return v != null && kIdleMinuteChoices.contains(v) ? v : 5;
}

/// Device Settings → Time Tracking → Idle time, on the desktop: how long the
/// keyboard and mouse may sit idle with a timer running before the app asks
/// what to do with that time (docs/idle-detection.md). Where this desktop
/// can't say how long it has been idle, the card says so instead of offering
/// a choice that would do nothing.
class IdleTimeSection extends StatefulWidget {
  const IdleTimeSection({super.key});

  @override
  State<IdleTimeSection> createState() => _IdleTimeSectionState();
}

class _IdleTimeSectionState extends State<IdleTimeSection> {
  late final Future<bool> _readable = ActivityMonitor.shared.idle().then(
    (d) => d != null,
  );

  @override
  Widget build(BuildContext context) {
    if (!Env.isDesktop || kIsWeb) return const SizedBox.shrink();
    final pref = context.read<Services>().idleMinutesPref;
    return FutureBuilder<bool>(
      future: _readable,
      builder: (context, snap) {
        final readable = snap.data ?? true;
        return ValueListenableBuilder<String>(
          valueListenable: pref,
          builder: (context, raw, _) {
            final minutes = idleMinutesOf(raw);
            return FormSection(
              title: context.tr('idle_time'),
              description: context.tr('idle_time_help'),
              flush: true,
              children: withSettingDividers([
                if (readable)
                  SettingRow(
                    icon: const Icon(Icons.hourglass_bottom),
                    title: context.tr('ask_after'),
                    subtitle: context.tr('ask_after_help'),
                    control: InSegmented<int>(
                      key: const Key('idle_minutes'),
                      segments: [
                        for (final m in kIdleMinuteChoices)
                          InSegment(
                            value: m,
                            label: m == 0
                                ? context.tr('off')
                                : context.tr('minutes_short_count', {
                                    'count': '$m',
                                  }),
                          ),
                      ],
                      selected: minutes,
                      onChanged: (m) => pref.set('$m'),
                    ),
                  )
                else
                  SettingRow(
                    icon: Icon(
                      Icons.info_outline,
                      color: context.inTheme.warning,
                    ),
                    title: context.tr('idle_unavailable'),
                    subtitle: context.tr('idle_unavailable_help'),
                  ),
                SettingRow(
                  icon: const Icon(Icons.bedtime_outlined),
                  title: context.tr('when_computer_sleeps'),
                  subtitle: context.tr('when_computer_sleeps_help'),
                ),
              ]),
            );
          },
        );
      },
    );
  }
}

/// What settings search finds of the Idle time card.
const kIdleTimeSearchKeys = <String>['idle_time', 'ask_after'];
