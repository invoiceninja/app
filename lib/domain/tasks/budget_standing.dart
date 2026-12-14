/// Where a budget stands: how much of it is used, how much is left, and which
/// alert thresholds that crosses.
///
/// Three budgets are read this way: a task's estimate (time), a project's
/// budgeted hours (time) and a project's budgeted amount (money). Each is a
/// [BudgetFigure]; what is "used" is the caller's business:
///
///  * a task estimate against the task's worked time (`Task.workedTime`, so a
///    booking is never counted);
///  * a project's hours against the larger of the worked time of the
///    project's tasks on this device and a floor from the server's
///    `current_hours` (see [projectHoursFigure]);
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

/// One budget and what is used of it: [TimeBudget] (seconds) or
/// [MoneyBudget] (Decimal, as all money is). Levels and thresholds go by the
/// share used, which is a ratio, not money.
sealed class BudgetFigure {
  const BudgetFigure();

  /// A budget of zero (or less) is no budget at all.
  bool get exists;

  /// What is used as a share of the budget (1.0 is 100 %); 0 with no budget.
  double get fraction;

  bool get isOver;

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

  /// What is left (or, over, by how much), and the budget, written by
  /// [format]: the one place a figure becomes words.
  ({String amount, String budget}) words(BudgetFormat format);
}

/// How a figure's values are written: time and money each by their own
/// formatter (money through `Formatter.money`, in the client's currency).
class BudgetFormat {
  const BudgetFormat({required this.time, required this.money});

  /// A positive duration.
  final String Function(Duration value) time;

  /// A positive amount.
  final String Function(Decimal value) money;
}

/// A time budget, in seconds.
class TimeBudget extends BudgetFigure {
  const TimeBudget({required this.used, required this.budget});

  final double used;
  final double budget;

  @override
  bool get exists => budget > 0;

  @override
  double get fraction => exists ? (used < 0 ? 0 : used / budget) : 0;

  /// What is left; negative once overrun.
  double get remaining => budget - used;

  @override
  bool get isOver => exists && used > budget;

  @override
  ({String amount, String budget}) words(BudgetFormat format) => (
    amount: format.time(Duration(seconds: remaining.abs().round())),
    budget: format.time(Duration(seconds: budget.round())),
  );
}

/// A money budget: Decimal end to end.
class MoneyBudget extends BudgetFigure {
  MoneyBudget({required this.used, required this.budget});

  final Decimal used;
  final Decimal budget;

  @override
  bool get exists => budget > Decimal.zero;

  @override
  double get fraction =>
      !exists || used <= Decimal.zero ? 0 : used.toDouble() / budget.toDouble();

  /// What is left; negative once overrun.
  Decimal get remaining => budget - used;

  @override
  bool get isOver => exists && used > budget;

  @override
  ({String amount, String budget}) words(BudgetFormat format) =>
      (amount: format.money(remaining.abs()), budget: format.money(budget));
}

/// A task's estimate, in seconds.
TimeBudget taskEstimateFigure({
  required Duration worked,
  required int estimatedSeconds,
}) => TimeBudget(
  used: worked.inSeconds.toDouble(),
  budget: estimatedSeconds > 0 ? estimatedSeconds.toDouble() : 0,
);

/// A project's budgeted hours, in seconds: the larger of what the device
/// counts ([deviceWorked]) and a floor taken from the server's
/// `current_hours` ([serverHours]).
///
/// The server's figure sums every entry of every task, bookings included,
/// rounded to a whole hour (`TaskRepository::calculateProjectDuration`), so
/// as a floor it drops the bookings this device knows of ([deviceBooked]) and
/// up to the half hour its rounding may have added. It still counts tasks the
/// device never loaded; the device's sum is live.
TimeBudget projectHoursFigure({
  required double budgetedHours,
  required double serverHours,
  required Duration deviceWorked,
  Duration deviceBooked = Duration.zero,
}) {
  final serverFloor = serverHours * 3600 - deviceBooked.inSeconds - 1800;
  final device = deviceWorked.inSeconds.toDouble();
  return TimeBudget(
    used: serverFloor > device ? serverFloor : device,
    budget: budgetedHours > 0 ? budgetedHours * 3600 : 0,
  );
}

