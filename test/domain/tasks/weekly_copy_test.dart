import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/weekly_copy.dart';

/// Monday 2026-03-09 is "this week"; Monday 2026-03-02 last week.
const _thisWeek = Date(2026, 3, 9);

/// A local wall-clock time on day [day] of March 2026, as the wire has it.
int _at(int day, int hour, [int minute = 0]) =>
    DateTime(2026, 3, day, hour, minute).toUtc().millisecondsSinceEpoch ~/ 1000;

String _e(
  int day,
  int hour,
  int minutes, {
  String note = '',
  bool billable = true,
}) {
  final start = _at(day, hour);
  return '[$start,${start + minutes * 60},"$note",$billable]';
}

Task _task(
  String id,
  List<String> entries, {
  String invoiceId = '',
  bool isDeleted = false,
  int archivedAt = 0,
}) => Task.fromApi(
  TaskApi(
    id: id,
    timeLog: '[${entries.join(',')}]',
    invoiceId: invoiceId,
    isDeleted: isDeleted,
    archivedAt: archivedAt,
  ),
);

/// Wednesday of this week, evening: every copied day is in the past or today.
final _now = DateTime(2026, 3, 15, 20);

List<String> _localTimes(List<TimeEntry> log) => [
  for (final e in log)
    () {
      final s = e.start!.toLocal();
      final f = e.stop!.toLocal();
      String t(DateTime d) =>
          '${d.day} ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
      return '${t(s)}-${t(f)}';
    }(),
];

