import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/ui/core/list/cell_slot.dart';
import 'package:admin/ui/core/list/entity_actions_popup_button.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/list/selectable_list_row.dart';
import 'package:admin/ui/core/utils/show_seconds.dart';
import 'package:admin/ui/core/widgets/beside_or_below.dart';
import 'package:admin/ui/core/widgets/leading_select_slot.dart';
import 'package:admin/ui/core/widgets/user_avatar.dart';
import 'package:admin/ui/core/widgets/client_name_label.dart';
import 'package:admin/ui/features/tasks/widgets/inline_timer_toggle_button.dart';
import 'package:admin/ui/features/tasks/widgets/task_schedule_slot.dart';
import 'package:admin/ui/features/tasks/widgets/running_duration_label.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/tasks/widgets/task_status_pill.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// One row in the tasks list. Wide-mode layout matches the column header
/// strip (leading `…` slot, leading select, per-column cells, reserved
/// trailing pill slot). Narrow stacks the name over its assignee, status and
/// client, then the time-and-Start capsule and the `⋮`.
class TaskListTile extends StatefulWidget {
  const TaskListTile({
    super.key,
    required this.task,
    required this.companyId,
    required this.columns,
    required this.onTap,
    this.wide = true,
    this.editable = true,
    this.onAction,
    this.onSelectTap,
    this.onLongPress,
    this.selected = false,
    this.urlSelected = false,
    this.selecting = false,
    this.hideBottomDivider = false,
    this.formatter,
  });

  final Task task;

  /// Active company id — threaded to the inline timer toggle so a 1-tap
  /// start/stop enqueues against the right company.
  final String companyId;

  /// Only for the booked-time slot's clock format (`enableMilitaryTime`).
  /// Threaded from the screen rather than read here, since a tile is pumped
  /// in tests with no `Provider<Services>` in the tree.
  final Formatter? formatter;
  final List<ColumnDefinition<Task>> columns;
  final VoidCallback onTap;
  final bool wide;

  /// False when the row is archived/soft-deleted; greys the wide-table
  /// standalone edit pencil. Sourced from `EntityListTileOptions.editable`.
  final bool editable;
  final ValueChanged<TaskAction>? onAction;
  final VoidCallback? onSelectTap;
  final VoidCallback? onLongPress;
  final bool selected;

  /// True when this row matches the URL's `:id` (active in master-detail
  /// split view). Distinct from [selected] (multi-select) so the tile
  /// can render an unmistakable accent stripe on the left edge for
  /// URL-active rows without conflating with the bulk-select chip.
  final bool urlSelected;
  final bool selecting;

  /// Suppresses the bottom hairline (last row, the selected row, or the row
  /// directly above the selected one). Computed by the list scaffold and
  /// passed straight to [SelectableListRow.hideBottomDivider].
  final bool hideBottomDivider;

  @override
  State<TaskListTile> createState() => _TaskListTileState();
}

class _TaskListTileState extends State<TaskListTile> {
  @override
  Widget build(BuildContext context) {
    final w = widget;
    final tokens = context.inTheme;
    return SelectableListRow(
      selected: w.selected,
      urlSelected: w.urlSelected,
      hideBottomDivider: w.hideBottomDivider,
      onTap: () => (w.selecting ? w.onSelectTap : w.onTap)?.call(),
      onLongPress: w.onLongPress,
      child: Padding(
        padding: listRowPadding(
          context,
          narrow: !w.wide,
          endsInTarget: w.onAction != null && !w.selecting,
        ),
        child: w.wide ? _wide(context, tokens) : _narrow(context, tokens),
      ),
    );
  }

