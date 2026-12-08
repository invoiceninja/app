import 'dart:convert';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/utils/date_ranges.dart';

/// The time totals the menu bar can show, in the order it shows them
/// (docs/menu-bar-timer.md). The names are stored: never rename one.
enum TimeTotal {
  today('today', 'a_week_ago_by_now'),
  thisWeek('this_week', 'last_week_by_now'),
  thisMonth('this_month', 'last_month_by_now'),

  /// For invoicing, on the 1st, when This Month says nothing yet.
  lastMonth('last_month', null);

  const TimeTotal(this.labelKey, this.earlierKey);

  final String labelKey;

  /// What the earlier figure is called; null for one with none.
  final String? earlierKey;
}

/// Which totals are shown, and whether beside an earlier one.
class TimeTotalsChoice {
  const TimeTotalsChoice(this.shown, {this.compare = false});

  /// Reads a stored choice; what it doesn't know, it leaves out.
  factory TimeTotalsChoice.parse(String stored) {
    final names = stored.split(',').toSet();
    return TimeTotalsChoice({
      for (final t in TimeTotal.values)
        if (names.contains(t.name)) t,
    }, compare: names.contains(_compare));
  }

  static const _compare = 'compare';
  static const initial = TimeTotalsChoice({
    TimeTotal.today,
    TimeTotal.thisWeek,
  });

  final Set<TimeTotal> shown;
  final bool compare;

  /// Whether there is anything to compare.
  bool get canCompare => shown.any((t) => t.earlierKey != null);

  /// With the row called [name] ticked or unticked.
  TimeTotalsChoice toggled(String name) {
    if (name == _compare) return TimeTotalsChoice(shown, compare: !compare);
    return TimeTotalsChoice({
      for (final t in TimeTotal.values)
        if (shown.contains(t) != (t.name == name)) t,
    }, compare: compare);
  }

  String get stored => [
    for (final t in TimeTotal.values)
      if (shown.contains(t)) t.name,
    if (compare) _compare,
  ].join(',');
}

/// A total's period, in local time, and the one before it to compare with.
class TimeTotalPeriod {
  const TimeTotalPeriod(this.start, this.end, [this.earlier]);

  final DateTime start;
  final DateTime end;
  final ({DateTime start, DateTime end})? earlier;

  static TimeTotalPeriod of(
    TimeTotal total, {
    required DateTime now,
    required int firstDayOfWeek,
  }) {
    final today = Date(now.year, now.month, now.day);
    switch (total) {
      case TimeTotal.today:
        // The same weekday, since a Monday and a Sunday aren't alike.
        return TimeTotalPeriod(
          today.toDateTime(),
          today.addDays(1).toDateTime(),
          (
            start: today.addDays(-7).toDateTime(),
            end: today.addDays(-6).toDateTime(),
          ),
        );
      case TimeTotal.thisWeek:
        final first = startOfWeek(today, firstDayOfWeek);
        return TimeTotalPeriod(
          first.toDateTime(),
          first.addDays(7).toDateTime(),
          (start: first.addDays(-7).toDateTime(), end: first.toDateTime()),
        );
      case TimeTotal.thisMonth:
        return TimeTotalPeriod(
          DateTime(now.year, now.month),
          DateTime(now.year, now.month + 1),
          (
            start: DateTime(now.year, now.month - 1),
            end: DateTime(now.year, now.month),
          ),
        );
      case TimeTotal.lastMonth:
        return TimeTotalPeriod(
          DateTime(now.year, now.month - 1),
          DateTime(now.year, now.month),
        );
    }
  }

  /// Where [at], in the earlier period, falls in this one: the same weekday,
  /// or day of the month, at the same time by the clock on the wall.
  DateTime moved(DateTime at, TimeTotal total) {
    final to = total == TimeTotal.thisMonth
        // Counted from the first, so the end of a 30-day month is the 31st.
        ? DateTime(
            start.year,
            start.month,
            1 +
                Date(at.year, at.month, at.day).differenceInDays(
                  Date(
                    earlier!.start.year,
                    earlier!.start.month,
                    earlier!.start.day,
                  ),
                ),
            at.hour,
            at.minute,
            at.second,
          )
        : DateTime(
            at.year,
            at.month,
            at.day + 7,
            at.hour,
            at.minute,
            at.second,
          );
    return to.isBefore(end) ? to : end;
  }
}

/// The time worked, not booked, across [tasks]: `(from, to)` in local time,
/// with whatever is running left out.
Iterable<(DateTime, DateTime)> workedSpans(
  Iterable<Task> tasks, {
  required DateTime now,
}) sync* {
  for (final task in tasks) {
    for (final e in task.timeLog) {
      final from = e.start;
      // All of it, even past now: an entry the server rounded up counts in
      // full everywhere else.
      final to = e.stop;
      if (from == null || to == null) continue;
      if (isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) continue;
      if (to.isAfter(from)) yield (from.toLocal(), to.toLocal());
    }
  }
}

(DateTime, DateTime)? _within(
  (DateTime, DateTime) span,
  DateTime start,
  DateTime end,
) {
  final from = span.$1.isAfter(start) ? span.$1 : start;
  final to = span.$2.isBefore(end) ? span.$2 : end;
  return to.isAfter(from) ? (from, to) : null;
}

