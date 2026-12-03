import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/services/http_client_factory.dart';

final _log = Logger('GalleryClient');

/// The template gallery's public API. Production is invoiceninja.org; a local
/// User Portal is `--dart-define=IN_GALLERY_API_URL=http://user-portal.test/api/v1`
/// (or the same key in `dev.json`).
const String kGalleryApiUrl = String.fromEnvironment(
  'IN_GALLERY_API_URL',
  defaultValue: 'https://www.invoiceninja.org/api/v1',
);

/// Why a gallery request failed. [code] is the API's own error code
/// (`not_found`, `withdrawn`, `rate_limited`, `unavailable`, …) or
/// [GalleryException.network] when nothing came back. The UI words it from
/// the code, never from [message] (the API's English).
class GalleryException implements Exception {
  const GalleryException(this.code, {this.statusCode, this.message, this.item});

  static const network = 'network';
  static const notFound = 'not_found';
  static const withdrawn = 'withdrawn';
  static const invalid = 'invalid_response';

  final String code;
  final int? statusCode;
  final String? message;

  /// The described item, for a `410 withdrawn`.
  final GalleryItem? item;

  @override
  String toString() => 'GalleryException($code, $statusCode, $message)';
}

/// The app's only way to talk to the gallery: its own `http.Client`, never
/// `ApiClient` — the gallery is not the user's server, so no token, no
/// company and nothing about the caller is ever sent (gallery-api.md,
/// principle 2), and none of `ApiClient`'s session handling applies.
class GalleryClient {
  GalleryClient({
    http.Client? httpClient,
    String baseUrl = kGalleryApiUrl,
    Duration timeout = const Duration(seconds: 20),
  }) : _http = httpClient ?? createDefaultHttpClient(),
       _base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/',
       _timeout = timeout;

  final http.Client _http;
  final String _base;
  final Duration _timeout;

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse(_base).resolve(path);
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: query);
  }

  Future<Map<String, Object?>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final uri = _uri(path, query);
    final http.Response response;
    try {
      final request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';
      response = await http.Response.fromStream(
        await _http.send(request).timeout(_timeout),
      ).timeout(_timeout);
    } on TimeoutException {
      throw const GalleryException(GalleryException.network);
    } on http.ClientException catch (e) {
      _log.fine('GET $path failed: ${e.message}');
      throw const GalleryException(GalleryException.network);
    } catch (e) {
      // A TLS failure, a refused socket — anything below HTTP is "can't
      // reach the gallery", not a crash.
      _log.fine('GET $path failed: $e');
      throw const GalleryException(GalleryException.network);
    }
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    final json = body is Map ? body.map((k, v) => MapEntry('$k', v)) : null;
    if (response.statusCode == 200 && json != null) return json;
    final error = json?['error'];
    if (error is Map) {
      final item = error['item'];
      throw GalleryException(
        error['code'] is String
            ? error['code'] as String
            : GalleryException.invalid,
        statusCode: response.statusCode,
        message: error['message'] is String ? error['message'] as String : null,
        item: item is Map
            ? GalleryItem.fromJson(item.map((k, v) => MapEntry('$k', v)))
            : null,
      );
    }
    // Not the gallery's JSON at all: a redirect, an HTML page (the old
    // website), a proxy's error.
    throw GalleryException(
      GalleryException.invalid,
      statusCode: response.statusCode,
    );
  }

  /// `GET /categories`, in display order.
  Future<List<GalleryCategory>> categories() async {
    final json = await _get('categories');
    final list = json['categories'];
    if (list is! List) {
      throw const GalleryException(GalleryException.invalid);
    }
    return [
      for (final c in list)
        if (c is Map)
          GalleryCategory.fromJson(c.map((k, v) => MapEntry('$k', v))),
    ];
  }

  /// `GET /browse`: one page, without content.
  Future<GalleryPage> browse({
    String? category,
    String? query,
    GallerySort sort = GallerySort.popular,
    int limit = 24,
    String? cursor,
  }) async {
    final q = query?.trim() ?? '';
    final json = await _get('browse', {
      if (category != null && category.isNotEmpty) 'category': category,
      if (q.isNotEmpty) 'q': q.length > 100 ? q.substring(0, 100) : q,
      'sort': sort.wire,
      'limit': '$limit',
      if (cursor != null) 'cursor': cursor,
    });
    return GalleryPage.fromJson(json);
  }

  /// `GET /items/{id}`: the latest published version, with content.
  Future<GalleryItem> item(String id) async =>
      GalleryItem.fromJson(await _get('items/${Uri.encodeComponent(id)}'));

  /// `GET /sets/{id}`.
  Future<GallerySet> set(String id) async =>
      GallerySet.fromJson(await _get('sets/${Uri.encodeComponent(id)}'));

  /// `GET /sets`: every published set, for the Sets category.
  Future<List<GallerySetSummary>> sets() async {
    final json = await _get('sets');
    final list = json['sets'];
    return [
      if (list is List)
        for (final s in list)
          if (s is Map)
            GallerySetSummary.fromJson(s.map((k, v) => MapEntry('$k', v))),
    ];
  }
}

/// The gallery website for an API base URL: `https://www.invoiceninja.org`
/// for `https://www.invoiceninja.org/api/v1`.
String galleryWebsiteUrl([String apiUrl = kGalleryApiUrl]) {
  final trimmed = apiUrl.endsWith('/')
      ? apiUrl.substring(0, apiUrl.length - 1)
      : apiUrl;
  const suffix = '/api/v1';
  return trimmed.endsWith(suffix)
      ? trimmed.substring(0, trimmed.length - suffix.length)
      : trimmed;
}
