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
    final a = await db.activityRecordsDao.daySummaries(companyId: 'a');
    expect(a.map((d) => (d.day, d.active.inMinutes, d.reviewed)), [
      (day, 100, true),
      (day.addDays(1), 20, false),
    ]);
    final b = await db.activityRecordsDao.daySummaries(companyId: 'b');
    expect(b.map((d) => (d.day, d.active.inMinutes, d.reviewed)), [
      (day, 50, false),
      (day.addDays(1), 20, false),
    ], reason: "a's claimed row is not b's; a's review is not b's");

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

  test('overlapping rows count their wall time once', () async {
    await db.activityRecordsDao.insertAll([
      rec(at(9), at(10)),
      rec(at(9, 30), at(10, 30)),
    ]);
    final days = await db.activityRecordsDao.daySummaries(companyId: 'co');
    // 9:00-10:30 less the away 9:10-9:20 (the 9:40-9:50 one is covered by
    // the first row's work).
    expect(days.single.active, const Duration(minutes: 80));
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
    expect(await db.activityRecordsDao.daySummaries(companyId: 'co'), isEmpty);
    expect(await db.select(db.activityReviews).get(), isEmpty);
    final left = TimesheetLearningStore.decode(learning.value).of('co');
    expect(left.learned, isEmpty, reason: 'title keys from the record');
    expect(left.rules.single.id, 'r', reason: 'the user wrote those');
  });

  test('a sign-out wipe takes the record with it', () async {
    await db.activityRecordsDao.insertAll([rec(at(9), at(10))]);
    await LocalDataDisposer(db).wipeAll(DisposalReason.sessionEnded);
    expect(await db.activityRecordsDao.daySummaries(companyId: 'co'), isEmpty);
  });
}
