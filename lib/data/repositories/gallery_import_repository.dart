import 'dart:async';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/gallery/gallery_add.dart';

/// Adding gallery items through the user's Invoice Ninja server (PLAN 5a):
/// the server fetches the item from the gallery itself, checks it again,
/// creates the copy and sets "Use it for" at the chosen level, and keeps a
/// backup for Undo. The app never writes a gallery item into a design on its
/// own.
///
/// The server's endpoints are PR A. [ServerGalleryImportRepository] only
/// detects whether a server has them; [FakeGalleryImportRepository] stands in
/// for them, in tests and behind `IN_GALLERY_FAKE_IMPORT`
/// (docs/template-gallery.md).
abstract interface class GalleryImportRepository {
  /// Whether this server has the gallery endpoints: true, false (Add shows
  /// the by-hand steps), or null when it couldn't tell (offline, a server
  /// error) — which is no reason to say the server can't.
  Future<bool?> isSupported();

  /// What the dialog needs for [ids] at [level]: plan, version, already
  /// added, current values, overrides below.
  Future<Map<String, GalleryAddInfo>> info(
    List<String> ids,
    GalleryLevel level,
  );

  /// The item rendered by this server, with sample data.
  Future<GalleryAddPreview> preview(GalleryItem item);

  Future<List<GalleryAddItemResult>> add(GalleryAddRequest request);

  /// Archives the copy and restores what it replaced — until the copy is
  /// first used.
  Future<void> undo(String importId);
}

/// Thrown by a repository call that failed as a whole (offline, refused).
/// [code] words it: `network`, `forbidden`, `unsupported`, `failed`.
class GalleryImportException implements Exception {
  const GalleryImportException(this.code);

  final String code;

  @override
  String toString() => 'GalleryImportException($code)';
}

/// The user's server. Until PR A ships it answers [isSupported] only, by
/// asking for the endpoint: a server without it 404s (or redirects to its
/// web client), one with it answers — or refuses a non-admin, which still
/// proves the endpoint exists.
class ServerGalleryImportRepository implements GalleryImportRepository {
  ServerGalleryImportRepository(ApiClient api)
    : _get = ((path, query) => api.getOneWithQuery(path, query: query));

  /// For tests: [get] stands in for `ApiClient.getOneWithQuery`.
  ServerGalleryImportRepository.withGet(this._get);

  final Future<dynamic> Function(String path, Map<String, String> query) _get;
  bool? _supported;

  /// Whether this app can talk to the server's gallery endpoints. False
  /// until [info], [preview], [add] and [undo] are wired to PR A: a build
  /// that only knew the endpoints exist would open the confirm dialog on a
  /// server that has them and fail every call, with no way to the by-hand
  /// steps. Flip it in the same change that implements them.
  static const bool talksToGalleryEndpoints = false;

  @override
  Future<bool?> isSupported() async =>
      talksToGalleryEndpoints ? probe() : false;

  /// Asks the server whether it has the gallery endpoints, and keeps the
  /// answer (true, false, or null when it couldn't tell).
  Future<bool?> probe() async {
    final known = _supported;
    if (known != null) return known;
    try {
      await _get('/api/v1/gallery/items', const {'ids': ''});
      return _supported = true;
    } on PermissionDeniedException {
      // Refused to a non-admin: the endpoint exists.
      return _supported = true;
    } on PlanRequiredException {
      // Refused for the plan: the endpoint exists, and the dialog says so.
      return _supported = true;
    } on ValidationException {
      // It checked the (empty) request: the endpoint exists.
      return _supported = true;
    } on NotFoundException {
      return _supported = false;
    } on ServerException catch (e) {
      final status = e.statusCode;
      // Redirected (to the web client) or not found: no such API route.
      if ((status >= 300 && status < 400) || status == 404 || status == 405) {
        return _supported = false;
      }
      // Any other refusal is the route answering.
      if (status >= 400 && status < 500) return _supported = true;
      // A 5xx is a bad moment, not an answer: asked again next time.
      return null;
    } on FormatException {
      // An HTML page where JSON belongs: a web client answered.
      return _supported = false;
    } on ApiException {
      // Offline, rate-limited, a password or sign-in prompt: no answer.
      return null;
    }
  }

  // The rest arrives with the endpoints; nothing calls these while
  // [isSupported] is false.
  @override
  Future<Map<String, GalleryAddInfo>> info(
    List<String> ids,
    GalleryLevel level,
  ) => throw const GalleryImportException('unsupported');

  @override
  Future<GalleryAddPreview> preview(GalleryItem item) =>
      throw const GalleryImportException('unsupported');

