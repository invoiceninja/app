import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:admin/data/models/help/help_answer.dart';
import 'package:admin/utils/notes_html.dart';

/// The guide's answer to one GET: a body with its ETag, "unchanged" (304),
/// "nothing answers" (404), or no answer at all.
sealed class HelpFetch<T> {
  const HelpFetch();
}

class HelpFetched<T> extends HelpFetch<T> {
  const HelpFetched(this.value, {this.etag});

  final T value;
  final String? etag;
}

/// 304: the copy behind the `If-None-Match` sent is current.
class HelpUnchanged<T> extends HelpFetch<T> {
  const HelpUnchanged();
}

/// 404: the guide has nothing for it (show search instead).
class HelpMissing<T> extends HelpFetch<T> {
  const HelpMissing();
}

/// The guide didn't answer (offline, a timeout, a server error, a body that
/// isn't the guide's).
class HelpFailed<T> extends HelpFetch<T> {
  const HelpFailed([this.error]);

  final Object? error;
}

/// The user guide's public help API: `GET` a topic, the offline bundle and a
/// search; `POST` a Yes / No.
///
/// **It sends nothing about the user.** No credentials, no cookie, no token,
/// no header but `Accept` / `Content-Type` / `If-None-Match`; the URL carries
/// only the app (`desktop` / `mobile`), a topic id or the words searched, and
/// the feedback body only its four fields. `guide_request_privacy_test` holds
/// every request to that. The base is read per request ([baseUrl]), so the
/// switch can move it without a restart; null means the new guide is off and
/// every call fails.
class HelpGuideClient {
  HelpGuideClient({
    required String? Function() baseUrl,
    required http.Client httpClient,
    this.timeout = const Duration(seconds: 15),
  }) : _baseUrl = baseUrl,
       _http = httpClient;

  final String? Function() _baseUrl;
  final http.Client _http;
  final Duration timeout;

  Uri? _api(String path, [Map<String, String>? query]) {
    final base = _baseUrl();
    if (base == null) return null;
    return Uri.parse(
      '$base/docs/api/v1/$path',
    ).replace(queryParameters: query == null || query.isEmpty ? null : query);
  }

  /// `GET /docs/api/v1/help/<app>/<topic>.json`, conditional on [etag].
  Future<HelpFetch<HelpAnswer>> topic(
    String app,
    String topic, {
    String? etag,
  }) => _getJson(
    // lint: allow-raw-file-name a URL path on the guide, not a file name
    _api('help/${_segment(app)}/${_segment(topic)}.json'),
    etag: etag,
    parse: (json) => HelpAnswer.fromJson(json),
  );

  /// `GET /docs/api/v1/help/<app>/bundle.json`, conditional on [etag]: the
  /// raw body, which the bundle store keeps as it came.
  Future<HelpFetch<String>> bundle(String app, {String? etag}) async {
    // lint: allow-raw-file-name a URL path on the guide, not a file name
    final uri = _api('help/${_segment(app)}/bundle.json');
    if (uri == null) return const HelpFailed('guide off');
    try {
      final response = await _http
          .get(uri, headers: _headers(etag: etag))
          .timeout(timeout);
      switch (response.statusCode) {
        case 200:
          final body = utf8.decode(response.bodyBytes);
          final json = jsonDecode(body);
          if (json is! Map || json['sections'] is! Map) {
            return const HelpFailed('not a bundle');
          }
          return HelpFetched(body, etag: response.headers['etag']);
        case 304:
          return const HelpUnchanged();
        case 404:
          return const HelpMissing();
        default:
          return HelpFailed('HTTP ${response.statusCode}');
      }
    } catch (e) {
      return HelpFailed(e);
    }
  }

  /// `GET /docs/api/v1/search.json?q=<words>&app=<app>`.
  Future<HelpFetch<List<HelpSearchHit>>> search(
    String app,
    String query,
  ) => _getJson(
    _api('search.json', {'q': query, 'app': app}),
    parse: (json) {
      final base = _baseUrl() ?? '';
      final results = json['results'];
      return [
        if (results is List)
          for (final r in results)
            if (r is Map && r['url'] is String)
              HelpSearchHit(
                title: plainTextFromHtml(
                  '${r['title'] ?? ''}',
                  singleLine: true,
                ),
                heading: plainTextFromHtml(
                  '${r['heading'] ?? ''}',
                  singleLine: true,
                ),
                url: _absolute(base, r['url']! as String),
                snippet: plainTextFromHtml(
                  '${r['snippet'] ?? ''}',
                  singleLine: true,
                ).replaceAll('…', ' … ').replaceAll(RegExp(r'\s+'), ' ').trim(),
              ),
      ];
    },
  );

  /// `POST /docs/api/v1/feedback`: was this section helpful. Fire and forget;
  /// true when the guide took it.
  Future<bool> feedback({
    required String app,
    required String page,
    required bool helpful,
  }) async {
    final uri = _api('feedback');
    if (uri == null) return false;
    try {
      final response = await _http
          .post(
            uri,
            headers: {..._headers(), 'Content-Type': 'application/json'},
            body: jsonEncode({
              'kind': 'helpful',
              'value': helpful ? 'yes' : 'no',
              'page': page,
              'app': app,
            }),
          )
          .timeout(timeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Map<String, String> _headers({String? etag}) => {
    'Accept': 'application/json',
    if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
  };

  Future<HelpFetch<T>> _getJson<T>(
    Uri? uri, {
    String? etag,
    required T Function(Map<String, Object?> json) parse,
  }) async {
    if (uri == null) return const HelpFailed('guide off');
    try {
      final response = await _http
          .get(uri, headers: _headers(etag: etag))
          .timeout(timeout);
      switch (response.statusCode) {
        case 200:
          final json = jsonDecode(utf8.decode(response.bodyBytes));
          if (json is! Map) return const HelpFailed('not JSON');
          return HelpFetched(
            parse(json.cast<String, Object?>()),
            etag: response.headers['etag'],
          );
        case 304:
          return const HelpUnchanged();
        case 404:
          return const HelpMissing();
        default:
          return HelpFailed('HTTP ${response.statusCode}');
      }
    } catch (e) {
      return HelpFailed(e);
    }
  }
}

/// [raw] cut to the characters a topic id or app name has (`[a-z0-9_@.]`),
/// so it needs no escaping — the guide's resolver reads `@` as it is.
String _segment(String raw) => raw.replaceAll(RegExp('[^a-z0-9_@.]'), '');

/// [url] made absolute against the guide's [base] (search hits are
/// root-relative: `/docs/tasks/#track-time`).
String _absolute(String base, String url) {
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  if (base.isEmpty) return url;
  return Uri.parse(base).resolve(url).toString();
}
