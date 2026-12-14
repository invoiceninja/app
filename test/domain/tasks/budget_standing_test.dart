import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/budget_standing.dart';

BudgetFigure _hours(double used, double budget) =>
    TimeBudget(used: used * 3600, budget: budget * 3600);

void main() {
  const thresholds = [80, 100];

  group('BudgetFigure', () {
    test('no budget is no budget: no level, no threshold, no fraction', () {
      const f = TimeBudget(used: 5000, budget: 0);
      expect(f.exists, isFalse);
      expect(f.fraction, 0);
      expect(f.isOver, isFalse);
      expect(f.levelFor(thresholds), BudgetLevel.ok);
      expect(f.reachedThreshold(thresholds), isNull);
    });

    test('neutral below the first threshold, warning from it, over at 100', () {
      expect(_hours(7.9, 10).levelFor(thresholds), BudgetLevel.ok);
      expect(_hours(8, 10).levelFor(thresholds), BudgetLevel.warning);
      expect(_hours(10, 10).levelFor(thresholds), BudgetLevel.over);
      expect(_hours(12, 10).levelFor(thresholds), BudgetLevel.over);
    });

    test(
      'with only 100 % chosen, nothing warns before the budget is spent',
      () {
        expect(_hours(9.9, 10).levelFor(const [100]), BudgetLevel.ok);
        expect(_hours(10, 10).levelFor(const [100]), BudgetLevel.over);
      },
    );

    test('remaining goes negative once overrun', () {
      final f = _hours(11.5, 10);
      expect(f.isOver, isTrue);
      expect((f as TimeBudget).remaining, -1.5 * 3600);
    });

    test('reachedThreshold is the highest reached', () {
      expect(_hours(9, 10).reachedThreshold(const [50, 80, 100]), 80);
      expect(_hours(4, 10).reachedThreshold(const [50, 80, 100]), isNull);
    });
  });

  group('the three budgets', () {
    test('a task estimate counts worked time against it', () {
      final f = taskEstimateFigure(
        worked: const Duration(hours: 2, minutes: 30),
        estimatedSeconds: 3 * 3600,
      );
      expect(f.fraction, closeTo(2.5 / 3, 1e-9));
      expect(
        taskEstimateFigure(worked: Duration.zero, estimatedSeconds: 0).exists,
        isFalse,
      );
    });

    test(
      'a project counts the larger of the server hours and the device sum',
      () {
        // The server's figure is whole hours and as old as the last fetch.
        expect(
          projectHoursFigure(
            budgetedHours: 50,
            serverHours: 41,
            deviceWorked: const Duration(hours: 12),
          ).used,
          41 * 3600 - 1800, // less the half hour its rounding may add
        );
        // The device has the running timer the server hasn't seen yet.
        expect(
          projectHoursFigure(
            budgetedHours: 50,
            serverHours: 41,
            deviceWorked: const Duration(hours: 41, minutes: 40),
          ).used,
          (41 * 60 + 40) * 60,
        );
      },
    );

    test('a project amount is what its billable time comes to', () {
      final f = projectAmountFigure(
        budgetedAmount: Decimal.parse('5000'),
        billed: Decimal.parse('4360'),
      );
      expect(f.remaining, Decimal.parse('640'));
      expect(f.levelFor(thresholds), BudgetLevel.warning);
    });

    test(
      'money is Decimal end to end: 0.1 + 0.2 of 0.60 leaves exactly 0.30',
      () {
        final f = projectAmountFigure(
          budgetedAmount: Decimal.parse('0.60'),
          billed: Decimal.parse('0.1') + Decimal.parse('0.2'),
        );
        expect(f.remaining, Decimal.parse('0.30'));
        final words = f.words(
          BudgetFormat(time: (d) => '', money: (v) => v.toStringAsFixed(2)),
        );
        expect(words.amount, '0.30');
        expect(words.budget, '0.60');
      },
    );

    test('a view\'s tasks go over the loaded ones: an archived task it '
        'doesn\'t hold still counts, as the server counts it; a task moved '
        'to another project stops counting', () {
      Task task(String id, {String project = 'p1', String log = '[]'}) =>
          Task.fromApi(TaskApi(id: id, projectId: project, timeLog: log));
      final loaded = ProjectBudgetInputs(
        project: Project.fromApi(ProjectApi(id: 'p1', budgetedHours: 10)),
        tasks: [task('archived'), task('a'), task('moved')],
      );
      final held = loaded.withTasks([
        task('a', log: '[[1000,4600,"",true]]'),
        task('moved', project: 'p2'),
        task('elsewhere', project: 'p2'),
      ]);
      expect(held.tasks.map((t) => t.id), ['archived', 'a']);
      expect(held.tasks.last.timeLog, hasLength(1));
    });

    test('a project\'s server hours drop the bookings it counts and its '
        'rounding', () {
      // 10 h worked and 30 h booked: the server says 40 h of a 50 h budget.
      final f = projectHoursFigure(
        budgetedHours: 50,
        serverHours: 40,
        deviceWorked: const Duration(hours: 10),
        deviceBooked: const Duration(hours: 30),
      );
      expect(f.used, 10 * 3600);
      expect(f.levelFor(thresholds), BudgetLevel.ok);
    });
  });

  group('BudgetAlertPrefs', () {
    test('defaults to on at 80 % and 100 %', () {
      final p = BudgetAlertPrefs.decode(null);
      expect(p.enabled, isTrue);
      expect(p.thresholds, [80, 100]);
      expect(p.active, [80, 100]);
    });

    test('round-trips, sorted and distinct', () {
      final p = const BudgetAlertPrefs().copyWith(
        enabled: false,
        thresholds: [100, 50, 50],
      );
      final back = BudgetAlertPrefs.decode(p.encode());
      expect(back.enabled, isFalse);
      expect(back.thresholds, [50, 100]);
      expect(back.active, isEmpty);
    });

    test('a broken or unknown value reads as the defaults, an unoffered '
        'threshold is dropped', () {
      expect(BudgetAlertPrefs.decode('{not json').thresholds, [80, 100]);
      expect(BudgetAlertPrefs.decode('[1,2]').thresholds, [80, 100]);
      expect(
        BudgetAlertPrefs.decode(
          '{"enabled":true,"thresholds":[80,85,100]}',
        ).thresholds,
        [80, 100],
      );
    });
  });

  group('BudgetAlertLedger', () {
    const task = BudgetSubject.taskEstimate('t1');

    test('announces each threshold once, as it is reached', () {
      final ledger = BudgetAlertLedger();
      expect(ledger.take(task, _hours(5, 10), thresholds), isNull);
      expect(ledger.take(task, _hours(8.2, 10), thresholds), 80);
      expect(ledger.take(task, _hours(9, 10), thresholds), isNull);
      expect(ledger.take(task, _hours(10.1, 10), thresholds), 100);
      expect(ledger.take(task, _hours(12, 10), thresholds), isNull);
    });

    test('a jump past two thresholds announces only the higher', () {
      final ledger = BudgetAlertLedger();
      expect(ledger.take(task, _hours(11, 10), thresholds), 100);
    });

    test('falling back below a threshold lets it be announced again', () {
      final ledger = BudgetAlertLedger();
      expect(ledger.take(task, _hours(10.5, 10), thresholds), 100);
      // The budget was raised to 12 h: 87 %.
      expect(ledger.take(task, _hours(10.5, 12), thresholds), isNull);
      expect(ledger.take(task, _hours(12.5, 12), thresholds), 100);
      // And below every threshold, seen with a clean slate.
      expect(ledger.take(task, _hours(1, 12), thresholds), isNull);
      expect(ledger.knows(task), isTrue);
      expect(ledger.take(task, _hours(10, 12), thresholds), 80);
    });

    test('seed records an old overrun without announcing it', () {
      final ledger = BudgetAlertLedger()
        ..seed(task, _hours(11, 10), thresholds);
      expect(ledger.take(task, _hours(12, 10), thresholds), isNull);
    });

    test('subjects are kept apart and survive a round trip', () {
      final ledger = BudgetAlertLedger();
      ledger.take(task, _hours(9, 10), thresholds);
      const project = BudgetSubject.projectHours('p1');
      final back = BudgetAlertLedger.decode(ledger.encode());
      expect(back.knows(task), isTrue);
      expect(back.knows(project), isFalse);
      expect(back.take(project, _hours(9, 10), thresholds), 80);
    });

    test('keeps the newest entries only', () {
      final ledger = BudgetAlertLedger();
      for (var i = 0; i < BudgetAlertLedger.maxEntries + 5; i++) {
        ledger.take(
          BudgetSubject.taskEstimate('t$i'),
          _hours(9, 10),
          thresholds,
        );
      }
      expect(ledger.knows(const BudgetSubject.taskEstimate('t0')), isFalse);
      expect(
        ledger.knows(
          BudgetSubject.taskEstimate('t${BudgetAlertLedger.maxEntries + 4}'),
        ),
        isTrue,
      );
    });
  });
}
