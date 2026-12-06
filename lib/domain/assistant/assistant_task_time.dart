import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/utils/formatting.dart' show formatDuration;

/// Time worked, as the user said it (`create_task`): when it was begun and
/// stopped, or how long it took. Only when it was begun is until now, which the
/// model, told the day and not the time, can't say.
typedef AssistantWorkedTime = ({
  Date? day,
  String? start,
  String? end,
  int? minutes,
});

final RegExp _clock = RegExp(r'^([01]?\d|2[0-3]):([0-5]\d)$');

/// Reads the time a task is added with; null for none. Throws
/// [AssistantToolRefusal].
AssistantWorkedTime? readAssistantWorkedTime(AssistantToolArgs a) {
  final day = Date.tryParse(a.optionalDate('time_date'));
  String? clock(String key) {
    final text = a.optionalText(key, max: 5);
    if (text != null && !_clock.hasMatch(text)) {
      throw a.invalid('$key must be HH:MM on a 24-hour clock.');
    }
    return text;
  }

  final start = clock('start_time');
  final end = clock('end_time');
  final minutes = a.optionalNumber('minutes', min: 1, max: 24 * 60);
  if (minutes != null && minutes != minutes.roundToDouble()) {
    throw a.invalid('minutes must be a whole number.');
  }
  if (start == null && end == null && minutes == null) {
    if (day != null) {
      throw a.invalid(
        'time_date goes with start_time and end_time, or minutes: ask how '
        'long it took.',
      );
    }
    return null;
  }
  if (start != null && end != null && minutes != null) {
    throw a.invalid('give end_time or minutes, not both.');
  }
  if (minutes == null && start == null) {
    throw a.invalid(
      'end_time goes with start_time: ask when it was begun, or how long it '
      'took.',
    );
  }
  return (day: day, start: start, end: end, minutes: minutes?.toInt());
}

/// [time] as the moments it began and stopped, on this device's clock, as the
/// task's own editor reads the user's times. Or why it isn't time worked, for
/// the model.
///
/// Never in the future: a task's entry there is a booking, not time worked
/// (docs/task-scheduling.md). Where the clocks change, the length is the one
/// that passed, and a time they skip is no time.
({DateTime start, DateTime end, String? problem}) assistantTimeWorked(
  AssistantWorkedTime time, {
  required DateTime now,
}) {
  // To the minute, as it was said.
  final at = DateTime(now.year, now.month, now.day, now.hour, now.minute);
  final today = Date(at.year, at.month, at.day);
  final day = time.day ?? today;
  ({DateTime start, DateTime end, String? problem}) bad(String why) =>
      (start: at, end: at, problem: why);

  DateTime? on(Date date, String clock) {
    final m = _clock.firstMatch(clock)!;
    final hour = int.parse(m.group(1)!);
    final minute = int.parse(m.group(2)!);
    final t = DateTime(date.year, date.month, date.day, hour, minute);
    return t.hour == hour && t.minute == minute ? t : null;
  }

  const skipped =
      'the clocks skip that time on that day: ask the user for another';
  final length = time.minutes == null ? null : Duration(minutes: time.minutes!);
  final DateTime start;
  final DateTime end;
  switch ((time.start, time.end)) {
    case (final String from, final String to):
      final s = on(day, from);
      var e = on(day, to);
      // Past midnight.
      if (s != null && e != null && e.isBefore(s)) e = on(day.addDays(1), to);
      if (s == null || e == null) return bad(skipped);
      (start, end) = (s, e);
    case (final String from, null):
      final s = on(day, from);
      if (s == null) return bad(skipped);
      // Since then.
      (start, end) = (s, length == null ? at : s.add(length));
      if (length == null && !s.isBefore(at)) {
        return bad(
          'that time has not come yet today: ask the user when they began, and '
          'give time_date if it was another day',
        );
      }
      if (length == null && at.difference(s) >= const Duration(days: 1)) {
        return bad('that is over a day until now: ask when it was stopped');
      }
    case (null, final String to):
      final e = on(day, to);
      if (e == null) return bad(skipped);
      (start, end) = (e.subtract(length!), e);
    case _:
      if (day == today) {
        // It was just done.
        (start, end) = (at.subtract(length!), at);
        if (start.isBefore(DateTime(day.year, day.month, day.day))) {
          return bad('that is longer than today so far: ask when it was begun');
        }
      } else {
        // The start the app's own quick log gives another day.
        final s = on(day, '09:00');
        if (s == null) return bad(skipped);
        (start, end) = (s, s.add(length!));
      }
  }
  if (!end.isAfter(start)) return bad('it ends when it begins: ask the user');
  if (end.isAfter(at)) {
    return bad(
      'that time is not over yet, and only time already worked can be '
      'logged: ask the user when it was',
    );
  }
  return (start: start, end: end, problem: null);
}

/// When an entry the server saves from [start] to [end] then ends, by the
/// company's or the client's rounding (`TaskRepository::roundTimeLog`).
int assistantRoundedEnd(
  int start,
  int end, {
  required int seconds,
  required bool up,
}) {
  final length = end - start;
  if (seconds <= 1) return end;
  if (up) return start + (length / seconds).ceil() * seconds;
  return length <= seconds ? start : start + length ~/ seconds * seconds;
}

/// "2:30".
String assistantHours(Duration time) =>
    formatDuration(time, showSeconds: false);

/// The entry of a task's `time_log` the server's start and stop go by: its
/// last, in the order it is stored.
TimeEntry? assistantLastEntry(String timeLog) =>
    TimeEntry.parseLog(timeLog).lastOrNull;
