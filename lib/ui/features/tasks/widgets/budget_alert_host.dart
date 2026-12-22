import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/budgets/project_budget_loader.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/tasks/budget_alerts.dart';
import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/domain/home_widgets/widget_snapshot_builder.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/tasks/widgets/budget_format.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart';

/// Announces a budget threshold the moment it is crossed: a task's estimate,
/// or its project's hours or money budget, at the percentages Device Settings
/// → Time Tracking → Budget alerts chose (docs/budget-alerts.md).
///
/// Two things cross one: a running timer (the timer panel's list, checked
/// each minute) and a save (any task of the open company changing, the
/// weekly sheet's and the form's included). Only the user's own are told: a
/// task of theirs (`isOwnTimer`), or a project with one of theirs in it;
/// anyone else's crossing is recorded quietly. Each threshold is announced
/// once ([BudgetAlertLedger]), and a budget first seen is recorded, not
/// announced. Mounted once, around the shell.
class BudgetAlertHost extends StatefulWidget {
  const BudgetAlertHost({super.key, required this.child});

  final Widget child;

  @override
  State<BudgetAlertHost> createState() => _BudgetAlertHostState();
}

class _BudgetAlertHostState extends State<BudgetAlertHost> {
  late final Services _services;
  late final TimerPanelController _panel;
  Timer? _ticker;
  StreamSubscription<List<Task>>? _saves;
  String? _companyId;
  Map<String, DateTime> _seenUpdates = const {};
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _panel = _services.timerPanel;
    _panel.addListener(_onTimers);
    _services.auth.session.addListener(_onSession);
    _onSession();
    _onTimers();
  }

  @override
  void dispose() {
    _panel.removeListener(_onTimers);
    _services.auth.session.removeListener(_onSession);
    _ticker?.cancel();
    _saves?.cancel();
    super.dispose();
  }

  void _onSession() {
    final companyId = _services.auth.session.value?.currentCompanyId;
    if (companyId == _companyId) return;
    _companyId = companyId;
    _saves?.cancel();
    _seenUpdates = const {};
    if (companyId == null) return;
    _saves = _services.tasks
        .watchRecentlyWorked(companyId: companyId, limit: 40)
        .listen((tasks) => _onSaves(companyId, tasks));
  }

  void _onTimers() {
    final running = _panel.running.isNotEmpty;
    if (running != (_ticker != null)) {
      _ticker?.cancel();
      _ticker = running
          ? Timer.periodic(const Duration(minutes: 1), (_) => _checkTimers())
          : null;
    }
    _checkTimers();
  }

  /// The tasks whose `updated_at` moved since the last emission: saved here,
  /// or synced from elsewhere.
  Future<void> _onSaves(String companyId, List<Task> tasks) async {
    // The first emission is every task: checking it records where each
    // budget stands (a budget first seen is never announced), so the next
    // save that crosses a threshold is news.
    final first = _seenUpdates.isEmpty;
    final changed = [
      for (final t in tasks)
        if (first || _seenUpdates[t.id] != t.updatedAt) t,
    ];
    _seenUpdates = {for (final t in tasks) t.id: t.updatedAt};
    if (changed.isEmpty) return;
    final running = {for (final p in _panel.running) p.taskId};
    final userId = _userId;
    final checks = <BudgetCheck>[];
    final now = DateTime.now();
    final projects = <String>{};
    for (final t in changed) {
      // A running one is the timers' to check, each minute.
      if (running.contains(t.id)) continue;
      checks.add(
        _estimateCheck(
          companyId,
          t,
          t.workedTime(now),
          mine: isOwnTimer(t, userId),
        ),
      );
      if (t.projectId.isNotEmpty) projects.add(t.projectId);
    }
    for (final projectId in projects) {
      final inputs = await loadProjectBudget(
        _services,
        companyId: companyId,
        projectId: projectId,
      );
      if (inputs != null) {
        checks.addAll(_projectChecks(companyId, inputs, now, userId: userId));
      }
    }
    _announce(checks);
  }

  Future<void> _checkTimers() async {
    if (_checking) return;
    _checking = true;
    try {
      final now = DateTime.now();
      final userId = _userId;
      final checks = <BudgetCheck>[];
      for (final t in _panel.running) {
        final session = now.difference(t.since);
        final worked =
            t.workedBefore + (session.isNegative ? Duration.zero : session);
        // A teammate's task timed here is still theirs: not announced.
        checks.add(
          _estimateCheck(
            t.companyId,
            t.task,
            worked,
            mine: isOwnTimer(t.task, userId),
          ),
        );
        final inputs = t.projectBudget?.withTask(t.task);
        if (inputs != null) {
          checks.addAll(
            _projectChecks(t.companyId, inputs, now, userId: userId),
          );
        }
      }
      _announce(checks, fromTimers: true);
    } finally {
      _checking = false;
    }
  }

  /// The signed-in user, whose own tasks (`isOwnTimer`) are announced.
  String get _userId => _services.auth.session.value?.userId ?? '';

  BudgetCheck _estimateCheck(
    String companyId,
    Task task,
    Duration worked, {
    required bool mine,
  }) => BudgetCheck(
    subject: BudgetSubject.taskEstimate(task.id),
    kind: BudgetKind.taskEstimate,
    figure: taskEstimateFigure(
      worked: worked,
      estimatedSeconds: task.estimatedSeconds,
    ),
    name: widgetTaskTitle(task),
    companyId: companyId,
    entityId: task.id,
    mine: mine,
  );

  List<BudgetCheck> _projectChecks(
    String companyId,
    ProjectBudgetInputs inputs,
    DateTime now, {
    required String userId,
  }) {
    final p = inputs.project;
    // The whole project's figure, told only to someone with a task in it.
    final mine = inputs.tasks.any((t) => isOwnTimer(t, userId));
    return [
      BudgetCheck(
        subject: BudgetSubject.projectHours(p.id),
        kind: BudgetKind.projectHours,
        figure: inputs.hoursAt(now),
        name: p.name,
        companyId: companyId,
        entityId: p.id,
        currencyId: inputs.currencyId,
        mine: mine,
      ),
      BudgetCheck(
        subject: BudgetSubject.projectAmount(p.id),
        kind: BudgetKind.projectAmount,
        figure: inputs.amountAt(now),
        name: p.name,
        companyId: companyId,
        entityId: p.id,
        currencyId: inputs.currencyId,
        mine: mine,
      ),
    ];
  }

  void _announce(List<BudgetCheck> checks, {bool fromTimers = false}) {
    if (checks.isEmpty || !mounted) return;
    // Recorded while switched off too, quietly: switching alerts back on
    // must not announce a crossing made while they were off, days late.
    final prefs = BudgetAlertPrefs.decode(
      _services.devicePrefs.read(DevicePrefKeys.budgetAlerts),
    );
    final thresholds = prefs.thresholds;
    if (thresholds.isEmpty) return;
    final before = _services.devicePrefs.read(
      DevicePrefKeys.budgetAlertsAnnounced,
    );
    final ledger = BudgetAlertLedger.decode(before);
    final alerts = collectBudgetAlerts(
      checks: checks,
      ledger: ledger,
      thresholds: thresholds,
    );
    // Checked each minute while a timer runs: written only when it changed.
    final after = ledger.encode();
    if (after != before) {
      unawaited(
        _services.devicePrefs.write(
          DevicePrefKeys.budgetAlertsAnnounced,
          after,
        ),
      );
    }
    if (prefs.active.isEmpty) return;
    for (final alert in alerts) {
      _show(alert, fromTimers: fromTimers);
    }
  }

  void _show(BudgetAlert alert, {required bool fromTimers}) {
    final check = alert.check;
    final isProject = check.kind != BudgetKind.taskEstimate;
    final title = context.tr(
      switch ((isProject, alert.isOver)) {
        (false, false) => 'budget_alert_task',
        (false, true) => 'budget_alert_task_over',
        (true, false) => 'budget_alert_project',
        (true, true) => 'budget_alert_project_over',
      },
      {'name': check.name, 'percent': '${alert.threshold}'},
    );
    final detail = budgetFigureText(
      check.figure,
      tr: (key, p) => context.tr(key, p),
      format: budgetFormat(
        _services.formatterIfReady(check.companyId),
        clientCurrencyId: check.currencyId,
      ),
    );
    final active =
        check.companyId == _services.auth.session.value?.currentCompanyId;
    final action = active
        ? NotifyAction(context.tr('open'), () {
            if (!mounted) return;
            goEntityRecord(
              context,
              isProject ? EntityType.project : EntityType.task,
              check.entityId,
            );
          })
        : null;
    if (alert.isOver) {
      _services.toasts.error(title, detail: detail, action: action);
    } else {
      _services.toasts.warning(title, detail: detail, action: action);
    }
    // With the window hidden (not merely behind another one, which a
    // desktop also reports as inactive) the toast waits unseen: a running
    // timer's crossing goes out as a notification too. Only where the user
    // has started notifications by turning a reminder on: an alert never
    // starts them, or asks for permission.
    final state = WidgetsBinding.instance.lifecycleState;
    final hidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    final notifications = _services.localNotifications;
    // Not where automatic timesheets' reminder alone started them.
    if (kRemindersShipped && fromTimers && hidden && notifications.isReady) {
      unawaited(
        notifications.show(
          id: kBudgetAlertNotificationId,
          title: title,
          body: detail,
          payload: 'budget',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
