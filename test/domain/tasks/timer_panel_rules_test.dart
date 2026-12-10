import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

/// The phone timer panel's pure rules (docs/mobile-timer-panel.md): whose
/// timers it shows, the started-here and queued-stop records, the verb under
/// the running timers, and the bar's Undo Stop clock.
void main() {
  final since = DateTime(2026, 12, 10, 9, 30);

  Task running({String userId = '', String assigned = '', String id = 't1'}) =>
      emptyTask().copyWith(
        id: id,
        userId: userId,
        assignedUserId: assigned,
        timeLog: [TimeEntry(start: since, stop: null)],
      );

  group('isPanelTimer: only your own, plus any started here', () {
    bool shows(Task t, {Set<String> started = const {}}) =>
        isPanelTimer(t, companyId: 'co', userId: 'me', startedHere: started);

    test('assigned to me, or unassigned and created by me', () {
      expect(shows(running(assigned: 'me')), isTrue);
      expect(shows(running(userId: 'me')), isTrue);
    });

    test("a teammate's timer is left out", () {
      expect(shows(running(userId: 'boss', assigned: 'ann')), isFalse);
      expect(shows(running(userId: 'ann')), isFalse);
    });

    test("a timer started here on a teammate's task shows until it stops", () {
      final key = timerStartKey('co', 't1', since);
      final theirs = running(userId: 'ann', assigned: 'ann');
      expect(shows(theirs, started: {key}), isTrue);
      // Another company's record, another session: not this one.
      expect(
        shows(theirs, started: {timerStartKey('co2', 't1', since)}),
        isFalse,
      );
      expect(
        shows(
          theirs,
          started: {
            timerStartKey('co', 't1', since.add(const Duration(minutes: 1))),
          },
        ),
        isFalse,
      );
      // Stopped: the record no longer counts.
      final stopped = theirs.copyWith(
        timeLog: [
          TimeEntry(start: since, stop: since.add(const Duration(hours: 1))),
        ],
      );
      expect(shows(stopped, started: {key}), isFalse);
    });

    test('the key is to the second, as the wire log holds it', () {
      expect(
        timerStartKey('co', 't1', since.add(const Duration(milliseconds: 400))),
        timerStartKey('co', 't1', since),
      );
    });
  });

  group('started-here records', () {
    test('newest last, no duplicates, the newest twenty kept', () {
      var stored = '';
      for (var i = 0; i < 25; i++) {
        stored = recordTimerStart(stored, 'k$i');
      }
      stored = recordTimerStart(stored, 'k10');
      final keys = parseTimerStarts(stored);
      expect(keys.length, kTimerStartsKept);
      expect(keys.last, 'k10');
      expect(keys.where((k) => k == 'k10'), hasLength(1));
      expect(keys, isNot(contains('k0')));
    });

    test('anything unreadable reads as none', () {
      expect(parseTimerStarts(''), isEmpty);
      expect(parseTimerStarts('{nope'), isEmpty);
      expect(parseTimerStarts('{"a":1}'), isEmpty);
    });
  });

  group('queued stops for another company', () {
    test('round-trip', () {
      final stop = QueuedTimerStop(
        companyId: 'co2',
        taskId: 't9',
        runningSince: since,
        at: since.add(const Duration(hours: 2)),
      );
      final back = parseQueuedStops(encodeQueuedStops([stop])).single;
      expect(back.companyId, 'co2');
      expect(back.taskId, 't9');
      expect(back.runningSince, since);
      expect(back.at, since.add(const Duration(hours: 2)));
      expect(back.key, timerStartKey('co2', 't9', since));
    });

    test('an unreadable entry is skipped, an unreadable list is empty', () {
      expect(parseQueuedStops('[{"companyId":"x"}]'), isEmpty);
      expect(parseQueuedStops('garbage'), isEmpty);
    });
  });

  test('Start reads Switch with exactly one timer running', () {
    expect(timerStartVerb(0), TimerStartVerb.start);
    expect(timerStartVerb(1), TimerStartVerb.switchTo);
    expect(timerStartVerb(2), TimerStartVerb.start);
  });

  test(
    'fewer recent rows with two or more running, so Stop stays in reach',
    () {
      expect(timerPanelRecentCount(0), 3);
      expect(timerPanelRecentCount(1), 3);
      expect(timerPanelRecentCount(2), 2);
    },
  );

  test('hours and minutes, as the Lock Screen shows Task and Today', () {
    expect(timerHoursMinutes(const Duration(hours: 5, minutes: 42)), '5h 42m');
    expect(timerHoursMinutes(const Duration(hours: 4, minutes: 5)), '4h 05m');
    expect(timerHoursMinutes(const Duration(hours: 3)), '3h');
    expect(timerHoursMinutes(const Duration(minutes: 42)), '42m');
    expect(timerHoursMinutes(const Duration(seconds: -5)), '0m');
  });

  group("the bar's Undo Stop clock", () {
    final t0 = DateTime(2026, 12, 10, 15, 41);

    test('8 seconds of time on screen', () {
      final clock = BarUndoClock()..resume(t0);
      expect(
        clock.expired(t0.add(const Duration(seconds: 7)), unlimited: false),
        isFalse,
      );
      expect(
        clock.expired(t0.add(const Duration(seconds: 8)), unlimited: false),
        isTrue,
      );
    });

    test('paused while a finger is on the bar', () {
      final clock = BarUndoClock()..resume(t0);
      clock.pause(t0.add(const Duration(seconds: 5)));
      // Held for a minute: nothing spent.
      expect(
        clock.remaining(t0.add(const Duration(minutes: 1))),
        const Duration(seconds: 3),
      );
      expect(
        clock.expired(t0.add(const Duration(minutes: 1)), unlimited: false),
        isFalse,
      );
      clock.resume(t0.add(const Duration(minutes: 1)));
      expect(
        clock.expired(
          t0.add(const Duration(minutes: 1, seconds: 2)),
          unlimited: false,
        ),
        isFalse,
      );
      expect(
        clock.expired(
          t0.add(const Duration(minutes: 1, seconds: 3)),
          unlimited: false,
        ),
        isTrue,
      );
    });

    test('no time limit with a screen reader on', () {
      final clock = BarUndoClock()..resume(t0);
      expect(
        clock.expired(t0.add(const Duration(hours: 1)), unlimited: true),
        isFalse,
      );
    });
  });
}
