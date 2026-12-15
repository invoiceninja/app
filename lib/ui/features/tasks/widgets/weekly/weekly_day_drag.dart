import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/tasks/view_models/task_weekly_view_model.dart';

/// A filled cell being dragged: its task and its day.
typedef WeeklyCellDrag = ({String taskId, Date day});

/// One day cell of the weekly sheet as a drag source and a drop target: a
/// filled cell's grip drags that day's time onto an empty day of the same
/// task, at the same times; Alt / Option copies it instead
/// (docs/timeline-lane.md). A day that has time on the task already is
/// refused. With a pointer only: on touch the cell is a text field first.
class WeeklyDayDrag extends StatefulWidget {
  const WeeklyDayDrag({
    super.key,
    required this.vm,
    required this.taskId,
    required this.day,
    required this.label,
    required this.builder,
  });

  final TaskWeeklyViewModel vm;
  final String taskId;
  final Date day;

  /// The cell's hours, on the drag feedback.
  final String label;

  /// The cell, given its grip (null when it has none).
  final Widget Function(Widget? grip) builder;

  @override
  State<WeeklyDayDrag> createState() => _WeeklyDayDragState();
}

class _WeeklyDayDragState extends State<WeeklyDayDrag> {
  /// The grip shows on the hovered cell only, so a cell keeps its width.
  bool _hover = false;
  bool _dragging = false;

  TaskWeeklyViewModel get vm => widget.vm;
  String get taskId => widget.taskId;
  Date get day => widget.day;

  bool _pointer(BuildContext context) => switch (Theme.of(context).platform) {
    TargetPlatform.iOS || TargetPlatform.android => false,
    _ => true,
  };

  Future<void> _drop(BuildContext context, WeeklyCellDrag from) async {
    final copy = HardwareKeyboard.instance.isAltPressed;
    final result = await vm.moveDay(taskId, from.day, day, copy: copy);
    if (!context.mounted) return;
    switch (result) {
      case WeeklyDayMove.dayHasTime:
        Notify.info(context, context.tr('weekly_day_has_time'));
      case WeeklyDayMove.busy:
        Notify.info(context, context.tr('weekly_day_move_busy'));
      case WeeklyDayMove.moved:
      case WeeklyDayMove.refused:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_pointer(context)) return widget.builder(null);
    final tokens = context.inTheme;
    final filled = vm.secondsFor(taskId, day) > 0;
    final movable = filled && !vm.isReadOnly(taskId) && (_hover || _dragging);
    final grip = !movable
        ? null
        : Draggable<WeeklyCellDrag>(
            data: (taskId: taskId, day: day),
            dragAnchorStrategy: pointerDragAnchorStrategy,
            onDragStarted: () => setState(() => _dragging = true),
            onDragEnd: (_) {
              if (mounted) setState(() => _dragging = false);
            },
            feedback: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: tokens.inverseSurface,
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                child: Text(
                  widget.label,
                  style: TextStyle(fontSize: 12, color: tokens.onInverse),
                ),
              ),
            ),
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Tooltip(
                message: context.tr('weekly_drag_day'),
                child: Icon(Icons.drag_indicator, size: 14, color: tokens.ink4),
              ),
            ),
          );
    return DragTarget<WeeklyCellDrag>(
      onWillAcceptWithDetails: (d) =>
          d.data.taskId == taskId && d.data.day != day,
      onAcceptWithDetails: (d) => unawaited(_drop(context, d.data)),
      builder: (context, candidates, _) {
        final cell = MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: widget.builder(grip),
        );
        // Always the same wrapper, its border varied: the cell is a text
        // field, and one remounted under a drag would lose its focus.
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(InRadii.r1),
            border: candidates.isEmpty
                ? null
                : Border.all(
                    color: filled ? tokens.overdue : tokens.accent,
                    width: 2,
                  ),
          ),
          child: cell,
        );
      },
    );
  }
}
