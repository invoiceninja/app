import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_links.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/domain/tasks/quick_entry.dart';
import 'package:admin/ui/core/widgets/example_hint.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/ui/features/tasks/timer_panel/pinned_section.dart';
import 'package:admin/ui/features/tasks/timer_panel/quick_entry.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/tasks/widgets/budget_format.dart';
import 'package:admin/ui/features/tasks/widgets/running_duration_label.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// Opens the running-timer panel (docs/mobile-timer-panel.md): a modal bottom
/// sheet on a phone, either way up; on a tablet or desktop a popover beside
/// [anchor] — the floating pill, or the Tasks app bar's Timers button. One
/// [TimerPanelContent] in both hosts, so its rules live once.
Future<void> showTimerPanel(BuildContext context, {Rect? anchor}) async {
  final services = context.read<Services>();
  final controller = services.timerPanel;
  if (controller.shown.value) return;
  final router = GoRouter.of(context);
  unawaited(controller.refresh());
  controller.shown.value = true;
  try {
    if (anchor == null || Breakpoints.isPhone(context)) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        anchorPoint: foldAnchorPoint(context),
        // Reduced motion: it is simply there, and simply gone.
        sheetAnimationStyle: InMotion.of(context).enabled
            ? null
            : AnimationStyle.noAnimation,
        backgroundColor: context.inTheme.surface,
        // A landscape phone's sheet: centred, as wide as a phone.
        constraints: const BoxConstraints(maxWidth: 560),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(InRadii.r3)),
        ),
        clipBehavior: Clip.antiAlias,
        builder: helpScoped(
          HelpDialogs.timerPanel,
          (sheet) => _TimerPanelSheet(
            controller: controller,
            actions: TimerPanelActions(services, router, sheet),
          ),
        ),
      );
    } else {
      await Navigator.of(context).push(
        _TimerPopoverRoute(
          anchor: anchor,
          barrierLabel: MaterialLocalizations.of(
            context,
          ).modalBarrierDismissLabel,
          builder: helpScoped(
            HelpDialogs.timerPanel,
            (popover) => TimerPanelContent(
              controller: controller,
              actions: TimerPanelActions(services, router, popover),
              grabber: false,
            ),
          ),
        ),
      );
    }
  } finally {
    controller.shown.value = false;
  }
}

/// What the panel's taps lead to outside it: each closes the panel first.
class TimerPanelActions {
  TimerPanelActions(this.services, this.router, this.host);

  final Services services;
  final GoRouter router;

  /// The panel's own route context, popped before navigating.
  final BuildContext host;

  void _close() {
    if (host.mounted) Navigator.of(host).pop();
  }

  /// Opens [taskId]'s edit screen — editing is the card's tap — switching
  /// company first through the deep-link path (its guards) for another one.
  void openTask(String companyId, String taskId) {
    _close();
    if (companyId == services.auth.session.value?.currentCompanyId) {
      router.go('/tasks/$taskId/edit');
      return;
    }
    unawaited(
      services.deepLinks.open(
        Uri(
          scheme: kAppLinkScheme,
          host: kAppLinkHost,
          path: '/tasks/$taskId',
          queryParameters: {'company': companyId},
        ),
      ),
    );
  }

  void allTasks() {
    _close();
    router.go('/tasks');
  }
}

class _TimerPanelSheet extends StatelessWidget {
  const _TimerPanelSheet({required this.controller, required this.actions});

  final TimerPanelController controller;
  final TimerPanelActions actions;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: LayoutBuilder(
        // Sized to its content, no closer than 12 to the top of the area
        // below the status bar: past that the body scrolls under the pinned
        // header and footer.
        builder: (context, box) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: box.maxHeight - 12),
          child: TimerPanelContent(controller: controller, actions: actions),
        ),
      ),
    );
  }
}

/// The panel itself: a header (Timers, Today, ⋮), the running timers as
/// inverted cards (each its own Stop and ⋮, the card's tap opening the task),
/// what was just stopped with Undo Stop, what to start or switch to next, and
/// a pinned "What are you working on?" box that finds before it makes.
class TimerPanelContent extends StatefulWidget {
  const TimerPanelContent({
    super.key,
    required this.controller,
    required this.actions,
    this.grabber = true,
  });

  final TimerPanelController controller;
  final TimerPanelActions actions;

  /// The sheet's grabber; a popover has none.
  final bool grabber;

  @override
  State<TimerPanelContent> createState() => _TimerPanelContentState();
}

class _TimerPanelContentState extends State<TimerPanelContent> {
  TimerPanelController get _c => widget.controller;
  TimerPanelActions get _actions => widget.actions;
  Services get _services => _actions.services;

  /// The field, its time words tinted (quick entry, docs/quick-entry.md).
  final QuickEntryTextController _query = QuickEntryTextController();

  /// The device's pinned timers, and their tasks as stored
  /// (docs/pinned-timers.md).
  late final PinnedTimersStore _pinStore = PinnedTimersStore(
    _services.pinnedTimersPref,
  );
  Map<String, Task> _pinTasks = const {};

  /// The company whose pins' tasks [_pinTasks] holds, once loaded: until
  /// then a pin may yet show, so the empty panel's hint waits.
  String? _pinsLoadedFor;

  int _pinLoad = 0;

  /// The pins' tasks as stored, the ones a pin may start: the user's own,
  /// synced, not invoiced or deleted (the start rows' rule). Pins of tasks
  /// that are gone for good — invoiced or deleted — are dropped, so they
  /// neither hide nor count toward the eight.
  Future<void> _loadPinTasks() async {
    final companyId = _c.activeCompanyId;
    if (companyId == null) return;
    final seq = ++_pinLoad;
    final pins = _pinStore.read();
    final ids = [for (final p in pins.forCompany(companyId)) p.taskId];
    final found = ids.isEmpty
        ? const <Task>[]
        : await _services.tasks.getByIds(companyId: companyId, ids: ids);
    if (!mounted || seq != _pinLoad) return;
    final byId = {for (final t in found) t.id: t};
    if (pins.keepTasks(companyId, (id) {
      final t = byId[id];
      return t == null || (!t.isDeleted && !t.isInvoiced);
    })) {
      // Heard back through the pref; drawn now too, so this open never
      // shows an empty section meanwhile.
      await _pinStore.write(pins);
      if (!mounted || seq != _pinLoad) return;
    }
    final session = _services.auth.session.value;
    final userId = session?.userId ?? '';
    setState(() {
      _pinsLoadedFor = companyId;
      _pinTasks = {
        for (final t in found)
          if (!t.isDeleted &&
              !t.isInvoiced &&
              !t.id.startsWith('tmp_') &&
              isOwnTimer(t, userId) &&
              TaskActions.canEditTask(session, t))
            t.id: t,
      };
    });
  }

  /// The running set changed: a pin's task may have started or stopped.
  Set<String> _runningIds = const {};
  void _onTimers() {
    final ids = {for (final t in _c.running) t.taskId};
    if (ids.length == _runningIds.length && ids.containsAll(_runningIds)) {
      return;
    }
    _runningIds = ids;
    unawaited(_loadPinTasks());
  }

  void _onPrefs() => unawaited(_loadPinTasks());

