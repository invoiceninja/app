import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/idle_time.dart';

DateTime _t(int h, [int m = 0, int s = 0]) => DateTime.utc(2026, 3, 9, h, m, s);

TimeEntry _e(DateTime start, DateTime? stop, {String note = ''}) =>
    TimeEntry(start: start, stop: stop, description: note);

void main() {
  final away = AwayPeriod(from: _t(14, 41), to: _t(15, 4));

  group('applyAwayToLog', () {
    final log = [_e(_t(9), _t(10)), _e(_t(13), null, note: 'Homepage')];

    test('Discard and continue: stopped where the time away began, running '
        'again from the return, same note', () {
      final next = applyAwayToLog(log, away, IdleChoice.discardAndContinue)!;
      expect(next.map((e) => (e.start, e.stop)), [
        (_t(9), _t(10)),
        (_t(13), _t(14, 41)),
        (_t(15, 4), null),
      ]);
      expect(next.last.description, 'Homepage');
    });

    test('Stop at: stopped where the time away began', () {
      final next = applyAwayToLog(log, away, IdleChoice.stopAt)!;
      expect(next.last.stop, _t(14, 41));
      expect(next, hasLength(2));
    });

    test('Keep: unchanged; a new entry elsewhere: as Discard and continue', () {
      expect(applyAwayToLog(log, away, IdleChoice.keep), log);
      expect(
        applyAwayToLog(log, away, IdleChoice.newEntry),
        applyAwayToLog(log, away, IdleChoice.discardAndContinue),
      );
    });

    test(
      'nothing to apply to: not running, or started during the time away',
      () {
        expect(
          applyAwayToLog([_e(_t(9), _t(10))], away, IdleChoice.stopAt),
          isNull,
        );
        expect(
          applyAwayToLog([_e(_t(14, 50), null)], away, IdleChoice.stopAt),
          isNull,
        );
      },
    );
  });

  group('addAwayEntry', () {
    test('adds the time away as a finished entry, in order', () {
      final next = addAwayEntry(
        [_e(_t(9), _t(10))],
        away,
        description: 'Call with Dana',
        billable: false,
      )!;
      expect(next.last.start, _t(14, 41));
      expect(next.last.stop, _t(15, 4));
      expect(next.last.description, 'Call with Dana');
      expect(next.last.billable, isFalse);
    });

    test('refuses what the server would: an overlap, or after a running '
        'entry', () {
      expect(addAwayEntry([_e(_t(14), _t(15))], away), isNull);
      expect(addAwayEntry([_e(_t(13), null)], away), isNull);
    });
  });

  test('Stop at is the default only for a long time away', () {
    expect(defaultIdleChoice(away), IdleChoice.discardAndContinue);
    expect(
      defaultIdleChoice(AwayPeriod(from: _t(1), to: _t(8), slept: true)),
      IdleChoice.stopAt,
    );
  });

  test('a second time away before the first is answered is one question', () {
    final merged = away.merge(AwayPeriod(from: _t(15, 30), to: _t(16)));
    expect((merged.from, merged.to), (_t(14, 41), _t(16)));
  });

  group('IdleTracker', () {
    test('input back after the threshold is one time away, from the last '
        'input to the return', () {
      final tracker = IdleTracker(threshold: const Duration(minutes: 5));
      expect(tracker.sample(_t(10), Duration.zero), isNull);
      // Last input at 10:00:10; idle grows.
      expect(
        tracker.sample(_t(10, 3), const Duration(minutes: 2, seconds: 50)),
        isNull,
      );
      expect(
        tracker.sample(_t(10, 6), const Duration(minutes: 5, seconds: 50)),
        isNull,
      );
      expect(
        tracker.sample(_t(10, 9), const Duration(minutes: 8, seconds: 50)),
        isNull,
      );
      // Back at 10:09:05.
      final a = tracker.sample(_t(10, 9, 10), const Duration(seconds: 5))!;
      expect((a.from, a.to, a.slept), (_t(10, 0, 10), _t(10, 9, 5), false));
      expect(tracker.sample(_t(10, 9, 25), Duration.zero), isNull);
    });

    test('a short pause, or no threshold, asks nothing', () {
      final tracker = IdleTracker(threshold: const Duration(minutes: 5));
      tracker.sample(_t(10), Duration.zero);
      tracker.sample(_t(10, 2), const Duration(minutes: 2));
      expect(tracker.sample(_t(10, 3), Duration.zero), isNull);
      final off = IdleTracker(threshold: null);
      off.sample(_t(10), Duration.zero);
      off.sample(_t(10, 20), const Duration(minutes: 20));
      expect(off.sample(_t(10, 21), Duration.zero), isNull);
    });

    test('samples that stopped for half an hour are a sleep, even with idle '
        'detection off', () {
      final tracker = IdleTracker(threshold: null);
      tracker.sample(_t(18), Duration.zero);
      final a = tracker.sample(_t(23), null)!;
      expect((a.from, a.to, a.slept), (_t(18), _t(23), true));
    });
  });

  group('AwayQueue', () {
    test('a stretch after work in between waits its turn instead of merging '
        'across it', () {
      final queue = AwayQueue()
        ..add(AwayPeriod(from: _t(10), to: _t(10, 20)))
        ..add(AwayPeriod(from: _t(14), to: _t(14, 30)));
      expect(queue.current!.to, _t(10, 20));
      queue.answered(queue.current!);
      expect(queue.current!.from, _t(14));
      queue.answered(queue.current!);
      expect(queue.isEmpty, isTrue);
    });

    test('a stretch that runs on merges, and after an answer only the part '
        'that came later is left', () {
      final queue = AwayQueue()..add(AwayPeriod(from: _t(10), to: _t(10, 20)));
      final asked = queue.current!;
      queue.add(AwayPeriod(from: _t(10, 21), to: _t(10, 40)));
      expect(queue.current!.to, _t(10, 40));
      queue.answered(asked);
      expect(
        (queue.current!.from, queue.current!.to),
        (_t(10, 20), _t(10, 40)),
      );
    });
  });

  test('a stopped tracker does not read the gap since as a sleep', () {
    final tracker = IdleTracker(threshold: const Duration(minutes: 5));
    tracker.sample(_t(9), Duration.zero);
    tracker.stop();
    expect(tracker.sample(_t(11), Duration.zero), isNull);
  });

  test(
    'a sleep past the idle threshold asks, even if input had not stopped',
    () {
      final tracker = IdleTracker(threshold: const Duration(minutes: 5));
      tracker.sample(_t(9), Duration.zero);
      final a = tracker.sample(_t(9, 20), Duration.zero)!;
      expect((a.from, a.slept), (_t(9), true));
    },
  );
}
