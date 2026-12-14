/// Where a budget stands: how much of it is used, how much is left, and which
/// alert thresholds that crosses.
///
/// Three budgets are read this way: a task's estimate (time), a project's
/// budgeted hours (time) and a project's budgeted amount (money). Each is a
/// [BudgetFigure]; what is "used" is the caller's business:
///
///  * a task estimate against the task's worked time (`Task.workedTime`, so a
///    booking is never counted);
///  * a project's hours against the larger of the server's `current_hours`
///    and the worked time of the project's tasks on this device: the server's
///    figure is rounded to whole hours and only as fresh as the last fetch, the
///    device's can miss tasks it never loaded, and neither over-counts;
///  * a project's amount against its tasks' billable hours at their rates.
library;

import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/task_rate.dart';

/// How close a budget is to being spent.
enum BudgetLevel {
  /// Below the first alert threshold.
  ok,

  /// At or past an alert threshold below 100 %.
  warning,

  /// At or past 100 %.
  over,
}

/// One budget and what is used of it, in the budget's own unit (seconds for
/// time, the money amount for money).
class BudgetFigure {
  const BudgetFigure({required this.used, required this.budget});

  final double used;
  final double budget;

  /// A budget of zero (or less) is no budget at all.
  bool get exists => budget > 0;

  /// What is used as a share of the budget (1.0 is 100 %); 0 with no budget.
  double get fraction => exists ? (used < 0 ? 0 : used / budget) : 0;

  /// What is left; negative once overrun.
  double get remaining => budget - used;

  bool get isOver => exists && used > budget;

  /// Where this budget stands against [thresholds] (percentages).
  BudgetLevel levelFor(List<int> thresholds) {
    if (!exists) return BudgetLevel.ok;
    final pct = fraction * 100;
    if (pct >= 100) return BudgetLevel.over;
    final lowest = thresholds
        .where((t) => t < 100)
        .fold<int?>(null, (low, t) => low == null || t < low ? t : low);
    // With no threshold under 100 % there is nothing to warn of first, so the
    // colour stays neutral until the budget is spent.
    return lowest != null && pct >= lowest
        ? BudgetLevel.warning
        : BudgetLevel.ok;
  }

  /// The highest of [thresholds] this figure has reached; null when none.
  int? reachedThreshold(List<int> thresholds) {
    if (!exists) return null;
    final pct = fraction * 100;
    int? reached;
    for (final t in thresholds) {
      if (pct >= t && (reached == null || t > reached)) reached = t;
    }
    return reached;
  }
}

/// A task's estimate as a [BudgetFigure], in seconds.
BudgetFigure taskEstimateFigure({
  required Duration worked,
  required int estimatedSeconds,
}) => BudgetFigure(
  used: worked.inSeconds.toDouble(),
  budget: estimatedSeconds > 0 ? estimatedSeconds.toDouble() : 0,
);

/// A project's budgeted hours as a [BudgetFigure], in seconds. [serverHours]
/// is the project's `current_hours`; [deviceWorked] the worked time of the
/// project's tasks this device holds. See the note at the top of the file.
BudgetFigure projectHoursFigure({
  required double budgetedHours,
  required double serverHours,
  required Duration deviceWorked,
}) {
  final server = serverHours * 3600;
  final device = deviceWorked.inSeconds.toDouble();
  return BudgetFigure(
    used: server > device ? server : device,
    budget: budgetedHours > 0 ? budgetedHours * 3600 : 0,
  );
}

/// A project's budgeted amount as a [BudgetFigure]. [billed] is what its
/// tasks' billable time comes to at their rates.
BudgetFigure projectAmountFigure({
  required Decimal budgetedAmount,
  required Decimal billed,
}) => BudgetFigure(
  used: billed.toDouble(),
  budget: budgetedAmount > Decimal.zero ? budgetedAmount.toDouble() : 0,
);

/// The thresholds in percent a user may pick, in order.
const kBudgetAlertThresholdChoices = <int>[50, 75, 80, 90, 100];

/// The Budget alerts card's state: on, and at which percentages.
class BudgetAlertPrefs {
  const BudgetAlertPrefs({this.enabled = true, this.thresholds = defaults});

  /// The plan's default: warn at 80 % and again when the budget is spent.
  static const defaults = <int>[80, 100];

