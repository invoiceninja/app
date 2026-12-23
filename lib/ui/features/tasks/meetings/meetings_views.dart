import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/device_meetings_prefs.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/timeline_lane.dart'
    show LaneBlock, laneMinuteOf;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/document_capture.dart'
    show openAppSettingsPage;
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/log_meeting_form.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_text.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/calendar_connect_menu.dart'
    show CalendarConnectMenu;
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show LaneSuggestion, laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// The meeting screens of the Tasks views (docs/device-meetings.md): the
/// teaser, the refused line and the Meetings to log card, the explanation
/// before the system prompt, and the Calendars sheet.

/// Builds the model for [companyId]'s Tasks screen, or null where this
/// platform has no device calendar (Windows, Linux, web): then nothing
/// shows and nothing is read.
DeviceMeetingsModel? buildDeviceMeetingsModel(Services services) {
  final source = services.deviceCalendar;
  if (!source.isAvailable) return null;
  return DeviceMeetingsModel(
    source: source,
    prefs: services.deviceMeetingsPref,
    record: services.deviceMeetingsRecordPref,
    serverCalendar: services.calendarConnection.connectionState,
    resolveTaskId: services.tasks.resolveId,
    loadServerStatus: () => loadServerCalendarStatus(services),
    lookUpTasks: (companyId, ids) =>
        services.tasks.getByIds(companyId: companyId, ids: ids),
    // The days shown and a day either side, never the month before.
    watchOwnTasks: ({required companyId, required since, required userId}) =>
        services.tasks.watchWorkedSince(
          companyId: companyId,
          since: since,
          userId: userId,
          enteredAhead: kMeetingsCoverageMargin,
        ),
  );
}

/// How far before the days shown the own tasks whose time covers a meeting
/// are watched from (their last change; a task holds time only from when it
/// was entered).
const kMeetingsCoverageMargin = Duration(days: 1);

/// Reads whether a server calendar is connected, as the Calendar screen's
/// connect menu does (`CalendarConnectMenu.isAvailable`): hosted and not the
/// demo, else none can be, and nothing is asked. A failed read leaves it
/// unknown (the last answer kept with the account stands in, else nothing
/// shows) and is asked again on the next resume.
Future<void> loadServerCalendarStatus(Services services) async {
  final repo = services.calendarConnection;
  if (!CalendarConnectMenu.isAvailable(services)) {
    repo.connectionState.value ??= const CalendarConnection(connected: false);
    return;
  }
  try {
    // One request for every model, and none within minutes of the last.
    await repo.statusIfStale();
  } catch (_) {
    // Unknown, not "none": a guess of none would pick its calendars.
  }
}

/// "Open Settings" (iOS), "Open System Settings" (macOS), "Open settings"
/// (Android): where calendar access is switched back on.
String openCalendarSettingsLabel(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.iOS => context.tr('meetings_open_settings_ios'),
      TargetPlatform.macOS => context.tr('meetings_open_system_settings'),
      _ => context.tr('open_settings'),
    };

/// Opens where calendar access is changed: the app's page on iOS and
/// Android, Privacy & Security → Calendars on the Mac.
Future<void> openCalendarSettings() async {
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    try {
      await launchUrl(
        Uri.parse(
          'x-apple.systempreferences:'
          'com.apple.preference.security?Privacy_Calendars',
        ),
      );
    } catch (_) {
      // Nowhere better to send them: the line says what is off.
    }
    return;
  }
  await openAppSettingsPage();
}

/// The Day view's meetings: the teaser, the refused line, or the card, as
/// [model]'s phase says. Nothing on a platform without a device calendar.
class MeetingsSection extends StatelessWidget {
  const MeetingsSection({
    super.key,
    required this.model,
    required this.companyId,
    required this.suggestions,
    required this.rows,
    required this.tasks,
    required this.military,
    this.touch = true,
  });

  final DeviceMeetingsModel model;
  final String companyId;
  final List<MeetingSuggestion> suggestions;

  /// The user's own entries of the day with their tasks, for a covered
  /// meeting's "Logged to …".
  final List<({Task task, TimeEntry entry})> rows;

  /// The company's tasks, for a logged meeting's task name.
  final List<Task> tasks;
  final bool military;

  /// "one tap" on touch, "one click" with a pointer.
  final bool touch;