void main() {
  group('planCopyLastWeek', () {
    test('rows only: last week\'s tasks in sheet order, nothing written', () {
      final plan = planCopyLastWeek(
        tasks: [
          _task('late', [_e(4, 14, 60)]),
          _task('early', [_e(2, 9, 30)]),
          _task('older', [_e(1, 9, 30)]), // the Sunday before: not last week
        ],
        weekStart: _thisWeek,
        now: _now,
        withHours: false,
      );
      expect(plan.rows.map((r) => r.task.id), ['early', 'late']);
      expect(plan.newLogs, isEmpty);
      expect(plan.copiedTotal, Duration.zero);
      expect(plan.copiedTasks.map((t) => t.id), ['early', 'late']);
    });

    test('rows and hours: every entry a week on, at its own time', () {
      final plan = planCopyLastWeek(
        tasks: [
          _task('t', [
            _e(2, 9, 90, note: 'design'),
            _e(2, 14, 60, billable: false),
            _e(4, 10, 30),
          ]),
        ],
        weekStart: _thisWeek,
        now: _now,
        withHours: true,
      );
      final log = plan.newLogs['t']!;
      expect(_localTimes(log), [
        '2 9:00-2 10:30',
        '2 14:00-2 15:00',
        '4 10:00-4 10:30',
        '9 9:00-9 10:30',
        '9 14:00-9 15:00',
        '11 10:00-11 10:30',
      ]);
      expect(log[3].description, 'design');
      expect(log[4].billable, isFalse);
      expect(plan.rows.single.copied, const Duration(minutes: 180));
      expect(plan.rows.single.lastWeek, const Duration(minutes: 180));
    });

    test('a day that already has time this week keeps it', () {
      final plan = planCopyLastWeek(
        tasks: [
          _task('t', [_e(2, 9, 60), _e(3, 9, 60), _e(9, 13, 15)]),
        ],
        weekStart: _thisWeek,
        now: _now,
        withHours: true,
      );
      expect(_localTimes(plan.newLogs['t']!), [
        '2 9:00-2 10:00',
        '3 9:00-3 10:00',
        '9 13:00-9 13:15',
        '10 9:00-10 10:00',
      ]);
      expect(plan.rows.single.copied, const Duration(hours: 1));
    });

    test('invoiced, archived and deleted tasks are listed and skipped', () {
      final plan = planCopyLastWeek(
        tasks: [
          _task('billed', [_e(2, 9, 60)], invoiceId: 'inv'),
          _task('gone', [_e(2, 11, 60)], isDeleted: true),
          _task('shelved', [_e(2, 13, 60)], archivedAt: 1770000000),
          _task('ok', [_e(2, 15, 60)]),
        ],
        weekStart: _thisWeek,
        now: _now,
        withHours: true,
      );
      expect(
        {for (final r in plan.rows) r.task.id: r.skip},
        {
          'billed': WeekCopySkip.invoiced,
          'gone': WeekCopySkip.inactive,
          'shelved': WeekCopySkip.inactive,
          'ok': null,
        },
      );
      expect(plan.newLogs.keys, ['ok']);
      expect(plan.skippedCount, 3);
      expect(plan.copiedTasks.map((t) => t.id), ['ok']);
    });

    test('a copy that would collide with a booking is skipped, not sent to be '
        'refused', () {
      // Booked Tuesday 09:00-11:00 this week; last Tuesday ran 10:00-10:30.
      final booking = _e(10, 9, 120);
      final plan = planCopyLastWeek(
        tasks: [
          _task('t', [_e(3, 10, 30), booking]),
        ],
        weekStart: _thisWeek,
        // Monday morning: Tuesday's block is still in the future.
        now: DateTime(2026, 3, 9, 8),
        withHours: true,
      );
      // The booking makes Tuesday a day "with time", so it is left alone.
      expect(plan.newLogs, isEmpty);
      expect(plan.rows.single.copied, Duration.zero);
    });

    test('a running task takes no copied hours, as the sheet takes none', () {
      final running = '[${_at(9, 8)},0,"",true]';
      final plan = planCopyLastWeek(
        tasks: [
          _task('t', [_e(3, 10, 30), running]),
        ],
        weekStart: _thisWeek,
        now: DateTime(2026, 3, 9, 12),
        withHours: true,
      );
      expect(plan.rows.single.skip, WeekCopySkip.running);
      expect(plan.newLogs, isEmpty);
    });

    test('a booking last week is a plan, not time to copy', () {
      final plan = planCopyLastWeek(
        tasks: [
          _task('t', [_e(4, 9, 60)]),
        ],
        weekStart: _thisWeek,
        // Before last Wednesday's block began: it was still a plan.
        now: DateTime(2026, 3, 3, 12),
        withHours: true,
      );
      expect(plan.isEmpty, isTrue);
    });
  });

  group('WeeklyAddedRows', () {
    test('adds each task once, per week, and round-trips', () {
      final rows = WeeklyAddedRows()
        ..add('co', _thisWeek, ['a', 'b'])
        ..add('co', _thisWeek, ['b', 'c'])
        ..add('co', _thisWeek.addDays(7), ['z']);
      final back = WeeklyAddedRows.decode(rows.encode());
      expect(back.rowsFor('co', _thisWeek), ['a', 'b', 'c']);
      expect(back.rowsFor('co', _thisWeek.addDays(7)), ['z']);
      expect(back.rowsFor('co', _thisWeek.addDays(-7)), isEmpty);
    });

    test('remove, and remap after a sync renames an offline task', () {
      final rows = WeeklyAddedRows()..add('co', _thisWeek, ['tmp_1', 'b']);
      rows.remap('tmp_1', 'real');
      rows.remove('co', _thisWeek, 'b');
      expect(rows.rowsFor('co', _thisWeek), ['real']);
      rows.remove('co', _thisWeek, 'real');
      expect(rows.encode(), '{}');
    });

    test('keeps the newest weeks only', () {
      final rows = WeeklyAddedRows();
      for (var i = 0; i < WeeklyAddedRows.maxWeeks * 4 + 2; i++) {
        rows.add('co', _thisWeek.addDays(7 * i), ['t$i']);
      }
      expect(rows.rowsFor('co', _thisWeek), isEmpty);
      expect(
        rows.rowsFor(
          'co',
          _thisWeek.addDays(7 * (WeeklyAddedRows.maxWeeks * 4 + 1)),
        ),
        ['t${WeeklyAddedRows.maxWeeks * 4 + 1}'],
      );
    });

    test('a broken value reads as nothing', () {
      expect(WeeklyAddedRows.decode('{oops').rowsFor('co', _thisWeek), isEmpty);
      expect(WeeklyAddedRows.decode('{"not a date":["a"]}').encode(), '{}');
    });
  });

  group('templates', () {
    test('round-trip, dropping anything malformed', () {
      final raw = encodeWeeklyTemplates(const [
        WeeklyTemplate(id: '1', name: 'Retainers', taskIds: ['a', 'b']),
      ]);
      final back = decodeWeeklyTemplates(raw.replaceFirst(']', ',{"id":""}]'));
      expect(back.single.name, 'Retainers');
      expect(back.single.taskIds, ['a', 'b']);
      expect(decodeWeeklyTemplates('nope'), isEmpty);
    });

    test('template rows leave out what can no longer take time', () {
      final tasks = {
        'a': _task('a', const []),
        'billed': _task('billed', const [], invoiceId: 'x'),
        'gone': _task('gone', const [], isDeleted: true),
      };
      final rows = templateRows(
        const WeeklyTemplate(
          id: '1',
          name: 'n',
          taskIds: ['gone', 'missing', 'a', 'billed'],
        ),
        tasks,
      );
      expect(rows.map((t) => t.id), ['a']);
    });
  });

  test('a copy made early in the week stops at today: later days would be '
      'bookings the sheet hides', () {
    final plan = planCopyLastWeek(
      tasks: [
        _task('t', [_e(2, 9, 60), _e(4, 9, 60), _e(6, 9, 60)]),
      ],
      weekStart: _thisWeek,
      // Wednesday the 11th, evening.
      now: DateTime(2026, 3, 11, 20),
      withHours: true,
    );
    expect(
      _localTimes(plan.newLogs['t']!).where(
        (t) =>
            !t.startsWith('2 ') && !t.startsWith('4 ') && !t.startsWith('6 '),
      ),
      ['9 9:00-9 10:00', '11 9:00-11 10:00'],
    );
    expect(plan.rows.single.copied, const Duration(hours: 2));
  });

  test('a copy made early in the day copies today only up to now: later '
      'hours would be bookings, which hide them and block Start', () {
    final plan = planCopyLastWeek(
      tasks: [
        _task('t', [_e(2, 7, 60), _e(2, 8, 60), _e(2, 13, 240)]),
      ],
      weekStart: _thisWeek,
      // Monday the 9th, 08:30.
      now: DateTime(2026, 3, 9, 8, 30),
      withHours: true,
    );
    expect(_localTimes(plan.newLogs['t']!).where((t) => t.startsWith('9 ')), [
      '9 7:00-9 8:00',
      '9 8:00-9 8:30',
    ]);
    expect(plan.rows.single.copied, const Duration(minutes: 90));
  });

  test('kept rows are each company\'s own', () {
    final rows = WeeklyAddedRows()
      ..add('a', _thisWeek, ['x'])
      ..add('b', _thisWeek, ['y']);
    expect(rows.rowsFor('a', _thisWeek), ['x']);
    expect(rows.rowsFor('b', _thisWeek), ['y']);
  });
}