/// A project's budgeted amount. [billed] is what its tasks' billable time
/// comes to at their rates.
MoneyBudget projectAmountFigure({
  required Decimal budgetedAmount,
  required Decimal billed,
}) => MoneyBudget(used: billed, budget: budgetedAmount);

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
      _alerted.remove(subject.key);
      _alerted[subject.key] = 0;
      _trim();
      return null;
    }
    if (before != null && reached <= before) {
      // Fell back from a higher one: remember the lower, so climbing again
      // announces the higher again. Moved to the end either way: the cap
      // evicts what was seen longest ago, not what was first recorded.
      _alerted.remove(subject.key);
      _alerted[subject.key] = reached;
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
  TimeBudget hoursAt(DateTime now) => projectHoursFigure(
    budgetedHours: project.budgetedHours,
    serverHours: project.currentHours,
    deviceWorked: tasks.fold(
      Duration.zero,
      (sum, t) => sum + t.workedTime(now),
    ),
    deviceBooked: tasks.fold(
      Duration.zero,
      (sum, t) => sum + t.bookedTime(now),
    ),
  );

  /// The project's money budget at [now]: each task's billable time at its
  /// rate (task, project, client, group, company).
  MoneyBudget amountAt(DateTime now) {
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
      // Seconds to hours exactly: a Decimal division, never a double.
      billed += (rate * Decimal.fromInt(seconds) / Decimal.fromInt(3600))
          .toDecimal(scaleOnInfinitePrecision: 6);
    }
    return projectAmountFigure(
      budgetedAmount: project.budgetedAmount,
      billed: billed,
    );
  }

  /// The client's currency, for writing the money figure.
  String get currencyId => client?.currencyId ?? '';

  /// The same inputs with [held] as a view holds them (edits included),
  /// over the loaded tasks: a held task counts only while it is on this
  /// project, and a loaded one the view doesn't hold (archived, which the
  /// server counts too) still counts.
  ProjectBudgetInputs withTasks(Iterable<Task> held) {
    final byId = {for (final t in held) t.id: t};
    return ProjectBudgetInputs(
      project: project,
      tasks: [
        for (final t in tasks)
          if (!byId.containsKey(t.id)) t,
        for (final t in byId.values)
          if (t.projectId == project.id) t,
      ],
      client: client,
      group: group,
      company: company,
    );
  }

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
/// "1h 10m over 3h", "$640 left of $5,000".
String budgetFigureText(
  BudgetFigure figure, {
  required String Function(String key, Map<String, String> params) tr,
  required BudgetFormat format,
}) {
  final w = figure.words(format);
  return tr(figure.isOver ? 'budget_over_of' : 'budget_left_of', {
    'amount': w.amount,
    'budget': w.budget,
  });
}

/// A project's two budgets on one line, leading with what is left:
/// "7h · $640 left of 50h · $5,000". Either part alone when only one budget
/// exists; an overrun part reads "over" on its own.
String projectBudgetText({
  required TimeBudget hours,
  required MoneyBudget amount,
  required String Function(String key, Map<String, String> params) tr,
  required BudgetFormat format,
}) {
  if (hours.exists && amount.exists && !hours.isOver && !amount.isOver) {
    final h = hours.words(format);
    final a = amount.words(format);
    return tr('budget_left_of', {
      'amount': '${h.amount} · ${a.amount}',
      'budget': '${h.budget} · ${a.budget}',
    });
  }
  return [
    if (hours.exists) budgetFigureText(hours, tr: tr, format: format),
    if (amount.exists) budgetFigureText(amount, tr: tr, format: format),
  ].join(' · ');
}
