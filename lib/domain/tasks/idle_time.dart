/// Time away from the computer while a timer ran: noticing it, and what each
/// answer to "You were away" does to the time log (docs/idle-detection.md).
/// Pure, so the rules test without a platform.
library;

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// A stretch of time away: keyboard and mouse idle, or the computer asleep.
class AwayPeriod {
  const AwayPeriod({required this.from, required this.to, this.slept = false});

  /// The last input before it.
  final DateTime from;

  /// The input that ended it.
  final DateTime to;

  /// The computer slept (as opposed to sitting idle).
  final bool slept;

  Duration get length => to.difference(from);

  /// The same stretch, grown to cover [later] too: a second idle period
  /// before the first is answered is one question.
  AwayPeriod merge(AwayPeriod later) => AwayPeriod(
    from: from.isBefore(later.from) ? from : later.from,
    to: to.isAfter(later.to) ? to : later.to,
    slept: slept || later.slept,
  );
}

/// The four answers, in the order the prompt always lists them.
enum IdleChoice {
  /// Remove the time away, keep the timer running.
  discardAndContinue,

  /// Stop the timer when the time away began.
  stopAt,

  /// Keep the time away on the timer.
  keep,

  /// Log the time away on another task; this timer continues from the return.
  newEntry,
}

/// What Enter picks: away for long (a night, a lunch that ran on) reads as
/// the day having ended, so the timer stops; a short break continues.
IdleChoice defaultIdleChoice(AwayPeriod away) =>
    away.length > const Duration(hours: 2)
    ? IdleChoice.stopAt
    : IdleChoice.discardAndContinue;

/// [log] (a running timer's) after [choice] for [away], or null when the log
/// has nothing [away] can apply to: it isn't running, or its running entry
/// began after the time away did (a start during it, say on another device).
///
/// [IdleChoice.newEntry] does to this log what Discard and continue does; the
/// other task's entry is [addAwayEntry]'s.
List<TimeEntry>? applyAwayToLog(
  List<TimeEntry> log,
  AwayPeriod away,
  IdleChoice choice,
) {
  if (log.isEmpty || !log.last.isRunning) return null;
  final running = log.last;
  final start = running.start!;
  if (!start.isBefore(away.from)) return null;
  if (choice == IdleChoice.keep) return log;
  final stopped = running.copyWith(stop: away.from);
  final head = [...log.take(log.length - 1), stopped];
  if (choice == IdleChoice.stopAt) return head;
  return [
    ...head,
    TimeEntry(
      start: away.to,
      stop: null,
      description: running.description,
      billable: running.billable,
    ),
  ];
}

/// [log] (another task's) with the time away added as a finished entry, or
/// null when the server would refuse the result: an overlap with its own
/// time, or a running entry the new one would follow (`timeLogProblem`).
List<TimeEntry>? addAwayEntry(
  List<TimeEntry> log,
  AwayPeriod away, {
  String description = '',
  bool billable = true,
}) {
  final next = sortTimeLog([
    ...log,
    TimeEntry(
      start: away.from,
      stop: away.to,
      description: description,
      billable: billable,
    ),
  ]);
  return timeLogProblem(next) == null ? next : null;
}

/// Turns samples of "seconds since the last keyboard or mouse input" into
/// [AwayPeriod]s: one when input comes back after at least [threshold] idle,
/// or when the samples themselves stopped for at least [sleepThreshold]
/// (the computer slept, and so did this process).
///
/// Fed by a timer every [interval]; a gap between two samples far longer
/// than that is a sleep, from the last sample before it.
class IdleTracker {
  IdleTracker({
    required this.threshold,
    this.interval = const Duration(seconds: 15),
    this.sleepThreshold = const Duration(minutes: 30),
  });

  /// Idle at least this long is asked about; null asks only about sleeps.
  Duration? threshold;
  final Duration interval;
  final Duration sleepThreshold;

  DateTime? _lastSample;

  /// When input was last seen, while idle has been growing.
  DateTime? _idleSince;

  /// Feeds one sample taken at [now]. [idle] null: the platform can't say,
  /// so only sleeps are noticed.
  AwayPeriod? sample(DateTime now, Duration? idle) {
    final last = _lastSample;
    _lastSample = now;
    if (last != null && now.difference(last) >= sleepThreshold) {
      // The sleep began around the last sample, or earlier if input had
      // already stopped then.
      final from = _idleSince ?? last;
      _idleSince = null;
      return AwayPeriod(from: from, to: now, slept: true);
    }
    if (idle == null) return null;
    final since = now.subtract(idle);
    final t = threshold;
    // Input came back: idle is small again after being long.
    final previous = _idleSince;
    if (idle < interval) {
      _idleSince = null;
      if (t != null && previous != null && since.difference(previous) >= t) {
        return AwayPeriod(from: previous, to: since);
      }
      return null;
    }
    _idleSince = previous == null || since.isBefore(previous)
        ? since
        : previous;
    return null;
  }

  /// Forgets the idle in progress (a timer stopped, the prompt answered).
  void reset() {
    _idleSince = null;
  }
}
