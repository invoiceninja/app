import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/tracking_reminders.dart';

/// Monday 2026-03-09, local times.
DateTime _mon(int h, [int m = 0]) => DateTime(2026, 3, 9, h, m);

void main() {
  const on = ReminderPrefs(startOn: true, logOn: true);

  group('ReminderPrefs', () {
    test('off by default, Monday to Friday 9 to 5, 15 min, 5:30 and 6 h', () {
      final p = ReminderPrefs.decode(null);
      expect(p.anyOn, isFalse);
      expect(p.workDays, {1, 2, 3, 4, 5});
      expect((p.workStart, p.workEnd, p.afterMinutes), (540, 1020, 15));
      expect((p.logAt, p.lessThanMinutes), (1050, 360));
    });

    test('round-trips and drops what it does not offer', () {
      final p = on.copyWith(workDays: {6, 7, 1}, afterMinutes: 60);
      final back = ReminderPrefs.decode(p.encode());
      expect(back.startOn && back.logOn, isTrue);
      expect(back.workDays, {1, 6, 7});
      expect(back.afterMinutes, 60);
      expect(
        ReminderPrefs.decode(
          '{"afterMinutes":7,"workDays":[0,9,2]}',
        ).afterMinutes,
        15,
      );
      expect(ReminderPrefs.decode('{"workDays":[0,9,2]}').workDays, {2});
      expect(ReminderPrefs.decode('nope').anyOn, isFalse);
    });
  });

  group('nextStartReminder', () {
    test('the start of work hours plus the gap, when nothing was tracked', () {
      expect(
        nextStartReminder(
          prefs: on,
          log: const ReminderLog(),
          now: _mon(8),
          timerRunning: false,
        ),
        _mon(9, 15),
      );
    });

    test('from the last stop inside work hours', () {
      expect(
        nextStartReminder(
          prefs: on,
          log: const ReminderLog(),
          now: _mon(13),
          timerRunning: false,
          idleSince: _mon(12, 50),
        ),
        _mon(13, 5),
      );
    });

    test('a gap that already ran out fires in a minute, not in the past', () {
      expect(
        nextStartReminder(
          prefs: on,
          log: const ReminderLog(),
          now: _mon(14),
          timerRunning: false,
          idleSince: _mon(11),
        ),
        _mon(14, 1),
      );
    });

    test('none while a timer runs, off hours, on a day off, after work', () {
      DateTime? at(DateTime now, {bool running = false, DateTime? idle}) =>
          nextStartReminder(
            prefs: on,
            log: const ReminderLog(),
            now: now,
            timerRunning: running,
            idleSince: idle,
          );
      expect(at(_mon(10), running: true), isNull);
      expect(at(_mon(16, 50), idle: _mon(16, 50)), isNull);
      expect(at(DateTime(2026, 3, 14, 10)), isNull); // Saturday
      expect(at(_mon(18)), isNull);
    });

    test('at most three a day, Not today silences it, Later moves it', () {
      final now = _mon(10);
      expect(
        nextStartReminder(
          prefs: on,
          log: ReminderLog(day: ReminderLog.dayKey(now), startsFired: 3),
          now: now,
          timerRunning: false,
        ),
        isNull,
      );
      expect(
        nextStartReminder(
          prefs: on,
          log: ReminderLog(day: ReminderLog.dayKey(now), silenced: true),
          now: now,
          timerRunning: false,
        ),
        isNull,
      );
      expect(
        nextStartReminder(
          prefs: on,
          log: ReminderLog(
            day: ReminderLog.dayKey(now),
            snoozedUntil: _mon(11),
          ),
          now: now,
          timerRunning: false,
          idleSince: _mon(9, 50),
        ),
        _mon(11),
      );
    });

    test('yesterday\'s counts are forgotten', () {
      expect(
        nextStartReminder(
          prefs: on,
          log: const ReminderLog(day: '2026-03-08', silenced: true),
          now: _mon(8),
          timerRunning: false,
        ),
        _mon(9, 15),
      );
    });
  });

  group('nextLogReminder', () {
    test('today at the hour when today has less than the chosen time', () {
      expect(
        nextLogReminder(
          prefs: on,
          log: const ReminderLog(),
          now: _mon(12),
          loggedToday: const Duration(hours: 3),
        ),
        _mon(17, 30),
      );
    });

    test('enough logged, or already gone off: the next work day', () {
      expect(
        nextLogReminder(
          prefs: on,
          log: const ReminderLog(),
          now: _mon(12),
          loggedToday: const Duration(hours: 6),
        ),
        DateTime(2026, 3, 10, 17, 30),
      );
      // Friday after the hour: Monday.
      expect(
        nextLogReminder(
          prefs: on,
          log: const ReminderLog(),
          now: DateTime(2026, 3, 13, 18),
          loggedToday: Duration.zero,
        ),
        DateTime(2026, 3, 16, 17, 30),
      );
      expect(
        nextLogReminder(
          prefs: on,
          log: ReminderLog(day: ReminderLog.dayKey(_mon(12)), logFired: true),
          now: _mon(12),
          loggedToday: Duration.zero,
        ),
        DateTime(2026, 3, 10, 17, 30),
      );
    });

    test('off is null', () {
      expect(
        nextLogReminder(
          prefs: const ReminderPrefs(),
          log: const ReminderLog(),
          now: _mon(12),
          loggedToday: Duration.zero,
        ),
        isNull,
      );
    });
  });

  test('once per gap: a gap already reminded is not reminded again, unless '
      'Later asked', () {
    final now = _mon(14);
    final idle = _mon(11);
    final gap = startGapFrom(prefs: on, now: now, idleSince: idle);
    final reminded = ReminderLog(
      day: ReminderLog.dayKey(now),
      startsFired: 1,
      remindedGap: gap,
    );
    expect(
      nextStartReminder(
        prefs: on,
        log: reminded,
        now: now,
        timerRunning: false,
        idleSince: idle,
      ),
      isNull,
    );
    expect(
      nextStartReminder(
        prefs: on,
        log: reminded.copyWith(snoozedUntil: _mon(14, 30)),
        now: now,
        timerRunning: false,
        idleSince: idle,
      ),
      _mon(14, 30),
    );
    // A new gap (a stop after the reminded one) is reminded.
    expect(
      nextStartReminder(
        prefs: on,
        log: reminded,
        now: now,
        timerRunning: false,
        idleSince: _mon(13, 50),
      ),
      _mon(14, 5),
    );
  });

  test('Later on the log reminder: an hour on, even after it went off', () {
    final now = _mon(17, 35);
    expect(
      nextLogReminder(
        prefs: on,
        log: ReminderLog(
          day: ReminderLog.dayKey(now),
          logFired: true,
          logSnoozedUntil: _mon(18, 35),
        ),
        now: now,
        loggedToday: const Duration(hours: 2),
      ),
      _mon(18, 35),
    );
  });

  test('the new fields survive a round trip', () {
    final log = ReminderLog(
      day: '2026-03-09',
      pendingGap: _mon(9),
      remindedGap: _mon(10),
      logSnoozedUntil: _mon(18),
    );
    final back = ReminderLog.decode(log.encode());
    expect(
      (back.pendingGap, back.remindedGap, back.logSnoozedUntil),
      (_mon(9), _mon(10), _mon(18)),
    );
  });
}