  /// Pins [task] with [description], saying so (the first pin with its tip).
  Future<void> _pin(Task task, String description, bool billable) async {
    final companyId = _c.activeCompanyId;
    if (companyId == null) return;
    // A task still waiting for its create gets its real id when it syncs:
    // pinned now, the pin would name an id that no longer exists.
    if (task.id.startsWith('tmp_')) {
      Notify.info(context, context.tr('sync_first_generic'));
      return;
    }
    final outcome = await _pinStore.pin(
      companyId,
      task,
      description: description,
      billable: billable,
    );
    if (!mounted) return;
    Notify.info(context, pinOutcomeText(context, outcome));
  }

  /// Pins [task] with its last entry's description and Billable.
  Future<void> _pinLast(Task task) {
    final last = sortTimeLog(task.timeLog).lastOrNull;
    return _pin(task, last?.description ?? '', last?.billable ?? true);
  }

  /// Starts [pin]: its task with its description and Billable; with
  /// [switchFrom], that one stops once the start worked.
  Future<void> _startPin(
    PinnedTimer pin,
    Task task, {
    PanelTimer? switchFrom,
  }) async {
    final companyId = _c.activeCompanyId;
    if (companyId == null || _starting) return;
    _starting = true;
    final bool ok;
    try {
      ok = await TaskActions.startFromPanel(
        context,
        _services,
        companyId,
        task,
        description: pin.description,
        billable: pin.billable,
      );
    } finally {
      _starting = false;
    }
    if (!ok) return;
    unawaited(InHaptics.light());
    if (switchFrom != null) await _c.stop(switchFrom);
  }

  /// The names quick entry matches against, loaded once per panel.
  QuickEntryNames _names = QuickEntryNames.empty;
  QuickEntryChoices _choices = const QuickEntryChoices();
  bool _useLaterStart = false;
  String _plannedText = '';
  bool _logging = false;
  final FocusNode _queryFocus = FocusNode();
  List<PanelStartable> _matches = const [];
  int _searchSeq = 0;

