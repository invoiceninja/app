import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/view_models/calendar_connection_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/calendar_event_chip.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/convert_event_to_task_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/task_calendar_chip.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart'
    show TimeCheckDayMark;
import 'package:admin/utils/formatting.dart';

/// Moves [task]'s entries that start on [from] to [to].
typedef DayMove = Future<void> Function(Task task, Date from, Date to);

/// A chip being dragged: the task and the day it was picked up from.
typedef _ChipDrag = ({Task task, Date from});

/// One day in the month grid: the day number (today in a filled accent
/// circle), up to three task chips, then any calendar-event chips, each with a
/// "+N more" overflow line. Tapping the cell — or an overflow line — opens that
/// day's daily view; tapping an event chip opens the convert-to-task sheet.
class TaskCalendarDayCell extends StatelessWidget {
  const TaskCalendarDayCell({
    super.key,
    required this.day,
    required this.tasks,
    required this.inMonth,
    required this.isToday,
    this.checkCount = 0,
    this.events = const [],
    this.formatter,
    this.onMoveDay,
    this.canMove,
  });

  /// See `TaskCalendarGrid.onMoveDay`.
  final DayMove? onMoveDay;
  final bool Function(Task task)? canMove;

  final Date day;
  final List<Task> tasks;
  final List<CalendarEvent> events;
  final bool inMonth;
  final bool isToday;

  /// What Time check flags on this day: an amber mark beside the number.
  final int checkCount;
  final Formatter? formatter;

  static const _maxChips = 3;
  static const _maxEventChips = 2;

  /// Interior padding on every edge, and the side of the day-number circle.
  /// Named so [minHeight] is derived from the two numbers the build method
  /// actually lays out, rather than repeating them.
  static const double _padding = 4;
  static const double _dayCircle = 22;

  /// The least vertical space a cell needs to render its date at all: the day
  /// circle inside its padding.
  ///
  /// Below this the cell clips the date itself, and does so **silently** — the
  /// content sits in a `NeverScrollableScrollPhysics` scroll view precisely so
  /// a short grid row cannot throw. So anything that takes height away from the
  /// grid has to clamp against this rather than trust an overflow to complain;
  /// see [kTaskCalendarMinGridHeight].
  static const double minHeight = _dayCircle + _padding * 2;

  void _openDay(BuildContext context) =>
      context.go('/tasks?view=daily&date=${day.toIso()}');

  void _convert(BuildContext context, CalendarEvent event) {
    final services = context.read<Services>();
    showConvertEventSheet(
      context: context,
      event: event,
      companyId: services.auth.session.value?.currentCompanyId ?? '',
      calendarVm: context.read<CalendarConnectionViewModel>(),
      formatter: formatter,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final onMoveDay = this.onMoveDay;
    if (onMoveDay == null) return _cell(context, tokens, false);
    return DragTarget<_ChipDrag>(
      onWillAcceptWithDetails: (d) => d.data.from != day,
      onAcceptWithDetails: (d) => onMoveDay(d.data.task, d.data.from, day),
      builder: (context, candidates, _) =>
          _cell(context, tokens, candidates.isNotEmpty),
    );
  }

  Widget _chip(BuildContext context, Task task) {
    final chip = TaskCalendarChip(task: task);
    final onMoveDay = this.onMoveDay;
    if (onMoveDay == null || !(canMove?.call(task) ?? false)) return chip;
    final count = dayEntryCount(task, day, now: DateTime.now());
    if (count.entries == 0) return chip;
    final tokens = context.inTheme;
    final locale = formatter?.settings.locale;
    final dayName = DateFormat.EEEE(
      locale == null || locale.isEmpty ? null : locale,
    ).format(day.toDateTime());
    final tip = count.booked == 0
        ? context.tr('timeline_move_day_entries', {
            'day': dayName,
            'count': '${count.entries}',
          })
        : context.tr('timeline_move_day_entries_booked', {
            'day': dayName,
            'count': '${count.entries}',
            'booked': '${count.booked}',
          });
    final feedback = Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: tokens.inverseSurface,
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
        child: Text(
          tip,
          style: TextStyle(fontSize: 12, color: tokens.onInverse),
        ),
      ),
    );
    final data = (task: task, from: day);
    final touch = switch (Theme.of(context).platform) {
      TargetPlatform.iOS || TargetPlatform.android => true,
      _ => false,
    };
    final faded = Opacity(opacity: 0.4, child: chip);
    return touch
        ? LongPressDraggable<_ChipDrag>(
            data: data,
            feedback: feedback,
            childWhenDragging: faded,
            child: chip,
          )
        : Draggable<_ChipDrag>(
            data: data,
            feedback: feedback,
            childWhenDragging: faded,
            child: MouseRegion(cursor: SystemMouseCursors.grab, child: chip),
          );
  }

  Widget _cell(BuildContext context, InTheme tokens, bool dropping) {
    final taskOverflow = tasks.length - _maxChips;
    final eventOverflow = events.length - _maxEventChips;
    return InkWell(
      onTap: () => _openDay(context),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          border: dropping
              ? Border.all(color: tokens.accent, width: 2)
              : Border.all(color: tokens.border, width: 0.5),
        ),
        padding: const EdgeInsets.all(_padding),
        child: Opacity(
          opacity: inMonth ? 1 : 0.45,
          // Whole cell content in one non-scrollable scroll view: clips
          // gracefully (no RenderFlex overflow) when a grid row is very short.
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (checkCount > 0)
                  Row(
                    children: [
                      _dayNumber(context, tokens),
                      const SizedBox(width: 4),
                      // A narrow phone cell scales the mark down, never
                      // overflows it.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: TimeCheckDayMark(count: checkCount),
                        ),
                      ),
                    ],
                  )
                else
                  _dayNumber(context, tokens),
                const SizedBox(height: 2),
                for (final task in tasks.take(_maxChips))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: _chip(context, task),
                  ),
                if (taskOverflow > 0) _overflow(context, tokens, taskOverflow),
                for (final event in events.take(_maxEventChips))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: CalendarEventChip(
                      event: event,
                      formatter: formatter,
                      onTap: () => _convert(context, event),
                    ),
                  ),
                if (eventOverflow > 0)
                  _overflow(context, tokens, eventOverflow),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _overflow(BuildContext context, InTheme tokens, int count) =>
      GestureDetector(
        onTap: () => _openDay(context),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, top: 1),
          child: Text(
            context.tr('plus_n_more', {'count': '$count'}),
            style: TextStyle(
              fontSize: 10,
              color: tokens.ink3,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );

  Widget _dayNumber(BuildContext context, InTheme tokens) {
    final text = '${day.day}';
    if (isToday) {
      return Align(
        alignment: AlignmentDirectional.topStart,
        child: Container(
          width: _dayCircle,
          height: _dayCircle,
          decoration: BoxDecoration(
            color: tokens.accent,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: tokens.onAccent,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 3, top: 3),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: Text(text, style: TextStyle(fontSize: 11, color: tokens.ink)),
      ),
    );
  }
}