  @override
  Widget build(BuildContext context) {
    switch (model.phase) {
      case MeetingsPhase.none:
        return const SizedBox.shrink();
      case MeetingsPhase.teaser:
        return MeetingsTeaser(model: model, touch: touch);
      case MeetingsPhase.denied:
        return MeetingsDeniedLine(model: model);
      case MeetingsPhase.meetings:
        if (suggestions.isEmpty) return const SizedBox.shrink();
        return MeetingsCard(
          model: model,
          companyId: companyId,
          suggestions: suggestions,
          rows: rows,
          tasks: tasks,
          military: military,
        );
    }
  }
}

/// A rounded card on the surface, as the list's own.
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r3),
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// "See meetings to log" with Show meetings and a corner ×, which hides it
/// for good (Device Settings brings it back). Nothing is asked before Show
/// meetings.
class MeetingsTeaser extends StatelessWidget {
  const MeetingsTeaser({super.key, required this.model, this.touch = true});

  final DeviceMeetingsModel model;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final device = meetingsDevice(context);
    return _Card(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
              child: Icon(Icons.event, color: tokens.accentInk),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    headingLevel: 2,
                    child: Text(
                      context.tr('meetings_see_title'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.tr(
                      touch
                          ? 'meetings_see_body_touch'
                          : 'meetings_see_body_click',
                      {'device': device},
                    ),
                    style: TextStyle(fontSize: 13, color: tokens.ink2),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 44),
                    ),
                    onPressed: () => showMeetingsExplanation(context, model),
                    child: Text(context.tr('meetings_show')),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: context.tr('dismiss'),
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(Icons.close, size: 20, color: tokens.ink2),
              onPressed: () => unawaited(model.dismissTeaser()),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Calendar access is off", with the button to the system's settings and
/// ×. The app never asks again.
class MeetingsDeniedLine extends StatelessWidget {
  const MeetingsDeniedLine({super.key, required this.model});

  final DeviceMeetingsModel model;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return _Card(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
        child: Row(
          children: [
            Icon(Icons.event_busy, size: 20, color: tokens.ink2),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                context.tr('meetings_access_off'),
                style: TextStyle(fontSize: 13, color: tokens.ink2),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
              onPressed: () => unawaited(openCalendarSettings()),
              child: Text(openCalendarSettingsLabel(context)),
            ),
            IconButton(
              tooltip: context.tr('dismiss'),
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(Icons.close, size: 20, color: tokens.ink2),
              onPressed: () => unawaited(model.dismissDenied()),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Meetings to log · 2": each meeting with Log and Hide, a logged or
/// covered one as a compact ticked row.
class MeetingsCard extends StatelessWidget {
  const MeetingsCard({
    super.key,
    required this.model,
    required this.companyId,
    required this.suggestions,
    required this.rows,
    required this.tasks,
    required this.military,
  });

  final DeviceMeetingsModel model;
  final String companyId;
  final List<MeetingSuggestion> suggestions;
  final List<({Task task, TimeEntry entry})> rows;
  final List<Task> tasks;
  final bool military;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final toLog = suggestions
        .where(
          (s) => s.state == MeetingState.toLog || s.state == MeetingState.maybe,
        )
        .length;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
            child: Row(
              children: [
                Icon(Icons.event, color: tokens.accentInk),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        headingLevel: 2,
                        child: Text(
                          '${context.tr('meetings_to_log')} · $toLog',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        context.tr('meetings_from_calendar', {
                          'device': meetingsDevice(context),
                        }),
                        style: TextStyle(fontSize: 13, color: tokens.ink2),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    foregroundColor: tokens.accentInk,
                  ),
                  onPressed: () => showCalendarsSheet(context, model),
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text(context.tr('meetings_calendars')),
                ),
              ],
            ),
          ),
          for (final s in suggestions) ...[
            Divider(height: 1, color: tokens.border),
            MeetingRow(
              key: ValueKey(s.event.logKey),
              model: model,
              companyId: companyId,
              suggestion: s,
              rows: rows,
              tasks: tasks,
              military: military,
            ),
          ],
        ],
      ),
    );
  }
}

/// The task a logged or covered meeting went to, and how long, for "Logged
/// to Weekly sync · 25m".
({String name, int minutes})? meetingLoggedTo(
  MeetingSuggestion s,
  List<({Task task, TimeEntry entry})> rows,
  Iterable<Task> tasks,
) {
  if (s.state == MeetingState.logged) {
    final id = s.loggedTo;
    Task? task;
    for (final t in tasks) {
      if (t.id == id) task = t;
    }
    final minutes = meetingMinutes(s.event);
    return task == null
        ? null
        : (name: taskPrimaryLabel(task, max: 40), minutes: minutes);
  }
  if (s.state == MeetingState.covered) {
    final c = coveringTask(s.event, rows, now: DateTime.now());
    if (c == null) return null;
    return (
      name: taskPrimaryLabel(c.task, max: 40),
      // Rounded as a logged meeting's minutes are.
      minutes: (c.overlap.inSeconds / 60).round(),
    );
  }
  return null;
}

