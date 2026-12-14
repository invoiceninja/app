import 'package:admin/domain/tasks/budget_standing.dart';

/// Which budget a check is about, for the alert's words.
enum BudgetKind { taskEstimate, projectHours, projectAmount }

/// One budget to check now: what it is about, where it stands, and the names
/// an alert would use.
class BudgetCheck {
  const BudgetCheck({
    required this.subject,
    required this.kind,
    required this.figure,
    required this.name,
    required this.companyId,
    required this.entityId,
    this.currencyId = '',
    this.mine = true,
  });

  /// Whether the user is told of a crossing: their own task (`isOwnTimer`),
  /// or a project with one of theirs in it. Anyone else's is recorded
  /// quietly, so it is not news later either.
  final bool mine;

  /// The client's currency, for writing a money figure.
  final String currencyId;

  final BudgetSubject subject;
  final BudgetKind kind;
  final BudgetFigure figure;

  /// The task's or the project's name.
  final String name;
  final String companyId;

  /// The task's or the project's id, for the alert's Open.
  final String entityId;
}

/// A threshold just crossed.
class BudgetAlert {
  const BudgetAlert({required this.check, required this.threshold});

  final BudgetCheck check;

  /// The percentage crossed; 100 or more means the budget is spent.
  final int threshold;

  bool get isOver => threshold >= 100;
}

/// The alerts [checks] call for, recorded in [ledger] so each threshold is
/// announced once.
///
/// A budget seen for the first time is recorded without an alert: opening the
/// app on an old overrun is not news. Only a crossing seen happen is. One
/// alert per subject per call, the highest threshold crossed. A check that
/// isn't [BudgetCheck.mine] is recorded and never announced.
List<BudgetAlert> collectBudgetAlerts({
  required Iterable<BudgetCheck> checks,
  required BudgetAlertLedger ledger,
  required List<int> thresholds,
}) {
  if (thresholds.isEmpty) return const [];
  final alerts = <BudgetAlert>[];
  // A project's hours and money crossing together are one alert, the one
  // further along: two toasts with one title would read as a repeat.
  final byProject = <String, int>{};
  for (final check in checks) {
    if (!check.figure.exists) continue;
    if (!ledger.knows(check.subject)) {
      ledger.seed(check.subject, check.figure, thresholds);
      continue;
    }
    final threshold = ledger.take(check.subject, check.figure, thresholds);
    if (threshold == null || !check.mine) continue;
    final alert = BudgetAlert(check: check, threshold: threshold);
    if (check.kind == BudgetKind.taskEstimate) {
      alerts.add(alert);
      continue;
    }
    final key = '${check.companyId}|${check.entityId}';
    final at = byProject[key];
    if (at == null) {
      byProject[key] = alerts.length;
      alerts.add(alert);
    } else if (threshold > alerts[at].threshold) {
      alerts[at] = alert;
    }
  }
  return alerts;
}
