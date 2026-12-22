import 'package:admin/data/models/domain/time_entry.dart';

/// The durations a time entry's Duration menu offers: every quarter hour to
/// two hours, every half hour to eight, then the hours to twelve. The menu
/// shows the first eight and scrolls to the rest (invoiceninja/app#257).
final List<Duration> kEntryDurationChoices = List.unmodifiable([
  for (var m = 15; m <= 120; m += 15) Duration(minutes: m),
  for (var m = 150; m <= 480; m += 30) Duration(minutes: m),
  for (var h = 9; h <= 12; h++) Duration(hours: h),
]);

/// [start] and [stop] once the user sets the entry's duration.
///
/// [keepsEnd] is an entry just added, whose end is the time it was added: the
/// work is over, so a longer duration began earlier, and moving the end would
/// put it in the future. Every other entry keeps its start.
({DateTime start, DateTime stop}) entrySpanFor(
  Duration duration, {
  required DateTime start,
  required DateTime? stop,
  required bool keepsEnd,
}) => keepsEnd && stop != null
    ? (start: stop.subtract(duration), stop: stop)
    : (start: start, stop: start.add(duration));

/// Which of a draft's entries keep their end when their duration is set: the
/// ones added on this form, until the user picks a start time themselves.
///
/// Held by value, not by index: a row inserted before a running entry, or one
/// removed, moves the others.
class EndKeepingEntries {
  final Set<TimeEntry> _entries = {};

  bool contains(TimeEntry entry) => _entries.contains(entry);

  void add(TimeEntry entry) => _entries.add(entry);

  /// [old] became [next]. [keepsEnd] is null where the edit says nothing about
  /// it.
  void replace(TimeEntry old, TimeEntry next, {bool? keepsEnd}) {
    final kept = _entries.remove(old);
    if ((keepsEnd ?? kept) && !next.isRunning) _entries.add(next);
  }

  void remove(TimeEntry entry) => _entries.remove(entry);
}