/// One meeting in the card: Log (44 px) and Hide (×), or a ticked "Logged
/// to …" line. One screen-reader button with Log and Hide as actions.
class MeetingRow extends StatelessWidget {
  const MeetingRow({
    super.key,
    required this.model,
    required this.companyId,
    required this.suggestion,
    required this.rows,
    required this.tasks,
    required this.military,
  });

  final DeviceMeetingsModel model;
  final String companyId;
  final MeetingSuggestion suggestion;
  final List<({Task task, TimeEntry entry})> rows;
  final List<Task> tasks;
  final bool military;

  void _log(BuildContext context) => unawaited(
    showLogMeetingForm(
      context,
      companyId: companyId,
      event: suggestion.event,
      meetings: model,
      military: military,
    ),
  );

  void _hide(BuildContext context) =>
      unawaited(hideMeeting(context, model, suggestion.event));

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final touch = Env.isTouchPrimary;
    final s = suggestion;
    final e = s.event;
    final who = meetingWho(context, e);
    final done =
        s.state == MeetingState.logged || s.state == MeetingState.covered;
    final logged = done ? meetingLoggedTo(s, rows, tasks) : null;
    final muted = s.state == MeetingState.maybe;
    final titleStyle = TextStyle(
      fontSize: 15,
      fontWeight: done ? FontWeight.w400 : FontWeight.w600,
      color: muted ? tokens.ink2 : tokens.ink,
    );
    final small = TextStyle(fontSize: 13, color: tokens.ink2);
    if (done) {
      final s0 = e.start.toLocal();
      return Semantics(
        container: true,
        label: meetingSemantics(
          context,
          s,
          military: military,
          loggedTo: logged?.name,
        ),
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: e.title, style: titleStyle),
                      TextSpan(text: ' · ', style: small),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.baseline,
                        baseline: TextBaseline.alphabetic,
                        child: LtrText(
                          formatTimeOfDay(
                            s0.hour,
                            s0.minute,
                            military: military,
                          ),
                          style: small,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(
                      Icons.event_available,
                      size: 16,
                      color: tokens.paidInk,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        logged == null
                            ? context.tr('meetings_logged')
                            : context.tr('meetings_logged_to', {
                                'task': logged.name,
                                'duration': laneDurationLabel(logged.minutes),
                              }),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: tokens.paidInk,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: meetingSemantics(context, s, military: military),
      onTap: () => _log(context),
      customSemanticsActions: {
        CustomSemanticsAction(label: context.tr('meetings_log_action')): () =>
            _log(context),
        CustomSemanticsAction(label: context.tr('hide')): () => _hide(context),
      },
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // MAYBE runs inline after the title, wrapped or not.
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: e.title, style: titleStyle),
                          if (muted) ...[
                            const TextSpan(text: '  '),
                            const WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: MeetingMaybeChip(),
                            ),
                          ],
                        ],
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    LtrText(meetingRange(e, military: military), style: small),
                    if (who.isNotEmpty) Text(who, style: small),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(64, touch ? InSizes.touchTarget : 36),
                ),
                onPressed: () => _log(context),
                child: Text(context.tr('meetings_log_action')),
              ),
              IconButton(
                tooltip: context.tr('hide'),
                constraints: BoxConstraints.tightFor(
                  width: touch ? InSizes.touchTarget : 36,
                  height: touch ? InSizes.touchTarget : 36,
                ),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(Icons.close, size: 20, color: tokens.ink2),
                onPressed: () => _hide(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// MAYBE, in the shipped BOOKED chip's style (caps, 10 px, letter-spaced).
class MeetingMaybeChip extends StatelessWidget {
  const MeetingMaybeChip({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: tokens.ink3),
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Text(
        context.tr('meetings_maybe').toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: tokens.ink2,
        ),
      ),
    );
  }
}

