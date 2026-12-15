import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/help/help_answer.dart';
import 'package:admin/data/services/help/help_guide_client.dart';

/// What the help panel shows for a topic.
sealed class HelpLookup {
  const HelpLookup();
}

/// An answer, live or [fromBundle] (offline).
class HelpFound extends HelpLookup {
  const HelpFound(this.answer, {this.fromBundle = false});

  final HelpAnswer answer;
  final bool fromBundle;
}

/// Nothing in the guide answers the topic: the panel offers search.
class HelpNotFound extends HelpLookup {
  const HelpNotFound();
}

/// The guide can't be reached and there is no offline copy that answers.
class HelpUnavailable extends HelpLookup {
  const HelpUnavailable();
}

/// The offline copy of the guide, for answering a topic with no network.
/// `HelpBundleStore` (Drift) is the app's; a test passes its own.
abstract interface class HelpOfflineSource {
  /// The section that answers [topic] for [app], resolved as the guide does
  /// (an exact alias, the topic, then each parent), or null.
  Future<HelpAnswer?> answer(String app, String topic);

  /// Fetches the bundle when it is missing or a day old (or [force]), by
  /// ETag. Never throws.
  Future<void> refreshIfDue(String app, {bool force = false});

  /// At start-up: re-checks a stored copy when a day has passed; downloads
  /// nothing new. Never throws.
  Future<void> checkAtStartup(String app);

  /// True once a copy is stored ("Saved for offline").
  ValueListenable<bool> get ready;
}

/// The help panel's reads and its Yes / No.
///
/// **An online-first exception to "the UI reads Drift"** (CLAUDE.md § Strict
/// rules), like the template gallery: the guide is public, read-only and
/// never edited here. A topic is asked of the guide each time it opens
/// (`If-None-Match`, so an unchanged answer costs a 304); offline it is
/// answered from the bundle, which *is* kept in Drift (`help_bundles`).
class HelpRepository {
  HelpRepository(this._client, {HelpOfflineSource? offline})
    : _offline = offline;

  final HelpGuideClient _client;
  final HelpOfflineSource? _offline;

  /// The last answer per `<app>/<topic>`, with its ETag, for 304s.
  final Map<String, ({String? etag, HelpAnswer answer})> _cache = {};

  /// The section for [topic] in [app]: the guide's, else the offline copy's.
  Future<HelpLookup> answer(String app, String topic) async {
    final key = '$app/$topic';
    final cached = _cache[key];
    final fetch = await _client.topic(app, topic, etag: cached?.etag);
    switch (fetch) {
      case HelpFetched(:final value, :final etag):
        _cache[key] = (etag: etag, answer: value);
        return HelpFound(value);
      case HelpUnchanged():
        if (cached != null) return HelpFound(cached.answer);
        // A 304 with nothing behind it can't happen without an ETag sent;
        // ask again plainly.
        _cache.remove(key);
        return answer(app, topic);
      case HelpMissing():
        return const HelpNotFound();
      case HelpFailed():
        if (cached != null) return HelpFound(cached.answer);
        final offline = await _offline?.answer(app, topic);
        return offline == null
            ? const HelpUnavailable()
            : HelpFound(offline, fromBundle: true);
    }
  }

  /// The guide's search, or null when it can't be reached.
  Future<List<HelpSearchHit>?> search(String app, String query) async {
    final words = query.trim();
    if (words.isEmpty) return const [];
    final fetch = await _client.search(app, words);
    return switch (fetch) {
      HelpFetched(:final value) => value,
      HelpMissing() => const [],
      _ => null,
    };
  }

  /// Records a Yes / No for the section on [page] (`<path>#<section id>`).
  Future<bool> sendFeedback({
    required String app,
    required String page,
    required bool helpful,
  }) => _client.feedback(app: app, page: page, helpful: helpful);

  /// Keeps the offline copy current: on the panel's first open (downloading
  /// it the first time), then at most daily.
  Future<void> refreshBundle(String app, {bool force = false}) async {
    await _offline?.refreshIfDue(app, force: force);
  }

  /// From start-up: re-checks a stored copy, at most daily.
  Future<void> checkBundleAtStartup(String app) async {
    await _offline?.checkAtStartup(app);
  }

  /// True once the offline copy is stored; null with no offline store.
  ValueListenable<bool>? get offlineReady => _offline?.ready;
}
