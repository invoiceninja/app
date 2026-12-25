import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';

/// The template gallery, read online from invoiceninja.org's public API.
///
/// Not a Drift-backed repository: the gallery is public, read-only data the
/// app never edits or syncs, so it is read straight from the API like
/// DocuNinja (CLAUDE.md § Strict rules, the Drift rule's exceptions;
/// docs/template-gallery.md).
///
/// **Nothing about the gallery shows until [available] is true** — the
/// gallery lives on the new invoiceninja.org, and until it is live the
/// address serves the old website, whose answer to `GET /categories` is not
/// the gallery's JSON. So the first entry point to draw calls
/// [ensureAvailable], and every surface renders nothing until it passes. At
/// the cutover the check starts passing with no app release.
///
/// While [previewEnabled] is on (the Debug Panel's switch), a public gallery
/// that isn't live is stood in for by the [preview] site. The public one is
/// always asked first, so the switch does nothing once it is live.
class GalleryRepository {
  GalleryRepository(
    this._live, {
    GalleryClient? preview,
    ValueListenable<bool>? previewEnabled,
    DateTime Function()? clock,
    this.retryAfterNetworkError = const Duration(minutes: 1),
    this.retryAfterRefusal = const Duration(minutes: 30),
    bool? isWeb,
  }) : _clock = clock ?? DateTime.now,
       isWeb = isWeb ?? kIsWeb,
       _preview = preview,
       _previewEnabled = previewEnabled,
       _client = _live {
    previewEnabled?.addListener(_onPreviewToggled);
  }

  /// Running in a browser, where a refusal reads as a network error.
  final bool isWeb;

  final GalleryClient _live;
  final GalleryClient? _preview;
  final ValueListenable<bool>? _previewEnabled;

  /// The gallery that answered: the public one, or its preview.
  GalleryClient _client;

  /// The website of the gallery being read.
  String get websiteUrl => _client.websiteUrl;

  /// Moves on when the switch changes which gallery is read, so an answer
  /// asked for before is not taken for the new one's.
  int _generation = 0;

  void _onPreviewToggled() {
    final on = _previewEnabled!.value;
    // The public gallery is live: the switch has nothing to add or take away.
    if (_available.value == true && identical(_client, _live)) return;
    _generation++;
    _client = _live;
    _inFlight = null;
    _retryAt = null;
    _lastFailureTransient = false;
    _seenLive = false;
    _categories = null;
    _items.clear();
    // Off asks nobody: a sign-out turns it off too. The next entry point drawn
    // asks the public gallery, as it always does.
    _available.value = on ? null : false;
    if (on) unawaited(ensureAvailable());
  }

  final DateTime Function() _clock;

  /// How soon a failed check may run again: soon after no answer at all (the
  /// device was offline), much later after an answer that wasn't the
  /// gallery's (the old website).
  final Duration retryAfterNetworkError;
  final Duration retryAfterRefusal;

  final ValueNotifier<bool?> _available = ValueNotifier<bool?>(null);
  Future<bool>? _inFlight;
  DateTime? _retryAt;
  List<GalleryCategory>? _categories;
  final Map<String, ({GalleryItem item, DateTime at})> _items = {};

  /// How long a fetched item is served again without asking: the gallery's
  /// own cache time, so a withdrawn item stops being offered.
  static const Duration itemFreshFor = Duration(minutes: 5);

  /// True once the gallery answered; false after a failed check; null before
  /// the first.
  ValueListenable<bool?> get available => _available;

  /// Checks the gallery once (single-flight) and answers whether it is live.
  /// A pass is kept for the session; a failure is retried only after its
  /// back-off, so drawing an entry point never hammers the website.
  Future<bool> ensureAvailable() {
    if (_available.value == true) return Future.value(true);
    final inFlight = _inFlight;
    if (inFlight != null) return inFlight;
    final retryAt = _retryAt;
    if (retryAt != null && _clock().isBefore(retryAt)) {
      return Future.value(false);
    }
    final generation = _generation;
    final probe = _probe(generation);
    _inFlight = probe;
    return probe.whenComplete(() {
      if (generation == _generation) _inFlight = null;
    });
  }

  /// A check asked for now would really run: never checked, or the last
  /// failure's back-off is over.
  bool get checkDue {
    if (_available.value == true) return false;
    final retryAt = _retryAt;
    return retryAt == null || !_clock().isBefore(retryAt);
  }