/// What the app says before the system prompt: a sheet on a phone, a dialog
/// on a wide window, with Continue (and Not now on Android). Continue leads
/// straight to the system prompt; a grant opens Choose calendars once.
Future<void> showMeetingsExplanation(
  BuildContext context,
  DeviceMeetingsModel model,
) async {
  final android = Theme.of(context).platform == TargetPlatform.android;
  final narrow = MediaQuery.sizeOf(context).width < 600;
  bool? go;
  if (narrow) {
    go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => _Explanation(android: android, sheet: true),
    );
  } else {
    go = await showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: _Explanation(android: android, sheet: false),
        ),
      ),
    );
  }
  if (go != true || !context.mounted) return;
  final access = await model.requestAccess();
  if (!context.mounted) return;
  if (access == DeviceCalendarAccess.granted && model.justGranted) {
    model.justGranted = false;
    await showCalendarsSheet(context, model, granted: true);
  }
}

class _Explanation extends StatelessWidget {
  const _Explanation({required this.android, required this.sheet});

  final bool android;
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final device = meetingsDevice(context);
    final next = switch (Theme.of(context).platform) {
      TargetPlatform.iOS => 'meetings_explain_next_ios',
      TargetPlatform.macOS => 'meetings_explain_next_mac',
      _ => 'meetings_explain_next_android',
    };
    Widget point(IconData icon, String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: tokens.ink2),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(body, style: TextStyle(fontSize: 13, color: tokens.ink2)),
              ],
            ),
          ),
        ],
      ),
    );
    return SingleChildScrollView(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
              child: Icon(Icons.event, color: tokens.accentInk),
            ),
          ),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            headingLevel: 1,
            child: Text(
              context.tr('meetings_explain_title'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: 16),
          point(
            Icons.event,
            context.tr('meetings_explain_reads_title', {'device': device}),
            context.tr('meetings_explain_reads_body'),
          ),
          point(
            Icons.people_outline,
            context.tr('meetings_explain_client_title'),
            context.tr('meetings_explain_client_body', {'device': device}),
          ),
          point(
            Icons.lock_outline,
            context.tr('meetings_explain_stay_title', {'device': device}),
            context.tr('meetings_explain_stay_body'),
          ),
          point(
            Icons.tune,
            context.tr('meetings_explain_choose_title'),
            context.tr('meetings_explain_choose_body'),
          ),
          Text(
            context.tr(next),
            style: TextStyle(fontSize: 13, color: tokens.ink2),
          ),
          const SizedBox(height: 16),
          if (sheet && !android)
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.tr('continue')),
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (android) ...[
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 40),
                    ),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(context.tr('not_now')),
                  ),
                  SizedBox(width: InSpacing.md(context)),
                ],
                PrimaryDialogAction(
                  label: context.tr('continue'),
                  onPressed: () => Navigator.of(context).pop(true),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The calendars that suggest meetings, as switches; with [granted], right
/// after access was given ("Choose calendars", ending in Show meetings).
Future<void> showCalendarsSheet(
  BuildContext context,
  DeviceMeetingsModel model, {
  bool granted = false,
}) {
  final narrow = MediaQuery.sizeOf(context).width < 600;
  final body = _CalendarsSheet(model: model, granted: granted, dialog: !narrow);
  if (narrow) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => body,
    );
  }
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: body,
      ),
    ),
  );
}

/// Where a calendar comes from, for its line in the picker.
String calendarSource(BuildContext context, DeviceCalendar c) =>
    switch (c.kind) {
      DeviceCalendarKind.shared => context.tr('meetings_shared_with_you'),
      DeviceCalendarKind.subscribed ||
      DeviceCalendarKind.holidays => context.tr('meetings_subscribed'),
      DeviceCalendarKind.birthdays => context.tr('meetings_from_contacts'),
      _ => c.account,
    };

class _CalendarsSheet extends StatelessWidget {
  const _CalendarsSheet({
    required this.model,
    required this.granted,
    this.dialog = false,
  });

  final DeviceMeetingsModel model;
  final bool granted;