  Widget _wide(BuildContext context, InTheme tokens) {
    final w = widget;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: colWMoreMenu(),
          child: (w.onAction == null || w.selecting)
              ? const SizedBox.shrink()
              : EntityActionsPopupButton<TaskAction>(
                  splitEditAction: true,
                  editEnabled: w.editable,
                  items: TaskActions.itemsFor(context, w.task, w.onAction!),
                ),
        ),
        const SizedBox(width: kColActionsLeadingGap),
        _leading(),
        const SizedBox(width: kColCellGap),
        for (final col in w.columns) ...[
          CellSlot<Task>(
            column: col,
            entity: w.task,
            child: col.cellBuilder(w.task, context),
          ),
          const SizedBox(width: kColCellGap),
        ],
        // Reserved trailing slot: an icon-only 1-tap start/stop toggle, so the
        // slot is one button wide (`TaskListViewModel.trailingSlotWidth`). The
        // live duration ticks in the duration column. Hidden in multi-select;
        // `InlineTimerToggleButton` self-gates on eligibility.
        SizedBox(
          width: kColWIconSlot,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: w.selecting
                ? const SizedBox.shrink()
                : InlineTimerToggleButton(task: w.task, companyId: w.companyId),
          ),
        ),
      ],
    );
  }

  Widget _narrow(BuildContext context, InTheme tokens) {
    final w = widget;
    final t = w.task;
    // Past due and still unbilled — the same rule as the Overdue tab.
    final due = t.dueDate;
    final overdueOn =
        (due != null && t.invoiceId.isEmpty && due.compareTo(Date.today()) < 0)
        ? due
        : null;
    // Plain text: a description is HTML, and the row printed its tags.
    final name = taskNameOf(t);
    final identity = name.isNotEmpty
        ? name
        : (t.number.isEmpty ? '—' : numberLabel(t.number));
    // The leading slot only where it has a job: a pointer hovers it to select,
    // and multi-select draws its checkbox there. On touch at rest it held the
    // assignee badge or nothing — on most rows nothing, a 56 px gap before
    // every task name (docs/tasks-views.md § The phone task row starts at the
    // panel's padding). The badge rides on the second line instead.
    final leading = LeadingSelectSlot.reservedOnNarrow(selecting: w.selecting);
    final assigneeInline = Env.isTouchPrimary && t.assignedUserId.isNotEmpty;
    final timeable = !w.selecting && TaskActions.canTimeTask(context, t);
    final time = _narrowTime(context, tokens, showDot: !timeable);

    // Line 2: the assignee, the lateness and the status at their own widths,
    // the client beside them taking the rest — or below, when that would be
    // too little to read (large text, a long custom status).
    final lead = <Widget>[
      if (assigneeInline)
        UserAvatar(userId: t.assignedUserId, companyId: w.companyId, size: 20),
      // The Overdue tab's "how overdue?" — the due date is an opt-in column
      // the phone doesn't have (React #3380).
      if (overdueOn != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.event_busy_outlined, size: 12, color: tokens.overdue),
            const SizedBox(width: 3),
            Text(
              w.formatter?.date(overdueOn.toIso()) ?? overdueOn.toIso(),
              style: TextStyle(
                color: tokens.overdue,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      // The narrow layout has no column strip, so without this the phone
      // list is the only surface where a task's status is invisible.
      if (t.isInvoiced || t.statusId.isNotEmpty)
        TaskListStatus(
          task: t,
          dotSize: 6,
          textStyle: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.ink,
          ),
        ),
    ];
    final client = t.clientId.isEmpty
        ? null
        : ClientNameLabel(
            clientId: t.clientId,
            style: TextStyle(
              color: tokens.ink2,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (leading) ...[_leading(), const SizedBox(width: 12)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                identity,
                // Two lines on the phone: this is the field that identifies
                // the task, and one line cut it first ("422: Unproc…"). The
                // row is `minHeight`-based, so a short name still occupies
                // one line and nothing shifts.
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (lead.isNotEmpty || client != null) ...[
                const SizedBox(height: InSpacing.xs),
                BesideOrBelow(
                  lead: lead.isEmpty
                      ? null
                      // A `Wrap`, so at a large text scale the assignee, the
                      // lateness and the status can still each take a line.
                      : Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: lead,
                        ),
                  rest: client,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: InSpacing.sm),
        // The time and Start / Stop are one control: the time reads as the
        // timer's, and the whole capsule is the target. A task this user can't
        // time (invoiced, deleted, unsynced, no edit rights) or a row in
        // multi-select shows the time alone.
        if (timeable)
          InlineTimerToggleButton.capsule(
            task: t,
            companyId: w.companyId,
            label: time,
          )
        else if (time != null)
          time,
        if (w.onAction != null && !w.selecting) ...[
          const SizedBox(width: InSpacing.sm),
          EntityActionsPopupButton<TaskAction>(
            items: TaskActions.itemsFor(context, w.task, w.onAction!),
          ),
        ],
      ],
    );
  }

  /// The narrow row's time, or null when there is none to show.
  ///
  /// The task's whole logged time, as hours that run past 24 (`36:30`, never
  /// `1d 12h 30m`) and without seconds unless the device's Show Seconds
  /// preference is on — and never cut off: the name beside it is the
  /// `Expanded` that gives way (invoiceninja/app#183).
  ///
  /// A booked-but-unstarted task SWAPS this slot rather than adding to the
  /// row: its worked time is `0:00`, a number that says nothing, and the
  /// identity column beside it has none to spare. See `taskScheduleSlot`. Not
  /// clamped either: a cut `12:00…` lost the AM / PM that is the point of it.
  ///
  /// Nothing at all when no time is logged: the slot carries no label, so a
  /// lone `0:00` there is noise every row of a fresh backlog repeats
  /// (CLAUDE.md § Design system: an empty value in an unlabelled slot is
  /// nothing, not a dash).
  Widget? _narrowTime(
    BuildContext context,
    InTheme tokens, {
    required bool showDot,
  }) {
    final w = widget;
    final t = w.task;
    if (t.isRunning && t.timeLog.isNotEmpty) {
      return RunningDurationLabel(
        start: t.timeLog.last.start!,
        // The stopped entries too, so starting the timer continues the
        // total rather than resetting it to 0:00 (as the wide column).
        base: t.loggedDuration(t.timeLog.last.start!),
        precision: const Duration(seconds: 1),
        hoursOnly: true,
        // In the capsule its tint and the Stop glyph say "running"; the dot
        // is for a row that shows the clock alone.
        showDot: showDot,
        style: TextStyle(
          color: tokens.accentInk,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    }
    final slot = taskScheduleSlot(context, t, formatter: w.formatter);
    final logged = t.loggedDuration();
    if (slot == null && logged <= Duration.zero) return null;
    return Text(
      slot?.text ??
          formatDuration(logged, showSeconds: watchShowSeconds(context)),
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        color: slot?.color ?? tokens.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _leading() {
    final w = widget;
    return LeadingSelectSlot(
      selecting: w.selecting,
      selected: w.selected,
      onSelectTap: w.onSelectTap,
      // Who the task is assigned to, as a tinted initials badge — the slot is
      // reserved on every row anyway, and it makes assigned vs unassigned
      // scannable without opening a task (invoiceninja/app#57). The name
      // itself lives in the opt-in `assigned_user` column and on the detail
      // screen; a tooltip here can't work, since hovering the slot swaps this
      // out for the selection checkbox.
      defaultChild: UserAvatar(
        userId: w.task.assignedUserId,
        companyId: w.companyId,
        // Solid on the wide table (5.1.30's look); the soft tint on a phone.
        solid: w.wide,
      ),
    );
  }
}
