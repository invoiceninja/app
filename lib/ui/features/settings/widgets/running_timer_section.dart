import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/timer_notification_bridge.dart';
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
  'quick_settings_tile',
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
            onChanged: (on) {
              unawaited(enabled.set(on));
              // Switched on, Android 13+ asks for notifications there and
              // then; the status line below follows the answer.
              if (on && !iPhone) {
                unawaited(services.timerNotifications.requestPermission());
              }
            },
          ),
          if (enabled.value)
            if (iPhone)
              _LockScreenNamesRow(showNames: names.value, onChanged: names.set)
            else
              SettingBlock(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AndroidTimerNotificationStatus(),
                    Text(
                      context.tr('task_names_follow_android'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
          // The tile works with the notification off too: it fills the
          // timer block itself.
          if (!iPhone) const QuickSettingsTileRow(),
          if (enabled.value)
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

/// What Android says about the timer notification, under its switch: not
/// allowed (with Allow), not a Live Update (with the system's switch), or
/// swiped away (hidden until the timer changes). Nothing while all is well.
/// Read again whenever the app comes back to the front — from the system's
/// settings, say.
class AndroidTimerNotificationStatus extends StatefulWidget {
  const AndroidTimerNotificationStatus({super.key, this.bridge});

  /// A test's; else the app's own.
  final TimerNotificationBridge? bridge;

  @override
  State<AndroidTimerNotificationStatus> createState() =>
      _AndroidTimerNotificationStatusState();
}

class _AndroidTimerNotificationStatusState
    extends State<AndroidTimerNotificationStatus>
    with WidgetsBindingObserver {
  late final TimerNotificationBridge _bridge =
      widget.bridge ?? context.read<Services>().timerNotifications;
  TimerNotificationState? _state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load() async {
    final state = await _bridge.state();
    if (mounted) setState(() => _state = state);
  }

  Future<void> _allow() async {
    if (!await _bridge.requestPermission()) {
      // Refused for good: only the system's page can turn it back on.
      await _bridge.openSettings();
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget line(String text, {String? action, VoidCallback? onPressed}) =>
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: InSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, style: style),
              if (action != null) ...[
                const SizedBox(height: InSpacing.xs),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: onPressed,
                  child: Text(action),
                ),
              ],
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!state.permitted)
          _BlockedNotice(onAllow: () => unawaited(_allow()))
        else ...[
          if (state.promoted == false)
            line(
              context.tr('timer_notification_not_promoted'),
              action: context.tr('open_settings'),
              onPressed: () => unawaited(
                _bridge.openSettings(promotion: true).then((_) => _load()),
              ),
            ),
          if (state.hidden) line(context.tr('timer_notification_hidden')),
        ],
      ],
    );
  }
}

/// Notifications are not allowed: the switch above is on and nothing shows.
/// A warning, not another line of help, with Allow right under its words.
class _BlockedNotice extends StatelessWidget {
  const _BlockedNotice({required this.onAllow});

  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: InSpacing.sm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.warningSoft,
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        child: Padding(
          padding: EdgeInsets.all(InSpacing.md(context)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: tokens.warning,
              ),
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      context.tr('timer_notification_blocked'),
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: tokens.ink),
                    ),
                    const SizedBox(height: InSpacing.sm),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 40),
                      ),
                      onPressed: onAllow,
                      child: Text(context.tr('timer_notification_allow')),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Android's Quick Settings tile "Task timer" (docs/timer-everywhere.md § The
/// Quick Settings tile): Add, which raises Android 13's dialog; Added once it
/// is in the user's tiles; and the steps by hand below Android 13, or once
/// the dialog answered anything but added, never a dead Add button. Read
/// again whenever the app comes back to the front.
class QuickSettingsTileRow extends StatefulWidget {
  const QuickSettingsTileRow({super.key});

  @override
  State<QuickSettingsTileRow> createState() => _QuickSettingsTileRowState();
}

class _QuickSettingsTileRowState extends State<QuickSettingsTileRow>
    with WidgetsBindingObserver {
  late final TimerNotificationBridge _bridge = context
      .read<Services>()
      .timerNotifications;
  TimerTileState? _state;

  /// The system refused to ask: the steps by hand from here on.
  bool _byHand = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load() async {
    final state = await _bridge.tile();
    if (mounted) setState(() => _state = state);
  }

  Future<void> _add() async {
    setState(() => _asking = true);
    final answer = await _bridge.requestAddTile();
    if (!mounted) return;
    setState(() {
      _asking = false;
      // A no, or a system that won't ask: after a few noes Android stops
      // showing the dialog and answers no at once, so Add would go dead.
      if (answer != TimerTileRequest.added) _byHand = true;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null) return const SizedBox.shrink();
    final tokens = context.inTheme;
    final byHand = !state.added && (!state.canRequest || _byHand);
    final Widget? control;
    if (state.added) {
      control = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check, size: 16, color: tokens.paid),
          const SizedBox(width: InSpacing.xs),
          Text(
            context.tr('quick_settings_tile_added'),
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: tokens.ink2),
          ),
        ],
      );
    } else if (byHand) {
      control = null;
    } else {
      control = OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: _asking ? null : () => unawaited(_add()),
        child: Text(context.tr('add')),
      );
    }
    return SettingRow(
      icon: const Icon(Icons.dashboard_customize_outlined),
      title: context.tr('quick_settings_tile'),
      subtitle: byHand
          ? context.tr('quick_settings_tile_manual')
          : context.tr('quick_settings_tile_help'),
      control: control,
      stackWhenNarrow: false,
    );
  }
}
