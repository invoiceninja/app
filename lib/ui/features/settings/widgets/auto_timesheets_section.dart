import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/local_data_copies.dart';
import 'package:admin/ui/features/settings/widgets/notification_permission.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';
import 'package:admin/ui/features/shell/widgets/recording_sidebar_row.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_consent.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/meetings_source.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart'
    show startTrackingNotifications;
import 'package:admin/utils/formatting.dart' show formatTimeOfDay;

final _log = Logger('AutoTimesheetsSection');

/// Whether Device Settings → Time Tracking shows automatic timesheets: a
/// build that ships it, on a Mac.
bool autoTimesheetsSectionShown() =>
    kAutoTimesheetsShipped && autoTimesheetsPlatformSupported;

/// What settings search finds of automatic timesheets.
const kAutoTimesheetsSearchKeys = <String>['automatic_timesheets'];

/// Automatic timesheets in Device Settings → Time Tracking (design 1d off,
/// 4a and 4b on; docs/automatic-timesheets.md § Recording starts only after
/// consent): before consent one row and Set up…; after it, recording on or
/// off with Pause, what it records, the apps never recorded, how long the
/// record is kept, and Delete everything recorded.
class AutoTimesheetsSection extends StatelessWidget {
  const AutoTimesheetsSection({super.key, this.controls});

  /// Given by a test; else `Services.autoTimesheets`, read only where the
  /// section shows.
  final AutoTimesheetsControls? controls;

  @override
  Widget build(BuildContext context) {
    final given = controls;
    if (given == null && !autoTimesheetsSectionShown()) {
      return const SizedBox.shrink();
    }
    final c = given ?? context.read<Services>().autoTimesheets;
    return ListenableBuilder(
      listenable: Listenable.merge([
        c.consent,
        c.tracking,
        c.titles,
        c.excludedApps,
        c.retentionDays,
        c.reminder,
        c.recorder,
      ]),
      builder: (context, _) {
        if (!c.consented) return _OffCard(controls: c);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _RecordingCard(controls: c),
            _ReminderCard(controls: c),
            _SourcesCard(controls: c),
            _NeverRecordedCard(controls: c),
            _RecordingsCard(controls: c),
          ],
        );
      },
    );
  }
}

/// Design 1d: off, and never turned on.
class _OffCard extends StatelessWidget {
  const _OffCard({required this.controls});

  final AutoTimesheetsControls controls;

  @override
  Widget build(BuildContext context) {
    return FormSection(
      title: context.tr('automatic_timesheets'),
      flush: true,
      children: [
        SettingRow(
          icon: const Icon(Icons.timer_outlined),
          title: context.tr('auto_timesheets_draft_row'),
          subtitle: context.tr(recordingKey('auto_timesheets_off_help')),
          stackWhenNarrow: false,
          control: FilledButton(
            key: const Key('auto_timesheets_settings_set_up'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 44),
              // Its edge where the accent is the surface's own colour.
              side: BorderSide(color: context.inTheme.borderStrong),
            ),
            onPressed: () =>
                showAutoTimesheetsConsent(context, controls: controls),
            child: Text(context.tr('auto_timesheets_set_up')),
          ),
        ),
      ],
    );
  }
}

String _time(BuildContext context, DateTime at) {
  final local = at.toLocal();
  final services = context.read<Services?>();
  final companyId = services?.auth.session.value?.currentCompanyId;
  final military =
      companyId != null &&
      (services?.formatterIfReady(companyId)?.settings.enableMilitaryTime ??
          false);
  return formatTimeOfDay(local.hour, local.minute, military: military);
}

/// Recording: on or off, since when or paused until when, and Pause.
class _RecordingCard extends StatelessWidget {
  const _RecordingCard({required this.controls});

  final AutoTimesheetsControls controls;