  /// Today, the estimate lines and the Just stopped window move by the minute.
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    _query.addListener(_search);
    _queryFocus.addListener(_changed);
    _minute = Timer.periodic(const Duration(seconds: 30), (_) => _changed());
    _query.tokensFor = _tokensFor;
    // Opened by the global shortcut's Log time: straight into the field.
    if (_c.takeEntryFocus()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _queryFocus.requestFocus();
      });
    }
    _services.pinnedTimersPref.addListener(_onPrefs);
    _c.addListener(_onTimers);
    unawaited(_loadPinTasks());
  }

  /// Read once the text first reads as time, not on every open: most opens
  /// start or stop a timer.
  bool _namesRequested = false;

  Future<void> _loadNames() async {
    final companyId = _c.activeCompanyId;
    if (companyId == null) return;
    final session = _services.auth.session.value;
    final userId = session?.userId ?? '';
    try {
      final names = await QuickEntryNames.load(
        _services,
        companyId,
        // The tasks the panel would offer a timer on: the user's own, synced,
        // not invoiced, theirs to edit.
        canLog: (t) =>
            !t.isInvoiced &&
            !t.isDeleted &&
            !t.id.startsWith('tmp_') &&
            isOwnTimer(t, userId) &&
            TaskActions.canEditTask(session, t),
      );
      if (mounted) setState(() => _names = names);
    } catch (_) {
      // Unread: the field stays a search.
    }
  }

  /// The words to tint, from the text as it is drawn.
  List<QuickEntryToken> _tokensFor(String text) {
    final today = Date.today();
    final dayFirst = quickEntryDayFirst(_formatter);
    final time = parseQuickEntry(text, today: today, dayFirst: dayFirst);
    if (!time.logsTime) return const [];
    if (!_names.loaded) return time.tokens;
    return matchQuickEntry(
      time,
      clients: _names.clients,
      projects: _names.projects,
      tasks: _names.tasks,
    ).tokens;
  }

  Formatter? get _formatter {
    final companyId = _c.activeCompanyId;
    return companyId == null ? null : _services.formatterIfReady(companyId);
  }

  /// What Enter would log for the field's text, or null while it is a search.
  QuickEntryPlan? get _plan {
    final text = _query.text;
    if (text != _plannedText) {
      // New words: the chips' choices were about the old ones.
      _plannedText = text;
      _choices = const QuickEntryChoices();
      _useLaterStart = false;
    }
    final dayFirst = quickEntryDayFirst(_formatter);
    if (!_names.loaded) {
      if (!_namesRequested &&
          parseQuickEntry(
            text,
            today: Date.today(),
            dayFirst: dayFirst,
          ).logsTime) {
        _namesRequested = true;
        unawaited(_loadNames());
      }
      return null;
    }
    return planQuickEntry(
      text,
      _names,
      now: _c.now(),
      dayFirst: dayFirst,
      choices: _choices,
      useLaterStart: _useLaterStart,
    );
  }

  Future<void> _log(QuickEntryPlan plan) async {
    final companyId = _c.activeCompanyId;
    if (companyId == null || _logging || !plan.canLog) return;
    _logging = true;
    try {
      final ok = await logQuickEntry(context, _services, companyId, plan);
      if (!ok || !mounted) return;
      unawaited(InHaptics.light());
      _query.clear();
      unawaited(_loadNames());
    } finally {
      _logging = false;
    }
  }

  @override
  void dispose() {
    _minute?.cancel();
    _services.pinnedTimersPref.removeListener(_onPrefs);
    _c.removeListener(_onTimers);
    _c.removeListener(_changed);
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _search() async {
    final text = _query.text;
    final seq = ++_searchSeq;
    final found = await _c.search(text);
    if (!mounted || seq != _searchSeq) return;
    setState(() => _matches = found);
  }

  // ---- what the buttons do ----

  Future<void> _stop(PanelTimer t) async {
    unawaited(InHaptics.light());
    await _c.stop(t);
  }

  Future<void> _undo(PanelStopped s) async {
    final ok = await _c.undo(s);
    if (!mounted) return;
    if (ok) {
      unawaited(InHaptics.light());
    } else {
      Notify.warning(context, context.tr('timer_undo_not_applied'));
    }
  }

  /// A start or New task in flight: a second tap meanwhile (the create reads
  /// settings and statuses first) would make a second running task.
  bool _starting = false;

  /// Starts [task]; with [switchFrom], stops that one only once the start
  /// worked, so a switch that fails loses no time. True when it started.
  Future<bool> _start(Task task, {PanelTimer? switchFrom}) async {
    final companyId = _c.activeCompanyId;
    if (companyId == null || _starting) return false;
    _starting = true;
    final bool ok;
    try {
      ok = await TaskActions.startFromPanel(
        context,
        _services,
        companyId,
        task,
      );
    } finally {
      _starting = false;
    }
    if (!ok) return false;
    unawaited(InHaptics.light());
    if (switchFrom != null) await _c.stop(switchFrom);
    if (_query.text.isNotEmpty) _query.clear();
    return true;
  }

  /// The New task row and Go: a running task named [name], In progress.
  Future<void> _create(String name, {PanelTimer? switchFrom}) async {
    final companyId = _c.activeCompanyId;
    if (companyId == null || name.trim().isEmpty || _starting) return;
    _starting = true;
    final String? id;
    try {
      id = await TaskActions.createInBackground(
        _services,
        companyId: companyId,
        description: name.trim(),
        tr: context.trBundled,
      );
    } finally {
      _starting = false;
    }
    if (id == null) {
      if (mounted) Notify.error(context, context.tr('an_error_occurred'));
      return;
    }
    unawaited(InHaptics.light());
    if (switchFrom != null) await _c.stop(switchFrom);
    _query.clear();
    _queryFocus.unfocus();
  }

  bool get _canCreate =>
      _services.auth.session.value?.currentCompany?.can('create_task') ?? false;

  // ---- layout ----

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final now = _c.now();
    final searching = _query.text.trim().isNotEmpty;
    return Material(
      color: tokens.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.grabber)
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 8),
                decoration: BoxDecoration(
                  color: tokens.brightness == Brightness.dark
                      ? tokens.ink4
                      : tokens.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            )
          else
            const SizedBox(height: 12),
          _Header(
            today: _c.todayAt(now),
            actions: _actions,
            canCreate: _canCreate,
            onEditPins:
                _c.activeCompanyId == null ||
                    _pinStore.read().forCompany(_c.activeCompanyId!).isEmpty
                ? null
                : () => showEditPinnedTimers(
                    context,
                    store: _pinStore,
                    companyId: _c.activeCompanyId!,
                    tasks: _pinTasks,
                  ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: InSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: searching
                    ? _searchBody(context)
                    : _body(context, now),
              ),
            ),
          ),
          if (_plan case final plan?)
            QuickEntryCard(
              plan: plan,
              names: _names,
              formatter: _c.activeCompanyId == null
                  ? null
                  : _services.formatterIfReady(_c.activeCompanyId!),
              onChoose: (c) => setState(
                () => _choices = QuickEntryChoices(
                  taskId: c.taskId ?? _choices.taskId,
                  clientId: c.clientId ?? _choices.clientId,
                  billable: c.billable ?? _choices.billable,
                ),
              ),
              onUseLater: () => setState(() => _useLaterStart = true),
              chosenTask: _choices.taskId != null,
            ),
          _footer(context),
        ],
      ),
    );
  }

  List<Widget> _body(BuildContext context, DateTime now) {
    final running = _c.running;
    final stopped = _c.stoppedAt(now);
    final activeId = _c.activeCompanyId;
    final out = <Widget>[];
    final switchFrom = _switchFromOf(running);
    final verb = switchFrom == null
        ? TimerStartVerb.start
        : TimerStartVerb.switchTo;
    final stoppable = [
      for (final t in running)
        if (t.canStop && !t.inForm) t,
    ];

    Widget stoppedRow(PanelStopped s, {required bool inRunning}) {
      final queued = _c.isQueued(s);
      // Resume only what a start row would offer: the active company's own
      // timeable, editable task (another company's is never started from
      // here: switch first).
      final startable = s.companyId == activeId && !queued
          ? _startableOf(s.taskId)
          : null;
      return _StoppedRow(
        key: ValueKey('stopped/${s.key}'),
        stopped: s,
        inRunning: inRunning,
        queued: queued,
        // Stopped through its company's outbox, which is no longer the open
        // one: an Undo Stop could only say it wasn't applied, every tap.
        onUndo: queued || s.companyId == activeId ? () => _undo(s) : null,
        switching: switchFrom != null,
        onResume: startable == null
            ? null
            : () => _resume(s, startable.task, switchFrom: switchFrom),
        onOpen: () => _actions.openTask(s.companyId, s.taskId),
      );
    }

    if (running.isNotEmpty) {
      final active = [
        for (final t in running)
          if (t.activeCompany) t,
      ];
      out.add(
        _Section(
          label: running.length > 1
              ? '${context.tr('running')} · ${running.length}'
              : context.tr('running'),
          first: true,
          trailing: stoppable.length >= 2
              ? _LinkButton(
                  label: context.tr('stop_all'),
                  leading: const _StopGlyph(size: 11),
                  ink: true,
                  onPressed: () async {
                    unawaited(InHaptics.light());
                    await _c.stopAll();
                  },
                )
              : null,
        ),
      );
      for (final t in active) {
        out.add(_card(t));
      }
      for (final s in stopped) {
        if (s.companyId == activeId) out.add(stoppedRow(s, inRunning: true));
      }
      // Another company's timers, under its name.
      final others = <String>{
        for (final t in running)
          if (!t.activeCompany) t.companyId,
        for (final s in stopped)
          if (s.companyId != activeId) s.companyId,
      };
      for (final companyId in others) {
        out.add(
          _Section(
            label: context.tr('timer_in_company', {
              'company': _c.companyName(companyId),
            }),
            icon: Icons.business_outlined,
          ),
        );
        for (final t in running) {
          if (t.companyId == companyId) out.add(_card(t));
        }
        // Under the company's name, as Just stopped reads them.
        for (final s in stopped) {
          if (s.companyId == companyId) {
            out.add(stoppedRow(s, inRunning: false));
          }
        }
      }
    } else {
      out.add(
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 4),
          child: Text(
            context.tr('no_timer_running'),
            style: TextStyle(fontSize: 14, color: context.inTheme.ink3),
          ),
        ),
      );
      if (stopped.isNotEmpty) {
        out.add(
          _Section(
            label: context.tr('timer_just_stopped'),
            caption: context.tr('timer_undo_window_help'),
          ),
        );
        for (final s in stopped) {
          out.add(stoppedRow(s, inRunning: false));
        }
      }
    }

    // Pinned timers, all of them, above what to start next.
    final pins = activeId == null
        ? const <PinnedTimer>[]
        : [
            for (final p in _pinStore.read().forCompany(activeId))
              // The running task's pin: its card is above, and a start of it
              // would do nothing.
              if (_pinTasks[p.taskId] case final t? when !t.isRunning) p,
          ];
    if (pins.isNotEmpty) {
      out.add(_Section(label: context.tr('timer_pinned_section')));
      var firstPin = true;
      for (final p in pins) {
        final task = _pinTasks[p.taskId]!;
        out.add(
          PinRow(
            pin: p,
            task: task,
            subtitle:
                _c.recent
                    .where((r) => r.task.id == task.id)
                    .firstOrNull
                    ?.client ??
                '',
            switching: switchFrom != null,
            first: firstPin,
            onStart: () => _startPin(p, task, switchFrom: switchFrom),
            onOpen: () => _actions.openTask(activeId!, task.id),
          ),
        );
        firstPin = false;
      }
    }

    // What to start next.
    final due = _c.due;
    // A task just stopped is offered its Undo Stop above, not a new start.
    final justStopped = {
      for (final s in stopped)
        if (s.companyId == activeId) s.taskId,
    };
    final recent = _c.recent
        .where((r) => r.task.id != due?.task.id)
        .where((r) => !justStopped.contains(r.task.id))
        .take(timerPanelRecentCount(running.length))
        .toList();
    if (due == null && recent.isEmpty) {
      // Nothing running, nothing to offer: say where a start comes from
      // instead of an empty panel above the box.
      // Only once the first read and the pins have answered, or it flashes
      // above what they bring.
      if (_c.ready &&
          activeId != null &&
          _pinsLoadedFor == activeId &&
          running.isEmpty &&
          stopped.isEmpty &&
          // Any pin set up here, shown or not (its task still loading, or
          // running): the panel isn't empty of starts.
          _pinStore.read().forCompany(activeId).isEmpty) {
        out.add(
          _Section(
            label: context.tr('start_a_timer'),
            caption: context.tr('timer_start_empty_hint'),
            trailing: _LinkButton(
              label: context.tr('all_tasks'),
              trailingIcon: Icons.chevron_right,
              onPressed: _actions.allTasks,
            ),
          ),
        );
      }
      return out;
    }
    out.add(
      _Section(
        label: running.isEmpty
            ? context.tr('start_a_timer')
            : verb == TimerStartVerb.switchTo
            ? context.tr('switch_to')
            : context.tr('start_another'),
        caption: _startCaption(context, running),
        trailing: _LinkButton(
          label: context.tr('all_tasks'),
          trailingIcon: Icons.chevron_right,
          onPressed: _actions.allTasks,
        ),
      ),
    );
    var first = true;
    if (due != null) {
      out.add(
        _StartRow(
          item: due,
          due: true,
          verb: verb,
          first: first,
          formatter: _services.formatterIfReady(activeId ?? ''),
          onStart: () => _start(due.task, switchFrom: switchFrom),
          onStartAlongside: switchFrom == null ? null : () => _start(due.task),
          onOpen: () => _actions.openTask(activeId ?? '', due.task.id),
          onPin: () => unawaited(_pinLast(due.task)),
        ),
      );
      first = false;
    }
    for (final r in recent) {
      out.add(
        _StartRow(
          item: r,
          verb: verb,
          first: first,
          formatter: _services.formatterIfReady(activeId ?? ''),
          onStart: () => _start(r.task, switchFrom: switchFrom),
          onStartAlongside: switchFrom == null ? null : () => _start(r.task),
          onOpen: () => _actions.openTask(activeId ?? '', r.task.id),
          onPin: () => unawaited(_pinLast(r.task)),
        ),
      );
      first = false;
    }
    return out;
  }

  /// The Just stopped card's task, when the panel would offer it a start.
  PanelStartable? _startableOf(String taskId) {
    for (final r in [?_c.due, ..._c.recent]) {
      if (r.task.id == taskId) return r;
    }
    return null;
  }

  /// Resume on a Just stopped card: a new session through the start rows'
  /// own path (never the old one reopened — that is Undo Stop), and the card
  /// goes once it ran.
  Future<void> _resume(
    PanelStopped stopped,
    Task task, {
    PanelTimer? switchFrom,
  }) async {
    if (await _start(task, switchFrom: switchFrom)) _c.forget(stopped);
  }

  /// The timer a start here switches from: the one running, when the panel
  /// can stop it. One it can't (a `tmp_` task not yet synced, or open in its
  /// edit form) would run on beside the new one, so the start is a plain
  /// Start instead of a Switch that only half happens.
  static PanelTimer? _switchFromOf(List<PanelTimer> running) {
    if (timerStartVerb(running.length) != TimerStartVerb.switchTo) {
      return null;
    }
    final only = running.single;
    return only.canStop && !only.inForm ? only : null;
  }

  String? _startCaption(BuildContext context, List<PanelTimer> running) {
    if (running.isEmpty) return null;
    final switchFrom = _switchFromOf(running);
    if (switchFrom != null) {
      return context.tr('timer_starts_then_stops', {'name': switchFrom.title});
    }
    if (running.length == 1) return null;
    return context.tr('timer_starts_alongside', {'count': '${running.length}'});
  }

  List<Widget> _searchBody(BuildContext context) {
    final running = _c.running;
    final switchFrom = _switchFromOf(running);
    final verb = switchFrom == null
        ? TimerStartVerb.start
        : TimerStartVerb.switchTo;
    final activeId = _c.activeCompanyId ?? '';
    final name = _query.text.trim();
    return [
      _Section(label: context.tr('your_tasks'), first: true),
      for (final (i, m) in _matches.indexed)
        _StartRow(
          item: m,
          verb: verb,
          first: i == 0,
          formatter: _services.formatterIfReady(activeId),
          highlight: name,
          onStart: () => _start(m.task, switchFrom: switchFrom),
          onStartAlongside: switchFrom == null ? null : () => _start(m.task),
          onOpen: () => _actions.openTask(activeId, m.task.id),
        ),
      if (_canCreate)
        _NewTaskRow(
          name: name,
          caption: _startCaption(context, running),
          first: _matches.isEmpty,
          onStart: () => _create(name, switchFrom: switchFrom),
        ),
    ];
  }

  Widget _card(PanelTimer t) => _TimerCard(
    timer: t,
    now: _c.now(),
    military:
        _services.formatterIfReady(t.companyId)?.settings.enableMilitaryTime ??
        false,
    onStop: () => _stop(t),
    onOpen: () => _actions.openTask(t.companyId, t.taskId),
    onKeepGoing: () => unawaited(_c.keepGoingOn(t)),
    // Its task and the running entry's description.
    onPin: t.activeCompany
        ? () {
            final running = sortTimeLog(t.task.timeLog).lastOrNull;
            unawaited(
              _pin(
                t.task,
                running?.description ?? '',
                running?.billable ?? true,
              ),
            );
          }
        : null,
  );

  Widget _footer(BuildContext context) {
    final tokens = context.inTheme;
    final focused = _queryFocus.hasFocus;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12 + bottom),
        child: TextField(
          controller: _query,
          focusNode: _queryFocus,
          keyboardType: TextInputType.text,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.go,
          onSubmitted: (value) {
            // Time words: Enter logs what the preview shows.
            if (_plan case final plan?) {
              unawaited(_log(plan));
              return;
            }
            final switchFrom = _switchFromOf(_c.running);
            if (_matches.isNotEmpty) {
              unawaited(_start(_matches.first.task, switchFrom: switchFrom));
            } else if (_canCreate) {
              unawaited(_create(value, switchFrom: switchFrom));
            }
          },
          style: TextStyle(fontSize: 15, color: tokens.ink),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: focused ? tokens.surface : tokens.surfaceAlt,
            // Focused and empty, an example of what it reads.
            hintText: focused
                ? exampleHint(context, context.tr('quick_entry_hint_example'))
                : context.tr('what_are_you_working_on'),
            suffixIcon: IconButton(
              tooltip: context.tr('quick_entry_help'),
              icon: Icon(Icons.help_outline, size: 18, color: tokens.ink3),
              onPressed: () => showQuickEntryHelp(
                context,
                dayFirst: quickEntryDayFirst(_formatter),
              ),
            ),
            hintStyle: TextStyle(fontSize: 15, color: tokens.ink3),
            prefixIcon: Icon(
              focused ? Icons.search : Icons.add,
              size: 20,
              color: focused ? tokens.accent : tokens.ink3,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            enabledBorder: InFieldOutlineBorder(
              borderRadius: BorderRadius.circular(InRadii.r2),
              borderSide: BorderSide(color: tokens.border),
            ),
            focusedBorder: InFieldOutlineBorder(
              borderRadius: BorderRadius.circular(InRadii.r2),
              borderSide: BorderSide(color: tokens.accent, width: 2),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.today,
    required this.actions,
    required this.canCreate,
    this.onEditPins,
  });

  /// Edit pinned timers, while there are any.
  final VoidCallback? onEditPins;

  final Duration? today;
  final TimerPanelActions actions;
  final bool canCreate;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  headingLevel: 1,
                  child: Text(
                    context.tr('timers'),
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                ),
              ),
              // Capped, not flexible: a flexible total took half the row and left
              // its spare part after itself, so it and the menu stopped short of
              // the end. At a large text size it shrinks before the title does.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.5),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        context.tr('today'),
                        style: TextStyle(fontSize: 13, color: tokens.ink3),
                      ),
                      const SizedBox(width: 6),
                      // A dash when it isn't known, never a zero (as the menu
                      // bar).
                      LtrText(
                        today == null ? '-' : timerHoursMinutes(today!),
                        style: _mono(15, tokens.ink2),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _MoreMenu(
                color: tokens.ink2,
                items: [
                  (
                    context.tr('all_tasks'),
                    Icons.task_outlined,
                    actions.allTasks,
                  ),
                  if (onEditPins != null)
                    (
                      context.tr('timer_edit_pins'),
                      Icons.push_pin_outlined,
                      onEditPins!,
                    ),
                  if (canCreate)
                    (
                      context.tr('new_task'),
                      Icons.add,
                      () {
                        if (actions.host.mounted) {
                          Navigator.of(actions.host).pop();
                        }
                        actions.router.go('/tasks/new');
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

TextStyle _mono(double size, Color color, {FontWeight? weight}) => TextStyle(
  fontFamily: kMonoFontFamily,
  fontFamilyFallback: const [kSansFontFamily],
  fontFeatures: const [FontFeature.tabularFigures()],
  fontSize: size,
  fontWeight: weight ?? FontWeight.w500,
  color: color,
);

/// A section label (13/600 `ink3`), with its caption under it and an action
/// at the end. A screen-reader heading.
class _Section extends StatelessWidget {
  const _Section({
    required this.label,
    this.caption,
    this.trailing,
    this.icon,
    this.first = false,
  });

  final String label;
  final String? caption;
  final Widget? trailing;
  final IconData? icon;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(16, first ? 4 : 16, 20, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  headingLevel: 2,
                  child: Row(
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 16, color: tokens.ink3),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: tokens.ink3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (caption != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      caption!,
                      style: TextStyle(fontSize: 12, color: tokens.ink3),
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null)
            Transform.translate(offset: const Offset(0, -12), child: trailing),
        ],
      ),
    );
  }
}

/// A text action in a section's end slot: Stop all, All tasks ›.
class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.label,
    required this.onPressed,
    this.leading,
    this.trailingIcon,
    this.ink = false,
  });

  final String label;
  final VoidCallback onPressed;
  final Widget? leading;
  final IconData? trailingIcon;

  /// Ink rather than the accent: Stop all is not a link.
  final bool ink;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final color = ink ? tokens.ink : tokens.accentInk;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: Size.square(InSizes.touchTarget),
        padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[
            IconTheme(
              data: IconThemeData(color: color),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: color),
                child: leading!,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          if (trailingIcon != null) Icon(trailingIcon, size: 20, color: color),
        ],
      ),
    );
  }
}

