import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/features/tasks/task_round_up_lookup.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_entry_selection.dart';
import 'package:admin/ui/features/tasks/widgets/edit/entry_bulk_dialogs.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// The Day view's selection bar, in place of the day's header while entries
/// are chosen: ✕, "3 entries · 4h 30m", Billable ▾, Description, Shift
/// times, Move to task, Merge, the ⋮ (Split) and Delete last
/// (docs/entry-bulk-edit.md). Unlike the task form's, it saves: each task is
/// one save through the outbox, checked first.
class DaySelectionBar extends StatelessWidget {
  const DaySelectionBar({
    super.key,
    required this.selection,
    required this.tasks,
    required this.companyId,
    required this.edits,
    required this.formatter,
    this.onSplit,
  });

  final DayEntrySelection selection;
  final List<Task> tasks;
  final String companyId;
  final TimelineEdits edits;
  final Formatter? formatter;

  /// Split on the timeline's split line, when the day shows as the timeline;
  /// null opens the Split dialog.
  final void Function(Task task, TimeEntry entry)? onSplit;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final groups = selection.groups(tasks);
    final now = DateTime.now();
    final count = groups.fold<int>(0, (n, g) => n + g.chosen.length);
    final minutes = groups.fold<int>(
      0,
      (n, g) =>
          n +
          g.chosen.fold<int>(
            0,
            (m, i) => m + g.log[i].durationUpTo(now).inMinutes,
          ),
    );
    final one = groups.length == 1 ? groups.single : null;
    final mergeRefusal = one == null
        ? 'entries_merge_one_task'
        : mergeEntriesRefusal(one.log, one.chosen);
    final single = one != null && one.chosen.length == 1
        ? one.log[one.chosen.single]
        : null;
    final canSplit = single != null && single.stop != null;

    Future<void> run(EntryOp? op) async {
      if (op == null || !context.mounted) return;
      try {
        await edits.applyToGroups(context, groups, op);
      } finally {
        selection.clear();
      }
    }

    Future<void> merge() async {
      final g = one!;
      final next = await showMergeEntriesDialog(
        context,
        log: g.log,
        chosen: g.chosen,
        formatter: formatter,
      );
      if (next == null || !context.mounted) return;
      await edits.applyLog(
        context,
        g,
        next,
        message: context.tr('entries_changed', {'count': '${g.chosen.length}'}),
      );
      selection.clear();
    }

    Future<void> split() async {
      final g = one!;
      final entry = single!;
      // The timeline's line where it can be drawn: within one day, and
      // long enough to have a middle. Otherwise the dialog.
      if (onSplit != null && splitLineFits(entry)) {
        selection.clear();
        onSplit!(g.task, entry);
        return;
      }
      final rounding = await lookupLocalTaskRounding(
        edits.services,
        companyId: edits.companyId,
        clientId: g.task.clientId,
      );
      if (!context.mounted) return;
      final next = await showSplitEntryDialog(
        context,
        log: g.log,
        index: g.chosen.single,
        formatter: formatter,
        rounding: rounding,
      );
      if (next == null || !context.mounted) return;
      await edits.applyLog(
        context,
        g,
        next,
        message: context.tr('entries_changed_one'),
      );
      selection.clear();
    }

    final movable = groups.any((g) => g.chosen.any((i) => !g.log[i].isRunning));

    Future<void> move() async {
      final services = context.read<Services>();
      final sources = <Task, List<TimeEntry>>{
        for (final g in groups)
          g.task: [
            for (final i in g.chosen)
              if (!g.log[i].isRunning) g.log[i],
          ],
      }..removeWhere((_, entries) => entries.isEmpty);
      selection.clear();
      await TaskActions.moveEntries(context, services, companyId, sources);
    }

