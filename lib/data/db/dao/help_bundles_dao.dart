import 'package:drift/drift.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/tables/help_bundles_table.dart';

part 'help_bundles_dao.g.dart';

/// The guide's offline copy, one row per guide app. Not company-scoped: the
/// guide is the same for every company and account on the device.
@DriftAccessor(tables: [HelpBundles])
class HelpBundlesDao extends DatabaseAccessor<AppDatabase>
    with _$HelpBundlesDaoMixin {
  HelpBundlesDao(super.db);

  /// [app]'s row without its body: enough to decide whether to check.
  Future<({String guideBase, String? etag, int checkedAt})?> meta(
    String app,
  ) async {
    final row =
        await (selectOnly(helpBundles)
              ..addColumns([
                helpBundles.guideBase,
                helpBundles.etag,
                helpBundles.checkedAt,
              ])
              ..where(helpBundles.app.equals(app))
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return null;
    return (
      guideBase: row.read(helpBundles.guideBase)!,
      etag: row.read(helpBundles.etag),
      checkedAt: row.read(helpBundles.checkedAt)!,
    );
  }

  Future<HelpBundleRow?> read(String app) =>
      (select(helpBundles)
            ..where((b) => b.app.equals(app))
            ..limit(1))
          .getSingleOrNull();

  Future<void> write({
    required String app,
    required String guideBase,
    required String? etag,
    required String body,
    required int at,
  }) => into(helpBundles).insertOnConflictUpdate(
    HelpBundlesCompanion.insert(
      app: app,
      guideBase: guideBase,
      etag: Value(etag),
      body: body,
      fetchedAt: at,
      checkedAt: at,
    ),
  );

  /// The guide said the stored copy is current (304).
  Future<void> markChecked(String app, int at) =>
      (update(helpBundles)..where((b) => b.app.equals(app))).write(
        HelpBundlesCompanion(checkedAt: Value(at)),
      );
}