/// The Stop glyph: a rounded square, sized to sit with the text's cap height.
class _StopGlyph extends StatelessWidget {
  const _StopGlyph({this.size = 12, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color ?? IconTheme.of(context).color,
      borderRadius: BorderRadius.circular(InRadii.r0 - 0.5),
    ),
  );
}

/// The vertical ⋮ with a menu, which Android's back closes first.
class _MoreMenu extends StatelessWidget {
  const _MoreMenu({required this.items, required this.color});

  final List<(String, IconData, VoidCallback)> items;
  final Color color;

  @override
  Widget build(BuildContext context) => BackDismissibleMenuAnchor(
    consumeOutsideTap: true,
    menuChildren: [
      for (final (label, icon, onTap) in items)
        MenuItemButton(
          leadingIcon: Icon(icon, size: 18),
          onPressed: onTap,
          child: Text(label),
        ),
    ],
    builder: (context, controller, _) => IconButton(
      tooltip: context.tr('more_actions'),
      icon: const Icon(Icons.more_vert, size: 22),
      color: color,
      constraints: BoxConstraints.tightFor(
        width: InSizes.touchTarget,
        height: InSizes.touchTarget,
      ),
      padding: EdgeInsets.zero,
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      onPressed: () =>
          controller.isOpen ? controller.close() : controller.open(),
    ),
  );
}

