import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/budget_alerts.dart';
import 'package:admin/domain/tasks/budget_standing.dart';

BudgetCheck _check(double usedHours, {String id = 't1', bool mine = true}) =>
    BudgetCheck(
      subject: BudgetSubject.taskEstimate(id),
      kind: BudgetKind.taskEstimate,
      figure: TimeBudget(used: usedHours * 3600, budget: 10 * 3600),
      name: 'Design',
      companyId: 'co',
      entityId: id,
      mine: mine,
    );

void main() {
  const thresholds = [80, 100];

  test(
    'a budget first seen is recorded, not announced, wherever it stands',
    () {
      final ledger = BudgetAlertLedger();
      expect(
        collectBudgetAlerts(
          checks: [
            _check(12),
            _check(5, id: 't2'),
          ],
          ledger: ledger,
          thresholds: thresholds,
        ),
        isEmpty,
      );
      // The overrun stays quiet; the one below crosses later, and that is news.
      final alerts = collectBudgetAlerts(
        checks: [
          _check(13),
          _check(8.5, id: 't2'),
        ],
        ledger: ledger,
        thresholds: thresholds,
      );
      expect(alerts.map((a) => (a.check.entityId, a.threshold)), [('t2', 80)]);
      expect(alerts.single.isOver, isFalse);
    },
  );

  test('crossing 100 is announced once, as over', () {
    final ledger = BudgetAlertLedger();
    collectBudgetAlerts(
      checks: [_check(9)],
      ledger: ledger,
      thresholds: thresholds,
    );
    final alerts = collectBudgetAlerts(
      checks: [_check(10.5)],
      ledger: ledger,
      thresholds: thresholds,
    );
    expect(alerts.single.isOver, isTrue);
    expect(
      collectBudgetAlerts(
        checks: [_check(11)],
        ledger: ledger,
        thresholds: thresholds,
      ),
      isEmpty,
    );
  });

  test('someone else\'s crossing is recorded, never announced: not then, '
      'and not later as news', () {
    final ledger = BudgetAlertLedger();
    collectBudgetAlerts(
      checks: [_check(5, mine: false)],
      ledger: ledger,
      thresholds: thresholds,
    );
    expect(
      collectBudgetAlerts(
        checks: [_check(10.5, mine: false)],
        ledger: ledger,
        thresholds: thresholds,
      ),
      isEmpty,
    );
    // Assigned to the user since: still not news.
    expect(
      collectBudgetAlerts(
        checks: [_check(10.6)],
        ledger: ledger,
        thresholds: thresholds,
      ),
      isEmpty,
    );
  });

  test('switched off, nothing is checked', () {
    final ledger = BudgetAlertLedger();
    expect(
      collectBudgetAlerts(checks: [_check(9)], ledger: ledger, thresholds: []),
      isEmpty,
    );
    expect(ledger.knows(const BudgetSubject.taskEstimate('t1')), isFalse);
  });
}
