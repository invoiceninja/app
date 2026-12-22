import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_rounding.dart';

DateTime _at(int minute) =>
    DateTime(2026, 3, 17, 9).add(Duration(minutes: minute));
TimeEntry _e(int from, int to) => TimeEntry(start: _at(from), stop: _at(to));

/// docs/automatic-timesheets.md § Approving writes only what the user saw.
void main() {
  const up = TaskRounding(seconds: 900, up: true);
  const down = TaskRounding(seconds: 900, up: false);
  List<(int, int)>? fit(
    List<TimeEntry> added,
    List<TimeEntry> existing,
    TaskRounding r,
  ) => entriesForRounding(added, existing, r).entries
      ?.map(
        (e) => (
          e.start!.difference(_at(0)).inMinutes,
          e.stop!.difference(_at(0)).inMinutes,
        ),
      )
      .toList();

  test('off: as they are', () {
    expect(fit([_e(0, 7), _e(8, 9)], const [], TaskRounding.none), [
      (0, 7),
      (8, 9),
    ]);
  });

  test('pieces less than a step apart are one, as long as they add up to', () {
    expect(fit([_e(0, 20), _e(25, 50), _e(65, 70)], const [], up), [
      (0, 45),
      (65, 70),
    ]);
    // But not over an entry between them.
    expect(fit([_e(0, 15), _e(20, 50)], [_e(15, 20)], up)?.length, 2);
  });

  test('one that would reach the next entry starts earlier, or is cut where '
      'there is no room', () {
    expect(fit([_e(20, 30)], [_e(30, 60)], up), [(15, 25)]);
    expect(fit([_e(20, 55)], [_e(5, 20), _e(55, 85)], up), [(20, 50)]);
    expect(fit([_e(20, 30)], [_e(5, 20), _e(30, 60)], up), isNull);
  });

  test('one that starts where the entry before it will be stored to, starts '
      'after that', () {
    expect(fit([_e(25, 60)], [_e(0, 20)], up), [(30, 65)]);
  });

  test('rounding down, what is stored as nothing now or on the next save is '
      'refused, and says so', () {
    for (final to in [10, 15, 29]) {
      final r = entriesForRounding([_e(0, to)], const [], down);
      expect((r.entries, r.away), (null, true), reason: '$to minutes');
    }
    expect(fit([_e(0, 30)], const [], down), [(0, 30)]);
  });

  test('random logs: stored, nothing overlaps, now or on a later save', () {
    final random = Random(7);
    var fitted = 0;
    for (var n = 0; n < 4000; n++) {
      final r = n.isEven ? up : down;
      final added = <TimeEntry>[], existing = <TimeEntry>[];
      var at = random.nextInt(30);
      while (at < 400) {
        final to = at + 1 + random.nextInt(60);
        if (random.nextInt(3) == 0) {
          existing.add(r.stored(_e(at, to)));
          at = max(to, existing.last.stop!.difference(_at(0)).inMinutes);
        } else {
          added.add(_e(at, to));
          at = to;
        }
        at += random.nextInt(25);
      }
      final entries = entriesForRounding(added, existing, r).entries;
      if (entries == null) continue;
      fitted++;
      final log = [
        for (final e in [...existing, ...entries]) r.stored(e),
      ]..sort((a, b) => a.start!.compareTo(b.start!));
      for (var i = 1; i < log.length; i++) {
        expect(
          log[i].start!.isBefore(log[i - 1].stop!),
          isFalse,
          reason: '$n: $log',
        );
      }
    }
    expect(fitted, greaterThan(1000));
  });
}
