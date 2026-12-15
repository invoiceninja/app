import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// Tuesday 17 March 2026, local wall-clock times.
TimeEntry _e(
  int hour,
  int minutes, {
  int minute = 0,
  String note = '',
  bool billable = true,
  int day = 17,
}) {
  final start = DateTime(2026, 3, day, hour, minute);
  return TimeEntry(
    start: start,
    stop: start.add(Duration(minutes: minutes)),
    description: note,
    billable: billable,
  );
}

String _t(DateTime t) {
  final d = t.toLocal();
  return '${d.day} ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
}

List<String> _times(List<TimeEntry> log) => [
  for (final e in log) '${_t(e.start!)}-${e.stop == null ? '…' : _t(e.stop!)}',
];

void main() {
  final log = [
    _e(9, 60, note: 'Wireframes'),
    _e(11, 30, note: 'Call'),
    _e(14, 90, note: 'Wireframes', billable: false),
  ];

  test('billable and description on the chosen entries only', () {
    final b = setEntriesBillable(log, {0, 1}, billable: false);
    expect(b.log.map((e) => e.billable), [false, false, false]);
    final d = setEntriesDescription(
      log,
      {1, 2},
      text: 'Client review',
      mode: DescriptionEdit.append,
    );
    expect(d.log.map((e) => e.description), [
      'Wireframes',
      'Call\nClient review',
      'Wireframes\nClient review',
    ]);
    expect(
      setEntriesDescription(log, {0}, text: 'New').log.first.description,
      'New',
    );
  });

  test('a shift that runs into another entry of the task is named, so the '
      'preview can refuse it before the server does', () {
    final ok = shiftEntries(log, {1}, const Duration(minutes: 30));
    expect(ok.problem, isNull);
    expect(_times(ok.log)[1], '17 11:30-17 12:00');
    final clash = shiftEntries(log, {0}, const Duration(hours: 2));
    expect(clash.problem?.kind, TimeLogProblemKind.overlap);
  });

  test('a running entry shifted keeps running', () {
    final running = [
      _e(9, 60),
      TimeEntry(start: DateTime(2026, 3, 17, 13), stop: null),
    ];
    final s = shiftEntries(running, {1}, const Duration(minutes: -15));
    expect(_times(s.log), ['17 9:00-17 10:00', '17 12:45-…']);
    expect(s.problem, isNull);
  });

  test('moved to another day at the same wall-clock times, sorted', () {
    final m = moveEntriesToDay(log, {2}, const Date(2026, 3, 16));
    expect(_times(m.log).first, '16 14:00-16 15:30');
    expect(m.log.first.start!.isUtc, isTrue, reason: 'held as entries are');
    expect(m.log.first.stop!.isUtc, isTrue);
  });

  test('merge: the earliest start and the summed time, gaps dropped, each '
      'description once, billable if any was', () {
    final merged = mergedEntry(log, {0, 1, 2})!;
    expect(merged.start, DateTime(2026, 3, 17, 9));
    expect(merged.stop, DateTime(2026, 3, 17, 12), reason: '1h + 30m + 1h30');
    expect(merged.description, 'Wireframes; Call');
    expect(merged.billable, isTrue);
    expect(mergeChangesBillable(log, {0, 2}), isTrue);
    expect(mergeChangesBillable(log, {0, 1}), isFalse);
    final edit = mergeEntries(log, {0, 1})!;
    expect(_times(edit.log), ['17 9:00-17 10:30', '17 14:00-17 15:30']);
    expect(edit.problem, isNull);
  });

  test('merge needs two finished entries', () {
    expect(mergedEntry(log, {0}), isNull);
    expect(
      mergedEntry(
        [_e(9, 60), TimeEntry(start: DateTime(2026, 3, 17, 13), stop: null)],
        {0, 1},
      ),
      isNull,
    );
  });

  test('split at a time inside the entry; anywhere else is no split', () {
    final s = splitEntry(log, 2, DateTime(2026, 3, 17, 14, 45))!;
    expect(_times(s.log), [
      '17 9:00-17 10:00',
      '17 11:00-17 11:30',
      '17 14:00-17 14:45',
      '17 14:45-17 15:30',
    ]);
    expect(s.log.last.billable, isFalse);
    expect(s.log.last.description, 'Wireframes');
    expect(splitEntry(log, 2, DateTime(2026, 3, 17, 14)), isNull);
    expect(splitEntry(log, 2, DateTime(2026, 3, 17, 16)), isNull);
  });

  test('move between tasks: each side checked as the server will', () {
    final target = [_e(11, 60, minute: 15)];
    final m = moveEntriesBetween(source: log, chosen: {0, 1}, target: target);
    expect(_times(m.source.log), ['17 14:00-17 15:30']);
    expect(m.target.problem?.kind, TimeLogProblemKind.overlap);
    final clean = moveEntriesBetween(source: log, chosen: {0}, target: target);
    expect(_times(clean.target.log), ['17 9:00-17 10:00', '17 11:15-17 12:15']);
    expect(clean.target.problem, isNull);
  });
}
