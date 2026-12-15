import 'package:drift/drift.dart';

/// The user guide's offline copy for the help panel (docs/in-app-help.md):
/// one row per guide app (`desktop` / `mobile`), the guide's
/// `/docs/api/v1/help/<app>/bundle.json` body as it came, with its ETag.
///
/// Not company data and not the user's: public, read-only text the guide can
/// send again, so it is a cache (`kTableRetention`). Stored here rather than
/// in a preference because it is large (about half a megabyte) and is device
/// data like the rest of the store.
@DataClassName('HelpBundleRow')
class HelpBundles extends Table {
  /// `desktop` or `mobile`.
  TextColumn get app => text()();

  /// The guide it came from (`IN_GUIDE_URL`), so a bundle from another base
  /// (the preview, a local copy) never answers for this one.
  TextColumn get guideBase => text().named('guide_base')();

  TextColumn get etag => text().nullable()();

  /// The bundle JSON, verbatim.
  TextColumn get body => text()();

  /// When the body was downloaded (ms since epoch, UTC).
  IntColumn get fetchedAt => integer().named('fetched_at')();

  /// When the guide was last asked whether it changed (ms since epoch) — the
  /// "at most daily" clock.
  IntColumn get checkedAt => integer().named('checked_at')();

  @override
  Set<Column> get primaryKey => {app};
}