  @override
  Future<List<GalleryAddItemResult>> add(GalleryAddRequest request) =>
      throw const GalleryImportException('unsupported');

  @override
  Future<void> undo(String importId) =>
      throw const GalleryImportException('unsupported');
}

/// An in-memory stand-in for the server's gallery endpoints, shaped like
/// PLAN 5a: the confirm dialog's every state can be reached with it.
class FakeGalleryImportRepository implements GalleryImportRepository {
  FakeGalleryImportRepository({
    this.planAllows = true,
    this.serverVersion = '5.15.0',
    this.currentValuesOf,
    this.overriddenBelow = const {},
    this.rejectIds = const {},
    this.unreachable = false,
    this.latency = const Duration(milliseconds: 250),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// False for a hosted Free plan.
  bool planAllows;

  /// This server's version, against each item's `min_version`.
  String serverVersion;

  /// What each target uses now at a level; the app wires this to its local
  /// settings so the fake shows real current values.
  final Future<Map<GalleryUseTarget, String>> Function(GalleryLevel level)?
  currentValuesOf;
  final Map<GalleryUseTarget, int> overriddenBelow;

  /// Items the server's safety check refuses.
  final Set<String> rejectIds;

  /// The server can't reach the gallery.
  bool unreachable;
  final Duration latency;
  final DateTime Function() _clock;

  final Map<String, GalleryAlreadyAdded> _added = {};
  final Map<String, String> _importsById = {};
  final Map<String, String> _minVersions = {};
  int _next = 1;

  /// Items added, by id — for tests.
  Map<String, GalleryAlreadyAdded> get addedItems => Map.unmodifiable(_added);

  /// Imports undone, for tests.
  final List<String> undone = [];

  /// What [add] was asked, for tests.
  final List<GalleryAddRequest> requests = [];

  /// Tells the fake an item's `min_version`, as the real server reads it
  /// from the gallery.
  void knowItem(GalleryItem item) => _minVersions[item.id] = item.minVersion;

  void markAdded(String id, GalleryAlreadyAdded added) => _added[id] = added;

  @override
  Future<bool?> isSupported() async => true;

  @override
  Future<Map<String, GalleryAddInfo>> info(
    List<String> ids,
    GalleryLevel level,
  ) async {
    await Future<void>.delayed(latency);
    final current = await currentValuesOf?.call(level) ?? const {};
    return {
      for (final id in ids)
        id: GalleryAddInfo(
          id: id,
          planAllows: planAllows,
          serverVersionOk: _compare(_minVersions[id] ?? '', serverVersion) <= 0,
          alreadyAdded: _added[id],
          currentValues: current,
          overriddenBelow: level is GalleryCompanyLevel
              ? overriddenBelow
              : const {},
        ),
    };
  }

  @override
  Future<GalleryAddPreview> preview(GalleryItem item) async {
    await Future<void>.delayed(latency);
    return GalleryAddPreview(
      imageUrl: item.previews.isEmpty ? null : item.previews.first.url,
    );
  }

  @override
  Future<List<GalleryAddItemResult>> add(GalleryAddRequest request) async {
    requests.add(request);
    await Future<void>.delayed(latency);
    return [
      for (final id in request.ids)
        if (unreachable)
          GalleryAddItemResult(id: id, added: false, errorCode: 'unreachable')
        else if (!planAllows)
          GalleryAddItemResult(id: id, added: false, errorCode: 'plan_required')
        else if (rejectIds.contains(id))
          GalleryAddItemResult(id: id, added: false, errorCode: 'rejected')
        else
          _addOne(id),
    ];
  }

  GalleryAddItemResult _addOne(String id) {
    final importId = 'imp_${_next++}';
    _importsById[importId] = id;
    _added[id] = GalleryAlreadyAdded(
      addedAt: _clock(),
      version: 1,
      designId: 'gal_$id',
    );
    return GalleryAddItemResult(
      id: id,
      added: true,
      importId: importId,
      designId: 'gal_$id',
    );
  }

  @override
  Future<void> undo(String importId) async {
    await Future<void>.delayed(latency);
    final id = _importsById.remove(importId);
    if (id != null) _added.remove(id);
    undone.add(importId);
  }
}

int _compare(String a, String b) {
  List<int> parts(String v) =>
      v.split('.').take(3).map((p) => int.tryParse(p) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final xi = i < x.length ? x[i] : 0;
    final yi = i < y.length ? y[i] : 0;
    if (xi != yi) return xi.compareTo(yi);
  }
  return 0;
}
