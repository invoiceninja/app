import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/features/tasks/view_models/task_daily_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/daily/task_daily_actions.dart';
import 'package:admin/ui/features/tasks/widgets/narrow_period_header.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// Day navigation + day totals + actions above the daily timeline.
class TaskDailyHeader extends StatelessWidget {
  const TaskDailyHeader({
    super.key,
    required this.wide,
    required this.mayCreate,
    this.formatter,
    this.timeline,
    this.onTimeline,
    this.meetingsToLog = 0,
    this.inDrafts = Duration.zero,
  });

  /// Time automatic timesheets drafted for the day and nobody has logged:
  /// "· 4h 35m in drafts" after the totals.
  final Duration inDrafts;

  /// Meetings from the device's calendar still to log on the day: "· 2
  /// meetings to log" after the totals.
  final int meetingsToLog;

  /// Whether the day shows as the timeline, for the List | Timeline switch;
  /// null hides the switch.
  final bool? timeline;
  final ValueChanged<bool>? onTimeline;

  /// From the host screen's `LayoutBuilder` — the **content pane**, not the
  /// window. Read locally it answered a pane question with a window number, so
  /// in the 600-832 px band (rail up, pane under 600) this header drew
  /// full-label chrome into a narrow pane. One bool per screen now feeds the
  /// AppBar, the filter bar and this row; see `taskFiltersInline`.
  final bool wide;

  /// Whether the user holds `create_task` — the host screen's gate, passed
  /// down rather than read here. Log time opens a new-task draft and
  /// Duplicate yesterday clones tasks, so both are withdrawn, like the
  /// screen's `+`, from a user without it.
  final bool mayCreate;

  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskDailyViewModel>();
    final services = context.read<Services>();
    final tokens = context.inTheme;
    final dayLabel = formatter?.date(vm.day.toIso()) ?? vm.day.toIso();
    final totalStr = formatDuration(vm.total, showSeconds: false);
    final billableStr = formatDuration(vm.billable, showSeconds: false);
    final summary =
        '$totalStr ${context.tr('total')} · '
        '$billableStr ${context.tr('billable_hours')}'
        '${meetingsToLog == 0 ? '' : ' · ${context.tr(meetingsToLog == 1 ? 'meetings_one_to_log' : 'meetings_count_to_log', {'count': '$meetingsToLog'})}'}'
        '${inDrafts.inMinutes == 0 ? '' : ' · ${context.tr('drafts_in_drafts', {'duration': laneDurationLabel(inDrafts.inMinutes)})}'}';
    final duplicateYesterday = vm.isToday && mayCreate
        ? IconButton(
            tooltip: context.tr('duplicate_yesterday'),
            icon: const Icon(Icons.copy_outlined),
            // Disabled while a run is in flight or once this day was already
            // duplicated, so a re-tap can't double-create the batch (M2).
            onPressed: vm.canDuplicateYesterday
                ? () => TaskDailyActions.duplicateYesterday(
                    context,
                    services,
                    vm.companyId,
                    vm,
                  )
                : null,
          )
        : null;

    if (!wide) {
      return NarrowPeriodHeader(
        label: dayLabel,
        summary: summary,
        onPrevious: vm.prevDay,
        onNext: vm.nextDay,
        onToday: vm.goToToday,
        actions: [
          if (timeline != null && onTimeline != null)
            IconButton(
              tooltip: context.tr(timeline! ? 'list' : 'timeline'),
              icon: Icon(
                timeline!
                    ? Icons.view_list_outlined
                    : Icons.view_timeline_outlined,
              ),
              onPressed: () => onTimeline!(!timeline!),
            ),
          ?duplicateYesterday,
          if (mayCreate)
            IconButton.filledTonal(
              tooltip: context.tr('log_time'),
              onPressed: () =>
                  TaskDailyActions.logTime(context, vm.companyId, vm.day),
              icon: const Icon(Icons.add),
            ),
        ],
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: 24,
        vertical: InSpacing.sm,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: context.tr('previous'),
            icon: const Icon(Icons.chevron_left),
            onPressed: vm.prevDay,
          ),
          IconButton(
            tooltip: context.tr('next'),
            icon: const Icon(Icons.chevron_right),
            onPressed: vm.nextDay,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  dayLabel,
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  summary,
                  style: TextStyle(fontSize: 12, color: tokens.ink3),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (timeline != null && onTimeline != null) ...[
            InSegmented<bool>(
              segmentWidth: 116,
              segments: [
                InSegment(
                  value: false,
                  label: context.tr('list'),
                  icon: Icons.view_list_outlined,
                ),
                InSegment(
                  value: true,
                  label: context.tr('timeline'),
                  icon: Icons.view_timeline_outlined,
                ),
              ],
              selected: timeline!,
              onChanged: onTimeline,
            ),
            const SizedBox(width: 8),
          ],
          TextButton(onPressed: vm.goToToday, child: Text(context.tr('today'))),
          ?duplicateYesterday,
          if (mayCreate) ...[
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () =>
                  TaskDailyActions.logTime(context, vm.companyId, vm.day),
              icon: const Icon(Icons.add, size: 18),
              label: Text(context.tr('log_time')),
            ),
          ],
        ],
      ),
    );
  }
}
