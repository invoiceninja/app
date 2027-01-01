import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/time_up_to.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';

/// What invoicing a task up to the end of last month picks
/// (docs/invoice-task-lines.md § Billing a task up to the month's end).
void main() {
  final now = DateTime(2026, 4, 10, 15);
  TimeEntry at(
    DateTime start, {
    int minutes = 60,
    bool billable = true,
    bool running = false,
  }) => TimeEntry(
    start: start,
    stop: running ? null : start.add(Duration(minutes: minutes)),
    billable: billable,
  );
  final march = at(DateTime(2026, 3, 12, 9));
  final april = at(DateTime(2026, 4, 2, 9), minutes: 90);

  Task task(String id, List<TimeEntry> log) => emptyTask().copyWith(
    id: id,
    number: '00$id',
    clientId: 'c1',
    projectId: 'p1',
    description: 'Support',
    rate: Decimal.fromInt(95),
    tagIds: const ['t'],
    customValue1: 'x',
    statusId: 's1',
    dueDate: Date(2026, 5, 1),
    estimatedSeconds: 7200,
    timeLog: log,
  );
  TimeUpTo? run(List<Task> tasks, {DateTime? at}) =>
      timeUpTo(tasks, now: at ?? now);

  test('asks only with billable time on both sides of the month', () {
    expect(
      run([
        task('1', [march]),
      ]),
      isNull,
    );
    expect(
      run([
        task('1', [april]),
      ]),
      isNull,
    );
    expect(run([task('1', const [])]), isNull);
    final off = at(DateTime(2026, 4, 2, 9), billable: false);
    expect(
      run([
        task('1', [march, off]),
      ]),
      isNull,
    );
    expect(
      run([
        task('1', [march, april]),
      ]),
      isNotNull,
    );
  });

  test('a slip of the timer since is nothing to choose', () {
    final slip = TimeEntry(
      start: DateTime(2026, 4, 2, 9),
      stop: DateTime(2026, 4, 2, 9, 0, 40),
    );
    expect(
      run([
        task('1', [march, slip]),
      ]),
      isNull,
    );
  });

  test('the earlier time goes to a task like it, with nothing of its past', () {
    final old = task('1', [march, april]);
    final r = run([old])!;
    expect(r.lastDay, DateTime(2026, 3, 31));
    expect(r.later, const Duration(minutes: 90));
    expect(r.tasks.single.timeLog, [march]);
    expect(r.parts, {
      '1': [march],
    });
    final made = taskLike(old, timeLog: [march]);
    expect(made.timeLog, [march]);
    expect(
      (made.clientId, made.projectId, made.description, made.rate),
      ('c1', 'p1', 'Support', Decimal.fromInt(95)),
    );
    expect((made.tagIds.single, made.customValue1), ('t', 'x'));
    expect(
      (made.number, made.invoiceId, made.dueDate, made.estimatedSeconds),
      ('', '', null, 0),
    );
  });

  test('a task worked only before is billed whole; only since, left off', () {
    final before = task('1', [march]);
    final r = run([
      before,
      task('2', [april]),
    ])!;
    expect(r.tasks, [before]);
    expect(r.parts, isEmpty);
    expect(r.later, const Duration(minutes: 90));
  });

  test('time crossing midnight stays whole, on the day it started', () {
    final over = at(DateTime(2026, 3, 31, 23), minutes: 180);
    final r = run([
      task('1', [over, april]),
    ])!;
    expect(r.tasks.single.timeLog, [over]);
  });

  test('time booked ahead and a running timer stay where they are', () {
    final booked = at(DateTime(2026, 4, 20, 9));
    final running = at(DateTime(2026, 4, 10, 14), running: true);
    final r = run([
      task('1', [march, april, running, booked]),
    ])!;
    expect(r.parts['1'], [march]);
  });

  test('unbilled time from before goes along, so the notes stay whole', () {
    final off = at(DateTime(2026, 3, 13, 9), billable: false);
    final r = run([
      task('1', [march, off, april]),
    ])!;
    expect(r.parts['1'], [march, off]);
  });

  test('in January the last finished month is December', () {
    final dec = at(DateTime(2026, 12, 30, 9));
    final jan = at(DateTime(2027, 1, 2, 9));
    final r = run([
      task('1', [dec, jan]),
    ], at: DateTime(2027, 1, 4, 12))!;
    expect(r.lastDay, DateTime(2026, 12, 31));
    expect(r.tasks.single.timeLog, [dec]);
  });
}