  bool _lastFailureTransient = false;

  /// The last failed check got no real answer (offline, rate-limited, a
  /// server error) rather than one that wasn't the gallery's.
  bool get lastFailureTransient => _lastFailureTransient;

  bool _seenLive = false;

  /// The gallery answered at some point this session. Until it has, nothing
  /// of it may show — not even an offline page — because before the new
  /// website launches there is no gallery to be offline from.
  bool get seenLive => _seenLive;

  /// The categories of a gallery that is live, else its failure.
  static Future<List<GalleryCategory>> _ask(GalleryClient client) async {
    final categories = await client.categories();
    // Every category is listed even with nothing in it, so a gallery not
    // filled yet is not live either.
    if (categories.every((c) => c.count == 0)) {
      throw const GalleryException(GalleryException.invalid);
    }
    return categories;
  }

  Future<bool> _probe(int generation) async {
    try {
      var client = _live;
      List<GalleryCategory> categories;
      try {
        categories = await _ask(client);
      } catch (_) {
        final preview = _preview;
        if (preview == null || !(_previewEnabled?.value ?? false)) rethrow;
        categories = await _ask(client = preview);
      }
      if (generation != _generation) return await ensureAvailable();
      _client = client;
      _categories = categories;
      _retryAt = null;
      _lastFailureTransient = false;
      _seenLive = true;
      _available.value = true;
      return true;
    } catch (e) {
      if (generation != _generation) return await ensureAvailable();
      // Anything but the gallery's own answer is a failed check — a parse
      // surprise included, so a back-off is always recorded.
      //
      // On the web a refusal can't be told from being offline: the old site
      // sends no CORS headers (and a redirect is a fetch error), so the
      // browser reports every answer from it as a failed fetch. There the
      // longer back-off applies to a network error too.
      final transient =
          e is GalleryException &&
          (e.code == GalleryException.network ||
              e.code == 'rate_limited' ||
              e.code == 'unavailable' ||
              (e.statusCode ?? 0) >= 500);
      _lastFailureTransient = transient;
      final short = transient && !(isWeb && e.code == GalleryException.network);
      _retryAt = _clock().add(
        short ? retryAfterNetworkError : retryAfterRefusal,
      );
      _available.value = false;
      return false;
    }
  }

  /// Checks again now, ignoring the back-off (a Retry the user pressed).
  Future<bool> recheck() {
    _retryAt = null;
    return ensureAvailable();
  }

  /// The browse categories, in display order. Served from the availability
  /// check when it already fetched them.
  Future<List<GalleryCategory>> categories({bool refresh = false}) async {
    final cached = _categories;
    if (cached != null && !refresh) return cached;
    final client = _client;
    final fresh = await client.categories();
    if (!identical(client, _client)) return fresh;
    _categories = fresh;
    if (fresh.isNotEmpty) {
      _seenLive = true;
      _available.value = true;
    }
    return fresh;
  }

  Future<GalleryPage> browse({
    String? category,
    String? query,
    GallerySort sort = GallerySort.popular,
    String? cursor,
    int limit = 24,
  }) => _client.browse(
    category: category,
    query: query,
    sort: sort,
    cursor: cursor,
    limit: limit,
  );

  /// One item with its content. Kept for [itemFreshFor] — a published version
  /// is immutable, but it can be withdrawn or replaced — and the detail screen
  /// re-reads it on Retry ([refresh]).
  Future<GalleryItem> item(String id, {bool refresh = false}) async {
    final key = id.toLowerCase();
    final cached = _items[key];
    if (cached != null &&
        !refresh &&
        _clock().difference(cached.at) < itemFreshFor) {
      return cached.item;
    }
    final client = _client;
    final item = await client.item(key);
    if (identical(client, _client)) _items[key] = (item: item, at: _clock());
    return item;
  }

  Future<GallerySet> set(String id) => _client.set(id.toLowerCase());

  Future<List<GallerySetSummary>> sets() => _client.sets();

  /// Shares a draft (`{kind, name, content}`) to the gallery: a private draft
  /// and the website link to finish it, or a `fails_rules` with what to fix.
  Future<GalleryDraftLink> createDraft(Map<String, Object?> body) =>
      _client.createDraft(body);

  @visibleForTesting
  void debugSetAvailable(bool? value) => _available.value = value;
}
