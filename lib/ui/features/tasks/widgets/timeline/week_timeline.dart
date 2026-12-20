import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shortcut_hint_controller.dart';
import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/timeline_lane.dart' show LaneBlock;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/fab_clearance.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/shortcut_hint_scope.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart';
import 'package:admin/ui/features/tasks/view_models/calendar_connection_view_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_calendar_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/calendar_event_chip.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/convert_event_to_task_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/new_entry_form.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart'
    show TimeCheckDayMark;
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';
import 'package:admin/utils/formatting.dart';

/// The Calendar's Week: seven days on the timeline lane, two blocks side by
/// side before "+N", each day headed by its date, its time worked, and an
/// all-day strip of what is due and the connected calendar's events
/// (docs/timeline-lane.md).
class WeekTimeline extends StatelessWidget {
  const WeekTimeline({
    super.key,
    required this.companyId,
    required this.edits,
    required this.mayLog,
    required this.mayCreate,
    this.formatter,
    this.checkCounts,
    this.meetings,
  });

  /// Meetings from the device's calendar, drawn in each day's column
  /// (docs/device-meetings.md); null where the platform has none.
  final DeviceMeetingsModel? meetings;

  /// How many Time check issues each day holds; null shows no marks.
  final Map<Date, int>? checkCounts;

  /// Whether the screen shows its `+` (create_task).
  final bool mayCreate;

  final String companyId;
  final TimelineEdits edits;
  final bool mayLog;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskCalendarViewModel>();
    final calVm = context.watch<CalendarConnectionViewModel>();
    final services = context.read<Services>();
    final military = formatter?.settings.enableMilitaryTime ?? false;
    final load = vm.weekLoad();
    final tasks = vm.laneTasks;
    final events = calVm.isConnected && !calVm.hideEvents
        ? calVm.eventsByDay
        : const <String, List<CalendarEvent>>{};
    bool canEdit(Task t) =>
        !t.isDeleted && TaskActions.canEditTask(services.auth.session.value, t);
    final meetings = this.meetings;
    if (meetings == null) {
      return _lane(context, vm, calVm, load, tasks, events, canEdit, military);
    }
    return MeetingsLaneFrame(
      model: meetings,
      lane: _meetingsLane(
        context,
        meetings,
        vm,
        calVm,
        load,
        tasks,
        events,
        canEdit,
        military,
        services.auth.session.value?.userId ?? '',
      ),
    );
  }

  /// [_lane] with the week's meetings from the device's calendar.
  Widget _meetingsLane(
    BuildContext context,
    DeviceMeetingsModel meetings,
    TaskCalendarViewModel vm,
    CalendarConnectionViewModel calVm,
    Map<Date, Duration> load,
    List<Task> tasks,
    Map<String, List<CalendarEvent>> events,
    bool Function(Task) canEdit,
    bool military,
    String userId,
  ) {
    return ListenableBuilder(
      listenable: meetings,
      builder: (context, _) {
        // The company's tasks, unfiltered: a filter never un-logs one.
        final suggestions = meetings.suggestions(
          tasks: vm.allTasks,
          userId: userId,
          companyId: companyId,
        );
        final logged = [
          for (final s in suggestions)
            if (s.state == MeetingState.logged ||
                s.state == MeetingState.covered)
              s,
        ];
        return _lane(
          context,
          vm,
          calVm,
          load,
          tasks,
          events,
          canEdit,
          military,
          suggestions: [
            for (final s in suggestions)
              if (s.state == MeetingState.toLog ||
                  s.state == MeetingState.maybe)
                laneSuggestionFor(
                  context,
                  meetings,
                  s,
                  companyId: companyId,
                  military: military,
                ),
          ],
          meetingMatch: logged.isEmpty
              ? null
              : (b) => meetingMatchFor(b, logged),
        );
      },
    );
  }

  Widget _lane(
    BuildContext context,
    TaskCalendarViewModel vm,
    CalendarConnectionViewModel calVm,
    Map<Date, Duration> load,
    List<Task> tasks,
    Map<String, List<CalendarEvent>> events,
    bool Function(Task) canEdit,
    bool military, {
    List<LaneSuggestion> suggestions = const [],
    String? Function(LaneBlock)? meetingMatch,
  }) {
    return ShortcutHintScope(
      hints: [
        ShortcutHint(keys: [platformModifierLabel(), 'Z'], labelKey: 'undo'),
      ],
      child: TimelineLane(
        days: vm.weekDays,
        tasks: tasks,
        canEdit: canEdit,
        military: military,
        maxColumns: 2,
        bottomClearance: mayCreate ? fabScrollClearance(context) : 0,
        dayHeader: (day) => _DayHeading(
          day: day,
          checkCount: checkCounts?[day] ?? 0,
          worked: load[day] ?? Duration.zero,
          due: [
            for (final t in tasks)
              if (t.dueDate == day) t,
          ],
          events: events[day.toIso()] ?? const [],
          formatter: formatter,
          onConvert: (event) => showConvertEventSheet(
            context: context,
            event: event,
            companyId: companyId,
            calendarVm: calVm,
            formatter: formatter,
          ),
        ),
        onCommit: (block, edit, change) =>
            edits.commit(context, block, edit, change),
        onOpen: (task) => context.go('/tasks/${task.id}/edit'),
        onUndo: () => unawaited(edits.undoLast(context)),
        suggestions: suggestions,
        meetingMatch: meetingMatch,
        onCreate: !mayLog
            ? null
            : (day, start, stop, anchor) => showNewEntryForm(
                context,
                companyId: companyId,
                day: day,
                startMinute: start,
                stopMinute: stop,
                anchor: anchor,
                edits: edits,
                military: military,
              ),
      ),
    );
  }
}

