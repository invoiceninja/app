import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/time_check_prefs.dart';

void main() {
  group('TimeCheckPrefs', () {
    test('unset or broken is on, 10h, the last 14 days', () {
      for (final raw in [null, '', '{', '[]']) {
        final p = TimeCheckPrefs.decode(raw);
        expect(p.enabled, isTrue);
        expect(p.longHours, 10);
        expect(p.range, TimeCheckRange.last14Days);
      }
    });

    test('round-trips, and a choice no longer offered is its default', () {
      const p = TimeCheckPrefs(
        enabled: false,
        longHours: 16,
        range: TimeCheckRange.lastMonth,
      );
      final back = TimeCheckPrefs.decode(p.encode());
      expect(back.enabled, isFalse);
      expect(back.longHours, 16);
      expect(back.range, TimeCheckRange.lastMonth);
      expect(back.longEntry, const Duration(hours: 16));
      expect(
        TimeCheckPrefs.decode('{"longHours":9,"range":"lastYear"}').longHours,
        10,
      );
    });
  });

  group('TimeCheckRange.bounds', () {
    final today = Date(2026, 3, 17); // a Tuesday
    test('last 14 days ends today', () {
      final b = TimeCheckRange.last14Days.bounds(today);
      expect(b.from, Date(2026, 3, 4));
      expect(b.to, today);
    });

    test('this week starts on the company first day', () {
      expect(
        TimeCheckRange.thisWeek.bounds(today, firstDayOfWeek: 1).from,
        Date(2026, 3, 16),
      );
      expect(TimeCheckRange.thisWeek.bounds(today).from, Date(2026, 3, 15));
    });

    test('last month in January is December of the year before', () {
      final b = TimeCheckRange.lastMonth.bounds(Date(2026, 1, 9));
      expect(b.from, Date(2025, 12, 1));
      expect(b.to, Date(2025, 12, 31));
      final m = TimeCheckRange.thisMonth.bounds(Date(2026, 1, 9));
      expect(m.from, Date(2026, 1, 1));
    });
  });

  group('TimeCheckDismissals', () {
    test('per company, round-trips, cleared by Show again', () {
      var d = TimeCheckDismissals.empty
          .add('a', 'k1')
          .add('a', 'k2')
          .add('b', 'k3');
      d = TimeCheckDismissals.decode(d.encode());
      expect(d.of('a'), {'k1', 'k2'});
      expect(d.remove('a', 'k1').of('a'), {'k2'});
      final cleared = d.clear('a');
      expect(cleared.of('a'), isEmpty);
      expect(cleared.of('b'), {'k3'});
    });

    test('keeps the newest $kTimeCheckDismissedMax per company', () {
      var d = TimeCheckDismissals.empty;
      for (var i = 0; i < kTimeCheckDismissedMax + 3; i++) {
        d = d.add('a', 'k$i');
      }
      final kept = d.of('a');
      expect(kept, hasLength(kTimeCheckDismissedMax));
      expect(kept.contains('k0'), isFalse);
      expect(kept.contains('k${kTimeCheckDismissedMax + 2}'), isTrue);
    });

    test('a broken value is empty', () {
      expect(TimeCheckDismissals.decode('nope').of('a'), isEmpty);
      expect(TimeCheckDismissals.decode('{"a":[1,"x"]}').of('a'), {'x'});
    });
  });
}