    final actions = <(String, IconData, VoidCallback?, String?)>[
      (
        'description',
        Icons.notes,
        () async => run(
          await showEntryDescriptionDialog(
            context,
            groups: [for (final g in groups) (log: g.log, chosen: g.chosen)],
          ),
        ),
        null,
      ),
      (
        'entries_shift_times',
        Icons.schedule,
        () async => run(
          await showShiftTimesDialog(
            context,
            groups: [for (final g in groups) (log: g.log, chosen: g.chosen)],
            formatter: formatter,
          ),
        ),
        null,
      ),
      (
        'move_to_task',
        Icons.drive_file_move_outline,
        movable ? move : null,
        movable ? null : 'entries_move_running',
      ),
      (
        'entries_merge',
        Icons.call_merge,
        mergeRefusal == null ? merge : null,
        mergeRefusal,
      ),
    ];

    return Container(
      color: tokens.accentSoft,
      padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 16, 4),
      child: LayoutBuilder(
        builder: (context, c) {
          final wide =
              c.maxWidth >= MediaQuery.textScalerOf(context).scale(760);
          return Row(
            children: [
              IconButton(
                tooltip: context.tr('clear_selection'),
                icon: const Icon(Icons.close),
                onPressed: selection.clear,
              ),
              Expanded(
                child: Text(
                  context.tr(
                    count == 1 ? 'entries_chosen_one' : 'entries_chosen',
                    {'count': '$count', 'duration': laneDurationLabel(minutes)},
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
              ),
              PopupMenuButton<bool>(
                tooltip: context.tr('billable'),
                onSelected: (billable) => unawaited(
                  run(
                    (log, chosen) =>
                        setEntriesBillable(log, chosen, billable: billable),
                  ),
                ),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: true,
                    child: Text(context.tr('billable')),
                  ),
                  PopupMenuItem(
                    value: false,
                    child: Text(context.tr('not_billable')),
                  ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(context.tr('billable')),
                      const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                ),
              ),
              if (wide)
                for (final (key, icon, onTap, refusal) in actions)
                  Tooltip(
                    message: refusal == null ? '' : context.tr(refusal),
                    child: TextButton.icon(
                      onPressed: onTap,
                      icon: Icon(icon, size: 18),
                      label: Text(context.tr(key)),
                    ),
                  ),
              PopupMenuButton<VoidCallback>(
                tooltip: context.tr('more_actions'),
                icon: const Icon(Icons.more_vert),
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: canSplit ? () => unawaited(split()) : null,
                    enabled: canSplit,
                    child: _MenuRow(
                      icon: Icons.content_cut,
                      label: context.tr('entries_split'),
                    ),
                  ),
                  if (!wide)
                    for (final (key, icon, onTap, _) in actions)
                      PopupMenuItem(
                        value: onTap,
                        enabled: onTap != null,
                        child: _MenuRow(icon: icon, label: context.tr(key)),
                      ),
                ],
              ),
              IconButton(
                tooltip: context.tr('delete'),
                icon: Icon(Icons.delete_outline, color: tokens.overdue),
                onPressed: () => unawaited(() async {
                  final services = context.read<Services>();
                  if (services.confirmActions.value) {
                    final ok = await showConfirmActionDialog(
                      context,
                      title: context.tr('timeline_delete_entries'),
                      subject: context.tr(
                        count == 1 ? 'entries_chosen_one' : 'entries_chosen',
                        {
                          'count': '$count',
                          'duration': laneDurationLabel(minutes),
                        },
                      ),
                      destructive: true,
                      confirmLabel: context.tr('delete'),
                    );
                    if (!ok) return;
                  }
                  await run(
                    (log, chosen) => (
                      log: [
                        for (var i = 0; i < log.length; i++)
                          if (!chosen.contains(i)) log[i],
                      ],
                      problem: null,
                    ),
                  );
                }()),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 18),
      const SizedBox(width: InSpacing.sm),
      Text(label),
    ],
  );
}

/// Whether the timeline can draw a split line across [entry]: one finished
/// entry within one local day, at least two minutes long.
bool splitLineFits(TimeEntry entry) {
  final start = entry.start?.toLocal(), stop = entry.stop?.toLocal();
  if (start == null || stop == null) return false;
  if (stop.difference(start).inMinutes < 2) return false;
  final end = stop.subtract(const Duration(microseconds: 1));
  return start.year == end.year &&
      start.month == end.month &&
      start.day == end.day;
}