/// Whether the text is scaled far enough that the card stacks (state 14).
bool _largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.5;

/// One running timer: an inverted card, the same "one live thing" as the bar.
/// Its clock is the focal point, in the fixed brand blue; Stop is its one
/// fill; the card's tap opens the task (the › says so); ⋮ holds the rest.
class _TimerCard extends StatelessWidget {
  const _TimerCard({
    required this.timer,
    required this.now,
    required this.military,
    required this.onStop,
    required this.onOpen,
    required this.onKeepGoing,
    this.onPin,
  });

  /// Pin this timer; null for another company's.
  final VoidCallback? onPin;

  final PanelTimer timer;
  final DateTime now;
  final bool military;
  final VoidCallback onStop;
  final VoidCallback onOpen;
  final VoidCallback onKeepGoing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final t = timer;
    final asking = t.askingAt(now);
    final large = _largeText(context);
    final clockColor = asking
        ? tokens.warningOnInverse
        : tokens.runningOnInverse;
    final name = t.title.isEmpty ? context.tr('running') : t.title;
    final sub = [t.client, t.project].where((s) => s.isNotEmpty).join(' · ');
    final stoppable = t.canStop && !t.inForm;

    final clock = RunningDurationLabel(
      start: t.since,
      showDot: false,
      style: _mono(30, clockColor).copyWith(letterSpacing: -0.9, height: 1),
    );
    final menu = _MoreMenu(
      color: tokens.onInverse,
      items: [
        (
          t.activeCompany
              ? context.tr('timer_open_task')
              : context.tr('timer_open_task_switches', {
                  'company': t.companyName,
                }),
          Icons.open_in_new,
          onOpen,
        ),
        if (t.activeCompany)
          (context.tr('timer_stopped_earlier'), Icons.history, onOpen),
        if (onPin != null)
          (context.tr('timer_pin_this'), Icons.push_pin_outlined, onPin!),
      ],
    );
    final stop = !stoppable
        ? (t.inForm
              ? Text(
                  context.tr('timer_open_to_stop'),
                  style: TextStyle(fontSize: 13, color: tokens.onInverseMuted),
                )
              : null)
        : _FilledStop(
            label: asking ? context.tr('timer_stop_now') : context.tr('stop'),
            semanticsLabel: context.tr('timer_stop_named', {'name': name}),
            onPressed: onStop,
            height: large ? 48 : InSizes.touchTarget,
          );

