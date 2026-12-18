import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/time_view_layouts.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/list/entity_create_fab.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/calendar_week_start.dart';
import 'package:admin/ui/features/shell/widgets/app_drawer.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/utils/fab_clearance.dart';
import 'package:admin/ui/core/widgets/content_panel.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/domain/tasks/time_audit.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_card.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart';
import 'package:admin/ui/features/tasks/view_models/task_daily_view_model.dart';
import 'package:admin/ui/features/tasks/views/task_list_screen.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_entry_selection.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_selection_bar.dart';
import 'package:admin/ui/features/tasks/widgets/daily/task_daily_actions.dart';
import 'package:admin/ui/features/tasks/widgets/daily/task_daily_entry_row.dart';
import 'package:admin/ui/features/tasks/widgets/daily/task_daily_header.dart';
import 'package:admin/ui/features/tasks/widgets/task_filter_bar.dart';
import 'package:admin/ui/features/tasks/widgets/task_filters_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/tasks_view_toggle.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/daily_timeline.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show LaneMarks;
import 'package:admin/utils/formatting.dart';

/// Daily timeline view: a single day's time entries across all tasks, with
/// start/stop, log-time, and duplicate-yesterday. Mirrors the kanban-screen
/// shape (own VM, company-switch rebuild, shared AppBar toggle).
class TaskDailyScreen extends StatefulWidget {
  const TaskDailyScreen({super.key, this.focusDate});

  /// Seeds the focused day (from `?date=`); null defaults to today.
  final Date? focusDate;

  @override
  State<TaskDailyScreen> createState() => _TaskDailyScreenState();
}

class _TaskDailyScreenState extends State<TaskDailyScreen> {
  late final Services _services;
  late String _companyId;
  late TaskDailyViewModel _vm;
  late TimelineEdits _edits;

  /// Time check for the active company: null until it ships.
  TimeCheckModel? _timeCheck;

  /// The Time check card, and the fix, under the pointer: the lane outlines
  /// the one and previews the other.
  final ValueNotifier<TimeAuditIssue?> _checkFocus = ValueNotifier(null);
  final ValueNotifier<({TimeAuditIssue issue, String fix})?> _checkPreview =
      ValueNotifier(null);

  /// Time check's "This week" start: the Week view's
  /// (`calendarFirstDayOfWeek`), set once localizations and the formatter are
  /// known.
  int _weekStart = 0;

  /// The entries chosen for the selection bar (docs/entry-bulk-edit.md § The
  /// Day view chooses across tasks); cleared on another day or company.
  final DayEntrySelection _selection = DayEntrySelection();
  final ValueNotifier<({String taskId, TimeEntry entry})?> _splitRequest =
      ValueNotifier(null);
  Date? _selectionDay;
  Formatter? _formatter;

  /// [_mayCreateTask] as of the last session this State built against, so a
  /// same-company session that flips it — the background `/refresh` healing
  /// cached permissions — rebuilds; see `_onSessionChanged`.
  late bool _builtMayCreateTask;

  /// The `+`, Log time and Duplicate yesterday are hidden, not greyed, from a
  /// user without `create_task` — the list view's rule (`mayCreateEntity`).
  /// Read live, so a company switch re-resolves it.
  bool get _mayCreateTask {
    final me = _services.auth.session.value?.currentCompany;
    return mayCreateEntity(
      EntityType.task,
      can: (p) => me?.can(p) ?? false,
      isAdmin: me?.isAdmin == true || me?.isOwner == true,
    );
  }

