import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:admin/data/db/dao/help_bundles_dao.dart';
import 'package:admin/data/models/help/help_answer.dart';
import 'package:admin/data/repositories/help_repository.dart';
import 'package:admin/data/services/help/help_guide_client.dart';
import 'package:admin/domain/help/help_topics.dart';

/// The user guide's offline copy, kept in Drift (`help_bundles`) and answered
/// the way the guide answers (docs/in-app-help.md):
///
/// * it is downloaded on the help panel's first open, and afterwards checked
///   by ETag at most once a day (on the panel's open and at start-up), so an
///   unchanged guide costs a 304;
/// * offline, a topic is answered by an exact alias, then the topic itself,
///   then each parent (`a.b.c` → `a.b` → `a`) — the guide's pattern claims
///   and `*` aliases are skipped, since the broader topic answers well enough;
/// * a copy from another guide base (the preview, a local guide) never
///   answers for this one.
class HelpBundleStore implements HelpOfflineSource {
  HelpBundleStore({
    required HelpBundlesDao dao,
    required HelpGuideClient client,
    required String? Function() baseUrl,
    DateTime Function()? clock,
    this.checkEvery = const Duration(days: 1),
  }) : _dao = dao,
       _client = client,
       _baseUrl = baseUrl,
       _clock = clock ?? DateTime.now;

  final HelpBundlesDao _dao;
  final HelpGuideClient _client;
  final String? Function() _baseUrl;
  final DateTime Function() _clock;

  /// How often the guide is asked whether the copy changed.
  final Duration checkEvery;

  final ValueNotifier<bool> _ready = ValueNotifier(false);

  /// True once a copy for this guide is stored (the panel's "Saved for
  /// offline").
  @override
  ValueListenable<bool> get ready => _ready;

  /// The parsed copy, by app, with the ETag it was parsed from.
  final Map<String, ({String? etag, _Bundle bundle})> _parsed = {};

  final Map<String, Future<void>> _inFlight = {};

  /// At start-up: re-checks a copy already stored, when a day has passed.
  /// Downloads nothing the user hasn't asked for (the first copy comes with
  /// the panel's first open).
  @override
  Future<void> checkAtStartup(String app) async {
    final base = _baseUrl();
    if (base == null) return;
    final meta = await _dao.meta(app);
    if (meta == null || meta.guideBase != base) return;
    _ready.value = true;
    await refreshIfDue(app);
  }

  @override
  Future<void> refreshIfDue(String app, {bool force = false}) {
    final running = _inFlight[app];
    if (running != null) return running;
    final run = _refresh(app, force: force).whenComplete(() {
      // A block body: `remove` returns this very future, and a future that a
      // `whenComplete` callback returns is awaited — on itself, forever.
      _inFlight.remove(app);
    });
    _inFlight[app] = run;
    return run;
  }

  Future<void> _refresh(String app, {required bool force}) async {
    final base = _baseUrl();
    if (base == null) return;
    try {
      final meta = await _dao.meta(app);
      final ours = meta != null && meta.guideBase == base;
      if (ours) _ready.value = true;
      final now = _clock().millisecondsSinceEpoch;
      if (ours && !force && now - meta.checkedAt < checkEvery.inMilliseconds) {
        return;
      }
      final fetch = await _client.bundle(app, etag: ours ? meta.etag : null);
      switch (fetch) {
        case HelpFetched(:final value, :final etag):
          await _dao.write(
            app: app,
            guideBase: base,
            etag: etag,
            body: value,
            at: now,
          );
          _parsed.remove(app);
          _ready.value = true;
        case HelpUnchanged():
          if (ours) await _dao.markChecked(app, now);
        case HelpMissing() || HelpFailed():
          // Asked again next time: a failed check is not a check.
          break;
      }
    } catch (_) {
      // The offline copy is a convenience; never a reason to fail.
    }
  }

  @override
  Future<HelpAnswer?> answer(String app, String topic) async {
    final bundle = await _load(app);
    if (bundle == null) return null;
    String? candidate = topic;
    while (candidate != null) {
      final target = bundle.aliases[candidate] ?? candidate;
      final key = bundle.topics[target];
      final section = key == null ? null : bundle.sections[key];
      if (section != null) {
        try {
          return HelpAnswer.fromBundleSection(
            section,
            topic: topic,
            resolved: target,
            app: app,
          );
        } on FormatException {
          return null;
        }
      }
      candidate = helpTopicParent(candidate);
    }
    return null;
  }

  Future<_Bundle?> _load(String app) async {
    final base = _baseUrl();
    if (base == null) return null;
    final row = await _dao.read(app);
    if (row == null || row.guideBase != base) return null;
    final cached = _parsed[app];
    if (cached != null && cached.etag == row.etag) return cached.bundle;
    try {
      final json = jsonDecode(row.body);
      if (json is! Map) return null;
      final bundle = _Bundle.fromJson(json.cast<String, Object?>());
      _parsed[app] = (etag: row.etag, bundle: bundle);
      return bundle;
    } on FormatException {
      return null;
    }
  }
}

class _Bundle {
  _Bundle(this.topics, this.aliases, this.sections);

  factory _Bundle.fromJson(Map<String, Object?> json) {
    Map<String, String> strings(Object? raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (e.value is String && !'${e.key}'.contains('*'))
            '${e.key}': e.value as String,
    };
    final sections = json['sections'];
    return _Bundle(strings(json['topics']), strings(json['aliases']), {
      if (sections is Map)
        for (final e in sections.entries)
          if (e.value is Map)
            '${e.key}': (e.value as Map).cast<String, Object?>(),
    });
  }

  /// topic → `path#anchor`.
  final Map<String, String> topics;

  /// alias → topic.
  final Map<String, String> aliases;

  /// `path#anchor` → the section.
  final Map<String, Map<String, Object?>> sections;
}
