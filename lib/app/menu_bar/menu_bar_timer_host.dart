import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/domain/hotkeys/global_hotkey.dart';
import 'package:admin/app/global_hotkeys.dart';
import 'package:admin/app/entity_links.dart';
import 'package:admin/app/menu_bar/linux_tray_host.dart'
    if (dart.library.io) 'package:admin/app/menu_bar/linux_tray_host_io.dart';
import 'package:admin/app/menu_bar/menu_bar_timer.dart';
import 'package:admin/app/menu_bar/tray_bridge.dart';
import 'package:admin/app/menu_bar/tray_host.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/menu_bar_bridge.dart';
import 'package:admin/domain/menu_bar/time_totals.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';
import 'package:admin/ui/features/tasks/widgets/name_task_dialog.dart';
import 'package:admin/ui/features/tasks/widgets/running_timer_pill.dart'
    show taskIdBeingEdited;
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

/// Whether this device has somewhere outside the window for the timer to sit:
/// the Mac's menu bar, Windows' taskbar, or Linux's system tray.
bool get menuBarTimerSupported => menuBarNameKey != null;

bool get menuBarIsMac => defaultTargetPlatform == TargetPlatform.macOS;
bool get _onLinux => defaultTargetPlatform == TargetPlatform.linux;

/// What that is called: a string's key, and the start of its setting's.
String? get menuBarNameKey => kIsWeb
    ? null
    : switch (defaultTargetPlatform) {
        TargetPlatform.macOS => 'menu_bar',
        TargetPlatform.windows => 'taskbar',
        TargetPlatform.linux => 'system_tray',
        _ => null,
      };

/// Connects [MenuBarTimer] to the widget tree: the app's strings, and the
/// router. Draws nothing; `main.dart` mounts it where
/// [menuBarTimerSupported].
/// Withdraws the menu bar's (or tray's) offer to stop when the computer
/// slept, once the app's own "You were away" prompt has been answered. Null
/// where no menu bar timer is mounted.
Future<void> Function()? clearMenuBarSleep;

/// The desktop's global shortcuts, while the host is up: the settings card
/// reads and sets them here (docs/global-hotkeys.md).
GlobalHotkeys? globalHotkeys;

class MenuBarTimerHost extends StatefulWidget {
  const MenuBarTimerHost({
    super.key,
    required this.services,
    required this.router,
  });

  final Services services;
  final GoRouter router;

  @override
  State<MenuBarTimerHost> createState() => _MenuBarTimerHostState();
}

class _MenuBarTimerHostState extends State<MenuBarTimerHost> {
  late final Services _services = widget.services;
  late final DevicePref<String> _usedOn = DevicePref<String>(
    _services.devicePrefs,
    DevicePrefKeys.menuBarTimerUsedOn,
    fallback: '',
  );
  late final DevicePref<String> _totals = DevicePref<String>(
    _services.devicePrefs,
    DevicePrefKeys.menuBarTotals,
    fallback: TimeTotalsChoice.initial.stored,
  );
  late final DevicePref<String> _totalsFetch = DevicePref<String>(
    _services.devicePrefs,
    DevicePrefKeys.menuBarTotalsFetch,
    fallback: '{}',
  );
  late final MenuBarTimer _timer = MenuBarTimer(
    bridge: menuBarIsMac ? MenuBarBridge() : _trayBridge(),
    tasks: _services.tasks,
    clients: _services.clients,
    projects: _services.projects,
    session: _services.auth.session,
    locked: _services.auth.appLocked,
    enabled: _services.menuBarTimer,
    animated: _services.menuBarAnimations,
    usedOn: _usedOn,
    totals: _totals,
    setTotals: _totals.set,
    totalsFetch: (companyId) =>
        TimeTotalsFetch.read(_totalsFetch.value, companyId),
    setTotalsFetch: (companyId, fetch) =>
        _totalsFetch.set(fetch.storedIn(_totalsFetch.value, companyId)),
    firstDayOfWeek: (companyId) async =>
        int.tryParse(
          (await _services.company.get(companyId))?.firstDayOfWeek ?? '',
        ) ??
        0,
    setEnabled: _services.menuBarTimer.set,
    // Automatic timesheets' indicator, wherever it can record.
    recording: autoTimesheetsPlatformSupported
        ? _services.activityRecorder
        : null,
    onRecording: (pause) => pause == null
        ? _services.activityRecorder.resume()
        : _services.activityRecorder.pause(pause),
    leftToday: autoTimesheetsPlatformSupported
        ? _services.timesheetsBacklog.today
        : null,
    onReviewToday: _services.timesheetsBacklog.reviewToday,
    setUsedOn: _usedOn.set,
    military: (companyId) =>
        _services.formatterIfReady(companyId)?.settings.enableMilitaryTime ??
        false,
    start: (companyId, taskId, {description, billable}) =>
        TaskActions.startInBackground(
          _services,
          companyId: companyId,
          taskId: taskId,
          tr: (key) => _localization?.lookupBundled(key) ?? key,
          description: description,
          billable: billable,
        ),
    pins: _services.pinnedTimersPref,
    resumeShortcut: _resumeShortcut,
    readPins: () => PinnedTimers.decode(_services.pinnedTimersPref.value),
    openTask: _openTask,
    autoStarts: (companyId) async =>
        (await _services.company.get(companyId))?.autoStartTasks ?? false,
    create: (companyId, name) => TaskActions.createInBackground(
      _services,
      companyId: companyId,
      description: name,
      tr: (key) => _localization?.lookupBundled(key) ?? key,
    ),
    rename: (companyId, taskId, name) => TaskActions.renameInBackground(
      _services,
      companyId: companyId,
      taskId: taskId,
      description: name,
    ),
    openSettings: _openSettings,
    newTask: () => widget.router.go('/tasks/new'),
    refresh: () => unawaited(_services.refreshScheduler.requestSoon()),
  );

