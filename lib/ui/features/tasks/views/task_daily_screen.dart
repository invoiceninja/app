import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/domain/tasks/time_view_layouts.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/list/entity_create_fab.dart';
import 'package:admin/ui/core/list/scroll_aware_fab.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/calendar_week_start.dart';
import 'package:admin/ui/core/utils/in_front.dart';
import 'package:admin/ui/features/shell/widgets/app_drawer.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/utils/fab_clearance.dart';
import 'package:admin/ui/core/widgets/content_panel.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/task_day.dart' show entriesOnDay;
import 'package:admin/domain/tasks/time_audit.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart'
    show TimeSpan, subtractSpans;
import 'package:admin/ui/features/shell/widgets/switch_company_guarded.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/assign_draft_dialog.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_discovery_card.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_column.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_sheet.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/lane_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_builder.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_card.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart';
import 'package:admin/ui/features/tasks/view_models/task_daily_view_model.dart';
import 'package:admin/ui/features/tasks/views/task_list_screen.dart';
import 'package:admin/ui/features/tasks/widgets/edit/entry_bulk_dialogs.dart'
    show showSplitEntryDialog;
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

  /// Meetings from the device's calendar (docs/device-meetings.md): null
  /// where the platform has none.
  DeviceMeetingsModel? _meetings;

  /// The day's drafts, only where automatic timesheets ships.
  TimesheetDraftsModel? _drafts;
  Date? _meetingsDay;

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

  /// The `+`, hidden while the day's entries scroll down.
  final FabScrollVisibility _fabVisibility = FabScrollVisibility();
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
    _meetings = buildDeviceMeetingsModel(_services)
      ?..addListener(_feedMeetings);
    if (_autoTimesheets case final auto?) {
      auto.consent.addListener(_showDrafts);
      _services.draftsReview.addListener(_onReview);
      WidgetsBinding.instance.addPostFrameCallback((_) => _onReview());
    }
    _vm.addListener(_onDayForMeetings);
    _onDayForMeetings();
    _resolveFormatter();
  }

  /// The day's drafts, made only once the user has consented: nothing is read
  /// for anyone else.
  void _showDrafts() {
    if (!mounted || !(_autoTimesheets?.consented ?? false)) return;
    final made = _drafts == null;
    (_drafts ??= buildTimesheetDraftsModel(
      _services,
      meetingEvents: _meetingsToDraft,
      meetingsChanged: _fed,
      markLogged: _meetings?.markLogged,
      unmarkLogged: _meetings?.unmarkLogged,
    )).show(companyId: _companyId, day: _vm.day);
    // Listened to from here on.
    if (made) setState(() {});
  }

  /// The evening reminder was clicked: its day, and the keys on its drafts.
  void _onReview() {
    // Not behind a dialog or in a tab at the back: the keys would act on a
    // draft nobody sees. It is asked again once this is in front.
    if (!mounted || _drafts == null || !_inFront) return;
    final day = _services.draftsReview.take();
    if (day == null) return;
    _vm.goTo(day);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_inFront) return;
      _roomy && _draftsSheet == null
          ? _drafts?.focusColumn()
          : unawaited(_openDrafts());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Whether this is what the user sees, but for its own drafts sheet.
  bool get _inFront => (_draftsSheet?.isCurrent ?? false) || isInFront(context);

  /// Whether the drafts have a column beside the day, as last laid out.
  bool _roomy = false;

  /// Reads the device calendar for the day in view, when it changes.
  void _onDayForMeetings() {
    _showDrafts();
    _feedMeetings();
    final m = _meetings;
    if (m == null || _meetingsDay == _vm.day) return;
    _meetingsDay = _vm.day;
    unawaited(
      m.load(
        _vm.day,
        companyId: _companyId,
        userId: _services.auth.session.value?.userId,
      ),
    );
  }

  List<DeviceEvent> _meetingsToDraft(Date day) => day != _vm.day
      ? const []
      : _meetings?.toDraft(
              day,
              _suggestions(),
              handled: (e) => _drafts?.handledPartOf(e, day) ?? false,
            ) ??
            const [];

  /// The meetings the drafts were last told of.
  final ValueNotifier<List<Object>> _fed = ValueNotifier(const []);

  void _feedMeetings() {
    if (!mounted || _drafts == null) return;
    final now = <Object>[
      for (final e in _meetingsToDraft(_vm.day))
        (e.logKey, e.title, e.start, e.end, e.response),
    ];
    if (!listEquals(now, _fed.value)) _fed.value = now;
  }

  /// [_suggestions] less those the day's drafts speak for.
  List<MeetingSuggestion> _offered() {
    final drafted =
        _shownDrafts()?.meetingKeys ??
        _drafts?.meetingsHandled ??
        const <String>{};
    return [
      for (final s in _suggestions())
        if (s.state == MeetingState.logged || !drafted.contains(s.event.logKey))
          s,
    ];
  }

  /// The day's meetings, from the user's own entries and the tasks.
  List<MeetingSuggestion> _suggestions() {
    final m = _meetings;
    if (m == null) return const [];
    // The company's tasks, unfiltered: a filter never un-logs a meeting.
    return m.suggestions(
      tasks: _vm.allTasks,
      userId: _services.auth.session.value?.userId ?? '',
      companyId: _companyId,
    );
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
    // It shows times as the company does.
    _draftsSheet?.changedExternalState();
  }

  TimelineEdits _timelineEdits() => TimelineEdits(
    services: _services,
    companyId: _companyId,
    military: _formatter?.settings.enableMilitaryTime ?? false,
  );

  TimeViewLayouts get _layouts => TimeViewLayouts.parse(
    _services.devicePrefs.read(DevicePrefKeys.timeViewLayouts),
  );

  /// Drawn here: the store says nothing of a write to who made it.
  void _setTimeline(bool timeline) => setState(
    () => unawaited(
      _services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        _layouts.withDaily(timeline).encode(),
      ),
    ),
  );

  /// The day to stay on through a switch of company, which otherwise starts
  /// at today.
  Date? _keepDay;

  Future<void> _switchFromDrafts(String companyId, String name) async {
    _keepDay = _vm.day;
    try {
      await switchCompanyGuarded(context, companyId, companyName: name);
    } finally {
      _keepDay = null;
    }
  }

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
    old.removeListener(_onDayForMeetings);
    _meetingsDay = null;
    setState(() {
      _vm = TaskDailyViewModel(
        repo: _services.tasks,
        companyId: _companyId,
        focusDay: _keepDay,
      );
      _vm.addListener(_onDayForMeetings);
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
    _onDayForMeetings();
    _resolveFormatter();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _weekStart = calendarFirstDayOfWeek(context, _formatter);
    // Back in front, perhaps ([_inFront] is told by both).
    if (_autoTimesheets != null && TickerMode.valuesOf(context).enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onReview());
    }
  }

  @override
  void dispose() {
    _services.auth.session.removeListener(_onSessionChanged);
    _selection.dispose();
    _splitRequest.dispose();
    _fabVisibility.dispose();
    _checkFocus.dispose();
    _checkPreview.dispose();
    _vm.removeListener(_onDayForMeetings);
    _vm.dispose();
    _timeCheck?.dispose();
    _meetings?.removeListener(_feedMeetings);
    _meetings?.dispose();
    if (_autoTimesheets case final auto?) {
      auto.consent.removeListener(_showDrafts);
      _services.draftsReview.removeListener(_onReview);
    }
    _drafts?.dispose();
    _fed.dispose();
    // It is on the root navigator, which may outlive this screen.
    if (_draftsSheet case final sheet?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (sheet.isActive) sheet.navigator?.removeRoute(sheet);
      });
    }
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
              ? ScrollAwareFab(
                  visibility: _fabVisibility,
                  child: EntityCreateFab(
                    labelKey: 'new_task',
                    onPressed: () => goToCreateRoute(context, '/tasks/new'),
                  ),
                )
              : null,
          body: ChangeNotifierProvider<TaskDailyViewModel>.value(
            value: _vm,
            child: FabScrollListener(
              visibility: _fabVisibility,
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
                      return _withMeetingsCount(
                        (count) => _withDrafts(
                          (drafts) => TaskDailyHeader(
                            formatter: _formatter,
                            wide: wide,
                            mayCreate: _mayCreateTask,
                            timeline: timeline,
                            onTimeline: _setTimeline,
                            meetingsToLog: count,
                            inDrafts: drafts?.total ?? Duration.zero,
                          ),
                        ),
                      );
                    },
                  ),
                  Expanded(
                    child: _withTimeCheck(
                      context,
                      paneWidth: constraints.maxWidth,
                      content: timeline
                          ? _laneMarked(
                              (marks) => _withMeetings(
                                timeline: true,
                                paneWidth: constraints.maxWidth,
                                wide: wide,
                                child: (suggestions, _) => _withDrafts(
                                  (drafts) => DailyTimeline(
                                    drafts: drafts == null
                                        ? const []
                                        : laneDraftsOf(
                                            context,
                                            drafts,
                                            onOpened:
                                                constraints.maxWidth >=
                                                    kTimeCheckPanelMinPane
                                                ? null
                                                : () =>
                                                      unawaited(_openDrafts()),
                                          ),
                                    suggestions: suggestions,
                                    meetings: _meetings,
                                    teaser: !_offersTimesheets(
                                      constraints.maxWidth,
                                    ),
                                    marks: marks,
                                    companyId: _companyId,
                                    wide: wide,
                                    edits: _edits,
                                    mayLog: _mayCreateTask || _mayEditTask,
                                    mayCreate: _mayCreateTask,
                                    military:
                                        _formatter
                                            ?.settings
                                            .enableMilitaryTime ??
                                        false,
                                    phone: Breakpoints.isPhone(context),
                                    selection: _selection,
                                    splitRequest: _splitRequest,
                                  ),
                                ),
                              ),
                            )
                          : _withMeetings(
                              timeline: false,
                              paneWidth: constraints.maxWidth,
                              wide: wide,
                              child: (_, header) => _DailyList(
                                header: header,
                                formatter: _formatter,
                                companyId: _companyId,
                                mayCreate: _mayCreateTask,
                                wide: wide,
                                selection: _selection,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The header with the day's count of meetings to log.
  Widget _withMeetingsCount(Widget Function(int count) header) {
    final m = _meetings;
    if (m == null) return header(0);
    return ListenableBuilder(
      listenable: Listenable.merge([m, _drafts]),
      builder: (context, _) => header(
        _offered()
            .where(
              (s) =>
                  s.state == MeetingState.toLog ||
                  s.state == MeetingState.maybe,
            )
            .length,
      ),
    );
  }

  /// [child] with the day's meetings: on the list, the teaser, the refused
  /// line or the Meetings to log card as a card above the entries' panel
  /// ([child]'s header, null when there is nothing); on the timeline, the suggestions
  /// [child] draws in the lane.
  ///
  /// The teaser waits while automatic timesheets is offered beside it
  /// ([_offersTimesheets], read again here whenever it can change): both ask
  /// for the calendar.
  Widget _withMeetings({
    required bool timeline,
    required double paneWidth,
    required bool wide,
    required Widget Function(
      List<MeetingSuggestion> suggestions,
      Widget? header,
    )
    child,
  }) {
    final m = _meetings;
    if (m == null) return child(const [], null);
    final auto = _autoTimesheets;
    return ListenableBuilder(
      listenable: Listenable.merge([
        m,
        _vm,
        _drafts,
        if (auto != null) ...[
          auto.discoveryHidden,
          auto.tracking,
          auto.consent,
        ],
      ]),
      builder: (context, _) {
        final suggestions = _offered();
        if (timeline) return child(suggestions, null);
        final shows =
            (m.phase == MeetingsPhase.teaser &&
                !_offersTimesheets(paneWidth)) ||
            m.phase == MeetingsPhase.denied ||
            (m.phase == MeetingsPhase.meetings && suggestions.isNotEmpty);
        if (!shows) return child(suggestions, null);
        final userId = _services.auth.session.value?.userId ?? '';
        return child(
          suggestions,
          MeetingsSection(
            model: m,
            companyId: _companyId,
            suggestions: suggestions,
            rows: DeviceMeetingsModel.ownRows(
              entriesOnDay(_vm.allTasks, _vm.day),
              userId,
            ).toList(),
            tasks: _vm.allTasks,
            military: _formatter?.settings.enableMilitaryTime ?? false,
            touch: Env.isTouchPrimary,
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

  /// Automatic timesheets' controls, only where the feature ships: a
  /// `Services` fake never sees the call.
  AutoTimesheetsControls? get _autoTimesheets =>
      kAutoTimesheetsShipped && autoTimesheetsPlatformSupported
      ? _services.autoTimesheets
      : null;

  /// Whether the side column has the card that offers it: not beside drafts,
  /// which stay while recording is off.
  bool _offersTimesheets(double paneWidth) =>
      paneWidth >= kTimeCheckPanelMinPane &&
      (_autoTimesheets?.offerDiscovery ?? false) &&
      _shownDrafts() == null;

  /// The Drafts column, [onClose] where it is the sheet's.
  Widget _draftsColumn(
    TimesheetDraftsModel drafts,
    AutoTimesheetsControls auto, {
    VoidCallback? onClose,
  }) => DraftsColumn(
    model: drafts,
    onClose: onClose,
    // As the header under it.
    dayLabel: (day) => _formatter?.date(day.toIso()) ?? day.toIso(),
    controls: auto,
    toasts: _services.toasts,
    military: _formatter?.settings.enableMilitaryTime ?? false,
    onSwitchCompany: _switchFromDrafts,
    backlog: _services.timesheetsBacklog,
    onShowDay: _vm.goTo,
    askDestination: (context, row, {logs}) => showAssignDraftDialog(
      context,
      services: _services,
      row: row,
      logs: logs,
    ),
    askSplit: (context, row) async {
      final halves = await showSplitEntryDialog(
        context,
        log: [
          TimeEntry(start: row.spans.first.start, stop: row.spans.last.end),
        ],
        index: 0,
        formatter: _formatter,
        worked: (from, to) => subtractSpans(
          [(start: from, end: to)],
          _breaksOf(row),
        ).fold(0, (sum, s) => sum + s.end.difference(s.start).inMinutes),
      );
      return halves?.first.stop;
    },
  );

  /// The sheet the drafts are in, while it is open.
  DialogRoute<void>? _draftsSheet;

  /// Opens the drafts over the day, where there is no room beside it.
  Future<void> _openDrafts() async {
    final auto = _autoTimesheets;
    if (_draftsSheet != null || _drafts == null || auto == null) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    late final DialogRoute<void> sheet;
    sheet = draftsSheetRoute(
      context,
      (_) => _draftsColumn(
        _drafts!,
        auto,
        onClose: () {
          if (sheet.isCurrent) {
            navigator.pop();
          } else if (sheet.isActive) {
            navigator.removeRoute(sheet);
          }
        },
      ),
    );
    setState(() => _draftsSheet = sheet);
    await navigator.push(sheet);
    if (mounted) setState(() => _draftsSheet = null);
  }

  /// The day's drafts, while there is anything to show of them.
  TimesheetDraftsModel? _shownDrafts() {
    final auto = _autoTimesheets;
    final drafts = _drafts;
    return auto != null &&
            drafts != null &&
            auto.consented &&
            (auto.tracking.value || drafts.hasSomething)
        ? drafts
        : null;
  }

  /// [child] with [_shownDrafts], again whenever they change. One shape where
  /// the feature ships, so consenting keeps the lane's scroll.
  Widget _withDrafts(Widget Function(TimesheetDraftsModel? drafts) child) {
    final auto = _autoTimesheets;
    if (auto == null) return child(null);
    return ListenableBuilder(
      listenable: Listenable.merge([?_drafts, auto.tracking, auto.consent]),
      builder: (context, _) => child(_shownDrafts()),
    );
  }

  /// The time between [row]'s first start and last end that it leaves out.
  static List<TimeSpan> _breaksOf(DraftRow row) => subtractSpans([
    (start: row.spans.first.start, end: row.spans.last.end),
  ], row.spans);

  /// Time check beside [content] where the pane has room for its panel,
  /// else its banner above it (docs/time-audit.md § Where Time check shows).
  /// The side column also offers automatic timesheets (design 1a) until it is
  /// turned on, declined or closed.
  ///
  /// One shape in every case, so [content] keeps its place in the tree and
  /// the lane its scroll and drag across the 1080 px line or the setting.
  Widget _withTimeCheck(
    BuildContext context, {
    required double paneWidth,
    required Widget content,
  }) {
    final model = _timeCheck;
    final auto = _autoTimesheets;
    Widget layout() {
      final on = model != null && model.enabled;
      final roomy = _roomy = paneWidth >= kTimeCheckPanelMinPane;
      final panel = on && roomy;
      final discovery = _offersTimesheets(paneWidth);
      final shown = _shownDrafts();
      // One list at a time: the window can be widened under the sheet.
      final drafts = roomy && _draftsSheet == null ? shown : null;
      final military = _formatter?.settings.enableMilitaryTime ?? false;
      return Column(
        children: [
          if (on && !panel) TimeCheckBanner(model: model, day: _vm.day),
          if (shown != null && !roomy)
            DraftsBar(
              model: shown,
              onOpen: () => unawaited(_openDrafts()),
              recorder: _autoTimesheets?.recorder,
              backlog: _services.timesheetsBacklog,
              dayLabel: (day) => _formatter?.date(day.toIso()) ?? day.toIso(),
              military: _formatter?.settings.enableMilitaryTime ?? false,
            ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: content),
                if (panel || discovery || drafts != null)
                  Padding(
                    // The panel ends above the New Task button, which
                    // floats over this corner and would cover its footer.
                    padding: EdgeInsetsDirectional.only(
                      top: 12,
                      end: 16,
                      bottom: _mayCreateTask ? fabScrollClearance(context) : 12,
                    ),
                    child: SizedBox(
                      width: kTimeCheckPanelWidth,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: DaySideColumn(
                          drafts: drafts != null && auto != null
                              ? _draftsColumn(drafts, auto)
                              : null,
                          banner:
                              panel &&
                                  (drafts != null || discovery) &&
                                  model.hasLoaded &&
                                  model.audit.issues.isNotEmpty
                              ? TimeCheckBanner(model: model, day: _vm.day)
                              : null,
                          offer: discovery
                              ? AutoTimesheetsDiscoveryCard(controls: auto!)
                              : null,
                          panel: panel
                              ? TimeCheckPanel(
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
                                )
                              : null,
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

    if (model == null && auto == null) return layout();
    return ListenableBuilder(
      listenable: Listenable.merge([
        ?model,
        _vm,
        if (auto != null) ...[
          auto.discoveryHidden,
          ?_drafts,
          auto.tracking,
          auto.consent,
        ],
      ]),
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
    this.header,
  });

  final DayEntrySelection selection;

  /// The meetings from the device's calendar (docs/device-meetings.md): a
  /// card above the entries' panel, scrolling with it.
  final Widget? header;

  final String companyId;
  final Formatter? formatter;

  /// The screen's pane bool — picks the panel's inset ([ContentPanel.wide]).
  final bool wide;

  /// Whether the user holds `create_task`. Without it the screen has no `+`,
  /// so there is nothing to scroll clear of, and the empty day offers no
  /// Log time — it opens a new-task draft.
  final bool mayCreate;

  /// The entries' panel as slivers, in one scroll with the meetings card
  /// above it when there is one (docs/device-meetings.md): a card coming or
  /// going keeps the scroll view and its position. As [ContentPanel] draws
  /// it: inset, the surface fill and border, rounded and anti-aliased at the
  /// corners (each row's ink on its own transparent `Material`, the end
  /// rows clipped to the corners), the bottom safe inset paid once, and at
  /// least as tall as the pane leaves it. On a phone it runs to the bottom of
  /// the screen ([ContentPanel.runsToEdge]) and its foot pays the inset;
  /// elsewhere the margin does.
  Widget _panel(
    BuildContext context,
    List<({Task task, TimeEntry entry})> rows,
  ) {
    final tokens = context.inTheme;
    final side = ContentPanel.sideOf(wide: wide);
    final toEdge = ContentPanel.runsToEdge(context, wide: wide);
    final inset = MediaQuery.paddingOf(context).bottom;
    // The foot or the margin carries the safe inset, never both.
    final bottom = toEdge ? 0.0 : ContentPanel.bottomOf(context, wide: wide);
    final clearance =
        (mayCreate ? fabScrollClearance(context) - inset : 0.0) +
        (toEdge ? inset : 0.0);
    const radius = Radius.circular(InRadii.r3);
    Widget clipped(int i, Widget row) {
      final first = i == 0;
      final last = i == rows.length - 1;
      final child = Material(type: MaterialType.transparency, child: row);
      if (!first && !last) return child;
      return ClipRRect(
        borderRadius: BorderRadius.vertical(
          top: first ? radius : Radius.zero,
          bottom: last && !toEdge ? radius : Radius.zero,
        ),
        child: child,
      );
    }

    return SliverPadding(
      key: const ValueKey('daily-entries'),
      padding: EdgeInsetsDirectional.fromSTEB(side, 0, side, bottom),
      sliver: DecoratedSliver(
        decoration: ContentPanelCard.decorationOf(tokens, toBottomEdge: toEdge),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverList.separated(
              addAutomaticKeepAlives: false,
              itemCount: rows.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: tokens.border),
              itemBuilder: (context, i) => clipped(i, _row(context, rows[i])),
            ),
            // Clear of the `+`, and down to the pane's foot when the day is
            // short, as the panel was when it held its own scroll.
            SliverLayoutBuilder(
              builder: (context, c) => SliverToBoxAdapter(
                child: SizedBox(
                  key: const ValueKey('daily-entries-foot'),
                  height: math.max(
                    clearance,
                    c.viewportMainAxisExtent - c.precedingScrollExtent - bottom,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ({Task task, TimeEntry entry}) row) =>
      ListenableBuilder(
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

  /// The empty day: a filter's Clear filters, else Log time.
  Widget _empty(BuildContext context, TaskDailyViewModel vm) {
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

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<TaskDailyViewModel>();
    final rows = vm.rows;
    final header = this.header;
    final side = ContentPanel.sideOf(wide: wide);
    // The day's entries sit in the white panel a standalone entity list draws
    // its rows in (docs/tasks-views.md § The time views sit in a white panel);
    // an empty day keeps its bare `EmptyState`, as an empty list does. One
    // scroll view whatever shows above, so the meetings card coming or going
    // never replaces it.
    return CustomScrollView(
      slivers: [
        if (header != null)
          SliverPadding(
            key: const ValueKey('daily-meetings'),
            padding: EdgeInsetsDirectional.fromSTEB(
              side,
              ContentPanel.topOf(context, wide: wide),
              side,
              12,
            ),
            sliver: SliverToBoxAdapter(child: header),
          )
        else
          SliverToBoxAdapter(
            key: const ValueKey('daily-top'),
            child: SizedBox(
              height: rows.isEmpty
                  ? 0
                  : ContentPanel.topOf(context, wide: wide),
            ),
          ),
        if (rows.isEmpty)
          SliverFillRemaining(
            key: const ValueKey('daily-empty'),
            hasScrollBody: false,
            child: _empty(context, vm),
          )
        else
          _panel(context, rows),
      ],
    );
  }
}
