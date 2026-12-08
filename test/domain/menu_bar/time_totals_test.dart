import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/menu_bar/time_totals.dart';

/// The menu bar's time totals: what counts, over which days, against what.
/// Local times throughout, which is what a day, a week and a month are made
/// of. 8 December 2026 is a Tuesday.

final _now = DateTime(2026, 12, 8, 14);

Task _task(List<(DateTime, DateTime?)> log, {String id = 't'}) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: '',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: [for (final (a, b) in log) TimeEntry(start: a, stop: b)],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _now,
  createdAt: _now,
  archivedAt: null,
  isDeleted: false,
);

List<Map<String, Object?>> _build(
  List<Task> tasks, {
  TimeTotalsChoice choice = const TimeTotalsChoice({
    TimeTotal.today,
    TimeTotal.thisWeek,
    TimeTotal.thisMonth,
    TimeTotal.lastMonth,
  }, compare: true),
  TimeTotalsFetch? fetch,
  DateTime? now,
  int firstDayOfWeek = 1,
}) => buildTimeTotals(
  choice: choice,
  tasks: tasks,
  fetch: fetch ?? TimeTotalsFetch(reach: DateTime(2026, 11), at: now ?? _now),
  now: now ?? _now,
  firstDayOfWeek: firstDayOfWeek,
  tr: (key) => key,
);

Map<String, Object?> _row(List<Map<String, Object?>> rows, TimeTotal total) =>
    rows.singleWhere((r) => r['label'] == total.labelKey);

/// What the menu shows for the earlier period at [now].
Duration? _earlier(Map<String, Object?> row, DateTime now) {
  final times = row['earlier'] as List?;
  if (times == null) return null;
  var ms = 0;
  for (var i = 0; i < times.length; i += 2) {
    final to = [times[i + 1] as int, now.millisecondsSinceEpoch]..sort();
    final worked = to.first - (times[i] as int);
    if (worked > 0) ms += worked;
  }
  return Duration(milliseconds: ms);
}

