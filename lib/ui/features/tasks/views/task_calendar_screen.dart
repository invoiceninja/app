import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/time_view_layouts.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/ui/core/widgets/content_panel.dart';
import 'package:admin/ui/core/list/entity_create_fab.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/calendar_week_start.dart';
import 'package:admin/ui/features/shell/widgets/app_drawer.dart';
import 'package:admin/ui/core/utils/fab_clearance.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart';
import 'package:admin/ui/features/tasks/view_models/calendar_connection_view_model.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart';
import 'package:admin/ui/features/tasks/view_models/task_calendar_view_model.dart';
import 'package:admin/ui/features/tasks/views/task_list_screen.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/calendar_connect_menu.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/task_calendar_grid.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/task_calendar_header.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/tasks/widgets/task_filter_bar.dart';
import 'package:admin/ui/features/tasks/widgets/task_filters_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/tasks_view_toggle.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/week_timeline.dart';
import 'package:admin/utils/formatting.dart';

/// Monthly calendar view for tasks. Mirrors the kanban-screen shape: owns its
/// own [TaskCalendarViewModel], rebuilds it on company switch, and carries the
/// shared [TasksViewToggle] in the AppBar. The `Formatter` is resolved once and
/// passed down for the month label + weekday headers.
///
/// Also hosts the calendar-connection surface (a [CalendarConnectionViewModel]):
/// the connect menu + live Google/Microsoft event chips overlaid on the grid.
/// That VM is user-scoped (not company-scoped) so it survives a company switch;
/// events reload whenever the visible month window or connection status changes.
class TaskCalendarScreen extends StatefulWidget {
  const TaskCalendarScreen({super.key, this.focusDate});

  /// Seeds the focused month (from `?date=`); null defaults to the current
  /// month.
  final Date? focusDate;

  @override
  State<TaskCalendarScreen> createState() => _TaskCalendarScreenState();
}

class _TaskCalendarScreenState extends State<TaskCalendarScreen> {
  late final Services _services;
  late String _companyId;
  late TaskCalendarViewModel _vm;
  late TimelineEdits _edits;

  /// Time check's marks and chip: null until it ships.
  TimeCheckModel? _timeCheck;

  /// Time check's "This week" start: the Week view's
  /// (`calendarFirstDayOfWeek`), set once localizations and the formatter are
  /// known.
  int _weekStart = 0;
  late final CalendarConnectionViewModel _calVm;
  Formatter? _formatter;

  // Guards against redundant event loads: the last window we fetched, and
  // whether we've seen a connected state (to force a reload on the connect
  // transition).
  String? _loadedWindowKey;
  bool _wasConnected = false;

  /// Whether the locale-aware week start has been applied once — see
  /// [_applyCalendarWeekStart] for why only the first application is
  /// synchronous.
  bool _weekStartApplied = false;

  /// [_mayCreateTask] as of the last session this State built against, so a
  /// same-company session that flips it — the background `/refresh` healing
  /// cached permissions — rebuilds; see `_onSessionChanged`.
  late bool _builtMayCreateTask;

