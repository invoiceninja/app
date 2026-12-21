import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

const day = Date(2026, 3, 17);

DateTime at(int h, [int m = 0, Date d = day]) =>
    DateTime(d.year, d.month, d.day, h, m).toUtc();

ActivityDaySummary summary(
  Date d, {
  DateTime? reviewedAt,
  Duration active = const Duration(hours: 6),
}) => ActivityDaySummary(day: d, active: active, reviewedAt: reviewedAt);

void main() {
  test('the feature is off until the last slice is reviewed', () {
    expect(kAutoTimesheetsShipped, isFalse);
  });

  group('retention', () {
    test('an unreviewed day goes 30 days after it', () {
      expect(activityDeleteOn(summary(day)), day.addDays(30));
      expect(
        activityDaysToDelete([summary(day)], today: day.addDays(29)),
        isEmpty,
      );
      expect(activityDaysToDelete([summary(day)], today: day.addDays(30)), [
        day,
      ]);
    });

    test('the retention choice moves the expiry', () {
      expect(activityDeleteOn(summary(day), retentionDays: 7), day.addDays(7));
      expect(
        activityDeleteOn(summary(day), retentionDays: 90),
        day.addDays(90),
      );
    });

    test('a reviewed day goes a week after its review', () {
      final reviewed = summary(day, reviewedAt: at(17, 40, day.addDays(2)));
      expect(activityDeleteOn(reviewed), day.addDays(9));
      expect(activityDaysToDelete([reviewed], today: day.addDays(8)), isEmpty);
      expect(activityDaysToDelete([reviewed], today: day.addDays(9)), [day]);
    });

    test('a review late in the month never keeps a day past its expiry', () {
      final late = summary(day, reviewedAt: at(9, 0, day.addDays(28)));
      expect(activityDeleteOn(late), day.addDays(30));
    });

    test('an unreviewed day is reminded the three days before it goes', () {
      final days = [summary(day)];
      expect(activityDaysToRemind(days, today: day.addDays(26)), isEmpty);
      expect(activityDaysToRemind(days, today: day.addDays(27)), [day]);
      expect(activityDaysToRemind(days, today: day.addDays(29)), [day]);
      expect(
        activityDaysToRemind(days, today: day.addDays(30)),
        isEmpty,
        reason: 'gone by then',
      );
    });

    test('a reviewed day is never reminded', () {
      final days = [summary(day, reviewedAt: at(18))];
      expect(activityDaysToRemind(days, today: day.addDays(5)), isEmpty);
    });

    test('seven unreviewed work days before today pause recording', () {
      final today = day.addDays(10);
      final six = [for (var i = 1; i <= 6; i++) summary(today.addDays(-i))];
      expect(recordingPausedForReview(six, today: today), isFalse);
      final seven = [...six, summary(today.addDays(-7))];
      expect(recordingPausedForReview(seven, today: today), isTrue);
    });

    test('today, reviewed days and days with little recorded never count '
        'toward the pause', () {
      final today = day.addDays(10);
      final days = [
        for (var i = 1; i <= 6; i++) summary(today.addDays(-i)),
        summary(today),
        summary(today.addDays(-8), reviewedAt: at(18, 0, today.addDays(-8))),
        summary(today.addDays(-9), active: const Duration(minutes: 29)),
      ];
      expect(recordingPausedForReview(days, today: today), isFalse);
    });
  });

  group('across records', () {
    test('wall time counts each minute once, less each record\'s own gaps', () {
      final records = [
        ActivityRecord(appId: 'a', appName: 'A', start: at(9), end: at(10)),
        ActivityRecord(
          appId: 'b',
          appName: 'B',
          start: at(9, 30),
          end: at(11),
          gaps: [
            ActivityGap(
              start: at(10, 30),
              end: at(10, 45),
              kind: ActivityGapKind.away,
            ),
          ],
        ),
      ];
      expect(activeWallTime(records), const Duration(minutes: 105));
    });

    test('an unclaimed row is reviewed once every company has reviewed its '
        'day, at the latest review', () {
      expect(unclaimedReviewedAt({'a': at(18)}, {'a', 'b'}), isNull);
      expect(
        unclaimedReviewedAt({'a': at(18), 'b': at(19)}, {'a', 'b'}),
        at(19),
      );
      expect(unclaimedReviewedAt({'a': at(18)}, {}), isNull);
    });
  });

  group('ActivityRecord', () {
    test('its time worked leaves out idle and away, overlaps counted once', () {
      final r = ActivityRecord(
        appId: 'a',
        appName: 'A',
        start: at(9),
        end: at(10),
        gaps: [
          ActivityGap(
            start: at(9, 10),
            end: at(9, 20),
            kind: ActivityGapKind.idle,
          ),
          ActivityGap(
            start: at(9, 15),
            end: at(9, 30),
            kind: ActivityGapKind.away,
          ),
          // Outside the record: clipped away.
          ActivityGap(
            start: at(10, 30),
            end: at(11),
            kind: ActivityGapKind.away,
          ),
        ],
      );
      expect(r.active, const Duration(minutes: 40));
    });

    test('a record across midnight is cut into one per day, gaps with it', () {
      final r = ActivityRecord(
        appId: 'a',
        appName: 'A',
        start: at(23),
        end: at(1, 0, day.addDays(1)),
        gaps: [
          ActivityGap(
            start: at(23, 50),
            end: at(0, 10, day.addDays(1)),
            kind: ActivityGapKind.away,
          ),
        ],
      );
      final pieces = splitAtMidnights(r);
      expect(pieces.map((p) => p.day), [day, day.addDays(1)]);
      expect(pieces[0].end, at(0, 0, day.addDays(1)));
      expect(pieces[0].active, const Duration(minutes: 50));
      expect(pieces[1].active, const Duration(minutes: 50));
    });

    test(
      'a gap and an event round-trip through JSON; junk reads as nothing',
      () {
        final g = ActivityGap(
          start: at(9),
          end: at(9, 30),
          kind: ActivityGapKind.away,
        );
        final back = ActivityGap.fromJson(g.toJson())!;
        expect((back.start, back.end, back.kind), (g.start, g.end, g.kind));
        expect(ActivityGap.fromJson({'s': 2, 'e': 1}), isNull);

        const e = ActivityEvent(
          key: 'device:abc@1773748800',
          title: 'Acme kickoff',
          attendeeDomains: ['acme.com'],
        );
        final eb = ActivityEvent.fromJson(e.toJson())!;
        expect(eb.key, e.key);
        expect(eb.attendeeDomains, ['acme.com']);
        expect(eb.seriesKey, 'device:abc');
        expect(ActivityEvent.fromJson('x'), isNull);
      },
    );
  });
}