    final nameRow = Row(
      children: [
        Flexible(
          child: Text(
            name,
            maxLines: large ? null : 1,
            overflow: large ? null : TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              height: 22 / 16,
              fontWeight: FontWeight.w600,
              color: tokens.onInverse,
            ),
          ),
        ),
        Icon(Icons.chevron_right, size: 18, color: tokens.onInverseMuted),
      ],
    );

    final children = <Widget>[
      if (asking)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            children: [
              Icon(
                Icons.help_outline,
                size: 16,
                color: tokens.warningOnInverse,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '${context.tr('timer_still_on_it')} · ${context.tr('timer_since', {'time': _time(t.since)})}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.warningOnInverse,
                  ),
                ),
              ),
            ],
          ),
        ),
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: InSizes.touchTarget),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FittedBox(fit: BoxFit.scaleDown, child: clock),
              ),
            ),
            if (stop != null && !large && !asking) ...[
              const SizedBox(width: 4),
              stop,
            ],
            menu,
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsetsDirectional.only(top: 6, end: 48),
        child: nameRow,
      ),
      if (sub.isNotEmpty)
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 1, end: 48),
          child: Text(
            sub,
            maxLines: large ? null : 1,
            overflow: large ? null : TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 18 / 13,
              color: tokens.onInverseMuted,
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsetsDirectional.only(top: 12, end: 48),
        child: _EstimateLine(timer: t, now: now),
      ),
      if (asking)
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 16, end: 12),
          child: Row(
            children: [
              if (stop != null) Expanded(child: stop),
              if (stop != null) const SizedBox(width: InSpacing.sm),
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    unawaited(InHaptics.light());
                    onKeepGoing();
                  },
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size(64, InSizes.touchTarget),
                    foregroundColor: tokens.onInverse,
                    side: BorderSide(color: tokens.onInverseLine),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(InRadii.r2),
                    ),
                    textStyle: _buttonText(context, 15),
                  ),
                  child: Text(context.tr('timer_keep_going')),
                ),
              ),
            ],
          ),
        )
      else if (stop != null && large)
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 16, end: 12),
          child: stop is _FilledStop ? stop : Center(child: stop),
        ),
      if (asking && t.activeCompany)
        Padding(
          padding: const EdgeInsets.only(bottom: 0),
          child: TextButton(
            onPressed: onOpen,
            style: TextButton.styleFrom(
              foregroundColor: tokens.onInverseMuted,
              minimumSize: Size(0, InSizes.touchTarget),
              padding: EdgeInsets.zero,
              alignment: AlignmentDirectional.centerStart,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    context.tr('timer_stopped_earlier'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const Icon(Icons.chevron_right, size: 18),
              ],
            ),
          ),
        ),
    ];

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
      child: Material(
        color: tokens.inverseSurface,
        borderRadius: BorderRadius.circular(InRadii.r3),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          overlayColor: _inverseOverlay(tokens),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    );
  }

  String _time(DateTime at) {
    final l = at.toLocal();
    return formatTimeOfDay(l.hour, l.minute, military: military);
  }
}

/// The ripple and hover wash on [InTheme.inverseSurface].
WidgetStateProperty<Color?> _inverseOverlay(InTheme tokens) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed) ||
          states.contains(WidgetState.focused)) {
        return tokens.onInverse.withValues(alpha: 0.14);
      }
      if (states.contains(WidgetState.hovered)) {
        return tokens.onInverse.withValues(alpha: 0.08);
      }
      return null;
    });

/// A card's Stop: the card's one fill.
class _FilledStop extends StatelessWidget {
  const _FilledStop({
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
    required this.height,
  });

  final String label;
  final String semanticsLabel;
  final VoidCallback onPressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      button: true,
      label: semanticsLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: tokens.onInverse,
          foregroundColor: tokens.inverseSurface,
          minimumSize: Size(64, height),
          padding: const EdgeInsetsDirectional.only(start: 14, end: 16),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _StopGlyph(color: tokens.inverseSurface),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The task's line and, under it, its project's: "Task 29m left of 3h" with a
/// bar, or "Task 4h 05m" with no estimate; "Project 7h · $640 left of 50h ·
/// $5,000". Each figure includes this session, by the minute, and its bar and
/// words turn amber from the lowest alert threshold and red once over
/// (docs/budget-alerts.md).
class _EstimateLine extends StatelessWidget {
  const _EstimateLine({required this.timer, required this.now});

  final PanelTimer timer;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final thresholds = BudgetAlertPrefs.decode(
      services.devicePrefs.read(DevicePrefKeys.budgetAlerts),
    ).thresholds;
    final session = now.difference(timer.since);
    final worked =
        timer.workedBefore + (session.isNegative ? Duration.zero : session);
    final estimate = timer.estimate;
    String tr(String key, Map<String, String> p) => context.tr(key, p);
    final inputs = timer.projectBudget?.withTask(timer.task);
    final format = budgetFormat(
      services.formatterIfReady(timer.companyId),
      clientCurrencyId: inputs?.currencyId ?? '',
    );

    final taskLine = estimate == null
        ? _BudgetLine(
            label: context.tr('task'),
            value: timerHoursMinutes(worked),
          )
        : () {
            final figure = taskEstimateFigure(
              worked: worked,
              estimatedSeconds: estimate.inSeconds,
            );
            return _BudgetLine(
              label: context.tr('task'),
              value: budgetFigureText(figure, tr: tr, format: format),
              fraction: figure.fraction,
              level: figure.levelFor(thresholds),
            );
          }();

    if (inputs == null) return taskLine;
    final h = inputs.hoursAt(now);
    final a = inputs.amountAt(now);
    final tighter = tighterFigure(h, a)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        taskLine,
        const SizedBox(height: 6),
        _BudgetLine(
          key: const Key('timer_project_budget'),
          label: context.tr('project'),
          value: projectBudgetText(hours: h, amount: a, tr: tr, format: format),
          fraction: tighter.fraction,
          level: tighter.levelFor(thresholds),
        ),
      ],
    );
  }
}

/// "Label value" in the card's muted ink with the value in mono, and a bar
/// when there is a budget: the brand blue, amber from the first threshold,
/// red over.
class _BudgetLine extends StatelessWidget {
  const _BudgetLine({
    super.key,
    required this.label,
    required this.value,
    this.fraction,
    this.level = BudgetLevel.ok,
  });

  final String label;
  final String value;
  final double? fraction;
  final BudgetLevel level;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final color = switch (level) {
      BudgetLevel.ok => tokens.runningOnInverse,
      BudgetLevel.warning => tokens.warningOnInverse,
      BudgetLevel.over => tokens.overdueOnInverse,
    };
    final text = Text.rich(
      TextSpan(
        style: TextStyle(
          fontSize: 12,
          height: 16 / 12,
          color: tokens.onInverseMuted,
        ),
        children: [
          TextSpan(text: '$label '),
          TextSpan(
            text: value,
            style: _mono(
              12,
              level == BudgetLevel.ok ? tokens.onInverse : color,
            ),
          ),
        ],
      ),
    );
    final f = fraction;
    if (f == null) return text;
    Widget bar({double? width}) => SizedBox(
      width: width,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: f.clamp(0.0, 1.0),
          minHeight: 4,
          color: color,
          backgroundColor: tokens.runningTrackOnInverse,
        ),
      ),
    );
    // Beside the words, ending under Stop; on its own line at a large text
    // scale, or when the words need the width.
    if (!_largeText(context)) {
      return Row(
        children: [
          Flexible(child: text),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48),
            child: SizedBox(width: 64, child: bar()),
          ),
        ],
      );
    }
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [text, bar(width: 128)],
    );
  }
}

/// A start row's Start / Switch (and Resume) height: the touch floor on a
/// finger platform, 40 under a pointer.
double get _startButtonHeight => Env.isTouchPrimary ? InSizes.touchTarget : 40;

/// A timer stopped here: a soft block with Resume and Undo Stop for the rest
/// of the 15 minutes, and, for another company, when its Stop is sent. Its tap
/// opens the task, as a start row's does.
class _StoppedRow extends StatelessWidget {
  const _StoppedRow({
    super.key,
    required this.stopped,
    required this.inRunning,
    required this.queued,
    required this.onUndo,
    required this.onOpen,
    this.onResume,
    this.switching = false,
  });

  final PanelStopped stopped;

  /// Among running timers: "Stopped Bug triage · 0:12:08 logged · 3:41 PM".
  /// Under Just stopped: "Bug triage · 0:12:08 · stopped 3:41 PM".
  final bool inRunning;
  final bool queued;

  /// Null hides Undo Stop: a stop already in another company's outbox can't
  /// be taken back from here.
  final VoidCallback? onUndo;

