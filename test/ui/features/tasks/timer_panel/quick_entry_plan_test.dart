import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/quick_entry.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/ui/features/tasks/timer_panel/quick_entry.dart';

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
final now = DateTime(2026, 3, 17, 14, 30);

Task _t(
  String id,
  String name, {
  String client = '',
  List<TimeEntry> log = const [],
}) => Task(
  id: id,
  number: id,
  description: name,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: client,
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: log,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

QuickEntryNames _names(List<Task> tasks) => QuickEntryNames(
  clients: const [
    QuickEntryName(id: 'acme', name: 'Acme Corp'),
    QuickEntryName(id: 'globex', name: 'Globex'),
  ],
  projects: const [],
  tasks: [
    for (final t in tasks)
      QuickEntryName(id: t.id, name: t.description, clientId: t.clientId),
  ],
  taskById: {for (final t in tasks) t.id: t},
);

void main() {
  test('plain words are a search, not a plan', () {
    expect(planQuickEntry('homepage', _names(const []), now: now), isNull);
  });

  test('"2h acme homepage" logs two hours ending now on the matched task', () {
    final homepage = _t('t1', 'Homepage redesign', client: 'acme');
    final plan = planQuickEntry(
      '2h acme homepage',
      _names([homepage]),
      now: now,
    )!;
    expect(plan.task?.id, 't1');
    expect(plan.clientId, 'acme');
    expect(plan.canLog, isTrue);
    expect(plan.entry!.stop, now);
    expect(plan.entry!.start, now.subtract(const Duration(hours: 2)));
    expect(plan.billable, isTrue);
  });

  test('no task matched: a new task named by the leftover words, with the '
      'client the words named', () {
    final plan = planQuickEntry(
      '90m new landing page globex nb',
      _names(const []),
      now: now,
    )!;
    expect(plan.createsTask, isTrue);
    expect(plan.newTaskName, 'new landing page');
    expect(plan.clientId, 'globex');
    expect(plan.billable, isFalse);
  });

  test('a range over the task\'s own time is refused and a later start '
      'offered; taking it places the entry there', () {
    final busy = _t(
      't1',
      'Homepage redesign',
      log: [
        TimeEntry(
          start: DateTime(2026, 3, 17, 9),
          stop: DateTime(2026, 3, 17, 11),
        ),
      ],
    );
    final names = _names([busy]);
    final plan = planQuickEntry('10-11 homepage', names, now: now)!;
    expect(plan.canLog, isFalse);
    expect(plan.placed.problem?.kind, TimeLogProblemKind.overlap);
    expect(plan.placed.laterStart, DateTime(2026, 3, 17, 11));
    final later = planQuickEntry(
      '10-11 homepage',
      names,
      now: now,
      useLaterStart: true,
    )!;
    expect(later.canLog, isTrue);
    expect(later.entry!.start, DateTime(2026, 3, 17, 11));
    expect(later.entry!.stop, DateTime(2026, 3, 17, 12));
  });

  test('a chip\'s choice wins over what the words said', () {
    final a = _t('a', 'Homepage redesign', client: 'acme');
    final b = _t('b', 'Panel upgrade', client: 'globex');
    final plan = planQuickEntry(
      '1h homepage',
      _names([a, b]),
      now: now,
      choices: const QuickEntryChoices(taskId: 'b', billable: false),
    )!;
    expect(plan.task?.id, 'b');
    expect(plan.clientId, 'globex');
    expect(plan.billable, isFalse);
  });

  test('the save places the entry as the preview did, the later start taken '
      'included', () {
    final busy = [
      TimeEntry(
        start: DateTime(2026, 3, 17, 9),
        stop: DateTime(2026, 3, 17, 11),
      ),
    ];
    final time = parseQuickEntry(
      '10-11 homepage',
      today: const Date(2026, 3, 17),
    );
    final plain = placeQuickPlan(
      time: time,
      log: busy,
      now: now,
      description: '',
      useLaterStart: false,
    );
    expect(plain.log, isNull);
    final later = placeQuickPlan(
      time: time,
      log: busy,
      now: now,
      description: '',
      useLaterStart: true,
    );
    expect(later.log!.last.start, DateTime(2026, 3, 17, 11));
  });
}