void main() {
  test('each total counts its own days', () {
    final rows = _build([
      _task([
        (DateTime(2026, 12, 8, 9), DateTime(2026, 12, 8, 11)), // today
        (DateTime(2026, 12, 7, 9), DateTime(2026, 12, 7, 10)), // Monday
        (DateTime(2026, 12, 2, 9), DateTime(2026, 12, 2, 12)), // last week
        (DateTime(2026, 11, 20, 9), DateTime(2026, 11, 20, 13)),
        (DateTime(2026, 12, 8, 13), null), // running: the menu adds it
      ]),
    ]);
    int hours(TimeTotal t) => (_row(rows, t)['seconds']! as int) ~/ 3600;
    expect(hours(TimeTotal.today), 2);
    expect(hours(TimeTotal.thisWeek), 3);
    expect(hours(TimeTotal.thisMonth), 6);
    expect(hours(TimeTotal.lastMonth), 4);
  });

  test('work across midnight is split between the days', () {
    final rows = _build([
      _task([(DateTime(2026, 12, 7, 23), DateTime(2026, 12, 8, 1))]),
    ]);
    expect(_row(rows, TimeTotal.today)['seconds'], 3600);
    expect(_row(rows, TimeTotal.thisWeek)['seconds'], 7200);
  });

  test("the company's week decides where a week starts", () {
    final tasks = [
      _task([(DateTime(2026, 12, 6, 9), DateTime(2026, 12, 6, 10))]), // Sunday
    ];
    int seconds(int first) =>
        _row(
              _build(tasks, firstDayOfWeek: first),
              TimeTotal.thisWeek,
            )['seconds']!
            as int;
    expect(seconds(0), 3600);
    expect(seconds(1), 0);
  });

  test('a booking is not work', () {
    final rows = _build([
      _task([(DateTime(2026, 12, 8, 16), DateTime(2026, 12, 8, 17))]),
    ]);
    expect(_row(rows, TimeTotal.today)['seconds'], 0);
  });

  group('compared with the time before', () {
    test('only as far as this point in it', () {
      final rows = _build([
        _task([
          // Last Tuesday: one hour by 2 PM, and another after it.
          (DateTime(2026, 12, 1, 13), DateTime(2026, 12, 1, 15)),
          (DateTime(2026, 11, 30, 9), DateTime(2026, 11, 30, 10)), // Monday
          (DateTime(2026, 12, 3, 9), DateTime(2026, 12, 3, 17)), // Thursday
        ]),
      ]);
      Duration? at(TimeTotal t) => _earlier(_row(rows, t), _now);
      expect(at(TimeTotal.today), const Duration(hours: 1));
      expect(at(TimeTotal.thisWeek), const Duration(hours: 2));
      // It goes on counting by itself as the day does.
      expect(
        _earlier(_row(rows, TimeTotal.today), DateTime(2026, 12, 8, 18)),
        const Duration(hours: 2),
      );
    });

    test('a month by its day and time', () {
      final rows = _build([
        _task([
          (DateTime(2026, 11, 8, 13), DateTime(2026, 11, 8, 15)), // 1h by 2 PM
          (DateTime(2026, 11, 3, 9), DateTime(2026, 11, 3, 10)),
          (DateTime(2026, 11, 20, 9), DateTime(2026, 11, 20, 10)),
        ]),
      ]);
      expect(
        _earlier(_row(rows, TimeTotal.thisMonth), _now),
        const Duration(hours: 2),
      );
      expect(_row(rows, TimeTotal.lastMonth)['earlierLabel'], isNull);
    });

    test('the 31st counts all of a 30-day month', () {
      final now = DateTime(2026, 12, 31, 9);
      final rows = _build([
        _task([(DateTime(2026, 11, 30, 22), DateTime(2026, 11, 30, 23))]),
      ], now: now);
      expect(
        _earlier(_row(rows, TimeTotal.thisMonth), now),
        const Duration(hours: 1),
      );
    });

    test("a 30-day month never reaches its predecessor's 31st", () {
      final now = DateTime(2026, 11, 30, 23);
      final rows = _build(
        [
          _task([(DateTime(2026, 10, 31, 9), DateTime(2026, 10, 31, 12))]),
        ],
        now: now,
        fetch: TimeTotalsFetch(reach: DateTime(2026, 10), at: now),
      );
      expect(_earlier(_row(rows, TimeTotal.thisMonth), now), Duration.zero);
    });

    test('once, where the week starts today', () {
      List<Object?> labels(int first) => [
        for (final r in _build(const [], firstDayOfWeek: first))
          r['earlierLabel'],
      ];
      expect(labels(1), [
        'a_week_ago_by_now',
        'last_week_by_now',
        'last_month_by_now',
        null,
      ]);
      expect(labels(2), ['a_week_ago_by_now', null, 'last_month_by_now', null]);
    });
  });

  group('what is not known is not zero', () {
    test('never read', () {
      final rows = buildTimeTotals(
        choice: TimeTotalsChoice.initial,
        tasks: const [],
        fetch: null,
        now: _now,
        firstDayOfWeek: 1,
        tr: (key) => key,
      );
      expect([for (final r in rows) r['seconds']], [null, null]);
    });

    test('read, but not far enough back', () {
      final rows = _build([
        _task([(DateTime(2026, 12, 8, 9), DateTime(2026, 12, 8, 10))]),
      ], fetch: TimeTotalsFetch(reach: DateTime(2026, 12, 7), at: _now));
      expect(_row(rows, TimeTotal.thisWeek)['seconds'], 3600);
      expect(_row(rows, TimeTotal.thisWeek)['earlier'], isNull);
      expect(_row(rows, TimeTotal.thisMonth)['seconds'], isNull);
      expect(_row(rows, TimeTotal.lastMonth)['seconds'], isNull);
    });

    test('read yesterday, and not since', () {
      final rows = _build(
        const [],
        fetch: TimeTotalsFetch(
          reach: DateTime(2026, 11),
          at: DateTime(2026, 12, 7, 18),
        ),
      );
      expect(_row(rows, TimeTotal.thisWeek)['seconds'], isNull);
      expect(_row(rows, TimeTotal.lastMonth)['seconds'], isNotNull);
    });

    test('last month, read before it was over', () {
      final rows = _build(
        const [],
        fetch: TimeTotalsFetch(
          reach: DateTime(2026, 11),
          at: DateTime(2026, 11, 29),
        ),
      );
      expect(_row(rows, TimeTotal.lastMonth)['seconds'], isNull);
    });
  });

  test('a choice is stored and read back', () {
    var choice = TimeTotalsChoice.parse(TimeTotalsChoice.initial.stored);
    expect(choice.shown, {TimeTotal.today, TimeTotal.thisWeek});
    choice = choice
        .toggled('today')
        .toggled('lastMonth')
        .toggled('compare')
        .toggled('nonsense');
    choice = TimeTotalsChoice.parse(choice.stored);
    expect(choice.shown, {TimeTotal.thisWeek, TimeTotal.lastMonth});
    expect(choice.compare, isTrue);
    expect(choice.toggled('thisWeek').canCompare, isFalse);
    expect(TimeTotalsChoice.parse('').shown, isEmpty);
  });

  test('a read is remembered per company', () {
    final fetch = TimeTotalsFetch(reach: DateTime(2026, 11), at: _now);
    final stored = fetch.storedIn(fetch.storedIn('junk', 'a'), 'b');
    expect(TimeTotalsFetch.read(stored, 'a')!.reach, fetch.reach);
    expect(TimeTotalsFetch.read(stored, 'b')!.at, fetch.at);
    expect(TimeTotalsFetch.read(stored, 'c'), isNull);
  });
}