/// How much of [spans] falls inside [period].
Duration timeWithin(
  Iterable<(DateTime, DateTime)> spans,
  TimeTotalPeriod period,
) {
  var total = Duration.zero;
  for (final span in spans) {
    final part = _within(span, period.start, period.end);
    if (part != null) total += part.$2.difference(part.$1);
  }
  return total;
}

/// The earlier period's spans, moved into this one: what had been worked by
/// this point in it is whatever falls before now, which the menu can go on
/// counting by itself.
List<(DateTime, DateTime)> earlierSpans(
  Iterable<(DateTime, DateTime)> spans,
  TimeTotalPeriod period,
  TimeTotal total,
) {
  final earlier = period.earlier!;
  return [
    for (final span in spans)
      if (_within(span, earlier.start, earlier.end) case final part?)
        if ((period.moved(part.$1, total), period.moved(part.$2, total))
            case final moved when moved.$2.isAfter(moved.$1))
          moved,
  ];
}

/// The last time every task changed since [reach] was fetched, at [at]. The
/// `/refresh` deltas keep them current from there.
class TimeTotalsFetch {
  const TimeTotalsFetch({required this.reach, required this.at});

  final DateTime reach;
  final DateTime at;

  /// Reads [companyId]'s from [stored], `{companyId: [reachMs, atMs]}`.
  static TimeTotalsFetch? read(String stored, String companyId) {
    final entry = _decode(stored)[companyId];
    if (entry is! List || entry.length != 2) return null;
    final [reach, at] = entry;
    if (reach is! int || at is! int) return null;
    return TimeTotalsFetch(
      reach: DateTime.fromMillisecondsSinceEpoch(reach),
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }

  String storedIn(String stored, String companyId) => jsonEncode({
    ..._decode(stored),
    companyId: [reach.millisecondsSinceEpoch, at.millisecondsSinceEpoch],
  });

  static Map<String, Object?> _decode(String stored) {
    try {
      return (jsonDecode(stored) as Map).cast<String, Object?>();
    } catch (_) {
      return const {};
    }
  }

  /// Whether what was worked from [start] on is all there, as of [from].
  bool knows(DateTime start, {required DateTime from}) =>
      !reach.isAfter(start) && !at.isBefore(from);
}

/// How far back [choice] has to see.
DateTime? reachOf(
  TimeTotalsChoice choice, {
  required DateTime now,
  required int firstDayOfWeek,
}) {
  DateTime? reach;
  for (final total in choice.shown) {
    final period = TimeTotalPeriod.of(
      total,
      now: now,
      firstDayOfWeek: firstDayOfWeek,
    );
    final start = choice.compare && period.earlier != null
        ? period.earlier!.start
        : period.start;
    if (reach == null || start.isBefore(reach)) reach = start;
  }
  return reach;
}

/// The totals as `NinjaMenuBarTimer.swift` draws them. `seconds` and `earlier`
/// are null while they aren't known, which is never shown as a zero.
List<Map<String, Object?>> buildTimeTotals({
  required TimeTotalsChoice choice,
  required List<Task>? tasks,
  required TimeTotalsFetch? fetch,
  required DateTime now,
  required int firstDayOfWeek,
  required String Function(String key) tr,
}) {
  final spans = workedSpans(tasks ?? const [], now: now).toList();
  final midnight = DateTime(now.year, now.month, now.day);
  final weekStartsToday =
      startOfWeek(Date(now.year, now.month, now.day), firstDayOfWeek) ==
      Date(now.year, now.month, now.day);
  return [
    for (final total in TimeTotal.values)
      if (choice.shown.contains(total))
        () {
          final period = TimeTotalPeriod.of(
            total,
            now: now,
            firstDayOfWeek: firstDayOfWeek,
          );
          final worked = timeWithin(spans, period);
          // Read today, or it may lack what was done elsewhere since; last
          // month, once it had ended. Today shows whatever this Mac has.
          final known =
              tasks != null &&
              ((fetch?.knows(
                        period.start,
                        from: total == TimeTotal.lastMonth
                            ? period.end
                            : midnight,
                      ) ??
                      false) ||
                  (total == TimeTotal.today && tasks.isNotEmpty));
          final earlier = period.earlier;
          // On its first day a week is compared with the same day as today.
          final compares =
              choice.compare &&
              earlier != null &&
              !(total == TimeTotal.thisWeek &&
                  weekStartsToday &&
                  choice.shown.contains(TimeTotal.today));
          final earlierKnown =
              earlier != null &&
              tasks != null &&
              (fetch?.knows(earlier.start, from: earlier.end) ?? false);
          return <String, Object?>{
            'label': tr(total.labelKey),
            'start': period.start.millisecondsSinceEpoch,
            'end': period.end.millisecondsSinceEpoch,
            'ended': total == TimeTotal.lastMonth,
            'seconds': known ? worked.inSeconds : null,
            'earlierLabel': compares ? tr(total.earlierKey!) : null,
            'earlier': compares && earlierKnown
                ? [
                    for (final (from, to) in earlierSpans(
                      spans,
                      period,
                      total,
                    )) ...[
                      from.millisecondsSinceEpoch,
                      to.millisecondsSinceEpoch,
                    ],
                  ]
                : null,
          };
        }(),
  ];
}
