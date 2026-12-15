import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';

const day = Date(2026, 3, 17);

/// A local wall-clock instant on [d], held in UTC as entries are.
DateTime at(int h, [int m = 0, Date d = day]) =>
    DateTime(d.year, d.month, d.day, h, m).toUtc();

TimeEntry entry(DateTime start, DateTime? stop, {bool billable = true}) =>
    TimeEntry(start: start, stop: stop, billable: billable);

Task task(String id, List<TimeEntry> log, {String invoiceId = '', Date? due}) =>
    Task(
      id: id,
      number: id,
      description: id,
      rate: Decimal.zero,
      invoiceId: invoiceId,
      clientId: '',
      projectId: '',
      statusId: 's1',
      statusOrder: 0,
      assignedUserId: '',
      timeLog: log,
      dueDate: due,
      customValue1: '',
      customValue2: '',
      customValue3: '',
      customValue4: '',
      updatedAt: _epoch,
      createdAt: _epoch,
      archivedAt: null,
      isDeleted: false,
    );

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

void main() {
  final now = at(14, 40);

  group('laneBlocks', () {
    test('draws each entry as what it is, earliest first', () {
      final blocks = laneBlocks(
        [
          task('run', [entry(at(13, 45), null)]),
          task('worked', [entry(at(11, 45), at(13, 30))]),
          task('nb', [entry(at(9), at(9, 30), billable: false)]),
          task('booked', [entry(at(16), at(17, 30))]),
          task('locked', [entry(at(8), at(8, 45))], invoiceId: 'inv'),
        ],
        day,
        now: now,
      );
      expect(blocks.map((b) => b.task.id), [
        'locked',
        'nb',
        'worked',
        'run',
        'booked',
      ]);
      expect(blocks.map((b) => b.kind), [
        LaneBlockKind.worked,
        LaneBlockKind.notBillable,
        LaneBlockKind.worked,
        LaneBlockKind.running,
        LaneBlockKind.booked,
      ]);
      expect(blocks.first.locked, isTrue);
      final run = blocks[3];
      expect((run.startMinute, run.endMinute), (13 * 60 + 45, 14 * 60 + 40));
    });

    test('an entry across midnight is on both days, clipped, and one that '
        'ends at midnight is not on the next day', () {
      final next = day.addDays(1);
      final t = task('late', [
        entry(at(23), at(1, 0, next)),
        entry(at(22, 0, next), at(0, 0, next.addDays(1))),
      ]);
      final today = laneBlocks([t], day, now: now);
      expect(today.single.endMinute, kLaneMinutes);
      expect(today.single.continuesAfter, isTrue);
      final tomorrow = laneBlocks([t], next, now: now);
      expect(tomorrow.map((b) => (b.startMinute, b.endMinute)), [
        (0, 60),
        (22 * 60, kLaneMinutes),
      ]);
      expect(tomorrow.first.continuesBefore, isTrue);
      expect(laneBlocks([t], next.addDays(1), now: now), isEmpty);
    });
  });

  group('layoutLane', () {
    LaneBlock block(String id, int from, int to) => LaneBlock(
      task: task(id, const []),
      index: 0,
      entry: entry(at(0), at(0)),
      kind: LaneBlockKind.worked,
      locked: false,
      startMinute: from,
      endMinute: to,
      continuesBefore: false,
      continuesAfter: false,
    );

    test(
      'overlapping blocks sit side by side; a block after them is alone',
      () {
        final out = layoutLane([
          block('a', 700, 810),
          block('b', 750, 825),
          block('c', 900, 960),
        ]);
        expect(out.placed.map((p) => (p.block.task.id, p.column, p.columns)), [
          ('a', 0, 2),
          ('b', 1, 2),
          ('c', 0, 1),
        ]);
        expect(out.overflow, isEmpty);
      },
    );

    test(
      'past the column cap the rest go into one +N from the first hidden',
      () {
        final out = layoutLane([
          block('a', 840, 960),
          block('b', 855, 900),
          block('c', 870, 900),
          block('d', 880, 920),
        ], maxColumns: 2);
        expect(out.placed.map((p) => p.block.task.id), ['a', 'b']);
        expect(out.overflow.single.blocks.map((b) => b.task.id), ['c', 'd']);
        expect(out.overflow.single.startMinute, 870);
      },
    );

    test('a column frees when its block ends', () {
      final out = layoutLane([
        block('a', 0, 60),
        block('b', 30, 120),
        block('c', 60, 90),
      ]);
      expect(out.placed.map((p) => p.column), [0, 1, 0]);
    });

    test('short blocks drawn over each other are laid out as overlapping', () {
      final out = layoutLane([
        block('a', 600, 605),
        block('b', 610, 615),
      ], minMinutes: 20);
      expect(out.placed.map((p) => p.column), [0, 1]);
    });
  });

  group('edits', () {
    test(
      'a move keeps the length; one onto the task\'s own time is refused',
      () {
        final t = task('t', [entry(at(9), at(10)), entry(at(12), at(13))]);
        final moved = moveLaneEntry(
          t,
          0,
          day: day,
          startMinute: 10 * 60,
          now: now,
        )!;
        expect(moved.log.first.start, at(10));
        expect(moved.log.first.stop, at(11));
        expect(moved.problem, isNull);
        final clash = moveLaneEntry(
          t,
          0,
          day: day,
          startMinute: 12 * 60 + 30,
          now: now,
        )!;
        expect(clash.problem!.kind, TimeLogProblemKind.overlap);
        expect(clash.problem!.from, at(12, 30));
        expect(clash.problem!.to, at(13));
      },
    );

    test('a move to another day keeps the wall-clock time', () {
      final t = task('t', [entry(at(9), at(10))]);
      final moved = moveLaneEntry(
        t,
        0,
        day: day.addDays(2),
        startMinute: 9 * 60,
        now: now,
      )!;
      expect(moved.log.single.start, at(9, 0, day.addDays(2)));
    });

    test('a moved booking takes its due date along; worked time does not '
        'touch it', () {
      final booked = task('b', [entry(at(16), at(17))], due: day);
      final moved = moveLaneEntry(
        booked,
        0,
        day: day.addDays(1),
        startMinute: 16 * 60,
        now: now,
      )!;
      expect(moved.dueDate, day.addDays(1));
      final worked = task('w', [entry(at(9), at(10))], due: day);
      expect(
        moveLaneEntry(
          worked,
          0,
          day: day.addDays(1),
          startMinute: 9 * 60,
          now: now,
        )!.dueDate,
        day,
      );
    });

    test('a running entry moves only its start, never into the future, and '
        'takes no stop', () {
      final t = task('r', [entry(at(13, 45), null)]);
      final r = resizeLaneEntry(
        t,
        0,
        day: day,
        startMinute: 13 * 60,
        now: now,
      )!;
      expect(r.log.single.start, at(13));
      expect(r.log.single.stop, isNull);
      expect(
        resizeLaneEntry(t, 0, day: day, startMinute: 15 * 60, now: now),
        isNull,
      );
      expect(
        resizeLaneEntry(t, 0, day: day, stopMinute: 15 * 60, now: now),
        isNull,
      );
    });

    test('a resize to no length is refused', () {
      final t = task('t', [entry(at(9), at(10))]);
      expect(
        resizeLaneEntry(t, 0, day: day, stopMinute: 9 * 60, now: now),
        isNull,
      );
      expect(
        resizeLaneEntry(
          t,
          0,
          day: day,
          stopMinute: 11 * 60,
          now: now,
        )!.log.single.stop,
        at(11),
      );
    });

    test('a new entry goes in order and is checked', () {
      final t = task('t', [entry(at(9), at(10))]);
      final added = addLaneEntry(
        t,
        day: day,
        startMinute: 8 * 60,
        stopMinute: 8 * 60 + 30,
        description: 'Prep',
        billable: false,
      )!;
      expect(added.log.first.description, 'Prep');
      expect(added.log.first.billable, isFalse);
      expect(added.problem, isNull);
      expect(
        addLaneEntry(
          t,
          day: day,
          startMinute: 570,
          stopMinute: 630,
        )!.problem!.kind,
        TimeLogProblemKind.overlap,
      );
      expect(
        addLaneEntry(t, day: day, startMinute: 600, stopMinute: 600),
        isNull,
      );
    });

    test('a drop where it started changes nothing', () {
      final t = task('t', [entry(at(9), at(10))]);
      final same = moveLaneEntry(t, 0, day: day, startMinute: 540, now: now)!;
      expect(laneEditChanges(t, same), isFalse);
      final moved = moveLaneEntry(t, 0, day: day, startMinute: 555, now: now)!;
      expect(laneEditChanges(t, moved), isTrue);
    });

    test('removing an entry', () {
      final t = task('t', [entry(at(9), at(10)), entry(at(11), at(12))]);
      expect(removeLaneEntry(t, 0)!.log.single.start, at(11));
    });
  });

  group('a whole day of a task', () {
    test('moves to another day at the same times, the booking\'s due date '
        'with it; running time stays', () {
      final next = day.addDays(1);
      final t = task('t', [
        entry(at(9), at(10)),
        entry(at(16), at(17)),
        entry(at(9, 0, next.addDays(1)), at(10, 0, next.addDays(1))),
      ], due: day);
      final moved = moveDayEntries(t, from: day, to: next, now: now)!;
      expect(moved.log.map((e) => e.start), [
        at(9, 0, next),
        at(16, 0, next),
        at(9, 0, next.addDays(1)),
      ]);
      expect(moved.dueDate, next);
      expect(dayEntryCount(t, day, now: now), (entries: 2, booked: 1));
    });

    test('a copy keeps the originals and the due date', () {
      final t = task('t', [entry(at(9), at(10))]);
      final copied = moveDayEntries(
        t,
        from: day,
        to: day.addDays(1),
        copy: true,
        now: now,
      )!;
      expect(copied.log.map((e) => e.start), [at(9), at(9, 0, day.addDays(1))]);
    });

    test('a day with nothing to move, or the same day, is no edit', () {
      final t = task('t', [entry(at(9), at(10))]);
      expect(
        moveDayEntries(t, from: day.addDays(3), to: day, now: now),
        isNull,
      );
      expect(moveDayEntries(t, from: day, to: day, now: now), isNull);
    });
  });

  test('snapMinute rounds to the nearest quarter, or not at all', () {
    expect(snapMinute(7), 0);
    expect(snapMinute(8), 15);
    expect(snapMinute(607), 600);
    expect(snapMinute(607, step: 1), 607);
  });
}
