import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/entry_duration.dart';

void main() {
  final start = DateTime.utc(2026, 6, 5, 11, 30);
  final stop = DateTime.utc(2026, 6, 5, 12);
  const threeHours = Duration(hours: 3);

  test('a new entry keeps its end, any other keeps its start', () {
    expect(entrySpanFor(threeHours, start: start, stop: stop, keepsEnd: true), (
      start: DateTime.utc(2026, 6, 5, 9),
      stop: stop,
    ));
    expect(
      entrySpanFor(threeHours, start: start, stop: stop, keepsEnd: false),
      (start: start, stop: DateTime.utc(2026, 6, 5, 14, 30)),
    );
  });

  test('a running entry has no end to keep', () {
    expect(entrySpanFor(threeHours, start: start, stop: null, keepsEnd: true), (
      start: start,
      stop: DateTime.utc(2026, 6, 5, 14, 30),
    ));
  });

  test('the menu keeps the quarter hours to two and runs past eight hours', () {
    expect(kEntryDurationChoices.take(8).map((d) => d.inMinutes), [
      15, 30, 45, 60, 75, 90, 105, 120, //
    ]);
    expect(kEntryDurationChoices, contains(const Duration(hours: 8)));
    expect(kEntryDurationChoices.last, const Duration(hours: 12));
    for (var i = 1; i < kEntryDurationChoices.length; i++) {
      expect(kEntryDurationChoices[i] > kEntryDurationChoices[i - 1], isTrue);
    }
  });

  test('an entry goes on keeping its end until an edit says otherwise', () {
    final keeping = EndKeepingEntries();
    final entry = TimeEntry(start: start, stop: stop);
    final longer = entry.copyWith(start: DateTime.utc(2026, 6, 5, 9));
    final moved = longer.copyWith(start: DateTime.utc(2026, 6, 5, 8));
    expect(keeping.contains(entry), isFalse);

    keeping.add(entry);
    keeping.replace(entry, longer);
    expect(keeping.contains(entry), isFalse);
    expect(keeping.contains(longer), isTrue);

    keeping.replace(longer, moved, keepsEnd: false);
    expect(keeping.contains(moved), isFalse);
  });
}