class _DayHeading extends StatelessWidget {
  const _DayHeading({
    required this.day,
    required this.worked,
    required this.due,
    required this.events,
    required this.onConvert,
    this.formatter,
    this.checkCount = 0,
  });

  final Date day;
  final int checkCount;
  final Duration worked;
  final List<Task> due;
  final List<CalendarEvent> events;
  final void Function(CalendarEvent event) onConvert;
  final Formatter? formatter;

  static const _maxDue = 2;
  static const _maxEvents = 2;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final locale = formatter?.settings.locale;
    final tag = locale == null || locale.isEmpty ? null : locale;
    final today = day == Date.today();
    final weekday = DateFormat.E(tag).format(day.toDateTime());
    final minutes = worked.inMinutes;
    final hidden =
        (due.length - _maxDue).clamp(0, due.length) +
        (events.length - _maxEvents).clamp(0, events.length);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 6, 6),
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: tokens.border),
          bottom: BorderSide(color: tokens.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  weekday,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: today ? tokens.accentInk : tokens.ink,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: today
                    ? BoxDecoration(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(InRadii.r1),
                      )
                    : null,
                child: Text(
                  '${day.day}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: today ? tokens.onAccent : tokens.ink,
                  ),
                ),
              ),
              if (checkCount > 0) ...[
                const SizedBox(width: 6),
                TimeCheckDayMark(count: checkCount),
              ],
            ],
          ),
          Text(
            minutes == 0 ? '' : laneDurationLabel(minutes),
            style: TextStyle(fontSize: 12, color: tokens.ink3),
          ),
          for (final t in due.take(_maxDue))
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Tooltip(
                message: taskPrimaryLabel(t),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(InRadii.r1),
                  ),
                  child: Text(
                    taskPrimaryLabel(t),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: tokens.accentInk,
                    ),
                  ),
                ),
              ),
            ),
          for (final e in events.take(_maxEvents))
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: CalendarEventChip(
                event: e,
                formatter: formatter,
                onTap: () => onConvert(e),
              ),
            ),
          if (hidden > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4, top: 2),
              child: Text(
                context.tr('plus_n_more', {'count': '$hidden'}),
                style: TextStyle(fontSize: 11, color: tokens.ink3),
              ),
            ),
        ],
      ),
    );
  }
}
