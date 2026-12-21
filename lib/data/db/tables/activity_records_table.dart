import 'package:drift/drift.dart';

/// Automatic timesheets' activity record (docs/automatic-timesheets.md): what
/// the desktop app noted the user working in — the app in front, its window
/// title when titles are recorded, the meeting it overlapped, the idle and
/// away inside it — one row per stretch, never across local midnight.
///
/// It never leaves the device. A cache (`kTableRetention`): nothing in it is
/// unsynced work, a repair may drop it, and a reset does not carry it, which
/// only deletes sooner what the retention rules would delete anyway. Its
/// retention is its own: 30 days, or a week after the day is reviewed
/// (`activityDeleteOn`). Encrypted with the rest of the store on native;
/// the recorder runs on desktops only. Added in schema v27.
@DataClassName('ActivityLogRow')
class ActivityRecords extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The recorder that wrote it (`ActivityRecord.device`).
  TextColumn get device => text().withDefault(const Constant(''))();

  /// The company whose approved draft claimed the row; `''` until then, when
  /// every company is offered it.
  TextColumn get companyId =>
      text().named('company_id').withDefault(const Constant(''))();

  /// The local day of [startedAt] (`yyyy-MM-dd`) where and when it was
  /// recorded: what the drafts, review and retention go by. Never
  /// recomputed, so a time-zone change moves no row to another day.
  TextColumn get day => text()();

  /// The stretch, ms since the epoch (UTC).
  IntColumn get startedAt => integer().named('started_at')();
  IntColumn get endedAt => integer().named('ended_at')();

  /// Bundle id (Mac) or process name; `''` when nothing was in front.
  TextColumn get appId => text().named('app_id')();
  TextColumn get appName => text().named('app_name')();
  TextColumn get title => text().nullable()();

  /// `ActivityEvent.toJson`: the meeting's key, title and attendee domains.
  TextColumn get eventJson => text().named('event_json').nullable()();

  /// `ActivityGap.toJson` list: idle and away inside the stretch.
  TextColumn get gapsJson =>
      text().named('gaps_json').withDefault(const Constant('[]'))();
}

/// Which company reviewed which recorded day, and when
/// (docs/automatic-timesheets.md § A review is per company, and an unclaimed
/// row is reviewed once every company has reviewed its day). A cache like
/// the record it describes. Added in schema v27.
@DataClassName('ActivityReviewRow')
class ActivityReviews extends Table {
  TextColumn get companyId => text().named('company_id')();

  /// `yyyy-MM-dd`, as [ActivityRecords.day].
  TextColumn get day => text()();

  /// ms since the epoch (UTC).
  IntColumn get reviewedAt => integer().named('reviewed_at')();

  @override
  Set<Column<Object>> get primaryKey => {companyId, day};
}
