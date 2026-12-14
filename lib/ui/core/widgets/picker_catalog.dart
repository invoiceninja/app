import 'package:flutter/foundation.dart';

/// Fills in the rest of a picker's catalogue in the background, once per
/// session per [key] (an entity type and its company).
///
/// Lists load a page at a time, so a picker reading the device's store sees
/// only what has been browsed: on an account that never opened the whole
/// Vendors list, a vendor picker offered A to part way through B (forum,
/// 2026-12-14). When a picker is first focused, its host calls [loadAll]
/// with a page loader; pages land in the store, and the picker's watch
/// stream shows them as they arrive.
///
/// Capped at [maxPages] (1,000 rows at 50 a page): past that, a typed query
/// searches the server (`EntityPickerField.searchRemote`). A failure
/// (offline, refused) leaves the key unfinished, so the next focus tries
/// again; a pass already running is joined, never repeated.
abstract final class PickerCatalog {
  static const int maxPages = 20;

  static final Set<Object> _done = {};
  static final Map<Object, Future<void>> _running = {};

  /// Loads page 1, 2, … while [loadPage] says more remain, up to [maxPages].
  static Future<void> loadAll(
    Object key,
    Future<bool> Function(int page) loadPage,
  ) {
    if (_done.contains(key)) return Future<void>.value();
    return _running[key] ??= () async {
      try {
        for (var page = 1; page <= maxPages; page++) {
          if (!await loadPage(page)) break;
        }
        _done.add(key);
      } catch (_) {
        // Offline or refused: the next focus tries again.
      } finally {
        // The pass that ran is over; the map only joins a running one.
        final _ = _running.remove(key);
      }
    }();
  }

  /// Whether [key]'s catalogue has been filled in this session.
  @visibleForTesting
  static bool isDone(Object key) => _done.contains(key);

  @visibleForTesting
  static void reset() {
    _done.clear();
    _running.clear();
  }
}
