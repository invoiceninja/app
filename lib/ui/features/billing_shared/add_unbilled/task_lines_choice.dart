import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';

/// The words of each [TaskLineGrouping]: its name and what it does.
extension TaskLineGroupingText on TaskLineGrouping {
  String label(BuildContext context) => context.tr(switch (this) {
    TaskLineGrouping.perTask => 'task_lines_per_task',
    TaskLineGrouping.perDay => 'task_lines_per_day',
    TaskLineGrouping.byProject => 'task_lines_by_project',
    TaskLineGrouping.byPerson => 'task_lines_by_person',
  });

  /// The closed control's short form ("Grouped by project").
  String shortLabel(BuildContext context) => context.tr(switch (this) {
    TaskLineGrouping.perTask => 'task_lines_per_task',
    TaskLineGrouping.perDay => 'task_lines_per_day',
    TaskLineGrouping.byProject => 'task_lines_by_project_short',
    TaskLineGrouping.byPerson => 'task_lines_by_person_short',
  });

  String help(BuildContext context) => context.tr(switch (this) {
    TaskLineGrouping.perTask => 'task_lines_per_task_help',
    TaskLineGrouping.perDay => 'task_lines_per_day_help',
    TaskLineGrouping.byProject => 'task_lines_by_project_help',
    TaskLineGrouping.byPerson => 'task_lines_by_person_help',
  });
}

String _linesText(BuildContext context, int lines) => context.tr(
  lines == 1 ? 'task_lines_one_line' : 'task_lines_n_lines',
  {'count': '$lines'},
);

/// The Add items sheet's strip above its footer, while tasks are picked:
/// "Task lines [One per task ▾]  5 tasks → 7 lines". A menu with a pointer,
/// a sheet of radios on a phone.
class TaskLinesStrip extends StatelessWidget {
  const TaskLinesStrip({
    super.key,
    required this.grouping,
    required this.taskCount,
    required this.lineCountFor,
    required this.onChanged,
  });

  final TaskLineGrouping grouping;
  final int taskCount;
  final int Function(TaskLineGrouping grouping) lineCountFor;
  final ValueChanged<TaskLineGrouping> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final summary = context.tr('task_lines_summary', {
      'tasks': context.tr(
        taskCount == 1 ? 'task_lines_one_task' : 'task_lines_n_tasks',
        {'count': '$taskCount'},
      ),
      'lines': _linesText(context, lineCountFor(grouping)),
    });
    return Container(
      color: tokens.surfaceAlt,
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.xs,
      ),
      child: Row(
        children: [
          Text(
            context.tr('task_lines'),
            style: TextStyle(color: tokens.ink2, fontSize: 13),
          ),
          const SizedBox(width: InSpacing.sm),
          Flexible(
            child: Breakpoints.isPhone(context)
                ? _button(context, () => _showSheet(context))
                : BackDismissibleMenuAnchor(
                    consumeOutsideTap: true,
                    menuChildren: [
                      for (final g in TaskLineGrouping.values)
                        MenuItemButton(
                          key: Key('task_lines_${g.id}'),
                          leadingIcon: Icon(
                            Icons.check,
                            size: 18,
                            color: g == grouping ? null : Colors.transparent,
                          ),
                          trailingIcon: Text(
                            _linesText(context, lineCountFor(g)),
                            style: TextStyle(color: tokens.ink3, fontSize: 12),
                          ),
                          onPressed: () => onChanged(g),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(g.label(context)),
                                Text(
                                  g.help(context),
                                  style: TextStyle(
                                    color: tokens.ink3,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    builder: (context, controller, _) => _button(
                      context,
                      () => controller.isOpen
                          ? controller.close()
                          : controller.open(),
                    ),
                  ),
          ),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              summary,
              key: const Key('task_lines_summary'),
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: tokens.ink3, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(BuildContext context, VoidCallback onPressed) => Semantics(
    label: context.tr('task_lines'),
    child: OutlinedButton(
      key: const Key('task_lines_button'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 36),
        padding: const EdgeInsetsDirectional.only(start: 12, end: 6),
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              grouping.shortLabel(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Icon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    ),
  );

  Future<void> _showSheet(BuildContext context) async {
    final picked = await showTaskLinesSheet(
      context,
      grouping: grouping,
      lineCountFor: lineCountFor,
    );
    if (picked != null) onChanged(picked);
  }
}

/// The Task lines choice as a sheet of radios: the phone's strip, and the
/// toast after One-click Invoice task (docs/invoice-task-lines.md). The pick,
/// or null when dismissed.
Future<TaskLineGrouping?> showTaskLinesSheet(
  BuildContext context, {
  required TaskLineGrouping grouping,
  required int Function(TaskLineGrouping grouping) lineCountFor,
}) => showModalBottomSheet<TaskLineGrouping>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  // Four two-line choices outgrow the default 9/16 cap on a landscape
  // phone or at a large text scale: as tall as they need, and scrolling.
  isScrollControlled: true,
  builder: (sheet) => SingleChildScrollView(
    padding: EdgeInsetsDirectional.only(bottom: InSpacing.lg(sheet)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: InSpacing.lg(sheet),
          ),
          child: Semantics(
            header: true,
            headingLevel: 1,
            child: Text(
              sheet.tr('task_lines'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        TaskLinesRadioGroup(
          grouping: grouping,
          lineCountFor: lineCountFor,
          onChanged: (g) => Navigator.of(sheet).pop(g),
        ),
      ],
    ),
  ),
);

/// The four choices as radios, each with what it does and how many lines it
/// makes: the Add to invoice dialog's form, and the phone's sheet.
class TaskLinesRadioGroup extends StatelessWidget {
  const TaskLinesRadioGroup({
    super.key,
    required this.grouping,
    required this.onChanged,
    this.lineCountFor,
  });

  final TaskLineGrouping grouping;
  final ValueChanged<TaskLineGrouping> onChanged;

  /// Null where the lines aren't known yet (before the tasks are loaded).
  final int Function(TaskLineGrouping grouping)? lineCountFor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return RadioGroup<TaskLineGrouping>(
      groupValue: grouping,
      onChanged: (g) {
        if (g != null) onChanged(g);
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final g in TaskLineGrouping.values)
            RadioListTile<TaskLineGrouping>(
              key: Key('task_lines_radio_${g.id}'),
              value: g,
              title: Text(g.label(context)),
              subtitle: Text(
                g.help(context),
                style: TextStyle(color: tokens.ink3, fontSize: 12),
              ),
              secondary: lineCountFor == null
                  ? null
                  : Text(
                      _linesText(context, lineCountFor!(g)),
                      style: TextStyle(color: tokens.ink3, fontSize: 12),
                    ),
            ),
        ],
      ),
    );
  }
}
