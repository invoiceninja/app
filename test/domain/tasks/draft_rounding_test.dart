import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/draft_rounding.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

final _nine = DateTime(2026, 3, 17, 9);
DateTime _at(int minute) => _nine.add(Duration(minutes: minute));
TimeEntry _e(int from, int? to, [String description = '']) => TimeEntry(
  start: _at(from),
  stop: to == null ? null : _at(to),
  description: description,
);
TimeSpan _s((int, int) s) => (start: _at(s.$1), end: _at(s.$2));

/// docs/automatic-timesheets.md § Approving writes only what the user saw.
void main() {
  const up = TaskRounding(seconds: 900, up: true);
  const down = TaskRounding(seconds: 900, up: false);

  FittedDrafts fit(
    List<List<(int, int)>> drafts, {
    List<TimeEntry> on = const [],
    TaskRounding rounding = up,
    List<(int, int)> busy = const [],
    RoundedUp rounded = const {},
  }) => fitDrafts(
    [
      for (final d in drafts) [for (final s in d) _s(s)],
    ],
    on,
    rounding,
    busy: [for (final b in busy) _s(b)],
    rounded: rounded,
  );
  List<(int, int)> minutes(FittedDrafts f) => [
    for (final e in f.entries)
      (
        e.start!.difference(_nine).inMinutes,
        e.stop!.difference(_nine).inMinutes,
      ),
  ];

  test('no rounding: as they are', () {
    final f = fit([
      [(0, 7), (8, 9)],
    ], rounding: TaskRounding.none);
    expect(minutes(f), [(0, 7), (8, 9)]);
    expect(f.kept, {0});
    expect(f.away, isEmpty);
  });

  test('pieces less than a step apart are one, as long as they add up '
      'to', () {
    expect(
      minutes(
        fit([
          [(0, 20), (25, 50)],
          [(65, 75)],
        ]),
      ),
      [(0, 45), (65, 75)],
    );
    // Not over an entry between them.
    expect(
      minutes(
        fit(
          [
            [(0, 15), (20, 50)],
          ],
          on: [_e(15, 20)],
        ),
      ),
      // Which will be stored to 30.
      [(0, 15), (30, 50)],
    );
  });

  test('nor over time still to be reviewed, or its draft would vanish', () {
    expect(
      minutes(
        fit(
          [
            [(0, 60)],
            [(72, 120)],
          ],
          busy: [(60, 72)],
        ),
      ),
      [(0, 60), (72, 120)],
    );
    // Rounding would take the first to 60, over the second: cut, not joined.
    expect(
      minutes(
        fit(
          [
            [(0, 50)],
            [(58, 120)],
          ],
          busy: [(-10, 0), (50, 58)],
        ),
      ),
      [(0, 45), (58, 120)],
    );
    // Nor does one start earlier over it.
    final f = fit(
      [
        [(20, 40)],
      ],
      on: [_e(40, 70)],
      busy: [(5, 20)],
    );
    expect(minutes(f), [(20, 35)]);
  });

  test('one that would reach the next entry starts less than a step earlier, '
      'or is cut where there is no room', () {
    expect(
      minutes(
        fit(
          [
            [(20, 30)],
          ],
          on: [_e(30, 60)],
        ),
      ),
      [(15, 25)],
    );
    expect(
      minutes(
        fit(
          [
            [(20, 55)],
          ],
          on: [_e(5, 20), _e(55, 85)],
        ),
      ),
      [(20, 50)],
    );
    final none = fit(
      [
        [(20, 30)],
      ],
      on: [_e(5, 20), _e(30, 60)],
    );
    expect(none.entries, isEmpty);
    expect(none.kept, isEmpty);
    expect(none.away, isEmpty);
    expect(none.noRoom, {0}, reason: 'not logged: said as it is');
  });

  test('what the entry before it is rounded up over is left to that', () {
    expect(
      minutes(
        fit(
          [
            [(25, 60)],
          ],
          on: [_e(0, 20)],
        ),
      ),
      [(30, 60)],
    );
  });

  test('a draft over time the task holds is refused, never moved, and holds '
      'back no other', () {
    for (final rounding in [TaskRounding.none, up, down]) {
      for (final held in [_e(30, 200), _e(-60, 40), _e(30, null)]) {
        final f = fit(
          [
            [(-200, -140)],
            [(30, 90)],
          ],
          on: [held],
          rounding: rounding,
        );
        expect(minutes(f), [(-200, -140)]);
        expect(f.kept, {0});
        expect(f.away, isEmpty);
      }
    }
  });

  test('an entry rounded down to nothing is taken off a draft\'s time, unless '
      'it says something', () {
    final f = fit(
      [
        [(-30, 120)],
      ],
      on: [_e(0, 0), _e(300, 330)],
      rounding: down,
    );
    expect(minutes(f), [(-30, 120)]);
    expect(f.existing, [_e(300, 330)]);
    final said = fit(
      [
        [(-30, 120)],
      ],
      on: [_e(0, 0, 'Call')],
      rounding: down,
    );
    expect(said.entries, isEmpty);
    expect(said.existing, [_e(0, 0, 'Call')]);
  });

  test('one at the very start of a draft never moves it, and what it says '
      'stays', () {
    for (final said in ['', 'Call']) {
      final f = fit(
        [
          [(60, 120)],
        ],
        on: [_e(60, 60, said)],
        rounding: down,
      );
      expect(minutes(f), [(60, 120)]);
      expect(f.existing, [_e(60, 60, said)]);
      expect(timeLogProblem([...f.existing, ...f.entries]), isNull);
    }
  });

  test(
    'nor is one joined to the draft before it, or started earlier: the entry '
    'would be inside it',
    () {
      final on = [_e(60, 60, 'Call'), _e(130, 160)];
      final f = fit([
        [(0, 50)],
        [(60, 125)],
      ], on: on);
      expect(minutes(f), [(0, 50), (60, 120)]);
      expect(
        timeLogProblem([
          for (final e in [...on, ...f.entries]) up.stored(e),
        ]),
        isNull,
      );
    },
  );

  test('more for the task after an approved entry the server rounded up starts '
      'after it; without that it reads as logged', () {
    final RoundedUp rounded = {
      ('', _at(0).millisecondsSinceEpoch, _at(60).millisecondsSinceEpoch): _at(
        50,
      ),
    };
    final on = [_e(0, 60)];
    final after = fit(
      [
        [(50, 120)],
      ],
      on: on,
      rounded: rounded,
    );
    expect(minutes(after), [(60, 120)]);
    expect(after.counted, const Duration(minutes: 10));
    expect(
      fit([
        [(50, 120)],
      ], on: on).entries,
      isEmpty,
    );
    // A stretch wholly in it is counted there too, when the rest is kept.
    final both = fit(
      [
        [(50, 58), (80, 120)],
      ],
      on: on,
      rounded: rounded,
    );
    expect(minutes(both), [(80, 120)]);
    expect(both.counted, const Duration(minutes: 8));
    // All of it is in the entry already.
    final inside = fit(
      [
        [(50, 58)],
      ],
      on: on,
      rounded: rounded,
    );
    expect(inside.entries, isEmpty);
    expect(inside.noRoom, isEmpty);
  });

  test('rounding down, one stored as nothing now or on the next save is '
      'refused; the others for the task are not', () {
    for (final to in [10, 15, 29]) {
      final f = fit([
        [(0, to)],
        [(100, 220)],
      ], rounding: down);
      expect(minutes(f), [(100, 220)], reason: '$to minutes');
      expect(f.kept, {1});
      expect(f.away, {0});
    }
    final part = fit([
      [(0, 120), (300, 310)],
    ], rounding: down);
    expect(minutes(part), [(0, 120)]);
    expect(part.kept, {0});
    expect(part.away, isEmpty);
  });

  test('random logs: stored, nothing overlaps, nothing moves a step or covers '
      'what is busy, and less than a step is lost for each piece', () {
    final random = Random(7);
    var fitted = 0;
    for (var n = 0; n < 6000; n++) {
      final r = n.isEven ? up : down;
      final drafts = <List<(int, int)>>[], on = <TimeEntry>[];
      final busy = <(int, int)>[];
      var at = random.nextInt(30);
      // Where the last of them ended: they never overlap.
      var free = 0;
      while (at < 400) {
        final to = at + 1 + random.nextInt(60);
        switch (random.nextInt(6)) {
          case 5:
            // Rounded down to nothing, at a draft's start or inside it.
            on.add(_e(at, at));
            if (random.nextBool()) at = max(free, at - random.nextInt(20));
            drafts.add([(at, at + 25)]);
            at += 25;
          case 0:
            // Not always stored rounded yet.
            on.add(random.nextBool() ? _e(at, to) : r.stored(_e(at, to)));
            at = max(to, on.last.stop!.difference(_nine).inMinutes);
          case 1:
            busy.add((at, to));
            at = to;
          case 2 when drafts.isNotEmpty:
            drafts.last.add((at, to));
            at = to;
          default:
            drafts.add([(at, to)]);
            at = to;
        }
        free = at;
        at += random.nextInt(25);
      }
      // The task's own, as they were saved, never overlap once stored.
      final stored = [for (final e in on) r.stored(e)];
      if ([
        for (var i = 1; i < on.length; i++)
          stored[i].start!.isBefore(stored[i - 1].stop!),
      ].contains(true)) {
        continue;
      }
      final f = fit(drafts, on: on, rounding: r, busy: busy);
      if (f.entries.isEmpty) continue;
      fitted++;
      final why = '$n: $drafts, $on, busy $busy';
      final log = [
        for (final e in [...f.existing, ...f.entries]) r.stored(e),
      ]..sort((a, b) => a.start!.compareTo(b.start!));
      for (var i = 1; i < log.length; i++) {
        expect(log[i].start!.isBefore(log[i - 1].stop!), isFalse, reason: why);
      }
      final pieces = [for (final d in drafts) ...d];
      for (final (from, to) in minutes(f)) {
        expect(
          pieces.any((p) => p.$1 - from < 15 && from < p.$2),
          isTrue,
          reason: why,
        );
        expect(busy.any((b) => b.$1 < to && b.$2 > from), isFalse, reason: why);
        expect(to <= pieces.map((p) => p.$2).reduce(max), isTrue, reason: why);
      }
      final worked = [
        for (final (i, d) in drafts.indexed)
          if (f.kept.contains(i))
            for (final p in d) p.$2 - p.$1,
      ];
      final saved = minutes(f).fold(0, (sum, e) => sum + e.$2 - e.$1);
      final total = worked.fold(0, (sum, m) => sum + m);
      expect(saved <= total, isTrue, reason: why);
      expect(
        saved > total - (r.up ? 15 : 45) * worked.length,
        isTrue,
        reason: why,
      );
    }
    expect(fitted, greaterThan(1500));
  });
}
