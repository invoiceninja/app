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

/// The gallery's preview site, which has everything the public one will: read
/// only while the Debug Panel's Template gallery switch is on and the public
/// one isn't live (`GalleryRepository`).
const String kGalleryPreviewApiUrl =
    'https://user-portal-preview-6yxw2.ondigitalocean.app/api/v1';

/// Why a gallery request failed. [code] is the API's own error code
/// (`not_found`, `withdrawn`, `rate_limited`, `unavailable`, …) or
/// [GalleryException.network] when nothing came back. The UI words it from
/// the code, never from [message] (the API's English).
class GalleryException implements Exception {
  const GalleryException(
    this.code, {
    this.statusCode,
    this.message,
    this.item,
    this.findings = const [],
  });

  static const network = 'network';
  static const notFound = 'not_found';
  static const withdrawn = 'withdrawn';
  static const invalid = 'invalid_response';

  /// `POST /drafts`: the gallery's rules found problems ([findings]).
  static const failsRules = 'fails_rules';

  final String code;
  final int? statusCode;
  final String? message;

  /// The described item, for a `410 withdrawn`.
  final GalleryItem? item;

  /// What to fix, for [failsRules].
  final List<GalleryRuleFinding> findings;

  @override
  String toString() => 'GalleryException($code, $statusCode, $message)';
}

/// One problem the gallery's rules found in a shared draft. [message] is
/// written for the creator (the website shows the same words).
class GalleryRuleFinding {
  const GalleryRuleFinding({
    required this.code,
    required this.field,
    required this.message,
  });

  factory GalleryRuleFinding.fromJson(Map<dynamic, dynamic> j) =>
      GalleryRuleFinding(
        code: '${j['code'] ?? ''}',
        field: '${j['field'] ?? ''}',
        message: '${j['message'] ?? ''}',
      );

  final String code;

  /// Where (`design.body`, `email_style_custom`).
  final String field;
  final String message;
}

/// A private draft's link on the website (`/submit/d/<token>`).
class GalleryDraftLink {
  const GalleryDraftLink({required this.url});

  final String url;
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
  }) : websiteUrl = galleryWebsiteUrl(baseUrl),
       _http = httpClient ?? createDefaultHttpClient(),
       _base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/',
       _timeout = timeout;

  /// The gallery website this API belongs to.
  final String websiteUrl;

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
    return _decode(response);
  }

  /// The JSON object of a 2xx answer, or the [GalleryException] its error
  /// body names.
  Map<String, Object?> _decode(http.Response response) {
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    final json = body is Map ? body.map((k, v) => MapEntry('$k', v)) : null;
    final ok = response.statusCode >= 200 && response.statusCode < 300;
    if (ok && json != null) return json;
    final error = json?['error'];
    if (error is Map) {
      final item = error['item'];
      final findings = error['findings'];
      throw GalleryException(
        error['code'] is String
            ? error['code'] as String
            : GalleryException.invalid,
        statusCode: response.statusCode,
        message: error['message'] is String ? error['message'] as String : null,
        item: item is Map
            ? GalleryItem.fromJson(item.map((k, v) => MapEntry('$k', v)))
            : null,
        findings: [
          if (findings is List)
            for (final f in findings)
              if (f is Map) GalleryRuleFinding.fromJson(f),
        ],
      );
    }
    // Not the gallery's JSON at all: a redirect, an HTML page (the old
    // website), a proxy's error.
    throw GalleryException(
      GalleryException.invalid,
      statusCode: response.statusCode,
    );
  }

  /// `POST /drafts` ("Share to gallery"): the gallery checks [body] with its
  /// rules and keeps it as a private draft, returning the link to finish on
  /// the website — or a [GalleryException.failsRules] with what to fix.
  /// [body] is `{kind, name, content}` and nothing else: never the company,
  /// the server, a token or an email.
  Future<GalleryDraftLink> createDraft(Map<String, Object?> body) async {
    final http.Response response;
    try {
      final request = http.Request('POST', _uri('drafts'))
        ..followRedirects = false
        ..headers['Accept'] = 'application/json'
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
      response = await http.Response.fromStream(
        await _http.send(request).timeout(_timeout),
      ).timeout(_timeout);
    } catch (e) {
      _log.fine('POST drafts failed: $e');
      throw const GalleryException(GalleryException.network);
    }
    final json = _decode(response);
    final url = json['url'];
    if (url is! String || url.isEmpty) {
      throw const GalleryException(GalleryException.invalid);
    }
    return GalleryDraftLink(url: url);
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
