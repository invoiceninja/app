import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/quick_log.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/time_audit.dart';

const day = Date(2026, 3, 17);
const me = 'u1';

/// A local wall-clock instant on [d], held in UTC as entries are.
DateTime at(int h, [int m = 0, Date d = day]) =>
    DateTime(d.year, d.month, d.day, h, m).toUtc();

TimeEntry entry(DateTime start, DateTime? stop) => TimeEntry(
  start: start,
  stop: stop,
  // A zero-length entry with a note is one.
  description: start == stop ? '' : 'work',
);

Task task(
  String id,
  List<TimeEntry> log, {
  String invoiceId = '',
  String assignee = me,
  bool deleted = false,
}) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: invoiceId,
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: assignee,
  timeLog: log,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: deleted,
);

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

void main() {
  final now = at(23, 0, const Date(2026, 3, 20));

  TimeAudit audit(
    List<Task> tasks, {
    Set<String> dismissed = const {},
    Date? from,
    Date? to,
    DateTime? at,
    TaskRounding? Function(Task)? roundingOf,
  }) => auditTimeLogs(
    tasks,
    userId: me,
    now: at ?? now,
    dismissed: dismissed,
    from: from,
    to: to,
    roundingOf: roundingOf,
  );

  group('what is flagged', () {
    test(
      'an overlap across two tasks, named by the entry that began first',
      () {
        final a = task('a', [entry(at(9), at(11))]);
        final b = task('b', [entry(at(10), at(12))]);
        final result = audit([b, a]);
        expect(result.issues, hasLength(1));
        final issue = result.issues.single;
        expect(issue.kind, TimeAuditKind.overlap);
        expect(issue.entry.task.id, 'a');
        expect(issue.other!.task.id, 'b');
        expect(issue.overlap, (from: at(10), to: at(11)));
        expect(issue.day, day);
        expect(result.checked, 2);
      },
    );

    test('entries that only touch do not overlap', () {
      final result = audit([
        task('a', [entry(at(9), at(10))]),
        task('b', [entry(at(10), at(11))]),
      ]);
      expect(result.issues, isEmpty);
    });

    test('typed durations stacked at one start are not an overlap', () {
      // The weekly sheet's 4h on A and 3h on B for one day: both at 09:00.
      // A fix would have cut A to 1h.
      final result = audit([
        task('a', [entry(at(9), at(13))]),
        task('b', [entry(at(9), at(12))]),
        task('c', [entry(at(9), at(13))]),
      ]);
      expect(result.issues, isEmpty);
      expect(result.checked, 3);
    });

    test('a note typed on a day without hours is not an empty entry', () {
      final result = audit([
        task('n', [
          TimeEntry(start: at(9), stop: at(9), description: 'Waiting on parts'),
        ]),
        task('z', [entry(at(9), at(9))]),
      ]);
      expect(result.issues.single.entry.task.id, 'z');
    });

    test('hours typed for today in Log time are not an overlap; two timers '
        'are', () {
      List<TimeEntry> typed(int minutes, DateTime now) => appendQuickLogEntry(
        log: const [],
        day: day,
        duration: Duration(minutes: minutes),
        now: now,
      ).log!;
      DateTime clock(int h, int m, int s) =>
          DateTime(day.year, day.month, day.day, h, m, s);
      expect(
        audit([
          task('a', typed(30, clock(14, 0, 10))),
          task('b', typed(60, clock(14, 0, 40))),
          task('timer', [
            entry(clock(13, 0, 5).toUtc(), clock(13, 50, 48).toUtc()),
          ]),
        ]).issues,
        isEmpty,
      );
      expect(
        audit([
          task('a', [
            entry(clock(13, 0, 5).toUtc(), clock(13, 50, 48).toUtc()),
          ]),
          task('b', [
            entry(clock(13, 20, 9).toUtc(), clock(14, 10, 2).toUtc()),
          ]),
        ]).issues,
        hasLength(1),
      );
    });

    test('a stop the server rounded up into the next task is no overlap; more '
        'than the rounding is', () {
      TaskRounding quarter(Task _) =>
          const TaskRounding(seconds: 900, up: true);
      List<Task> tasks(int nextMinute) => [
        task('a', [entry(at(9), at(9, 15))]),
        task('b', [entry(at(9, nextMinute), at(10, nextMinute))]),
      ];
      expect(audit(tasks(7), roundingOf: quarter).issues, isEmpty);
      expect(audit(tasks(7)).issues, hasLength(1));
      expect(
        audit([
          task('a', [entry(at(9), at(9, 30))]),
          task('b', [entry(at(9, 7), at(10, 7))]),
        ], roundingOf: quarter).issues,
        hasLength(1),
      );
    });

    test('a booking that passed unworked is not judged', () {
      // Booked 10:00-12:00 on its due date with the block as its estimate:
      // what taskScheduleState reads as late. A real 9-11 is not trimmed.
      final booked = task('booked', [
        entry(at(10), at(12)),
      ]).copyWith(dueDate: day, estimatedSeconds: 7200);
      final result = audit([
        booked,
        task('worked', [entry(at(9), at(11))]),
      ]);
      expect(result.issues, isEmpty);
      expect(result.checked, 1);
      // The same block once someone adjusted it is worked time.
      final worked = booked.copyWith(estimatedSeconds: 3600);
      expect(
        audit([
          worked,
          task('worked', [entry(at(9), at(11))]),
        ]).issues,
        hasLength(1),
      );
    });

    test('an entry longer than the setting, and none at exactly it', () {
      final result = audit([
        task('long', [entry(at(8), at(18, 1))]),
        task('ten', [
          entry(
            at(8, 0, const Date(2026, 3, 18)),
            at(18, 0, const Date(2026, 3, 18)),
          ),
        ]),
      ]);
      expect(result.issues.map((i) => (i.kind, i.entry.task.id)), [
        (TimeAuditKind.longEntry, 'long'),
      ]);
      final shorter = auditTimeLogs(
        [
          task('ten', [entry(at(8), at(18))]),
        ],
        userId: me,
        now: now,
        longEntry: const Duration(hours: 9),
      );
      expect(shorter.issues.single.kind, TimeAuditKind.longEntry);
    });

    test('a zero-length entry, which overlaps nothing', () {
      final result = audit([
        task('zero', [entry(at(10), at(10))]),
        task('around', [entry(at(9), at(11))]),
      ]);
      expect(result.issues.map((i) => i.kind), [TimeAuditKind.zeroLength]);
    });

    test(
      'not: a running timer, a booking, someone else’s task, a deleted one',
      () {
        final result = audit([
          task('running', [entry(at(9), null)]),
          task('booked', [entry(at(14), at(16))]),
          task('theirs', [entry(at(9), at(11))], assignee: 'u2'),
          task('deleted', [entry(at(9), at(11))], deleted: true),
          task('mine', [entry(at(10), at(10, 30))]),
        ], at: at(13));
        expect(result.issues, isEmpty);
        // Only "mine" is finished, own and live.
        expect(result.checked, 1);
      },
    );

    test('a booking that runs past now is not judged, even if it overlaps', () {
      final result = audit([
        task('a', [entry(at(12), at(14))]),
        task('b', [entry(at(11), at(12, 30))]),
      ], at: at(13));
      expect(result.issues, isEmpty);
    });

    test('a dismissed issue stays dismissed until an entry changes', () {
      final a = task('a', [entry(at(9), at(11))]);
      final b = task('b', [entry(at(10), at(12))]);
      final key = audit([a, b]).issues.single.key;
      expect(audit([a, b], dismissed: {key}).issues, isEmpty);
      final moved = task('b', [entry(at(10, 15), at(12))]);
      expect(audit([a, moved], dismissed: {key}).issues, hasLength(1));
    });

    test('the window takes any entry with time inside it', () {
      const d18 = Date(2026, 3, 18);
      final result = audit(
        [
          task('before', [
            entry(
              at(9, 0, const Date(2026, 3, 16)),
              at(10, 0, const Date(2026, 3, 16)),
            ),
          ]),
          task('overnight', [entry(at(22), at(1, 0, d18))]),
          task('inside', [entry(at(9, 0, d18), at(9, 0, d18))]),
          task('after', [
            entry(
              at(9, 0, const Date(2026, 3, 19)),
              at(10, 0, const Date(2026, 3, 19)),
            ),
          ]),
        ],
        from: d18,
        to: d18,
      );
      expect(result.checked, 2);
      expect(result.issues.single.entry.task.id, 'inside');
      expect(result.days, {d18});
    });
  });

  group('fixes', () {
    test('either side: End the earlier, or Start the later', () {
      final a = task('a', [entry(at(8), at(8, 30)), entry(at(9), at(11))]);
      final b = task('b', [entry(at(10), at(12))]);
      final issue = audit([a, b]).issues.single;
      expect(issue.overlapFixes, [
        OverlapFix.endEarlier,
        OverlapFix.startLater,
      ]);
      expect(issue.changes(OverlapFix.endEarlier).task.id, 'a');
      final ended = issue.fixOverlap(OverlapFix.endEarlier)!;
      expect(ended.problem, isNull);
      expect(ended.log, [entry(at(8), at(8, 30)), entry(at(9), at(10))]);
      expect(issue.changes(OverlapFix.startLater).task.id, 'b');
      expect(issue.fixOverlap(OverlapFix.startLater)!.log, [
        entry(at(11), at(12)),
      ]);
      expect(issue.fixOverlap(OverlapFix.cutOut), isNull);
    });

    test('Cut out: an entry inside another leaves two pieces around it', () {
      final issue = audit([
        task('a', [entry(at(9), at(13))]),
        task('b', [entry(at(10), at(11))]),
      ]).issues.single;
      // Starting b at 13:00 would leave nothing of it.
      expect(issue.overlapFixes, [OverlapFix.cutOut]);
      expect(issue.fixOverlap(OverlapFix.cutOut)!.log, [
        entry(at(9), at(10)),
        entry(at(11), at(13)),
      ]);
    });

    test('ending together: only End the earlier', () {
      final issue = audit([
        task('a', [entry(at(9), at(13))]),
        task('b', [entry(at(10), at(13))]),
      ]).issues.single;
      expect(issue.overlapFixes, [OverlapFix.endEarlier]);
      expect(issue.fixOverlap(OverlapFix.endEarlier)!.log, [
        entry(at(9), at(10)),
      ]);
    });

    test('an invoiced side offers only the other side\'s fix, if any', () {
      final issue = audit([
        task('a', [entry(at(9), at(11))], invoiceId: 'i1'),
        task('b', [entry(at(10), at(12))]),
      ]).issues.single;
      expect(issue.overlapFixes, [OverlapFix.startLater]);
      expect(issue.fixOverlap(OverlapFix.endEarlier), isNull);
      final both = audit([
        task('a', [entry(at(9), at(13))], invoiceId: 'i1'),
        task('b', [entry(at(10), at(11))]),
      ]).issues.single;
      expect(both.overlapFixes, isEmpty);
      expect(both.fixable, isFalse);
    });

    test('Delete: a zero-length entry goes, the rest stay', () {
      final issue = audit([
        task('z', [entry(at(9), at(10)), entry(at(10), at(10))]),
      ]).issues.single;
      expect(issue.deleteEmpty()!.log, [entry(at(9), at(10))]);
    });

    test("no Delete for a task's only entry: it would bill an hour", () {
      final issue = audit([
        task('z', [entry(at(10), at(10))]),
      ]).issues.single;
      expect(issue.deleteEmpty(), isNull);
      expect(issue.fixable, isFalse);
    });

    test('Split at midnight: a day each, local midnights', () {
      const d18 = Date(2026, 3, 18), d19 = Date(2026, 3, 19);
      final issue = audit([
        task('overnight', [entry(at(20), at(9, 0, d19))]),
      ]).issues.single;
      expect(issue.kind, TimeAuditKind.longEntry);
      expect(issue.crossesMidnight, isTrue);
      expect(issue.fixable, isTrue);
      expect(issue.deleteEmpty(), isNull);
      final split = issue.splitAtMidnight()!;
      expect(split.problem, isNull);
      expect(split.log, [
        entry(at(20), at(0, 0, d18)),
        entry(at(0, 0, d18), at(0, 0, d19)),
        entry(at(0, 0, d19), at(9, 0, d19)),
      ]);
    });

    test('a long entry within one day offers no split', () {
      final issue = audit([
        task('long', [entry(at(7), at(19))]),
      ]).issues.single;
      expect(issue.crossesMidnight, isFalse);
      expect(issue.splitAtMidnight(), isNull);
      expect(issue.fixable, isFalse);
    });

    test('an invoiced task is flagged with no fix', () {
      final issue = audit([
        task('inv', [entry(at(9), at(9))], invoiceId: 'i1'),
      ]).issues.single;
      expect(issue.fixable, isFalse);
      expect(issue.deleteEmpty(), isNull);
    });

    /// `TaskRepository::roundTimeLog`, run on every entry after the log was
    /// checked.
    List<TimeEntry> stored(List<TimeEntry> log, TaskRounding r) => [
      for (final e in log)
        e.copyWith(
          stop: () {
            final length = e.stop!.difference(e.start!).inSeconds;
            final n = r.seconds;
            final kept = r.up
                ? (length / n).ceil() * n
                : length <= n
                ? 0
                : length ~/ n * n;
            return e.start!.add(Duration(seconds: kept));
          }(),
        ),
    ];

    test('a task whose time the server rounds, or may, gets no one-tap fix: it '
        'is opened instead', () {
      const up = TaskRounding(seconds: 900, up: true);
      const down = TaskRounding(seconds: 3600, up: false);
      DateTime timed(int h, int m, [int d = 17]) =>
          DateTime(2026, 3, d, h, m, 13).toUtc();
      final overnight = task('overnight', [
        entry(timed(20, 7), timed(7, 52, 18)),
      ]);
      final inside = [
        task('a', [entry(at(9), at(12))]),
        task('b', [entry(at(10, 1), at(10, 5))]),
      ];
      // Why: what the fixes would be stored as.
      final split = audit([overnight]).issues.single.splitAtMidnight()!;
      expect(split.problem, isNull);
      expect(timeLogProblem(stored(split.log, up)), isNotNull);
      final cut = audit(inside).issues.single.fixOverlap(OverlapFix.cutOut)!;
      expect(cut.problem, isNull);
      expect(timeLogProblem(stored(cut.log, up)), isNotNull);
      final short = audit([
        task('a', [entry(at(9), at(12))]),
        task('b', [entry(at(9, 50), at(11, 20))]),
      ]).issues.single.fixOverlap(OverlapFix.cutOut)!;
      expect(
        stored(short.log, down).where((e) => e.stop == e.start),
        isNotEmpty,
        reason: 'time lost',
      );

      for (final r in [up, down, null]) {
        final long = audit([overnight], roundingOf: (_) => r).issues.single;
        expect(long.splitAtMidnight(), isNull);
        expect(long.fixable, isFalse);
        final overlap = audit(inside, roundingOf: (_) => r).issues.single;
        expect(overlap.overlapFixes, isEmpty);
        expect(overlap.openInstead?.id, 'a');
        final empty = audit([
          task('z', [entry(at(9), at(9))]),
        ], roundingOf: (_) => r).issues.single;
        expect(empty.deleteEmpty(), isNull);
      }
      // Rounded, a timer's entry is as whole as a typed one: while the rounding
      // isn't known the overlap still shows.
      final timers = [
        task('a', [entry(timed(9, 0), timed(10, 0))]),
        task('b', [entry(timed(9, 30), timed(10, 30))]),
      ];
      for (final r in [up, null]) {
        expect(audit(timers, roundingOf: (_) => r).issues, hasLength(1));
      }
      expect(audit(timers).issues, isEmpty);
      // One side rounded: only the other side's fix.
      final either = audit([
        task('a', [entry(at(9), at(11))]),
        task('b', [entry(at(10), at(12))]),
      ], roundingOf: (t) => t.id == 'a' ? up : TaskRounding.none).issues.single;
      expect(either.overlapFixes, [OverlapFix.startLater]);
      expect(either.openInstead, isNull);
    });

    test('a fixed log is one the server accepts', () {
      final a = task('a', [entry(at(9), at(11)), entry(at(11), at(12))]);
      final issue = audit([
        a,
        task('b', [entry(at(10), at(10, 30))]),
      ]).issues.single;
      final fixed = issue.fixOverlap(OverlapFix.cutOut)!;
      expect(timeLogProblem(fixed.log), isNull);
      expect(fixed.log, [
        entry(at(9), at(10)),
        entry(at(10, 30), at(11)),
        entry(at(11), at(12)),
      ]);
    });
  });

  test('an issue begun before the window shows on its first day', () {
    const d18 = Date(2026, 3, 18), d19 = Date(2026, 3, 19);
    final result = audit(
      [
        task('overnight', [entry(at(20), at(9, 0, d19))]),
      ],
      from: d18,
      to: d18,
    );
    expect(result.issues.single.day, d18);
    expect(result.days, {d18});
  });

  test('the same pair gives the same key in any order', () {
    final a = task('a', [entry(at(9), at(11))]);
    final b = task('b', [entry(at(10), at(12))]);
    expect(audit([a, b]).issues.single.key, audit([b, a]).issues.single.key);
  });

  test('issues run oldest first', () {
    const d16 = Date(2026, 3, 16);
    final result = audit([
      task('z', [entry(at(10), at(10))]),
      task('y', [entry(at(10, 0, d16), at(10, 0, d16))]),
    ]);
    expect(result.issues.map((i) => i.day), [d16, day]);
  });
}