  Localization? _localization;
  TextDirection? _direction;

  /// What the menu shows on Resume: the toggle's chord while registered.
  final ValueNotifier<String> _resumeShortcut = ValueNotifier('');

  void _showResumeShortcut() {
    final platform = _hotkeys.platform;
    final active =
        platform != null &&
        _hotkeys.status.value[HotkeyAction.toggleTimer] == HotkeyStatus.active;
    _resumeShortcut.value = active
        ? _hotkeys.choices.of(HotkeyAction.toggleTimer, platform)?.encode() ??
              ''
        : '';
  }

  late final GlobalHotkeys _hotkeys = GlobalHotkeys(
    prefs: _services.devicePrefs,
    onAction: _onHotkey,
  );

  String _tr(String key, [Map<String, String>? params]) =>
      _localization?.lookupBundled(key, params) ?? key;

  /// A global shortcut pressed, or its Linux command run, while the app may
  /// be behind (docs/global-hotkeys.md).
  Future<void> _onHotkey(HotkeyAction action) async {
    final session = _services.auth.session.value;
    final companyId = session?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) return;
    if (_services.auth.appLocked.value) {
      // Nothing changes behind the lock: the app comes forward to unlock.
      await _timer.showWindow();
      return;
    }
    switch (action) {
      case HotkeyAction.toggleTimer:
        await _toggleTimer(companyId, session!.userId);
      case HotkeyAction.quickEntry:
        await _timer.showWindow();
        final context =
            widget.router.routerDelegate.navigatorKey.currentContext;
        if (context == null || !context.mounted) return;
        // An open panel stays as it is: the request would wait for the next.
        if (_services.timerPanel.shown.value) return;
        _services.timerPanel.requestEntryFocus();
        await showTimerPanel(context);
    }
  }

  /// Stops the user's newest running timer, or starts their last task again,
  /// saying which in the menu bar's menu.
  Future<void> _toggleTimer(String companyId, String userId) async {
    final session = _services.auth.session.value;
    final tasks = [
      for (final t
          in await _services.tasks.watchAllActive(companyId: companyId).first)
        if (isOwnTimer(t, userId) &&
            !t.isInvoiced &&
            !t.isDeleted &&
            TaskActions.canEditTask(session, t))
          t,
    ];
    // When the task was last worked: a booking ahead is a plan, not work,
    // and a start would claim it rather than start (docs/task-scheduling.md).
    final now = DateTime.now();
    DateTime last(Task t) => lastWorked(t, now: now);

    final running = tasks.where((t) => t.isRunning).toList()
      ..sort(
        (a, b) => sortTimeLog(
          b.timeLog,
        ).last.start!.compareTo(sortTimeLog(a.timeLog).last.start!),
      );
    // A task open in its edit form holds a draft of its time log: only the
    // form may stop or start it, or its Save would undo this
    // (invoiceninja/app#204). The menu says "Open to stop"; here the window
    // comes forward on it.
    final editing = _timer.editingTaskId;
    if (running.isNotEmpty) {
      final task = running.first;
      if (task.id == editing) return _timer.showWindow();
      final since = sortTimeLog(task.timeLog).last.start!;
      final result = await _services.tasks.stopRunningTimer(
        companyId: companyId,
        taskId: task.id,
        only: (t) => t.id != _timer.editingTaskId,
      );
      if (result == TimerStopResult.stopped) {
        _timer.showNotice(
          _tr('hotkey_stopped', {
            'task': taskPrimaryLabel(task),
            'duration': timerHoursMinutes(DateTime.now().difference(since)),
          }),
        );
      }
      return;
    }
    final candidates = [
      for (final t in tasks)
        if (!t.id.startsWith('tmp_') &&
            t.id != editing &&
            last(t).isAfter(DateTime.fromMillisecondsSinceEpoch(0)))
          t,
    ]..sort((a, b) => last(b).compareTo(last(a)));
    if (candidates.isEmpty) return;
    // The one the menu's Resume names, whose row shows this chord.
    final resumeId = _timer.resumeTaskId;
    final task =
        candidates.where((t) => t.id == resumeId).firstOrNull ??
        candidates.first;
    final started = await TaskActions.startInBackground(
      _services,
      companyId: companyId,
      taskId: task.id,
      tr: _tr,
    );
    if (started) {
      _timer.showNotice(
        _tr('hotkey_started', {'task': taskPrimaryLabel(task)}),
      );
    }
  }

  TrayBridge _trayBridge() => TrayBridge(
    host: _onLinux ? linuxTrayHost() : ChannelTrayHost(),
    hintKey: _onLinux ? 'linuxTrayHint' : 'trayHint',
    ask: ({required question, note = ''}) async {
      final context = widget.router.routerDelegate.navigatorKey.currentContext;
      if (context == null) return null;
      return showNameTaskDialog(context, question: question, note: note);
    },
    hintShown: ({required recording}) =>
        _services.devicePrefs.read(_trayHint(recording)) ?? false,
    setHintShown: ({required recording}) =>
        _services.devicePrefs.write(_trayHint(recording), true),
  );

  static PrefKey<bool> _trayHint(bool recording) => recording
      ? DevicePrefKeys.trayRecordingHintShown
      : DevicePrefKeys.trayHintShown;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_onRoute);
    _timer.attach();
    clearMenuBarSleep = _timer.clearSleep;
    globalHotkeys = _hotkeys..start();
    _hotkeys.status.addListener(_showResumeShortcut);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final localization = Localization.of(context);
    final direction = Directionality.maybeOf(context);
    if (localization == null) return;
    if (identical(localization, _localization) && direction == _direction) {
      return;
    }
    _localization = localization;
    _direction = direction;
    _timer.setLocalization(
      // Not the company's Custom Labels: most of these words are the computer's.
      localization.lookupBundled,
      localeTag: Localizations.localeOf(context).toLanguageTag(),
      rtl: direction == TextDirection.rtl,
    );
  }

  void _onRoute() => _timer.setEditingTask(
    taskIdBeingEdited(widget.router.routerDelegate.currentConfiguration.uri),
  );

  /// Device Settings, at the menu bar's own card.
  void _openSettings() {
    const route = '/settings/device_settings';
    final label = _localization?.lookup('${menuBarNameKey}_timer');
    if (label != null) {
      context.read<SettingsRevealController?>()?.reveal(
        route: route,
        label: label,
      );
    }
    widget.router.go(route);
  }

  /// By its link, which waits behind the lock.
  void _openTask(
    String companyId,
    String taskId, {
    Future<void> Function()? andStart,
    String? description,
    bool? billable,
  }) {
    unawaited(
      _services.deepLinks.open(
        Uri(
          scheme: kAppLinkScheme,
          host: kAppLinkHost,
          path: '/tasks/$taskId',
          queryParameters: {'company': companyId},
        ),
        then: andStart == null
            ? null
            : (context) async {
                await TaskActions.startFromWidget(
                  context,
                  companyId: companyId,
                  taskId: taskId,
                  description: description,
                  billable: billable,
                );
                await andStart();
              },
      ),
    );
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRoute);
    if (clearMenuBarSleep == _timer.clearSleep) clearMenuBarSleep = null;
    if (identical(globalHotkeys, _hotkeys)) globalHotkeys = null;
    _hotkeys.status.removeListener(_showResumeShortcut);
    _hotkeys.dispose();
    _resumeShortcut.dispose();
    _timer.dispose();
    _usedOn.dispose();
    _totals.dispose();
    _totalsFetch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
