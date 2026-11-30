/// Runs [restore] for every id in [ids] — a bulk archive's or delete's Undo —
/// carrying on past one that throws, and returns how many failed, for the
/// toast that says so (`EntityListScreenScaffold._onBulk`). Undo is the only
/// guard on an archive, so a restore that fails must be told, never swallowed.
Future<int> restoreAll(
  Iterable<String> ids,
  Future<void> Function(String id) restore,
) async {
  var failed = 0;
  for (final id in ids) {
    try {
      await restore(id);
    } catch (_) {
      failed++;
    }
  }
  return failed;
}
