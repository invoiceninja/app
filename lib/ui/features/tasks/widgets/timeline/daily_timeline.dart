import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/shortcut_hint_controller.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_entry_selection.dart';
import 'package:admin/ui/core/utils/fab_clearance.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/content_panel.dart';
import 'package:admin/ui/core/widgets/shortcut_hint_scope.dart';
import 'package:admin/ui/features/tasks/view_models/task_daily_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/lane_draft.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/new_entry_form.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';

/// The widest the Day view's lane is drawn: the room to its right is where
/// the New entry form opens, and where automatic timesheets' Activity lane
/// will go (docs/timeline-lane.md).
const double kDailyLaneMaxWidth = 760;

/// The Day view as a timeline: the focused day's lane in the white panel.
class DailyTimeline extends StatelessWidget {
  const DailyTimeline({
    super.key,
    required this.companyId,
    required this.wide,
    required this.edits,
    required this.military,
    required this.phone,
    required this.mayLog,
    required this.mayCreate,
    this.selection,
    this.splitRequest,
    this.marks = LaneMarks.none,
    this.suggestions = const [],
    this.drafts = const [],
    this.meetings,
    this.teaser = true,
  });

  /// The day's meetings from the device's calendar (docs/device-meetings.md):
  /// those to log drawn on the lane, a logged one's entry marked.
  final List<MeetingSuggestion> suggestions;

  /// Automatic timesheets' drafts for the day, while its column shows.
  final List<LaneDraft> drafts;

  /// Null where the platform has no device calendar.
  final DeviceMeetingsModel? meetings;

  /// Whether "See meetings to log" may show ([MeetingsLaneFrame.teaser]).
  final bool teaser;

  /// Time check's marks on the lane (docs/time-audit.md § Where Time check
  /// shows).
  final LaneMarks marks;

  /// The Day view's chosen entries: a Shift / ⌘ / Ctrl click on a block
  /// chooses one.
  final DayEntrySelection? selection;
  final ValueNotifier<({String taskId, TimeEntry entry})?>? splitRequest;

  /// Whether the screen shows its `+` (create_task).
  final bool mayCreate;

  /// Whether drawing on the lane opens New entry: the user may create a task
  /// or change one's time.
  final bool mayLog;

  final String companyId;
  final bool wide;
  final TimelineEdits edits;
  final bool military;

  /// 56 px an hour on a phone, 48 elsewhere.
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskDailyViewModel>();
    final services = context.read<Services>();
    bool canEdit(Task t) =>
        !t.isDeleted && TaskActions.canEditTask(services.auth.session.value, t);
    final meetings = this.meetings;
    final laneSuggestions = meetings == null
        ? const <LaneSuggestion>[]
        : [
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
          ];
    final logged = [
      for (final s in suggestions)
        if (s.state == MeetingState.logged || s.state == MeetingState.covered)
          s,
    ];
    return ShortcutHintScope(
      hints: [
        ShortcutHint(keys: [platformModifierLabel(), 'Z'], labelKey: 'undo'),
      ],
      child: ContentPanel(
        wide: wide,
        child: MeetingsLaneFrame(
          model: meetings,
          teaser: teaser,
          // The teaser and the refused line sit in the room beside the
          // lane, or above it where there is none.
          besideFrom: kDailyLaneMaxWidth + 320,
          lane: _lane(context, vm, canEdit, laneSuggestions, logged),
        ),
      ),
    );
  }

  Widget _lane(
    BuildContext context,
    TaskDailyViewModel vm,
    bool Function(Task) canEdit,
    List<LaneSuggestion> laneSuggestions,
    List<MeetingSuggestion> logged,
  ) {
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kDailyLaneMaxWidth),
        // Redrawn as entries are chosen, to mark them.
        child: ListenableBuilder(
          listenable: selection ?? vm,
          builder: (context, _) => TimelineLane(
            days: [vm.day],
            tasks: vm.laneTasks,
            canEdit: canEdit,
            military: military,
            hourHeight: phone ? 56 : 48,
            // Clear of the screen's `+`, which is drawn whenever a task can
            // be made — the same rule as the list's clearance.
            bottomClearance: mayCreate ? fabScrollClearance(context) : 0,
            onCommit: (block, edit, change) =>
                edits.commit(context, block, edit, change),
            onOpen: (task) => context.go('/tasks/${task.id}/edit'),
            onUndo: () => unawaited(edits.undoLast(context)),
            isChosen: selection == null
                ? null
                : (b) => selection!.contains(b.task.id, b.entry),
            onChoose: selection == null
                ? null
                : (b) => selection!.toggle(b.task.id, b.entry),
            splitRequest: splitRequest,
            marks: marks,
            suggestions: laneSuggestions,
            drafts: drafts,
            meetingMatch: logged.isEmpty
                ? null
                : (b) => meetingMatchFor(b, logged),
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
        ),
      ),
    );
  }
}
