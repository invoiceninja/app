import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';

const day = Date(2026, 3, 17);

DateTime at(int h, [int m = 0, Date d = day]) =>
    DateTime(d.year, d.month, d.day, h, m).toUtc();

ActivityRecord rec(DateTime start, DateTime end, {String title = 'Doc'}) =>
    ActivityRecord(
      appId: 'com.figma.Desktop',
      appName: 'Figma',
      title: title,
      start: start,
      end: end,
      event: const ActivityEvent(
        key: 'device:e@1',
        title: 'Kickoff',
        attendeeDomains: ['acme.com'],
      ),
      gaps: [
        ActivityGap(
          start: start.add(const Duration(minutes: 10)),
          end: start.add(const Duration(minutes: 20)),
          kind: ActivityGapKind.away,
        ),
      ],
    );

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test(
    'a record round-trips, cut at midnight, with its meeting and gaps',
    () async {
      await db.activityRecordsDao.insertAll([
        rec(at(23), at(1, 0, day.addDays(1))),
      ]);
      final first = await db.activityRecordsDao.recordsOn(day, companyId: 'co');
      final second = await db.activityRecordsDao.recordsOn(
        day.addDays(1),
        companyId: 'co',
      );
      expect(first.single.end, at(0, 0, day.addDays(1)));
      expect(first.single.event!.attendeeDomains, ['acme.com']);
      expect(first.single.gaps.single.kind, ActivityGapKind.away);
      expect(first.single.active, const Duration(minutes: 50));
      expect(second.single.start, at(0, 0, day.addDays(1)));
    },
  );

  test("a company reads unclaimed rows and its own, never another's", () async {
    final ids = await db.activityRecordsDao.insertAll([
      rec(at(9), at(10)),
      rec(at(10), at(11)),
    ]);
    expect(
      await db.activityRecordsDao.claim(companyId: 'other', ids: [ids.first]),
      [ids.first],
    );
    expect(
      await db.activityRecordsDao.claim(companyId: 'co', ids: [ids.first]),
      isEmpty,
      reason: 'already claimed',
    );
    final co = await db.activityRecordsDao.recordsOn(day, companyId: 'co');
    expect(co.map((r) => r.id), [ids.last]);
    final other = await db.activityRecordsDao.recordsOn(
      day,
      companyId: 'other',
    );
    expect(other, hasLength(2));
    // An Undo gives a row back, and only by the company that has it.
    await db.activityRecordsDao.release(companyId: 'co', ids: [ids.first]);
    expect(
      await db.activityRecordsDao.recordsOn(day, companyId: 'co'),
      hasLength(1),
    );
    await db.activityRecordsDao.release(companyId: 'other', ids: [ids.first]);
    expect(
      await db.activityRecordsDao.recordsOn(day, companyId: 'co'),
      hasLength(2),
    );
  });

  test("a review is the company's own: another company's summaries, and "
      'the unclaimed rows, wait for its review', () async {
    final ids = await db.activityRecordsDao.insertAll([
      rec(at(9), at(10)),
      rec(at(11), at(12)),
      rec(at(9, 0, day.addDays(1)), at(9, 30, day.addDays(1))),
    ]);
    await db.activityRecordsDao.claim(companyId: 'a', ids: [ids.first]);
    await db.activityRecordsDao.markReviewed(
      companyId: 'a',
      day: day,
      at: at(18),
    );
    Future<DateTime?> reviewed(String company, Date on) =>
        db.activityRecordsDao.reviewedAt(companyId: company, day: on);
    expect(await reviewed('a', day), at(18));
    expect(await reviewed('a', day.addDays(1)), isNull);
    expect(await reviewed('b', day), isNull, reason: "a's review is not b's");

    // A week after a's review: a's claimed row goes; the unclaimed one waits
    // for b, signed in too.
    final dao = db.activityRecordsDao;
    expect(await dao.prune(today: day.addDays(7), companyIds: {'a', 'b'}), 1);
    expect(await dao.recordsOn(day, companyId: 'b'), hasLength(1));
    await dao.markReviewed(
      companyId: 'b',
      day: day,
      at: at(18, 0, day.addDays(1)),
    );
    expect(await dao.prune(today: day.addDays(7), companyIds: {'a', 'b'}), 0);
    expect(await dao.prune(today: day.addDays(8), companyIds: {'a', 'b'}), 1);
    expect(await dao.recordsOn(day, companyId: 'b'), isEmpty);
    // Unreviewed, the next day lasts its 30 days.
    expect(await dao.prune(today: day.addDays(30), companyIds: {'a', 'b'}), 0);
    expect(await dao.prune(today: day.addDays(31), companyIds: {'a', 'b'}), 1);
    expect(
      await db.select(db.activityReviews).get(),
      isEmpty,
      reason: 'a review with no rows left goes too',
    );
  });

  test('a review stands until a quarter of an hour is recorded after it, for '
      'the summaries and for what is deleted', () async {
    final dao = db.activityRecordsDao;
    await dao.markReviewed(companyId: 'co', day: day, at: at(12));
    expect(
      await db.select(db.activityReviews).get(),
      isEmpty,
      reason: 'nothing is recorded',
    );
    ActivityRecord plain(DateTime a, DateTime b) =>
        ActivityRecord(appId: 'a', appName: 'A', start: a, end: b);
    await dao.insertAll([plain(at(9), at(12))]);
    await dao.markReviewed(companyId: 'co', day: day, at: at(12));
    // Reaching over the review: only what is after it counts.
    await dao.insertAll([plain(at(11, 50), at(12, 14))]);
    expect(await dao.reviewedAt(companyId: 'co', day: day), at(12));
    await dao.insertAll([plain(at(13), at(13, 1))]);
    expect(await dao.reviewedAt(companyId: 'co', day: day), isNull);
    expect(await dao.prune(today: day.addDays(7), companyIds: {'co'}), 0);
    await dao.markReviewed(companyId: 'co', day: day, at: at(14));
    expect(await dao.prune(today: day.addDays(7), companyIds: {'co'}), 3);
  });

  test('time away after a review reopens the day once work follows it, the '
      'night does not', () async {
    final dao = db.activityRecordsDao;
    ActivityRecord away(DateTime a, DateTime b) => ActivityRecord(
      appId: 'a',
      appName: 'A',
      start: a,
      end: b,
      gaps: [ActivityGap(start: a, end: b, kind: ActivityGapKind.away)],
    );
    await dao.insertAll([rec(at(9), at(12))]);
    await dao.markReviewed(companyId: 'co', day: day, at: at(12));
    await dao.insertAll([away(at(12), at(17))]);
    expect(await dao.reviewedAt(companyId: 'co', day: day), at(12));
    await dao.insertAll([
      ActivityRecord(appId: 'a', appName: 'A', start: at(17), end: at(17, 5)),
    ]);
    expect(await dao.reviewedAt(companyId: 'co', day: day), isNull);
  });

  test('nor does the night after a few minutes more', () async {
    final dao = db.activityRecordsDao;
    await dao.insertAll([rec(at(9), at(12))]);
    await dao.markReviewed(companyId: 'co', day: day, at: at(12));
    await dao.insertAll([
      ActivityRecord(
        appId: 'a',
        appName: 'A',
        start: at(18),
        end: at(23),
        gaps: [
          ActivityGap(
            start: at(18, 5),
            end: at(23),
            kind: ActivityGapKind.away,
          ),
        ],
      ),
    ]);
    expect(await dao.reviewedAt(companyId: 'co', day: day), at(12));
  });

  test('a review is of no more than was read, and one that would cover what '
      'is stored later goes', () async {
    final dao = db.activityRecordsDao;
    final next = day.addDays(1);
    await dao.insertAll([rec(at(9), at(10)), rec(at(20), at(21))]);
    // Shown up to ten only.
    await dao.markReviewed(
      companyId: 'co',
      day: day,
      at: at(8, 0, next),
      readTo: at(10),
    );
    expect(await dao.reviewedAt(companyId: 'co', day: day), isNull);
    await dao.markReviewed(
      companyId: 'co',
      day: day,
      at: at(8, 0, next),
      readTo: at(21),
    );
    // The rest of a span handed over late, then an hour nobody saw.
    await dao.insertAll([
      ActivityRecord(appId: 'a', appName: 'A', start: at(21), end: at(21, 10)),
    ]);
    expect(await dao.reviewedAt(companyId: 'co', day: day), at(8, 0, next));
    // As the recorder hands it over.
    for (var m = 0; m < 60; m += 10) {
      await dao.insertAll([
        ActivityRecord(
          appId: 'a',
          appName: 'A',
          start: at(22, m),
          end: at(22, m).add(const Duration(minutes: 10)),
        ),
      ]);
    }
    expect(await dao.reviewedAt(companyId: 'co', day: day), isNull);
  });

  test('a review counts for the others named with it, only while it stands, '
      'and is taken back for all', () async {
    final dao = db.activityRecordsDao;
    await dao.insertAll([rec(at(9), at(10))]);
    Future<void> along() => dao.markReviewedAlong(
      companyId: 'a',
      others: {'a', 'b', 'c'},
      day: day,
      at: at(16),
    );
    await along();
    expect(await db.select(db.activityReviews).get(), isEmpty);
    await dao.markReviewed(companyId: 'b', day: day, at: at(11));
    await dao.markReviewed(companyId: 'a', day: day, at: at(15));
    await along();
    Future<List<DateTime?>> all() async => [
      for (final c in ['a', 'b', 'c'])
        await dao.reviewedAt(companyId: c, day: day),
    ];
    expect(await all(), [at(15), at(11), at(16)]);
    await dao.takeBackReviews(day);
    expect(await all(), [null, null, null]);

    // b approved an afternoon a never saw: there is nothing in it to review.
    final ids = await dao.insertAll([rec(at(14), at(17))]);
    await dao.claim(companyId: 'b', ids: ids);
    await dao.markReviewed(companyId: 'a', day: day, at: at(10));
    await dao.markReviewedAlong(
      companyId: 'a',
      others: {'b'},
      day: day,
      at: at(10),
      readTo: at(10),
    );
    expect(await all(), [at(10), at(10), null]);
  });

  test('what is unreviewed: unclaimed, before today, in no company', () async {
    final dao = db.activityRecordsDao;
    final next = day.addDays(1);
    final ids = await dao.insertAll([
      rec(at(9), at(10)),
      rec(at(11), at(12)),
      rec(at(9, 0, next), at(10, 0, next)),
      rec(at(9, 0, next.addDays(1)), at(10, 0, next.addDays(1))),
    ]);
    await dao.claim(companyId: 'a', ids: [ids.first]);
    Future<Map<Date, int>> unreviewed() async => {
      for (final MapEntry(:key, :value) in (await dao.unreviewedBefore(
        next.addDays(1),
      )).entries)
        key: value.length,
    };
    expect(await unreviewed(), {day: 1, next: 1});
    // One company's is enough, while it stands.
    await dao.markReviewed(companyId: 'b', day: next, at: at(18, 0, next));
    expect(await unreviewed(), {day: 1});
    expect(await dao.recordedDays(), {day, next, next.addDays(1)});
    await dao.insertAll([rec(at(19, 0, next), at(20, 0, next))]);
    expect(await unreviewed(), {day: 1, next: 2});
  });

  test('a row stays on the day it was stored on, whatever the time zone '
      'says now', () async {
    // Written at 00:30 in UTC+1 on the 17th: 23:30 UTC on the 16th.
    final start = DateTime.utc(2026, 3, 16, 23, 30);
    await db.customStatement(
      'INSERT INTO activity_records (day, started_at, ended_at, app_id, '
      "app_name) VALUES ('2026-03-17', ?, ?, 'a', 'A')",
      [
        start.millisecondsSinceEpoch,
        start.add(const Duration(minutes: 20)).millisecondsSinceEpoch,
      ],
    );
    final rows = await db.activityRecordsDao.recordsOn(day, companyId: 'co');
    expect(rows.single.day, day);
    expect(
      await db.activityRecordsDao.recordsOn(day.addDays(-1), companyId: 'co'),
      isEmpty,
    );
  });

  test('Delete everything recorded goes through the disposer and takes every '
      'row, claimed or not', () async {
    final ids = await db.activityRecordsDao.insertAll([
      rec(at(9), at(10)),
      rec(at(10), at(11)),
    ]);
    await db.activityRecordsDao.claim(companyId: 'co', ids: [ids.first]);
    await db.activityRecordsDao.markReviewed(
      companyId: 'co',
      day: day,
      at: at(18),
    );
    final prefs = DevicePrefsStore(db);
    await prefs.load();
    final learning = DevicePref<String>(
      prefs,
      DevicePrefKeys.autoTimesheetsLearning,
      fallback: '',
    );
    await learning.set(
      const TimesheetLearningStore()
          .withCompany(
            'co',
            const TimesheetLearning(
              rules: [TimesheetRule(id: 'r', appId: 'm', notWork: true)],
            ).learn(
              appId: 'a',
              titleKey: 'secret client plan.key',
              destination: const ExistingTaskDestination('t'),
              at: at(9),
            ),
          )
          .encode(),
    );
    expect(
      await LocalDataDisposer(db).forgetRecordedActivity(learning: learning),
      2,
    );
    expect(await db.activityRecordsDao.recordedDays(), isEmpty);
    expect(await db.select(db.activityReviews).get(), isEmpty);
    final left = TimesheetLearningStore.decode(learning.value).of('co');
    expect(left.learned, isEmpty, reason: 'title keys from the record');
    expect(left.rules.single.id, 'r', reason: 'the user wrote those');
  });

  test('Delete everything recorded takes what was learned for a user who '
      'signed out on this computer too, and keeps their rules', () async {
    TimesheetLearningStore learned({required bool rule}) =>
        const TimesheetLearningStore().withCompany(
          'co',
          TimesheetLearning(
            rules: [
              if (rule) const TimesheetRule(id: 'r', appId: 'm', notWork: true),
            ],
          ).learn(
            appId: 'a',
            titleKey: 'secret client plan.key',
            destination: const ExistingTaskDestination('t'),
            at: at(9),
          ),
        );
    final prefs = DevicePrefsStore(db);
    await prefs.load();
    final disposer = LocalDataDisposer(db, prefs: prefs);
    for (final (id, rule) in [('ana', true), ('ben', false)]) {
      await prefs.write(
        DevicePrefKeys.autoTimesheetsLearning,
        learned(rule: rule).encode(),
      );
      await disposer.wipeAll(DisposalReason.sessionEnded, keepPrefsFor: id);
    }
    expect(
      prefs.read(DevicePrefKeys.accountPrefsKept),
      contains('secret client plan.key'),
    );

    await disposer.forgetRecordedActivity();

    expect(
      prefs.read(DevicePrefKeys.accountPrefsKept),
      isNot(contains('secret client plan.key')),
    );
    await disposer.restorePrefsFor('ana');
    final back = TimesheetLearningStore.decode(
      prefs.read(DevicePrefKeys.autoTimesheetsLearning),
    ).of('co');
    expect(back.rules.single.id, 'r');
    expect(back.learned, isEmpty);
  });

  test('a sign-out wipe takes the record with it', () async {
    await db.activityRecordsDao.insertAll([rec(at(9), at(10))]);
    await LocalDataDisposer(db).wipeAll(DisposalReason.sessionEnded);
    expect(await db.activityRecordsDao.recordedDays(), isEmpty);
  });
}
