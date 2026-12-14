import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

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
    setUsedOn: _usedOn.set,
    military: (companyId) =>
        _services.formatterIfReady(companyId)?.settings.enableMilitaryTime ??
        false,
    start: (companyId, taskId) => TaskActions.startInBackground(
      _services,
      companyId: companyId,
      taskId: taskId,
      tr: (key) => _localization?.lookupBundled(key) ?? key,
    ),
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

  TrayBridge _trayBridge() => TrayBridge(
    host: _onLinux ? linuxTrayHost() : ChannelTrayHost(),
    hintKey: _onLinux ? 'linuxTrayHint' : 'trayHint',
    ask: ({required question, note = ''}) async {
      final context = widget.router.routerDelegate.navigatorKey.currentContext;
      if (context == null) return null;
      return showNameTaskDialog(context, question: question, note: note);
    },
    hintShown: () =>
        _services.devicePrefs.read(DevicePrefKeys.trayHintShown) ?? false,
    setHintShown: () =>
        _services.devicePrefs.write(DevicePrefKeys.trayHintShown, true),
  );

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_onRoute);
    _timer.attach();
    clearMenuBarSleep = _timer.clearSleep;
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
    _timer.dispose();
    _usedOn.dispose();
    _totals.dispose();
    _totalsFetch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