  @override
  Widget build(BuildContext context) {
    final on = controls.tracking.value;
    final status = controls.recorder.value;
    final String subtitle;
    if (!on) {
      subtitle = context.tr(recordingKey('auto_timesheets_off_help'));
    } else if (status.forReview) {
      subtitle = context.tr('recording_paused_review_help');
    } else if (status.mode == RecordingMode.paused) {
      final until = status.pausedUntil?.toLocal();
      subtitle = until == null || (until.hour == 0 && until.minute == 0)
          ? context.tr('recording_paused_until_tomorrow')
          : context.tr('recording_paused_until', {
              'time': _time(context, until),
            });
    } else if (status.since case final since?) {
      subtitle = context.tr(recordingKey('auto_timesheets_since_help'), {
        'time': _time(context, since),
      });
    } else {
      subtitle = context.tr(recordingKey('auto_timesheets_shown_help'));
    }
    final paused = status.mode == RecordingMode.paused;
    final touch = Env.isTouchPrimary;
    return FormSection(
      title: context.tr('automatic_timesheets'),
      description: context.tr(recordingKey('auto_timesheets_on_help')),
      flush: true,
      children: [
        SettingRow(
          icon: const Icon(Icons.timer_outlined),
          title: context.tr('recording'),
          subtitle: subtitle,
          stackWhenNarrow: false,
          control: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (status.isOn)
                RecordingPauseMenu(
                  recorder: controls.recorder,
                  paused: paused,
                  builder: (open) => OutlinedButton.icon(
                    key: const Key('auto_timesheets_pause'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(64, touch ? InSizes.touchTarget : 40),
                    ),
                    onPressed: open,
                    icon: Icon(
                      paused ? Icons.play_arrow : Icons.pause,
                      size: 16,
                    ),
                    label: Text(context.tr(recordingActionKey(status))),
                  ),
                ),
              const SizedBox(width: 8),
              Semantics(
                label: context.tr('recording'),
                child: Switch(
                  key: const Key('auto_timesheets_switch'),
                  value: on,
                  onChanged: controls.setTracking,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The evening reminder: off until turned on, which is when the system is
/// asked for notifications.
class _ReminderCard extends StatefulWidget {
  const _ReminderCard({required this.controls});

  final AutoTimesheetsControls controls;

  @override
  State<_ReminderCard> createState() => _ReminderCardState();
}

class _ReminderCardState extends State<_ReminderCard> {
  /// Null until known; false once notifications have been refused.
  bool? _permitted;

  /// Back from the system's settings, where they may just have been allowed.
  late final AppLifecycleListener _lifecycle;

  AutoTimesheetsControls get _c => widget.controls;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    if (reviewReminderOf(_c.reminder.value) == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Nothing is started for a user who asked for no reminder.
  Future<void> _check() async {
    if (!mounted || reviewReminderOf(_c.reminder.value) == null) return;
    await startTrackingNotifications(context, _c.notifications);
    final ok = await _c.notifications.permitted();
    if (mounted) setState(() => _permitted = ok);
  }

  Future<void> _turnOn() async {
    final help = context.tr('auto_timesheets_reminder_help');
    await startTrackingNotifications(context, _c.notifications);
    await _c.reminder.set('$kReviewReminderDefault');
    if (!mounted) return;
    var ok = await _c.notifications.permitted();
    if (!mounted) return;
    if (!ok) {
      ok = await askForNotifications(context, _c.notifications, help: help);
    }
    if (mounted) setState(() => _permitted = ok);
  }

  Future<void> _openSettings() async {
    final ok = await openNotificationSettings(_c.notifications);
    if (ok && mounted) setState(() => _permitted = true);
  }

  @override
  Widget build(BuildContext context) {
    final at = reviewReminderOf(_c.reminder.value);
    return FormSection(
      title: context.tr('reminders'),
      flush: true,
      children: withSettingDividers([
        if (at != null && _permitted == false)
          SettingRow(
            icon: Icon(
              Icons.notifications_off_outlined,
              color: context.inTheme.warning,
            ),
            title: context.tr('reminders_notifications_off'),
            control: OutlinedButton(
              key: const Key('auto_timesheets_reminder_settings'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: _openSettings,
              child: Text(context.tr('open_settings')),
            ),
          ),
        SettingRow.toggle(
          icon: const Icon(Icons.notifications_none),
          title: context.tr('auto_timesheets_reminder'),
          subtitle: context.tr('auto_timesheets_reminder_help'),
          value: at != null,
          onChanged: (on) => on ? _turnOn() : _c.reminder.set(''),
        ),
        if (at != null)
          SettingRow(
            icon: const Icon(Icons.schedule),
            title: context.tr('remind_at'),
            control: SizedBox(
              width: 130,
              child: InTimeField(
                value: TimeOfDay(hour: at ~/ 60, minute: at % 60),
                onChanged: (t) {
                  if (t != null) _c.reminder.set('${t.hour * 60 + t.minute}');
                },
              ),
            ),
          ),
      ]),
    );
  }
}

/// What it records: the app in front and time away always, window titles
/// when the user wants them and macOS allows them.
class _SourcesCard extends StatefulWidget {
  const _SourcesCard({required this.controls});

  final AutoTimesheetsControls controls;

  @override
  State<_SourcesCard> createState() => _SourcesCardState();
}

class _SourcesCardState extends State<_SourcesCard> {
  bool? _readable;

  /// Back from System Settings, where titles may just have been allowed.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    _check();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final readable = await widget.controls.titlesReadable();
    if (mounted) setState(() => _readable = readable);
  }

  Future<void> _ask() async {
    await widget.controls.askForTitles();
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controls;
    final wanted = c.titles.value;
    final blocked = wanted && _readable == false;
    return FormSection(
      title: context.tr('auto_timesheets_what_it_records'),
      flush: true,
      children:
          withSettingDividers([
            SettingRow(
              icon: const Icon(Icons.web_asset),
              title: context.tr('auto_timesheets_apps_in_front'),
              subtitle: context.tr('auto_timesheets_apps_in_front_help'),
            ),
            SettingRow(
              icon: const Icon(Icons.notes),
              title: context.tr('auto_timesheets_window_titles'),
              subtitle: context.tr(
                !wanted
                    ? 'auto_timesheets_titles_off_help'
                    : blocked
                    ? 'auto_timesheets_titles_blocked_help'
                    : _readable == true
                    ? recordingKey('auto_timesheets_titles_on_help')
                    : recordingKey('auto_timesheets_window_titles_help'),
              ),
              stackWhenNarrow: false,
              control: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (blocked) ...[
                    OutlinedButton(
                      key: const Key('auto_timesheets_settings_ask_titles'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 40),
                      ),
                      onPressed: _ask,
                      child: Text(
                        context.tr('auto_timesheets_open_system_settings'),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Semantics(
                    label: context.tr('auto_timesheets_window_titles'),
                    child: Switch(
                      key: const Key('auto_timesheets_titles_switch'),
                      value: wanted,
                      onChanged: c.setTitles,
                    ),
                  ),
                ],
              ),
            ),
            SettingRow(
              icon: const Icon(Icons.hourglass_empty),
              title: context.tr('auto_timesheets_time_away'),
              subtitle: context.tr(
                recordingKey('auto_timesheets_note_away_help'),
              ),
            ),
          ])..add(
            MeetingsSource(
              builder: (context, control) => Column(
                children: [
                  const SettingRowDivider(),
                  SettingRow(
                    icon: const Icon(Icons.event_outlined),
                    title: context.tr('auto_timesheets_note_meetings'),
                    subtitle: context.tr('auto_timesheets_note_meetings_help'),
                    stackWhenNarrow: false,
                    control: control,
                  ),
                ],
              ),
            ),
          ),
    );
  }
}

/// Never recorded: the excluded apps, Add app…, and what is always skipped.
class _NeverRecordedCard extends StatelessWidget {
  const _NeverRecordedCard({required this.controls});

  final AutoTimesheetsControls controls;

  Future<void> _add(BuildContext context) async {
    final options = await controls.appsToExclude();
    if (!context.mounted) return;
    final app = await showDialog<ExcludedApp>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => _AddAppDialog(options: options),
    );
    if (app != null) await controls.exclude(app);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final apps = controls.excluded;
    return FormSection(
      title: context.tr('auto_timesheets_never_recorded'),
      description: context.tr('auto_timesheets_never_recorded_help'),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final app in apps)
              InputChip(
                key: ValueKey('excluded_${app.id}'),
                label: Text(app.name),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                deleteButtonTooltipMessage: context.tr('remove'),
                onDeleted: () => controls.include(app),
              ),
            TextButton.icon(
              key: const Key('auto_timesheets_add_app'),
              style: TextButton.styleFrom(
                minimumSize: Size(
                  64,
                  Env.isTouchPrimary ? InSizes.touchTarget : 36,
                ),
                foregroundColor: t.accentInk,
              ),
              onPressed: () => _add(context),
              icon: const Icon(Icons.add, size: 18),
              label: Text(context.tr('auto_timesheets_add_app')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          context.tr('auto_timesheets_always_skipped'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: t.ink2),
        ),
      ],
    );
  }
}

/// Add app…: the apps recorded so far and those open now (and the password
/// managers taken off the list), searchable.
class _AddAppDialog extends StatefulWidget {
  const _AddAppDialog({required this.options});

  final List<ExcludedApp> options;

  @override
  State<_AddAppDialog> createState() => _AddAppDialogState();
}

class _AddAppDialogState extends State<_AddAppDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final a in widget.options)
        if (q.isEmpty ||
            a.name.toLowerCase().contains(q) ||
            a.id.toLowerCase().contains(q))
          a,
    ];
    return AlertDialog(
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Text(context.tr('auto_timesheets_add_app_title')),
      ),
      content: SizedBox(
        width: 420,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('auto_timesheets_add_app_note'),
              style: TextStyle(color: t.ink2),
            ),
            const SizedBox(height: 12),
            LabeledField(
              label: context.tr('search'),
              child: TextField(
                autofocus: true,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: context.tr('search'),
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {
                  if (shown.length == 1) {
                    Navigator.of(context).pop(shown.single);
                  }
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: shown.isEmpty
                  ? Center(
                      child: Text(
                        context.tr(
                          q.isEmpty ? 'auto_timesheets_no_apps' : 'no_results',
                        ),
                        style: TextStyle(color: t.ink3),
                      ),
                    )
                  : ListView.builder(
                      addAutomaticKeepAlives: false,
                      itemCount: shown.length,
                      itemBuilder: (context, i) => ListTile(
                        title: Text(shown[i].name),
                        subtitle: Text(
                          shown[i].id,
                          style: TextStyle(color: t.ink3),
                        ),
                        onTap: () => Navigator.of(context).pop(shown[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
      ],
    );
  }
}

/// Your recordings: how long the record is kept, and Delete everything
/// recorded (through `LocalDataDisposer`, after the app's confirm dialog,
/// Cancel focused), which says when it is done, that it failed, or that an
/// old copy of the database is still here and where to delete it.
class _RecordingsCard extends StatelessWidget {
  const _RecordingsCard({required this.controls});

  final AutoTimesheetsControls controls;

  Future<void> _delete(BuildContext context) async {
    // Taken before the waits: the page may be gone by the end of them, and a
    // delete the user confirmed runs, and says how it went, all the same.
    final toasts = Notify.capture(context);
    final router = GoRouter.maybeOf(context);
    final guard = context.read<Services?>()?.unsavedChangesGuard;
    final done = context.tr('deleted');
    final failed = context.tr('an_error_occurred');
    final copyLeft = context.tr('auto_timesheets_old_copy_left');
    final view = context.tr('view');
    final ok = await showConfirmActionDialog(
      context,
      title: context.tr('auto_timesheets_delete_everything'),
      message: context.tr(recordingKey('auto_timesheets_delete_confirm')),
      destructive: true,
      confirmLabel: context.tr('delete'),
    );
    if (!ok) return;
    try {
      await controls.deleteEverything();
    } catch (e) {
      // The type alone: nothing recorded reaches a log.
      _log.warning('Delete everything recorded failed: ${e.runtimeType}');
      toasts?.error(failed);
      return;
    }
    if (!await controls.oldCopyKept()) {
      toasts?.success(done);
      return;
    }
    // It stays until dismissed: what is still here must not scroll past.
    toasts?.show(
      variant: NotifyVariant.info,
      message: done,
      detail: copyLeft,
      untilDismissed: true,
      action: router == null
          ? null
          : NotifyAction(view, () => unawaited(_showCopies(router, guard))),
    );
  }

  /// The toast outlives this page, so its View may be pressed over a settings
  /// form with edits in it, which a bare `go` would drop.
  static Future<void> _showCopies(
    GoRouter router,
    UnsavedChangesGuard? guard,
  ) async {
    final context = router.routerDelegate.navigatorKey.currentContext;
    if (guard != null && context != null) {
      if (!await guard.confirmIfDirty(context)) return;
    }
    router.go(kLocalDataCopiesRoute);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return FormSection(
      title: context.tr('auto_timesheets_your_recordings'),
      flush: true,
      children: withSettingDividers([
        SettingRow(
          icon: const Icon(Icons.hourglass_empty),
          title: context.tr('auto_timesheets_keep'),
          subtitle: [
            context.tr('auto_timesheets_keep_help'),
            if (controls.severalCompanies?.call() ?? false)
              context.tr('auto_timesheets_keep_companies'),
          ].join(' '),
          control: InSegmented<int>(
            key: const Key('auto_timesheets_retention'),
            segments: [
              for (final d in kActivityRetentionChoices)
                InSegment(
                  value: d,
                  label: context.tr('count_days', {'count': '$d'}),
                ),
            ],
            selected: controls.retention,
            onChanged: controls.setRetention,
          ),
        ),
        SettingRow(
          icon: const Icon(Icons.delete_outline),
          title: context.tr('auto_timesheets_delete_everything'),
          subtitle: context.tr(
            recordingKey('auto_timesheets_delete_everything_help'),
          ),
          stackWhenNarrow: false,
          control: OutlinedButton(
            key: const Key('auto_timesheets_delete'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(64, 40),
              foregroundColor: t.overdue,
              side: BorderSide(color: t.overdue),
            ),
            onPressed: () => _delete(context),
            child: Text(context.tr('auto_timesheets_delete_button')),
          ),
        ),
      ]),
    );
  }
}
