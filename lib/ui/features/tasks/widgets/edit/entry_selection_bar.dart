import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/edit/entry_bulk_dialogs.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// Above the task form's time log while entries are chosen: ✕, "3 entries ·
/// 4h 30m", then Billable ▾, Description, Shift times, Merge, the ⋮ (Split,
/// Move to task) and Delete last (docs/entry-bulk-edit.md). Every action but
/// Move to task edits the form's draft, saved with the form.
class EntrySelectionBar extends StatelessWidget {
  const EntrySelectionBar({
    super.key,
    required this.vm,
    required this.formatter,
    this.onMove,
  });

  final TaskEditViewModel vm;
  final Formatter? formatter;

  /// Moves the chosen entries to another task; null while the form has
  /// unsaved changes or is a new task (the move saves both tasks).
  final void Function(List<TimeEntry> entries)? onMove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final log = vm.draft.timeLog;
    final chosen = vm.chosenEntries;
    final now = DateTime.now();
    final minutes = chosen.fold<int>(
      0,
      (sum, i) => sum + log[i].durationUpTo(now).inMinutes,
    );
    final mergeRefusal = mergeEntriesRefusal(log, chosen);
    final one = chosen.length == 1 ? chosen.single : null;
    final canSplit =
        one != null && log[one].start != null && log[one].stop != null;
    final stopped = chosen.where((i) => !log[i].isRunning).toList();

    void apply(List<TimeEntry>? next) {
      if (next != null) vm.applyChosenEdit(next);
    }

    final actions = <(String, IconData, VoidCallback?, String?)>[
      (
        'description',
        Icons.notes,
        () async => apply(
          (await showEntryDescriptionDialog(
            context,
            groups: [(log: log, chosen: chosen)],
          ))?.call(log, chosen).log,
        ),
        null,
      ),
      (
        'entries_shift_times',
        Icons.schedule,
        () async => apply(
          (await showShiftTimesDialog(
            context,
            groups: [(log: log, chosen: chosen)],
            formatter: formatter,
          ))?.call(log, chosen).log,
        ),
        null,
      ),
      (
        'entries_merge',
        Icons.call_merge,
        mergeRefusal != null
            ? null
            : () async => apply(
                await showMergeEntriesDialog(
                  context,
                  log: log,
                  chosen: chosen,
                  formatter: formatter,
                ),
              ),
        mergeRefusal,
      ),
    ];
    final overflow = <(String, IconData, VoidCallback?)>[
      (
        'entries_split',
        Icons.content_cut,
        !canSplit
            ? null
            : () async {
                final rounding = await vm.taskRounding();
                if (!context.mounted) return;
                apply(
                  await showSplitEntryDialog(
                    context,
                    log: log,
                    index: one,
                    formatter: formatter,
                    rounding: rounding,
                  ),
                );
              },
      ),
      (
        'move_to_task',
        Icons.drive_file_move_outline,
        onMove == null || stopped.isEmpty
            ? null
            : () => onMove!([for (final i in stopped) log[i]]),
      ),
    ];

    return Container(
      color: tokens.accentSoft,
      padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 8, 4),
      child: LayoutBuilder(
        builder: (context, c) {
          // Wide: the actions as labelled buttons; narrow: into the ⋮,
          // Billable and Delete staying out.
          final wide =
              c.maxWidth >= MediaQuery.textScalerOf(context).scale(640);
          return Row(
            children: [
              IconButton(
                tooltip: context.tr('clear_selection'),
                icon: const Icon(Icons.close),
                onPressed: vm.clearChosen,
              ),
              Expanded(
                child: Text(
                  context.tr(
                    chosen.length == 1
                        ? 'entries_chosen_one'
                        : 'entries_chosen',
                    {
                      'count': '${chosen.length}',
                      'duration': laneDurationLabel(minutes),
                    },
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
                onSelected: (billable) => apply(
                  setEntriesBillable(log, chosen, billable: billable).log,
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
                      onPressed: onTap == null
                          ? null
                          : () => unawaited(_run(onTap)),
                      icon: Icon(icon, size: 18),
                      label: Text(context.tr(key)),
                    ),
                  ),
              PopupMenuButton<VoidCallback>(
                tooltip: context.tr('more_actions'),
                icon: const Icon(Icons.more_vert),
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                  for (final (key, icon, onTap) in overflow)
                    PopupMenuItem(
                      value: onTap,
                      enabled: onTap != null,
                      child: _MenuRow(icon: icon, label: context.tr(key)),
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
                onPressed: () => apply([
                  for (var i = 0; i < log.length; i++)
                    if (!chosen.contains(i)) log[i],
                ]),
              ),
            ],
          );
        },
      ),
    );
  }

  static Future<void> _run(VoidCallback onTap) async => onTap();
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