  /// Whether the user may change some task's time: drawing a block on the
  /// timeline logs onto one, or makes one with [_mayCreateTask].
  bool get _mayEditTask {
    final me = _services.auth.session.value?.currentCompany;
    return me?.isAdmin == true ||
        me?.isOwner == true ||
        (me?.can('edit_task') ?? false);
  }

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _companyId = _services.auth.session.value!.currentCompanyId;
    _formatter = _services.formatterIfReady(_companyId);
    _vm = TaskDailyViewModel(
      repo: _services.tasks,
      companyId: _companyId,
      focusDay: widget.focusDate,
    );
    _edits = _timelineEdits();
    _timeCheck = buildTimeCheckModel(
      _services,
      _companyId,
      firstDayOfWeek: () => _weekStart,
    );
    _services.auth.session.addListener(_onSessionChanged);
    _listenForHoverReset();
    _builtMayCreateTask = _mayCreateTask;
    _resolveFormatter();
  }

  Future<void> _resolveFormatter() async {
    final forCompany = _companyId;
    final f = await _services.formatterFor(forCompany);
    if (!mounted || forCompany != _companyId) return;
    setState(() {
      _formatter = f;
      _weekStart = calendarFirstDayOfWeek(context, f);
      _edits = _timelineEdits();
    });
  }

  TimelineEdits _timelineEdits() => TimelineEdits(
    services: _services,
    companyId: _companyId,
    military: _formatter?.settings.enableMilitaryTime ?? false,
  );

  TimeViewLayouts get _layouts => TimeViewLayouts.parse(
    _services.devicePrefs.read(DevicePrefKeys.timeViewLayouts),
  );

  void _setTimeline(bool timeline) => unawaited(
    _services.devicePrefs.write(
      DevicePrefKeys.timeViewLayouts,
      _layouts.withDaily(timeline).encode(),
    ),
  );

  void _onSessionChanged() {
    final s = _services.auth.session.value;
    if (s == null) return;
    if (s.currentCompanyId == _companyId) {
      // Same company, maybe new permissions (cold start restores cached ones
      // and `/refresh` heals them in the background): a flipped
      // `create_task` has to rebuild, or a hidden `+` stays hidden.
      final mayCreate = _mayCreateTask;
      if (mayCreate != _builtMayCreateTask) {
        setState(() => _builtMayCreateTask = mayCreate);
      }
      return;
    }
    final old = _vm;
    final oldCheck = _timeCheck;
    _companyId = s.currentCompanyId;
    _formatter = _services.formatterIfReady(_companyId);
    setState(() {
      _vm = TaskDailyViewModel(repo: _services.tasks, companyId: _companyId);
      _timeCheck = buildTimeCheckModel(
        _services,
        _companyId,
        firstDayOfWeek: () => _weekStart,
      );
      _selection.clear();
      _edits = _timelineEdits();
      _builtMayCreateTask = _mayCreateTask;
    });
    old.dispose();
    oldCheck?.dispose();
    _clearCheckHover();
    _listenForHoverReset();
    _resolveFormatter();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _weekStart = calendarFirstDayOfWeek(context, _formatter);
  }

  @override
  void dispose() {
    _services.auth.session.removeListener(_onSessionChanged);
    _selection.dispose();
    _splitRequest.dispose();
    _checkFocus.dispose();
    _checkPreview.dispose();
    _vm.dispose();
    _timeCheck?.dispose();
    super.dispose();
  }

  /// The single call site per screen: the AppBar's filter action and the chip
  /// strip's chips both route here, so the sheet's arguments cannot drift
  /// between them.
  void _openFilters() =>
      openTaskFilters(context, filters: _vm, companyId: _companyId);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _services.devicePrefs,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // One gate, all of this screen's consumers of it — the AppBar's
        // flavour, its filter action, the bar's own layout and, on the three
        // time-oriented views, the view header. `Scaffold.appBar` is built
        // outside the body so the bar can never inform it, and two gates
        // disagree in the 600-832 px band; see `taskFiltersInline`. Same shape
        // as `EntityListScreenScaffold`, which reads `wide` here too.
        final wide = Breakpoints.isWide(constraints);
        final inline = taskFiltersInline(
          paneWidth: constraints.maxWidth,
          isPhone: Breakpoints.isPhone(context),
        );
        final timeline = _layouts.showsTimeline(constraints.maxWidth);
        return Scaffold(
          appBar: buildTasksViewAppBar(
            context,
            TasksViewMode.daily,
            wide: wide,
            // Both null while the pickers render inline — a second entry point
            // there would be redundant chrome over the row itself.
            filters: inline ? null : _vm,
            onEditFilters: _openFilters,
          ),
          // The drawer itself — the AppBar's hamburger needs something to
          // open. Mirrors `EntityListScreenScaffold`, which attaches it the
          // same way for the list view.
          drawer: Breakpoints.isGlobalNavVisible(context)
              ? null
              : const AppDrawer(),
          floatingActionButton: _mayCreateTask
              ? EntityCreateFab(
                  labelKey: 'new_task',
                  onPressed: () => goToCreateRoute(context, '/tasks/new'),
                )
              : null,
          body: ChangeNotifierProvider<TaskDailyViewModel>.value(
            value: _vm,
            child: Column(
              children: [
                TaskFilterBar(
                  filters: _vm,
                  companyId: _companyId,
                  inline: inline,
                  onEditFilters: _openFilters,
                ),
                ListenableBuilder(
                  listenable: Listenable.merge([_selection, _vm]),
                  builder: (context, _) {
                    // Another day ends the choice.
                    if (_selectionDay != _vm.day) {
                      _selectionDay = _vm.day;
                      if (_selection.isNotEmpty) {
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _selection.clear(),
                        );
                      }
                    }
                    // An entry changed or gone since it was chosen drops out.
                    if (_selection.isNotEmpty &&
                        _selection.groups(_vm.laneTasks).isEmpty) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _selection.retainOnly(_vm.laneTasks),
                      );
                    }
                    if (_selection.groups(_vm.laneTasks).isNotEmpty) {
                      return DaySelectionBar(
                        selection: _selection,
                        tasks: _vm.laneTasks,
                        companyId: _companyId,
                        edits: _edits,
                        formatter: _formatter,
                        onSplit: timeline
                            ? (task, entry) => _splitRequest.value = (
                                taskId: task.id,
                                entry: entry,
                              )
                            : null,
                      );
                    }
                    return TaskDailyHeader(
                      formatter: _formatter,
                      wide: wide,
                      mayCreate: _mayCreateTask,
                      timeline: timeline,
                      onTimeline: _setTimeline,
                    );
                  },
                ),
                Expanded(
                  child: _withTimeCheck(
                    context,
                    paneWidth: constraints.maxWidth,
                    content: timeline
                        ? _laneMarked(
                            (marks) => DailyTimeline(
                              marks: marks,
                              companyId: _companyId,
                              wide: wide,
                              edits: _edits,
                              mayLog: _mayCreateTask || _mayEditTask,
                              mayCreate: _mayCreateTask,
                              military:
                                  _formatter?.settings.enableMilitaryTime ??
                                  false,
                              phone: Breakpoints.isPhone(context),
                              selection: _selection,
                              splitRequest: _splitRequest,
                            ),
                          )
                        : _DailyList(
                            formatter: _formatter,
                            companyId: _companyId,
                            mayCreate: _mayCreateTask,
                            wide: wide,
                            selection: _selection,
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// A pointer leaving a card that a fix just removed never says so, and an
  /// Undo brings the same issue back: so any change to the tasks or the day
  /// ends the outline and the preview.
  void _clearCheckHover() {
    _checkFocus.value = null;
    _checkPreview.value = null;
  }

  void _listenForHoverReset() {
    _vm.addListener(_clearCheckHover);
    _timeCheck?.addListener(_clearCheckHover);
  }

  /// [lane] with Time check's marks for the focused day: overlaps striped,
  /// the card under the pointer outlined, its fix previewed.
  Widget _laneMarked(Widget Function(LaneMarks marks) lane) {
    final model = _timeCheck;
    if (model == null) return lane(LaneMarks.none);
    return ListenableBuilder(
      listenable: Listenable.merge([model, _vm, _checkFocus, _checkPreview]),
      builder: (context, _) {
        if (!model.enabled || !model.hasLoaded) return lane(LaneMarks.none);
        return lane(
          timeCheckLaneMarks(
            context,
            // Every issue touching the day, an overlap from last night
            // included, whatever the panel's range.
            model.between(_vm.day, _vm.day).issues,
            military: _formatter?.settings.enableMilitaryTime ?? false,
            focus: _checkFocus.value,
            preview: _checkPreview.value,
          ),
        );
      },
    );
  }

  /// Time check beside [content] where the pane has room for its panel,
  /// else its banner above it (docs/time-audit.md § Where Time check shows).
  ///
  /// One shape in every case, so [content] keeps its place in the tree and
  /// the lane its scroll and drag across the 1080 px line or the setting.
  Widget _withTimeCheck(
    BuildContext context, {
    required double paneWidth,
    required Widget content,
  }) {
    final model = _timeCheck;
    Widget layout() {
      final on = model != null && model.enabled;
      final panel = on && paneWidth >= kTimeCheckPanelMinPane;
      final military = _formatter?.settings.enableMilitaryTime ?? false;
      return Column(
        children: [
          if (on && !panel) TimeCheckBanner(model: model, day: _vm.day),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: content),
                if (panel)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      top: 12,
                      end: 16,
                      bottom: 12,
                    ),
                    child: SizedBox(
                      width: kTimeCheckPanelWidth,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: TimeCheckPanel(
                          model: model,
                          actions: TimeCheckActions(
                            edits: _edits,
                            model: model,
                          ),
                          day: _vm.day,
                          military: military,
                          formatter: _formatter,
                          touch: Env.isTouchPrimary,
                          onOpenDay: _vm.goTo,
                          onFocus: (i) => _checkFocus.value = i,
                          onHoverFix: (i, fix) => _checkPreview.value =
                              fix == null ? null : (issue: i, fix: fix),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }

    if (model == null) return layout();
    return ListenableBuilder(
      listenable: Listenable.merge([model, _vm]),
      builder: (context, _) => layout(),
    );
  }
}

class _DailyList extends StatelessWidget {
  const _DailyList({
    required this.companyId,
    required this.mayCreate,
    required this.wide,
    required this.selection,
    this.formatter,
  });

  final DayEntrySelection selection;

  final String companyId;
  final Formatter? formatter;

  /// The screen's pane bool — picks the panel's inset ([ContentPanel.wide]).
  final bool wide;

  /// Whether the user holds `create_task`. Without it the screen has no `+`,
  /// so there is nothing to scroll clear of, and the empty day offers no
  /// Log time — it opens a new-task draft.
  final bool mayCreate;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskDailyViewModel>();
    final rows = vm.rows;
    if (rows.isEmpty) {
      // A filtered day that yields nothing is not an empty day, and the generic
      // copy plus a `Log time` button is a dead end twice over: nothing says a
      // filter is responsible, and the entry that button creates may be hidden
      // by that same filter the moment it is saved. Same escape hatch
      // `EntityListScreenScaffold._emptyState` gives every entity list, and the
      // same two existing Transifex keys — but *not* by inheriting it: these
      // four custom views never go through that scaffold at all, and the
      // entities its comment lists as having fallen through are entity lists,
      // the Tasks *list* among them. This is a fourth hand-rolled copy of that
      // decision, which is why the predicate below can be the honest one.
      // It matters more now that the pickers collapse: they used to be the
      // explanation, sitting directly above the emptiness.
      //
      // Gated on `hasFilteredOutRows`, never on `filtersActive`: a day with
      // nothing logged is equally empty either way, and that user would be sent
      // to clear a filter that reveals nothing while losing the `Log time`
      // action they actually came for.
      if (vm.hasFilteredOutRows) {
        return EmptyState(
          icon: Icons.filter_alt_off_outlined,
          title: context.tr('no_records_found'),
          action: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: vm.clearFilters,
            icon: const Icon(Icons.close),
            label: Text(context.tr('clear_filters')),
          ),
        );
      }
      return EmptyState(
        icon: Icons.schedule_outlined,
        title: context.tr('no_records_found'),
        action: mayCreate
            ? FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: () =>
                    TaskDailyActions.logTime(context, vm.companyId, vm.day),
                icon: const Icon(Icons.add, size: 18),
                label: Text(context.tr('log_time')),
              )
            : null,
      );
    }
    final tokens = context.inTheme;
    // The day's entries sit in the white panel a standalone entity list draws
    // its rows in (docs/tasks-views.md § The time views sit in a white panel);
    // an empty day keeps its bare `EmptyState` above, as an empty list does.
    // The panel owns the bottom safe inset and hands the list none, so the
    // clearance below is the `+` alone.
    return ContentPanel(
      wide: wide,
      child: ListView.separated(
        addAutomaticKeepAlives: false,
        // Clear the screen's `+` (invoiceninja/app#167). Inside the scroll
        // view rather than around it, so rows travel *through* the padded region
        // instead of stopping short of it. `fabScrollClearance` carries the
        // bottom safe inset — zero here, under the panel — which a non-null
        // padding turns off, so with no `+` it is `null`, never
        // `EdgeInsets.zero`.
        padding: mayCreate
            ? EdgeInsets.only(bottom: fabScrollClearance(context))
            : null,
        itemCount: rows.length,
        separatorBuilder: (_, _) => Divider(height: 1, color: tokens.border),
        itemBuilder: (context, i) {
          final row = rows[i];
          return ListenableBuilder(
            listenable: selection,
            builder: (context, _) => TaskDailyEntryRow(
              task: row.task,
              entry: row.entry,
              companyId: companyId,
              formatter: formatter,
              selected: selection.contains(row.task.id, row.entry),
              anyChosen: selection.isNotEmpty,
              onChoose: canChooseEntry(context, row.task)
                  ? () => selection.toggle(row.task.id, row.entry)
                  : null,
            ),
          );
        },
      ),
    );
  }
}