  /// A dialog on a wide window: its Done is the dialog primary, at the end.
  final bool dialog;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final device = meetingsDevice(context);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final on = model.calendarsOn;
        final hidden = model.meetingsRecord.hidden.length;
        return SingleChildScrollView(
          padding: EdgeInsets.all(InSpacing.lg(context)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                headingLevel: 1,
                child: Text(
                  context.tr(
                    granted
                        ? 'meetings_choose_calendars'
                        : 'meetings_calendars',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                granted
                    ? context.tr('meetings_granted_intro')
                    : context.tr('meetings_calendars_intro', {
                        'device': device,
                      }),
                style: TextStyle(fontSize: 13, color: tokens.ink2),
              ),
              const SizedBox(height: 8),
              for (final c in model.calendars)
                SwitchListTile(
                  key: ValueKey('calendar_${c.id}'),
                  contentPadding: EdgeInsets.zero,
                  value: on.contains(c.id),
                  onChanged: (v) => unawaited(model.setCalendarOn(c.id, v)),
                  secondary: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: c.color == null ? tokens.ink3 : Color(c.color!),
                      borderRadius: BorderRadius.circular(InRadii.r1),
                    ),
                  ),
                  title: Text(c.name),
                  subtitle: calendarSource(context, c).isEmpty
                      ? null
                      : Text(
                          calendarSource(context, c),
                          style: TextStyle(fontSize: 12, color: tokens.ink2),
                        ),
                ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.surfaceAlt,
                  border: Border.all(color: tokens.border),
                  borderRadius: BorderRadius.circular(InRadii.r2),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, size: 20, color: tokens.ink2),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        context.tr('meetings_calendars_info'),
                        style: TextStyle(fontSize: 13, color: tokens.ink2),
                      ),
                    ),
                  ],
                ),
              ),
              if (hidden > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 4, 0),
                  decoration: BoxDecoration(
                    border: Border.all(color: tokens.border),
                    borderRadius: BorderRadius.circular(InRadii.r2),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.visibility_off_outlined,
                        size: 20,
                        color: tokens.ink2,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.tr('meetings_hidden_count', {
                            'count': '$hidden',
                          }),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                        ),
                        onPressed: () => unawaited(model.unhideAll()),
                        child: Text(context.tr('meetings_show_hidden')),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (dialog)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: PrimaryDialogAction(
                    label: context.tr(granted ? 'meetings_show' : 'done'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                )
              else
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(64, 44),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(context.tr(granted ? 'meetings_show' : 'done')),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The timeline [lane] with the teaser or the refused line beside it (from
/// [besideFrom] px wide) or above it. One tree shape whatever shows, as the
/// Time check panel keeps: the lane is never remounted, so its scroll, its
/// selection and a drag in progress survive the line coming or going.
class MeetingsLaneFrame extends StatelessWidget {
  const MeetingsLaneFrame({
    super.key,
    required this.model,
    required this.lane,
    this.teaser = true,
    this.besideFrom = double.infinity,
  });

  /// Null where the platform has no device calendar.
  final DeviceMeetingsModel? model;
  final Widget lane;

  /// False while another offer beside the lane asks for the calendar too.
  final bool teaser;
  final double besideFrom;

  @override
  Widget build(BuildContext context) {
    final m = model;
    Widget layout(Widget? side) => LayoutBuilder(
      builder: (context, c) {
        final beside = c.maxWidth >= besideFrom;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (side != null && !beside)
              Padding(padding: const EdgeInsets.all(12), child: side),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: lane),
                  if (side != null && beside)
                    SizedBox(
                      width: 300,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: side,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
    if (m == null) return layout(null);
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) => layout(switch (m.phase) {
        MeetingsPhase.teaser when teaser => MeetingsTeaser(
          model: m,
          touch: Env.isTouchPrimary,
        ),
        MeetingsPhase.denied => MeetingsDeniedLine(model: m),
        _ => null,
      }),
    );
  }
}

/// [s] as the lane draws it, on the day it starts, with Log opening the
/// popover beside it and Hide hiding it with Undo.
LaneSuggestion laneSuggestionFor(
  BuildContext context,
  DeviceMeetingsModel meetings,
  MeetingSuggestion s, {
  required String companyId,
  required bool military,
}) {
  final e = s.event;
  final l = e.start.toLocal();
  final day = Date(l.year, l.month, l.day);
  return LaneSuggestion(
    key: e.logKey,
    day: day,
    startMinute: laneMinuteOf(e.start, day),
    endMinute: laneMinuteOf(e.end, day),
    title: e.title,
    range: meetingRange(e, military: military),
    who: meetingWho(context, e),
    semantics: meetingSemantics(context, s, military: military),
    logLabel: context.tr('timeline_log_duration', {
      'duration': laneDurationLabel(meetingMinutes(e)),
    }),
    maybe: s.state == MeetingState.maybe,
    onLog: (anchor) => unawaited(
      showLogMeetingForm(
        context,
        companyId: companyId,
        event: e,
        meetings: meetings,
        military: military,
        anchor: anchor,
      ),
    ),
    onHide: () => unawaited(hideMeeting(context, meetings, e)),
  );
}

/// The logged meeting [b]'s entry matches, by title, for the lane's
/// "Meeting logged".
String? meetingMatchFor(LaneBlock b, List<MeetingSuggestion> suggestions) {
  for (final s in suggestions) {
    if (entryMatchesMeeting(b.entry, s)) return s.event.title;
  }
  return null;
}
