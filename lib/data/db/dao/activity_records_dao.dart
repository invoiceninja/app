import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/company_scoped_dao.dart';
import 'package:admin/data/db/tables/activity_records_table.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';

part 'activity_records_dao.g.dart';

/// Automatic timesheets' activity record ([ActivityRecords],
/// docs/automatic-timesheets.md) and the reviews of its days
/// ([ActivityReviews]). The drafts read a day for one company: rows nobody
/// has claimed and rows that company claimed. Reviews are per company;
/// retention ([prune]) deletes across companies, each row by the review
/// that governs it. Deleting all of it is
/// `LocalDataDisposer.forgetRecordedActivity`'s alone
/// (`local_data_disposal_test`).
@DriftAccessor(tables: [ActivityRecords, ActivityReviews])
class ActivityRecordsDao extends DatabaseAccessor<AppDatabase>
    with _$ActivityRecordsDaoMixin, CompanyScopedDao {
  ActivityRecordsDao(super.db);

  /// Store [records], each cut at local midnight first. Their ids.
  Future<List<int>> insertAll(Iterable<ActivityRecord> records) =>
      transaction(() async {
        final ids = <int>[];
        for (final r in records) {
          for (final piece in splitAtMidnights(r)) {
            ids.add(await into(activityRecords).insert(_companion(piece)));
          }
        }
        return ids;
      });

  /// How often some of the record was deleted. Whoever keeps any of it in
  /// memory drops that when this moves, or a deleted title would still match
  /// new time.
  final ValueNotifier<int> deletions = ValueNotifier(0);

  Future<int> _deleting(Future<int> Function() run) async {
    final n = await transaction(run);
    if (n > 0) deletions.value++;
    return n;
  }

  /// Fires on every change to the record, for a screen that drafts from it.
  Stream<void> changes() =>
      db.tableUpdates(TableUpdateQuery.onTable(activityRecords));

  /// [day]'s rows that [companyId] may draft: unclaimed, or its own. Earliest
  /// first.
  Future<List<ActivityRecord>> recordsOn(
    Date day, {
    required String companyId,
  }) => _read((r) => r.day.equals(day.toIso()), companyId);

  /// Every retained row [companyId] may draft, for the history rule.
  Future<List<ActivityRecord>> retained({required String companyId}) =>
      _read((r) => const Constant(true), companyId);

  Future<List<ActivityRecord>> _read(
    Expression<bool> Function($ActivityRecordsTable r) where,
    String companyId,
  ) async {
    final rows =
        await (select(activityRecords)
              ..where(
                (r) =>
                    where(r) &
                    (r.companyId.equals('') | r.companyId.equals(companyId)),
              )
              ..orderBy([
                (r) => OrderingTerm.asc(r.startedAt),
                (r) => OrderingTerm.asc(r.id),
              ]))
            .get();
    return [for (final row in rows) _decode(row)];
  }

  /// Mark the rows [ids] as claimed by [companyId]'s approved draft. Only
  /// unclaimed rows are taken. The ids that were, for an Undo to [release].
  Future<List<int>> claim({
    required String companyId,
    required List<int> ids,
  }) => transaction(() async {
    if (ids.isEmpty) return const [];
    final free =
        await (select(activityRecords)
              ..where((r) => r.id.isIn(ids) & r.companyId.equals('')))
            .map((r) => r.id)
            .get();
    await (update(activityRecords)..where((r) => r.id.isIn(free))).write(
      ActivityRecordsCompanion(companyId: Value(companyId)),
    );
    return free;
  });

  /// Give back the rows [ids] that [companyId] claimed: its approval was
  /// undone.
  Future<int> release({required String companyId, required List<int> ids}) {
    if (ids.isEmpty) return Future.value(0);
    return (update(activityRecords)
          ..where((r) => r.id.isIn(ids) & r.companyId.equals(companyId)))
        .write(const ActivityRecordsCompanion(companyId: Value('')));
  }

  /// Mark [day] reviewed by [companyId] at [at]. Only that company's view
  /// of the day: another company's reminders, pause and retention go by its
  /// own review.
  Future<void> markReviewed({
    required String companyId,
    required Date day,
    required DateTime at,
  }) => into(activityReviews).insertOnConflictUpdate(
    ActivityReviewsCompanion.insert(
      companyId: companyId,
      day: day.toIso(),
      reviewedAt: at.millisecondsSinceEpoch,
    ),
  );

  /// One summary per day [companyId] has rows on (unclaimed or its own):
  /// their active wall time, each minute once however many rows overlap it,
  /// and the company's own review. What its reminders and pause go by.
  Future<List<ActivityDaySummary>> daySummaries({
    required String companyId,
  }) async {
    final byDay = <String, List<ActivityRecord>>{};
    for (final r in await retained(companyId: companyId)) {
      byDay.putIfAbsent(r.day.toIso(), () => []).add(r);
    }
    final reviews = {
      for (final r in await (select(
        activityReviews,
      )..where((r) => r.companyId.equals(companyId))).get())
        r.day: DateTime.fromMillisecondsSinceEpoch(r.reviewedAt, isUtc: true),
    };
    final days = byDay.keys.toList()..sort();
    return [
      for (final d in days)
        if (Date.tryParse(d) case final day?)
          ActivityDaySummary(
            day: day,
            active: activeWallTime(byDay[d]!),
            reviewedAt: reviews[d],
          ),
    ];
  }

  /// Delete what retention says is due on [today]. A company's claimed rows
  /// go by its own review of the day; unclaimed rows by
  /// [unclaimedReviewedAt] over [companyIds], the companies signed in on
  /// this device. A review left with no rows goes too. How many rows went.
  Future<int> prune({
    required Date today,
    required Set<String> companyIds,
    int retentionDays = kActivityRetentionDefault,
  }) => _deleting(() async {
    final groups = await (selectOnly(
      activityRecords,
      distinct: true,
    )..addColumns([activityRecords.day, activityRecords.companyId])).get();
    final reviews = <String, Map<String, DateTime>>{};
    for (final r in await select(activityReviews).get()) {
      reviews.putIfAbsent(r.day, () => {})[r.companyId] =
          DateTime.fromMillisecondsSinceEpoch(r.reviewedAt, isUtc: true);
    }
    var deleted = 0;
    for (final g in groups) {
      final iso = g.read(activityRecords.day)!;
      final company = g.read(activityRecords.companyId)!;
      final day = Date.tryParse(iso);
      if (day == null) continue;
      final onDay = reviews[iso] ?? const <String, DateTime>{};
      final reviewedAt = company.isEmpty
          ? unclaimedReviewedAt(onDay, companyIds)
          : onDay[company];
      final on = activityDeleteOn(
        ActivityDaySummary(
          day: day,
          active: Duration.zero,
          reviewedAt: reviewedAt,
        ),
        retentionDays: retentionDays,
      );
      if (on.compareTo(today) > 0) continue;
      deleted += await (delete(
        activityRecords,
      )..where((r) => r.day.equals(iso) & r.companyId.equals(company))).go();
    }
    await customStatement(
      'DELETE FROM activity_reviews WHERE day NOT IN '
      '(SELECT DISTINCT day FROM activity_records)',
    );
    return deleted;
  });

  /// The apps recorded so far, in every company, each once with its latest
  /// name, the most recently used first: what Never recorded's Add app
  /// offers.
  Future<List<({String id, String name})>> recordedApps() async {
    final rows =
        await (select(activityRecords)..orderBy([
              (r) => OrderingTerm.desc(r.startedAt),
              (r) => OrderingTerm.desc(r.id),
            ]))
            .get();
    final seen = <String>{};
    return [
      for (final r in rows)
        if (seen.add(r.appId.toLowerCase())) (id: r.appId, name: r.appName),
    ];
  }

  /// Delete everything recorded of the app [appId] (and the ids under it),
  /// in every company: the user excluded it. Only `LocalDataDisposer` calls
  /// this. How many rows went.
  Future<int> deleteAllOfApp(String appId) => _deleting(() async {
    final ids =
        await (selectOnly(activityRecords, distinct: true)
              ..addColumns([activityRecords.appId]))
            .map((r) => r.read(activityRecords.appId)!)
            .get();
    final matching = [
      for (final id in ids)
        if (isExcludedApp(id, [appId])) id,
    ];
    if (matching.isEmpty) return 0;
    return (delete(activityRecords)..where((r) => r.appId.isIn(matching))).go();
  });

  /// Delete everything recorded, reviews included. Only `LocalDataDisposer`
  /// calls this.
  Future<int> deleteAllActivity() => _deleting(() async {
    await delete(activityReviews).go();
    return delete(activityRecords).go();
  });

  static ActivityRecordsCompanion _companion(ActivityRecord r) =>
      ActivityRecordsCompanion.insert(
        device: Value(r.device),
        companyId: Value(r.companyId),
        day: r.day.toIso(),
        startedAt: r.start.millisecondsSinceEpoch,
        endedAt: r.end.millisecondsSinceEpoch,
        appId: r.appId,
        appName: r.appName,
        title: Value(r.title),
        eventJson: Value(
          r.event == null ? null : jsonEncode(r.event!.toJson()),
        ),
        gapsJson: Value(jsonEncode([for (final g in r.gaps) g.toJson()])),
      );

  static ActivityRecord _decode(ActivityLogRow row) {
    Object? json(String? raw) {
      if (raw == null || raw.isEmpty) return null;
      try {
        return jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }

    final gaps = json(row.gapsJson);
    return ActivityRecord(
      id: row.id,
      device: row.device,
      companyId: row.companyId,
      appId: row.appId,
      appName: row.appName,
      title: row.title,
      event: ActivityEvent.fromJson(json(row.eventJson)),
      start: DateTime.fromMillisecondsSinceEpoch(row.startedAt, isUtc: true),
      end: DateTime.fromMillisecondsSinceEpoch(row.endedAt, isUtc: true),
      gaps: [
        if (gaps is List)
          for (final g in gaps)
            if (ActivityGap.fromJson(g) case final gap?) gap,
      ],
      // The stored day, never recomputed (a time-zone change since).
      day: Date.tryParse(row.day),
    );
  }
}