  /// A new session on the task (never the old one reopened); null where the
  /// panel would offer it no start (another company, invoiced, deleted, not
  /// the user's to edit).
  final VoidCallback? onResume;

  /// With exactly one timer running Resume reads Switch, as a start row does.
  final bool switching;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final s = stopped;
    final military =
        context
            .read<Services>()
            .formatterIfReady(s.companyId)
            ?.settings
            .enableMilitaryTime ??
        false;
    final local = s.stoppedAt.toLocal();
    final time = formatTimeOfDay(local.hour, local.minute, military: military);
    final duration = formatDuration(s.session, compactDays: true);
    final name = s.title.isEmpty ? context.tr('task') : s.title;
    final title = inRunning
        ? context.tr('timer_stopped_named', {'name': name})
        : name;
    final sub = inRunning
        ? context.tr('timer_logged_at', {'duration': duration, 'time': time})
        : context.tr('timer_stopped_time', {
            'duration': duration,
            'time': time,
          });
    final fill = tokens.brightness == Brightness.dark
        ? tokens.surfaceAlt
        : tokens.bg;
    final radius = BorderRadius.circular(InRadii.r3);

    final undo = onUndo == null
        ? null
        : Semantics(
            button: true,
            label: context.tr('timer_undo_stop_named', {'name': name}),
            onTap: onUndo,
            excludeSemantics: true,
            child: TextButton.icon(
              onPressed: onUndo,
              icon: const Icon(Icons.undo, size: 18),
              label: Text(context.tr('timer_undo_stop')),
              style: TextButton.styleFrom(
                foregroundColor: tokens.accentInk,
                minimumSize: Size.square(InSizes.touchTarget),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: _buttonText(context, 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(InRadii.r2),
                ),
              ),
            ),
          );

