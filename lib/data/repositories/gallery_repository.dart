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
class GalleryRepository {
  GalleryRepository(
    this._client, {
    DateTime Function()? clock,
    this.retryAfterNetworkError = const Duration(minutes: 1),
    this.retryAfterRefusal = const Duration(minutes: 30),
    bool? isWeb,
  }) : _clock = clock ?? DateTime.now,
       isWeb = isWeb ?? kIsWeb;

  /// Running in a browser, where a refusal reads as a network error.
  final bool isWeb;

  final GalleryClient _client;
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
    final probe = _probe();
    _inFlight = probe;
    return probe.whenComplete(() => _inFlight = null);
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

  Future<bool> _probe() async {
    try {
      final categories = await _client.categories();
      // Every category is listed even with nothing in it, so a gallery not
      // filled yet is not live either.
      if (categories.every((c) => c.count == 0)) {
        throw const GalleryException(GalleryException.invalid);
      }
      _categories = categories;
      _retryAt = null;
      _lastFailureTransient = false;
      _seenLive = true;
      _available.value = true;
      return true;
    } catch (e) {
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
    final fresh = await _client.categories();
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
    final item = await _client.item(key);
    _items[key] = (item: item, at: _clock());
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