  final bool enabled;

  /// Sorted, distinct, each one of [kBudgetAlertThresholdChoices].
  final List<int> thresholds;

  /// Lenient: a missing or broken value is the defaults, and a threshold the
  /// app no longer offers is dropped.
  factory BudgetAlertPrefs.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const BudgetAlertPrefs();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const BudgetAlertPrefs();
      final list = map['thresholds'];
      final thresholds = list is List
          ? ({
              for (final t in list)
                if (t is num &&
                    kBudgetAlertThresholdChoices.contains(t.toInt()))
                  t.toInt(),
            }.toList()..sort())
          : defaults;
      return BudgetAlertPrefs(
        enabled: map['enabled'] is bool ? map['enabled'] as bool : true,
        thresholds: thresholds,
      );
    } on FormatException {
      return const BudgetAlertPrefs();
    }
  }

  String encode() => jsonEncode({'enabled': enabled, 'thresholds': thresholds});

  /// The thresholds alerts fire at: none while switched off.
  List<int> get active => enabled ? thresholds : const [];

  BudgetAlertPrefs copyWith({bool? enabled, List<int>? thresholds}) =>
      BudgetAlertPrefs(
        enabled: enabled ?? this.enabled,
        thresholds: thresholds == null
            ? this.thresholds
            : ({...thresholds}.toList()..sort()),
      );
}

/// Which budget an alert is about. The key of what has been alerted already.
class BudgetSubject {
  const BudgetSubject.taskEstimate(String taskId)
    : key = 'task:$taskId:estimate';
  const BudgetSubject.projectHours(String projectId)
    : key = 'project:$projectId:hours';
  const BudgetSubject.projectAmount(String projectId)
    : key = 'project:$projectId:amount';

  final String key;

  @override
  bool operator ==(Object other) => other is BudgetSubject && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// What has been alerted already, so each threshold is announced once: the
/// highest threshold announced per [BudgetSubject].
///
/// A budget that falls back below a threshold (raised, or time removed)
/// forgets it, so crossing it again announces it again. Kept on the device for
/// the account; the newest [maxEntries] subjects are kept.
class BudgetAlertLedger {
  BudgetAlertLedger([Map<String, int>? alerted]) : _alerted = {...?alerted};

  static const maxEntries = 200;

  final Map<String, int> _alerted;

  factory BudgetAlertLedger.decode(String? raw) {
    if (raw == null || raw.isEmpty) return BudgetAlertLedger();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return BudgetAlertLedger();
      return BudgetAlertLedger({
        for (final MapEntry(:key, :value) in map.entries)
          if (key is String && value is num) key: value.toInt(),
      });
    } on FormatException {
      return BudgetAlertLedger();
    }
  }

  String encode() => jsonEncode(_alerted);

  /// The threshold to announce for [subject] now, if any, and records it.
  ///
  /// Null when [figure] has reached no threshold above the one already
  /// announced. Only the highest newly reached one is announced: a timer saved
  /// from 70 % to 105 % says it is over budget, not also that it passed 80 %.
  int? take(BudgetSubject subject, BudgetFigure figure, List<int> thresholds) {
    final reached = figure.reachedThreshold(thresholds);
    final before = _alerted[subject.key];
    if (reached == null) {
      // Seen, below every threshold: 0, so climbing again is news.
      _alerted[subject.key] = 0;
      _trim();
      return null;
    }
    if (before != null && reached <= before) {
      // Fell back from a higher one: remember the lower, so climbing again
      // announces the higher again.
      if (reached < before) _alerted[subject.key] = reached;
      return null;
    }
    _alerted.remove(subject.key);
    _alerted[subject.key] = reached;
    _trim();
    return reached;
  }

  void _trim() {
    while (_alerted.length > maxEntries) {
      _alerted.remove(_alerted.keys.first);
    }
  }

  /// Records what [figure] has reached without announcing it: for a budget
  /// seen for the first time that was already past its thresholds, so opening
  /// the app on an old overrun is not an alert.
  void seed(BudgetSubject subject, BudgetFigure figure, List<int> thresholds) {
    if (_alerted.containsKey(subject.key)) return;
    _alerted[subject.key] = figure.reachedThreshold(thresholds) ?? 0;
    _trim();
  }