    final resume = onResume == null
        ? null
        : Semantics(
            button: true,
            label: switching
                ? context.tr('timer_switch_named', {'name': name})
                : context.tr('timer_resume_named', {'name': name}),
            onTap: onResume,
            excludeSemantics: true,
            child: OutlinedButton(
              onPressed: onResume,
              style: OutlinedButton.styleFrom(
                minimumSize: Size(64, _startButtonHeight),
                foregroundColor: tokens.ink,
                side: BorderSide(color: tokens.borderStrong),
                padding: const EdgeInsetsDirectional.only(start: 12, end: 14),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(InRadii.r2),
                ),
                textStyle: _buttonText(context, 14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    switching ? Icons.swap_horiz : Icons.play_circle_outlined,
                    size: 18,
                    color: tokens.accentInk,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      switching
                          ? context.tr('switch')
                          : context.tr('timer_resume'),
                    ),
                  ),
                ],
              ),
            ),
          );

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
      // A local Material, so the tap's ink shows on the card's own fill.
      child: Material(
        color: fill,
        borderRadius: radius,
        child: InkWell(
          onTap: onOpen,
          borderRadius: radius,
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 4, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle, size: 20, color: tokens.paid),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: tokens.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            sub,
                            style: TextStyle(fontSize: 12, color: tokens.ink3),
                          ),
                        ],
                      ),
                    ),
                    // Alone, Undo Stop keeps its place beside the name.
                    if (resume == null && undo != null) undo,
                  ],
                ),
                if (resume != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 32,
                      top: 6,
                      end: 8,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [resume, ?undo],
                    ),
                  ),
                if (queued)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 32,
                      top: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.sync, size: 14, color: tokens.ink3),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            context.tr('timer_sends_when_opened', {
                              'company': s.companyName,
                            }),
                            style: TextStyle(fontSize: 12, color: tokens.ink3),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A task to start: its name, "Client · when", one quiet outlined Start (or
/// Switch) and ⋮. The row's tap opens the task.
class _StartRow extends StatelessWidget {
  const _StartRow({
    required this.item,
    required this.verb,
    required this.first,
    required this.formatter,
    required this.onStart,
    required this.onOpen,
    this.onStartAlongside,
    this.due = false,
    this.highlight,
    this.onPin,
  });

  /// Pin it (its task, with the last entry's description).
  final VoidCallback? onPin;

  final PanelStartable item;
  final TimerStartVerb verb;
  final bool first;
  final Formatter? formatter;
  final VoidCallback onStart;
  final VoidCallback onOpen;

  /// With one timer running, ⋮ offers a start that stops nothing.
  final VoidCallback? onStartAlongside;
  final bool due;

  /// The search's words, in bold.
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final name = item.title.isEmpty ? context.tr('task') : item.title;
    final switching = verb == TimerStartVerb.switchTo;
    final color = due ? tokens.warning : tokens.accentInk;
    final label = switching ? context.tr('switch') : context.tr('start');
    final semantics = switching
        ? context.tr('timer_switch_named', {'name': name})
        : context.tr('timer_start_named', {'name': name});
    final when = _when(context);
    final military = formatter?.settings.enableMilitaryTime ?? false;
    final subStyle = TextStyle(
      fontSize: 13,
      height: 18 / 13,
      color: tokens.ink3,
    );

    Widget sub;
    if (due) {
      final window = _bookedWindow(item.task, military);
      final rest = [window, item.client].where((s) => s.isNotEmpty).join(' · ');
      sub = Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: tokens.warning,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            context.tr('due_now'),
            style: subStyle.copyWith(
              color: tokens.warning,
              fontWeight: FontWeight.w600,
            ),
          ),
          Flexible(
            child: Text(
              rest.isEmpty ? '' : ' · $rest',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subStyle,
            ),
          ),
        ],
      );
    } else {
      sub = Text(
        [item.client, when].where((s) => s.isNotEmpty).join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: subStyle,
      );
    }

    return InkWell(
      onTap: onOpen,
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
        decoration: BoxDecoration(
          border: first
              ? null
              : BorderDirectional(top: BorderSide(color: tokens.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _Highlighted(
                      text: name,
                      highlight: highlight,
                      style: TextStyle(
                        fontSize: 15,
                        height: 20 / 15,
                        fontWeight: FontWeight.w500,
                        color: tokens.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    sub,
                  ],
                ),
              ),
            ),
            Semantics(
              button: true,
              label: semantics,
              onTap: onStart,
              excludeSemantics: true,
              child: OutlinedButton(
                onPressed: onStart,
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(64, _startButtonHeight),
                  foregroundColor: due ? tokens.warning : tokens.ink,
                  side: BorderSide(color: tokens.borderStrong),
                  padding: const EdgeInsetsDirectional.only(start: 12, end: 14),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(InRadii.r2),
                  ),
                  textStyle: _buttonText(context, 14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      switching ? Icons.swap_horiz : Icons.play_circle_outlined,
                      size: 18,
                      color: color,
                    ),
                    const SizedBox(width: 6),
                    Text(label),
                  ],
                ),
              ),
            ),
            _MoreMenu(
              color: tokens.ink3,
              items: [
                if (onStartAlongside != null)
                  (
                    context.tr('timer_start_alongside'),
                    Icons.play_circle_outlined,
                    onStartAlongside!,
                  ),
                (context.tr('timer_open_task'), Icons.open_in_new, onOpen),
                if (onPin != null)
                  (context.tr('timer_pin'), Icons.push_pin_outlined, onPin!),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// When the task was last worked: "1h 10m today", "Yesterday", a date.
  String _when(BuildContext context) {
    DateTime? last;
    for (final e in item.task.timeLog) {
      final at = e.stop ?? e.start;
      if (at != null && (last == null || at.isAfter(last))) last = at;
    }
    if (last == null) return '';
    final now = DateTime.now();
    final local = last.toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    if (day == today) {
      var worked = Duration.zero;
      for (final e in item.task.timeLog) {
        final start = e.start;
        final stop = e.stop;
        if (start == null || stop == null || stop.isAfter(now)) continue;
        final from = start.isAfter(today) ? start : today;
        if (stop.isAfter(from)) worked += stop.difference(from);
      }
      return worked > Duration.zero
          ? '${timerHoursMinutes(worked)} ${context.tr('today_marker')}'
          : context.tr('today_marker');
    }
    if (today.difference(day).inDays == 1) return context.tr('yesterday');
    final iso =
        '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    return formatter?.date(iso) ?? iso;
  }

  /// The booking's window today: "2:00 PM - 3:00 PM".
  String _bookedWindow(Task task, bool military) {
    final now = DateTime.now();
    for (final e in task.timeLog) {
      final start = e.start;
      final stop = e.stop;
      if (start == null || stop == null) continue;
      if (!isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) continue;
      if (start.isAfter(now) || stop.isBefore(now)) continue;
      String t(DateTime d) {
        final l = d.toLocal();
        return formatTimeOfDay(l.hour, l.minute, military: military);
      }

      return '${t(start)} - ${t(stop)}';
    }
    return '';
  }
}

/// [text] with each word of [highlight] it contains in bold.
class _Highlighted extends StatelessWidget {
  const _Highlighted({required this.text, required this.style, this.highlight});

  final String text;
  final TextStyle style;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final words = (highlight ?? '')
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    final lower = text.toLowerCase();
    final bold = List<bool>.filled(text.length, false);
    for (final w in words) {
      var i = lower.indexOf(w);
      while (i >= 0) {
        for (var k = i; k < i + w.length && k < bold.length; k++) {
          bold[k] = true;
        }
        i = lower.indexOf(w, i + w.length);
      }
    }
    final spans = <TextSpan>[];
    var start = 0;
    for (var i = 1; i <= text.length; i++) {
      if (i == text.length || bold[i] != bold[start]) {
        spans.add(
          TextSpan(
            text: text.substring(start, i),
            style: bold[start]
                ? const TextStyle(fontWeight: FontWeight.w700)
                : null,
          ),
        );
        start = i;
      }
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// The find-or-make box's last row: New task "…", started at once.
class _NewTaskRow extends StatelessWidget {
  const _NewTaskRow({
    required this.name,
    required this.caption,
    required this.first,
    required this.onStart,
  });

  final String name;
  final String? caption;
  final bool first;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final label = context.tr('timer_new_task_named', {'name': name});
    return InkWell(
      onTap: onStart,
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 52, 6),
        decoration: BoxDecoration(
          border: first
              ? null
              : BorderDirectional(top: BorderSide(color: tokens.border)),
        ),
        child: Row(
          children: [
            Icon(Icons.add, size: 22, color: tokens.accentInk),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: tokens.accentInk,
                    ),
                  ),
                  if (caption != null)
                    Text(
                      caption!,
                      style: TextStyle(fontSize: 13, color: tokens.ink3),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              button: true,
              label: context.tr('timer_start_named', {'name': name}),
              onTap: onStart,
              excludeSemantics: true,
              child: FilledButton.icon(
                onPressed: onStart,
                icon: const Icon(Icons.play_circle_outlined, size: 18),
                label: Text(context.tr('start')),
                style: FilledButton.styleFrom(
                  minimumSize: Size(64, _startButtonHeight),
                  backgroundColor: tokens.accent,
                  foregroundColor: tokens.onAccent,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(InRadii.r2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The tablet and desktop host: the panel as a popover beside its anchor —
/// above the floating pill, at whichever corner the grip put it; below a
/// button in an app bar. Esc, a tap outside and Android's back close it, as
/// any modal route's.
class _TimerPopoverRoute extends PopupRoute<void> {
  _TimerPopoverRoute({
    required this.anchor,
    required this.builder,
    required String barrierLabel,
  }) : _barrierLabel = barrierLabel;

  final Rect anchor;
  final WidgetBuilder builder;
  final String _barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => _barrierLabel;

  @override
  Duration get transitionDuration => InMotion.fast;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final tokens = context.inTheme;
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    // A popup route avoids no keyboard by itself: without this the soft
    // keyboard (a tablet) covered "What are you working on?" as it was typed
    // in. The layout area ends at the keyboard, so the popover moves up and
    // shrinks to stay above it.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bottomEdge = keyboard > padding.bottom ? keyboard : padding.bottom;
    final above = anchor.center.dy > size.height / 2;
    final maxHeight = above
        ? anchor.top - 8 - padding.top - 8
        : size.height - anchor.bottom - 8 - bottomEdge - 8;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: CustomSingleChildLayout(
        delegate: _PopoverLayout(anchor: anchor, above: above),
        child: SizedBox(
          width: 392,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight.clamp(240, 900)),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(InRadii.r3),
                boxShadow: tokens.shadow2,
                border: Border.all(color: tokens.border),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(InRadii.r3),
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!InMotion.of(context).enabled) return child;
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: InMotion.out),
      child: child,
    );
  }
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  _PopoverLayout({required this.anchor, required this.above});

  final Rect anchor;
  final bool above;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(constraints.maxWidth - 16, constraints.maxHeight - 16),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // rtl: physical — the anchor is a global rect; the popover takes the
    // anchor's side of the screen, whichever corner that is.
    final alignEnd = anchor.center.dx > size.width / 2;
    var x = alignEnd ? anchor.right - childSize.width : anchor.left;
    x = x.clamp(8, size.width - childSize.width - 8);
    final y = above ? anchor.top - 8 - childSize.height : anchor.bottom + 8;
    return Offset(x, y.clamp(8, size.height - childSize.height - 8));
  }

  @override
  bool shouldRelayout(_PopoverLayout old) =>
      old.anchor != anchor || old.above != above;
}

/// The Timers button on the Tasks app bar: the panel's door when nothing is
/// running (no idle ribbon) — start a recent task, or Undo Stop for 15
/// minutes.
class TimersButton extends StatelessWidget {
  const TimersButton({super.key, this.size});

  /// A square box for a dense header row (the wide Tasks views'); the
  /// app bar's own size when null.
  final double? size;

  @override
  Widget build(BuildContext context) {
    final company = context.read<Services>().auth.session.value?.currentCompany;
    if (company == null || !company.can('view_task')) {
      return const SizedBox.shrink();
    }
    final size = this.size;
    return IconButton(
      tooltip: context.tr('timers'),
      icon: const Icon(Icons.timer_outlined),
      constraints: size == null
          ? null
          : BoxConstraints.tightFor(width: size, height: size),
      padding: size == null ? null : EdgeInsets.zero,
      onPressed: () {
        // A phone's panel is the sheet; elsewhere a popover under the button.
        final box = context.findRenderObject();
        final anchor = box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null;
        unawaited(showTimerPanel(context, anchor: anchor));
      },
    );
  }
}

/// A button label's style: the theme's (so the app's font family), at
/// [size] and semibold. A bare `TextStyle` here would drop the family.
TextStyle? _buttonText(BuildContext context, double size) => Theme.of(
  context,
).textTheme.labelLarge?.copyWith(fontSize: size, fontWeight: FontWeight.w600);
