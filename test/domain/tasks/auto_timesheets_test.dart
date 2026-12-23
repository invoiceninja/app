import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

const day = Date(2026, 3, 17);

DateTime at(int h, [int m = 0, Date d = day]) =>
    DateTime(d.year, d.month, d.day, h, m).toUtc();

ActivityDaySummary summary(Date d, {DateTime? reviewedAt}) =>
    ActivityDaySummary(day: d, reviewedAt: reviewedAt);

UnreviewedDay left(Date d, [Duration left = const Duration(hours: 6)]) =>
    (day: d, left: left);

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
      List<UnreviewedDay> going(int after, {int retentionDays = 30}) =>
          unreviewedDaysGoing(
            [left(day.addDays(1)), left(day)],
            today: day.addDays(after),
            retentionDays: retentionDays,
          );
      expect(going(26), isEmpty);
      expect(going(27), [left(day)]);
      expect(going(28), [left(day), left(day.addDays(1))]);
      expect(going(30), [left(day.addDays(1))], reason: 'the other is gone');
      expect(going(4, retentionDays: 7), [left(day)]);
    });

    test('a work day before today with half an hour left is to review', () {
      expect(
        workDaysToReview([
          left(day.addDays(2), const Duration(minutes: 30)),
          left(day),
          left(day.addDays(1), const Duration(minutes: 29)),
          left(day.addDays(3)),
        ], today: day.addDays(3)),
        [day, day.addDays(2)],
      );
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

    test('time away is there to review, the night after the work is not', () {
      ActivityRecord away(DateTime a, DateTime b) => ActivityRecord(
        appId: 'a',
        appName: 'A',
        start: a,
        end: b,
        gaps: [ActivityGap(start: a, end: b, kind: ActivityGapKind.away)],
      );
      ActivityRecord work(int from, int to) => ActivityRecord(
        appId: 'a',
        appName: 'A',
        start: at(from),
        end: at(to),
      );
      expect(
        timeToReview([work(9, 10), away(at(10), at(11)), work(11, 12)]),
        const Duration(hours: 3),
      );
      final night = away(at(12), at(23));
      expect(timeToReview([work(9, 12), night]), const Duration(hours: 3));
      // A review after the work still stands the next morning.
      expect(reviewStands(at(12), [work(9, 12), night]), isTrue);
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