  bool knows(BudgetSubject subject) => _alerted.containsKey(subject.key);
}

/// What a project's budgets are measured against: the project, its tasks this
/// device holds, and what their rates resolve through. Loaded once and read
/// at any instant ([hoursAt], [amountAt]), so a running timer moves the
/// figures without a reload.
class ProjectBudgetInputs {
  const ProjectBudgetInputs({
    required this.project,
    required this.tasks,
    this.client,
    this.group,
    this.company,
  });

  final Project project;
  final List<Task> tasks;
  final Client? client;
  final GroupSetting? group;
  final Company? company;

  bool get hasBudget =>
      project.budgetedHours > 0 || project.budgetedAmount > Decimal.zero;

  /// The project's hours budget at [now]; see [projectHoursFigure].
  BudgetFigure hoursAt(DateTime now) => projectHoursFigure(
    budgetedHours: project.budgetedHours,
    serverHours: project.currentHours,
    deviceWorked: tasks.fold(
      Duration.zero,
      (sum, t) => sum + t.workedTime(now),
    ),
  );

  /// The project's money budget at [now]: each task's billable time at its
  /// rate (task, project, client, group, company).
  BudgetFigure amountAt(DateTime now) {
    var billed = Decimal.zero;
    for (final t in tasks) {
      final seconds = t.billableDuration(now).inSeconds;
      if (seconds <= 0) continue;
      final rate = resolveTaskRate(
        task: t,
        project: project,
        client: client,
        group: group,
        company: company,
      );
      billed += rate * Decimal.parse((seconds / 3600).toStringAsFixed(4));
    }
    return projectAmountFigure(
      budgetedAmount: project.budgetedAmount,
      billed: billed,
    );
  }

  /// The same inputs over [tasks] instead (a screen that already holds the
  /// project's tasks, live).
  ProjectBudgetInputs withTasks(List<Task> tasks) => ProjectBudgetInputs(
    project: project,
    tasks: tasks,
    client: client,
    group: group,
    company: company,
  );

  /// The same inputs with [task] as it is now, for a draft (the task form)
  /// or a timer that has moved on since the load.
  ProjectBudgetInputs withTask(Task task) => ProjectBudgetInputs(
    project: project,
    tasks: [
      for (final t in tasks)
        if (t.id != task.id) t,
      if (task.projectId == project.id) task,
    ],
    client: client,
    group: group,
    company: company,
  );
}

/// The tighter of two figures: the one with less of its budget left, as a
/// share. Null when neither has a budget.
BudgetFigure? tighterFigure(BudgetFigure? a, BudgetFigure? b) {
  final x = (a?.exists ?? false) ? a : null;
  final y = (b?.exists ?? false) ? b : null;
  if (x == null) return y;
  if (y == null) return x;
  return x.fraction >= y.fraction ? x : y;
}

/// One budget's words, leading with what is left: "29m left of 3h",
/// "1h 10m over 3h"; money through [money]. [time] formats seconds.
String budgetFigureText(
  BudgetFigure figure, {
  required String Function(String key, Map<String, String> params) tr,
  required String Function(double value) format,
}) {
  final over = figure.isOver;
  return tr(over ? 'budget_over_of' : 'budget_left_of', {
    'amount': format(over ? -figure.remaining : figure.remaining),
    'budget': format(figure.budget),
  });
}

/// A project's two budgets on one line, leading with what is left:
/// "7h · $640 left of 50h · $5,000". Either part alone when only one budget
/// exists; an overrun part reads "over" on its own.
String projectBudgetText({
  required BudgetFigure hours,
  required BudgetFigure amount,
  required String Function(String key, Map<String, String> params) tr,
  required String Function(double seconds) time,
  required String Function(double amount) money,
}) {
  if (hours.exists && amount.exists && !hours.isOver && !amount.isOver) {
    return tr('budget_left_of', {
      'amount': '${time(hours.remaining)} · ${money(amount.remaining)}',
      'budget': '${time(hours.budget)} · ${money(amount.budget)}',
    });
  }
  return [
    if (hours.exists) budgetFigureText(hours, tr: tr, format: time),
    if (amount.exists) budgetFigureText(amount, tr: tr, format: money),
  ].join(' · ');
}