  /// The `+` is hidden, not greyed, from a user without `create_task` — the
  /// list view's rule (`mayCreateEntity`). Read live, so a company switch
  /// re-resolves it.
  bool get _mayCreateTask {
    final me = _services.auth.session.value?.currentCompany;
    return mayCreateEntity(
      EntityType.task,
      can: (p) => me?.can(p) ?? false,
      isAdmin: me?.isAdmin == true || me?.isOwner == true,
    );
  }

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _companyId = _services.auth.session.value!.currentCompanyId;
    _formatter = _services.formatterIfReady(_companyId);
    _vm = TaskCalendarViewModel(
      repo: _services.tasks,
      companyId: _companyId,
      firstDayOfWeek: _formatter?.settings.firstDayOfWeek ?? 0,
      focusMonth: widget.focusDate,
      useActivityDates: ServerFeatures.supports(
        _services.serverVersion.value,
        ServerFeatures.taskActivityDates,
        isHosted: _services.auth.session.value?.isHosted ?? false,
      ),
    );
    _calVm = CalendarConnectionViewModel(repo: _services.calendarConnection);
    _timeCheck = buildTimeCheckModel(
      _services,
      _companyId,
      firstDayOfWeek: () => _weekStart,
    );
    _edits = _timelineEdits();
    _meetings = buildDeviceMeetingsModel(_services);
    _vm.addListener(_onTaskVmChanged);
    _loadMeetingsWeek();
    _calVm.addListener(_onCalVmChanged);
    _services.auth.session.addListener(_onSessionChanged);
    _builtMayCreateTask = _mayCreateTask;
    _resolveFormatter();
    _initCalendar();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _weekStart = calendarFirstDayOfWeek(context, _formatter);
    // The rendered week start needs `MaterialLocalizations`, which isn't
    // reachable from `initState` — so the VM is seeded with the company value
    // there and corrected here (and again on any locale change).
    _applyCalendarWeekStart();
  }

  /// Align the grid's week start with every other rendered calendar in the app.
  ///
  /// The FIRST call runs synchronously: `didChangeDependencies` precedes this
  /// widget's first `build`, so the provider hasn't subscribed to the VM yet and
  /// there is nothing to notify — and applying it now means frame 1 already
  /// paints the right week start instead of flashing Sunday and correcting.
  ///
  /// Every later call defers a frame, because by then `TaskCalendarGrid` watches
  /// this VM and `setFirstDayOfWeek` notifies — doing that from inside the build
  /// phase would be a setState-during-build on a mounted descendant. The VM's
  /// own no-change guard means the steady state schedules nothing at all.
  void _applyCalendarWeekStart() {
    final value = calendarFirstDayOfWeek(context, _formatter);
    if (value == _vm.firstDayOfWeek) return;
    if (!_weekStartApplied) {
      _weekStartApplied = true;
      _vm.setFirstDayOfWeek(value);
      return;
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _vm.setFirstDayOfWeek(value);
    });
  }

  bool get _calendarAvailable => CalendarConnectMenu.isAvailable(_services);

  Future<void> _initCalendar() async {
    if (!_calendarAvailable) return;
    await _calVm.loadStatus();
    if (!mounted) return;
    _maybeLoadEvents();
  }

  // Reload events when the visible window changes (month / first-day-of-week).
  void _onTaskVmChanged() {
    _maybeLoadEvents();
    _loadMeetingsWeek();
  }

  // Force a reload the moment we transition to connected (e.g. the native
  // deep-link complete flow finished while this screen stayed mounted).
  void _onCalVmChanged() {
    if (_calVm.isConnected && !_wasConnected) {
      _wasConnected = true;
      _loadedWindowKey = null;
      _maybeLoadEvents();
    } else if (!_calVm.isConnected) {
      _wasConnected = false;
    }
  }

  void _maybeLoadEvents() {
    if (!_calendarAvailable || !_calVm.isConnected) return;
    final days = _vm.gridDays;
    final key = '${days.first.toIso()}_${days.last.toIso()}';
    if (key == _loadedWindowKey) return;
    _loadedWindowKey = key;
    _calVm.loadEvents(
      from: days.first.toDateTime(),
      to: days.last.toDateTime().add(const Duration(days: 1)),
    );
  }

  Future<void> _resolveFormatter() async {
    final forCompany = _companyId;
    final f = await _services.formatterFor(forCompany);
    // Bail if the company switched while we were resolving — otherwise the old
    // company's first-day-of-week lands on the new company's VM.
    if (!mounted || forCompany != _companyId) return;
    setState(() {
      _formatter = f;
      _weekStart = calendarFirstDayOfWeek(context, f);
      _edits = _timelineEdits();
    });
    _applyCalendarWeekStart();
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
  void _setWeek(bool week) => setState(
    () => unawaited(
      _services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        _layouts.withCalendar(week).encode(),
      ),
    ),
  );

  /// Whether the user may change some task's time — drawing on the week logs
  /// onto one, or makes one with [_mayCreateTask].
  bool get _mayEditTask {
    final me = _services.auth.session.value?.currentCompany;
    return me?.isAdmin == true ||
        me?.isOwner == true ||
        (me?.can('edit_task') ?? false);
  }

  /// The day Log time opens on: today when it is in view, else the first day
  /// shown.
  Date get _logDay {
    final today = Date.today();
    if (_vm.showsWeek) {
      return _vm.weekDays.contains(today) ? today : _vm.weekStart;
    }
    return today.year == _vm.month.year && today.month == _vm.month.month
        ? today
        : _vm.month;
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
    setState(() {
      _vm = TaskCalendarViewModel(
        repo: _services.tasks,
        companyId: _companyId,
        firstDayOfWeek: _formatter?.settings.firstDayOfWeek ?? 0,
        useActivityDates: ServerFeatures.supports(
          _services.serverVersion.value,
          ServerFeatures.taskActivityDates,
          isHosted: _services.auth.session.value?.isHosted ?? false,
        ),
      );
      _edits = _timelineEdits();
      _builtMayCreateTask = _mayCreateTask;
      oldCheck?.dispose();
      _timeCheck = buildTimeCheckModel(
        _services,
        _companyId,
        firstDayOfWeek: () => _weekStart,
      );
    });
    old.removeListener(_onTaskVmChanged);
    old.dispose();
    _vm.addListener(_onTaskVmChanged);
    _meetingsWeek = null;
    _loadMeetingsWeek();
    // The connection is user-scoped, so it's unchanged — just reload events for
    // the new VM's window.
    _loadedWindowKey = null;
    _maybeLoadEvents();
    _resolveFormatter();
  }

  @override
  void dispose() {
    _services.auth.session.removeListener(_onSessionChanged);
    _vm.removeListener(_onTaskVmChanged);
    _calVm.removeListener(_onCalVmChanged);
    _vm.dispose();
    _calVm.dispose();
    _timeCheck?.dispose();
    _meetings?.dispose();
    super.dispose();
  }

  /// Meetings from the device's calendar for the Week: null where the
  /// platform has none (docs/device-meetings.md).
  DeviceMeetingsModel? _meetings;
  Date? _meetingsWeek;

  /// Reads the week in view's meetings, when the Week shows another week.
  void _loadMeetingsWeek() {
    final m = _meetings;
    if (m == null || !_vm.showsWeek) return;
    final start = _vm.weekStart;
    if (_meetingsWeek == start) return;
    _meetingsWeek = start;
    unawaited(
      m.load(
        start,
        days: 7,
        companyId: _companyId,
        userId: _services.auth.session.value?.userId,
      ),
    );
  }

  /// Time check's count per day over the days shown, or null when it is off.
  Map<Date, int>? _checkCounts(List<Date> days) {
    final model = _timeCheck;
    if (model == null || !model.enabled || days.isEmpty) return null;
    final counts = <Date, int>{};
    for (final i in model.between(days.first, days.last).issues) {
      counts[i.day] = (counts[i.day] ?? 0) + 1;
    }
    return counts;
  }

  static Date _lastOfMonth(Date month) {
    final d = DateTime(month.year, month.month + 1, 0);
    return Date(d.year, d.month, d.day);
  }

  void _openDay(Date day) =>
      context.go('/tasks?view=daily&date=${day.toIso()}');

  /// Rebuilds [child] when Time check changes, as well as the month.
  Widget _checked(Widget Function(BuildContext context) child) {
    final model = _timeCheck;
    if (model == null) return child(context);
    return ListenableBuilder(
      listenable: Listenable.merge([model, _vm]),
      builder: (context, _) => child(context),
    );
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
        // Week needs room for seven columns: a pane narrower keeps the month.
        final weekRoom = constraints.maxWidth >= kTimelineDefaultWidth;
        final week = weekRoom && _layouts.showsWeek;
        if (week != _vm.showsWeek) {
          SchedulerBinding.instance.addPostFrameCallback((_) {
            // Drawn again: the grid below asks the view model which it is.
            if (mounted) setState(() => _vm.setShowsWeek(week));
          });
        }
        final inline = taskFiltersInline(
          paneWidth: constraints.maxWidth,
          isPhone: Breakpoints.isPhone(context),
        );
        return Scaffold(
          appBar: buildTasksViewAppBar(
            context,
            TasksViewMode.calendar,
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
          body: MultiProvider(
            providers: [
              ChangeNotifierProvider<TaskCalendarViewModel>.value(value: _vm),
              ChangeNotifierProvider<CalendarConnectionViewModel>.value(
                value: _calVm,
              ),
            ],
            child: Column(
              children: [
                TaskFilterBar(
                  filters: _vm,
                  companyId: _companyId,
                  inline: inline,
                  onEditFilters: _openFilters,
                ),
                _checked(
                  (context) => TaskCalendarHeader(
                    check: _timeCheck == null
                        ? null
                        : TimeCheckChip(
                            model: _timeCheck!,
                            from: _vm.showsWeek
                                ? _vm.weekDays.first
                                : Date(_vm.month.year, _vm.month.month, 1),
                            to: _vm.showsWeek
                                ? _vm.weekDays.last
                                : _lastOfMonth(_vm.month),
                            onOpenDay: _openDay,
                          ),
                    formatter: _formatter,
                    wide: wide,
                    onWeek: weekRoom ? _setWeek : null,
                    onLogTime: wide && (_mayCreateTask || _mayEditTask)
                        ? () => showQuickLogTimeSheet(
                            context,
                            companyId: _companyId,
                            day: _logDay,
                          )
                        : null,
                  ),
                ),
                // Clear the `+` above (invoiceninja/app#167) with whatever
                // height is going spare. Around the grid, because the month
                // grid never scrolls — its six week rows are `Expanded`, so
                // this is the only way to get the bottom-right day cell out
                // from under the button.
                //
                // Clamped rather than spent unconditionally, because those rows
                // are where the pixels come from and the cells clip SILENTLY.
                // The full 80 px is free in portrait (120 -> 107 px a row, all
                // three chips still fit) but takes a landscape phone from 37 to
                // 23, under the 30 px a date needs, and the dates would simply
                // vanish with nothing thrown.
                //
                // The grid sits in the white panel the time views share
                // (docs/tasks-views.md § The time views sit in a white panel),
                // and the panel's 2 px of border and its top margin come out of
                // the same height the week rows do. So the margin is spent only
                // from height above the floor, then the clearance from what is
                // left — a landscape phone, already under the floor, gets
                // neither, exactly as it got no clearance before the panel.
                if (_vm.showsWeek)
                  Expanded(
                    child: ContentPanel(
                      wide: wide,
                      child: _checked(
                        (context) => WeekTimeline(
                          companyId: _companyId,
                          edits: _edits,
                          mayLog: _mayCreateTask || _mayEditTask,
                          mayCreate: _mayCreateTask,
                          formatter: _formatter,
                          checkCounts: _checkCounts(_vm.weekDays),
                          meetings: _meetings,
                        ),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final spare =
                            constraints.maxHeight -
                            2 -
                            kTaskCalendarMinGridHeight;
                        final top = spare
                            .clamp(0.0, ContentPanel.topOf(context, wide: wide))
                            .toDouble();
                        return ContentPanel(
                          wide: wide,
                          top: top,
                          bottom: taskCalendarFabClearance(
                            availableHeight: constraints.maxHeight - 2 - top,
                            // The panel's own gap and the safe inset when there
                            // is no `+` (no `create_task`).
                            desired: _mayCreateTask
                                ? fabScrollClearance(context)
                                : ContentPanel.bottomOf(context, wide: wide),
                          ),
                          child: _checked(
                            (context) => TaskCalendarGrid(
                              checkCounts: _checkCounts(_vm.gridDays),
                              formatter: _formatter,
                              canMove: (t) =>
                                  !t.isDeleted &&
                                  !t.isInvoiced &&
                                  TaskActions.canEditTask(
                                    _services.auth.session.value,
                                    t,
                                  ),
                              onMoveDay: (task, from, to) => _edits.moveDay(
                                context,
                                task,
                                from: from,
                                to: to,
                                dayLabel:
                                    _formatter?.date(to.toIso()) ?? to.toIso(),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
