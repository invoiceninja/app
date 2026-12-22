import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/company_scoped_dao.dart';
import 'package:admin/data/db/open_failure.dart';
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

  /// Store [records], each cut at local midnight first. Their ids. A review
  /// they are from before, the clock set back since, never saw them: it goes.
  ///
  Future<List<int>> insertAll(Iterable<ActivityRecord> records) =>
      _quietly(() async {
        final ids = <int>[];
        for (final r in records) {
          for (final piece in splitAtMidnights(r)) {
            ids.add(await into(activityRecords).insert(_companion(piece)));
            await _doubtReviews(piece);
          }
        }
        return ids;
      });

  /// [run] in a transaction. A failure is told without its values: a database
  /// error quotes them, an app or a window title too, and can end in a log or
  /// a crash report.
  Future<T> _quietly<T>(Future<T> Function() run) async {
    try {
      return await transaction(run);
    } catch (e, st) {
      Error.throwWithStackTrace(
        StateError('writing the activity record failed: ${dbErrorText(e)}'),
        st,
      );
    }
  }

  /// Time stored from before a review since it was made, by company and day:
  /// the recorder hands over a few minutes at once.
  final Map<(String, String), Duration> _unseen = {};

  /// Takes back each review that [stored] and what came before it would let
  /// cover time it never saw.
  Future<void> _doubtReviews(ActivityRecord stored) async {
    final day = stored.day.toIso();
    final reviews = await (select(
      activityReviews,
    )..where((r) => r.day.equals(day))).get();
    for (final review in reviews) {
      final at = _instant(review.reviewedAt);
      if (!stored.start.isBefore(at)) continue;
      final key = (review.companyId, day);
      final unseen =
          (_unseen[key] ?? Duration.zero) +
          timeToReview([recordBefore(stored, at)]);
      if (unseen < kReviewReopensAfter) {
        _unseen[key] = unseen;
        continue;
      }
      _unseen.remove(key);
      await delete(activityReviews).delete(review);
    }
  }

  /// How often some of the record was deleted. Whoever keeps any of it in
  /// memory drops that when this moves, or a deleted title would still match
  /// new time.
  final ValueNotifier<int> deletions = ValueNotifier(0);

  Future<int> _deleting(Future<int> Function() run) async {
    final n = await _quietly(run);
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
  /// own review. Nothing where nothing is recorded: deleted meanwhile.
  ///
  /// [readTo] is up to when the user was shown the record: where it goes on
  /// well past that, the review is of no more than that.
  Future<void> markReviewed({
    required String companyId,
    required Date day,
    required DateTime at,
    DateTime? readTo,
  }) => transaction(() async {
    final rows = await recordsOn(day, companyId: companyId);
    if (rows.isEmpty) return;
    _unseen.remove((companyId, day.toIso()));
    final seen = readTo == null || reviewStands(readTo, rows) ? at : readTo;
    await into(activityReviews).insertOnConflictUpdate(
      ActivityReviewsCompanion.insert(
        companyId: companyId,
        day: day.toIso(),
        reviewedAt: seen.millisecondsSinceEpoch,
      ),
    );
  });

  /// Mark [day] reviewed at [at] for each of [others] too, companies with
  /// nothing waiting on it, while [companyId]'s own review of it stands. One
  /// that has reviewed it keeps its own.
  Future<void> markReviewedAlong({
    required String companyId,
    required Set<String> others,
    required Date day,
    required DateTime at,
    DateTime? readTo,
  }) => transaction(() async {
    if (await reviewedAt(companyId: companyId, day: day) == null) return;
    for (final other in others) {
      if (other == companyId) continue;
      if (await reviewedAt(companyId: other, day: day) != null) continue;
      await markReviewed(companyId: other, day: day, at: at, readTo: readTo);
    }
  });

  /// When [companyId] reviewed [day], null once that no longer stands
  /// ([reviewStands]).
  Future<DateTime?> reviewedAt({
    required String companyId,
    required Date day,
  }) async {
    final row =
        await (select(activityReviews)..where(
              (r) => r.companyId.equals(companyId) & r.day.equals(day.toIso()),
            ))
            .getSingleOrNull();
    if (row == null) return null;
    final at = _instant(row.reviewedAt);
    final rows = await recordsOn(day, companyId: companyId);
    return reviewStands(at, rows) ? at : null;
  }

  /// Take back every company's review of [day]: time given back on it is
  /// offered to each of them again.
  Future<void> takeBackReviews(Date day) =>
      (delete(activityReviews)..where((r) => r.day.equals(day.toIso()))).go();

  static DateTime _instant(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  /// The days anything is recorded on.
  Future<Set<Date>> recordedDays() async => {
    for (final day
        in await (selectOnly(activityRecords, distinct: true)
              ..addColumns([activityRecords.day]))
            .map((r) => r.read(activityRecords.day)!)
            .get())
      ?Date.tryParse(day),
  };

  /// What nobody has claimed of the days before [today] that no company has
  /// reviewed. Recording is the device's, so one company's review is enough
  /// here: that it is waited for by [prune] in each is another matter. [from]
  /// on only, where given.
  Future<Map<Date, List<ActivityRecord>>> unreviewedBefore(
    Date today, {
    Date? from,
  }) async {
    final reviewed = <String>{};
    final last = activityRecords.endedAt.max();
    final since = from?.toIso() ?? '';
    final ends = {
      for (final r
          in await (selectOnly(activityRecords)
                ..addColumns([activityRecords.day, last])
                ..where(activityRecords.day.isBiggerOrEqualValue(since))
                ..groupBy([activityRecords.day]))
              .get())
        r.read(activityRecords.day)!: r.read(last) ?? 0,
    };
    for (final r in await (select(
      activityReviews,
    )..where((r) => r.day.isBiggerOrEqualValue(since))).get()) {
      final day = Date.tryParse(r.day);
      if (day == null || reviewed.contains(r.day)) continue;
      // Only a day that went on after its review has to be read.
      if ((ends[r.day] ?? 0) <= r.reviewedAt ||
          await reviewedAt(companyId: r.companyId, day: day) != null) {
        reviewed.add(r.day);
      }
    }
    final rows =
        await (select(activityRecords)
              ..where(
                (r) =>
                    r.companyId.equals('') &
                    r.day.isSmallerThanValue(today.toIso()) &
                    r.day.isBiggerOrEqualValue(since) &
                    r.day.isNotIn(reviewed),
              )
              ..orderBy([(r) => OrderingTerm.asc(r.startedAt)]))
            .get();
    final out = <Date, List<ActivityRecord>>{};
    for (final row in rows) {
      if (Date.tryParse(row.day) case final day?) {
        out.putIfAbsent(day, () => []).add(_decode(row));
      }
    }
    return out;
  }

  /// Fires on every change to the reviews.
  Stream<void> reviewChanges() =>
      db.tableUpdates(TableUpdateQuery.onTable(activityReviews));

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
      final day = Date.tryParse(r.day);
      if (day == null) continue;
      final at = await reviewedAt(companyId: r.companyId, day: day);
      if (at != null) reviews.putIfAbsent(r.day, () => {})[r.companyId] = at;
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
        ActivityDaySummary(day: day, reviewedAt: reviewedAt),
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
