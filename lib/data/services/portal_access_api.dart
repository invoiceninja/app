import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';

/// A `temporary_url` answer that was not an http(s) URL. Carries no part of
/// the body: a body that *is* a URL is a login link and must never reach a
/// log or a toast.
class InvalidPortalUrlException implements Exception {
  const InvalidPortalUrlException();

  @override
  String toString() => 'The server did not return a portal URL';
}

/// Signed, short-lived portal logins for "View Portal"
/// (docs/viewing-the-portal-as-a-contact.md).
///
/// `POST /api/v1/one_time_token/temporary_url` with either a document target
/// (`entity` + the invitation's `key`) or a dashboard target (`contact_key`)
/// answers with a bare `text/html` body: an absolute URL that signs the
/// browser in as that contact. It expires five minutes after it is minted, so
/// it is requested at the tap and never stored.
///
/// A server older than the change has no such route: the POST falls through
/// to `MethodNotAllowedHttpException`, which `Handler.php` renders as a JSON
/// 404 (405 behind a proxy that keeps the status). [isUnsupported] names that
/// answer; the caller then opens the contact's own link, as before.
///
/// Interactive and read-only in effect — the caller waits for the URL and
/// opens it — so it calls [ApiClient] directly rather than queueing in the
/// outbox (`docs/architecture.md` lists it among the exceptions).
class PortalAccessApi {
  /// [credentials] is the live session's: a change of server (a sign-out,
  /// then a sign-in elsewhere) forgets [support].
  PortalAccessApi(this._api, {ValueListenable<ApiCredentials?>? credentials}) {
    _server = _api.baseUrl;
    credentials?.addListener(_onCredentials);
  }

  final ApiClient _api;

  static const _path = '/api/v1/one_time_token/temporary_url';

  /// The bound on one request. A login link is wanted now or not at all.
  static const timeout = Duration(seconds: 15);

  /// Whether the signed-in server has [_path]: `true` / `false`, or null
  /// while unknown (not asked yet, offline). Settings and search show the
  /// portal-link settings only on `true` — an older server stores the keys
  /// and ignores them, so showing them there would promise a protection that
  /// isn't applied.
  ValueListenable<bool?> get support => _support;

  final ValueNotifier<bool?> _support = ValueNotifier<bool?>(null);
  String _server = '';
  Future<void>? _probe;

  /// When the last probe came back with no answer (offline, a 5xx, a
  /// `throttle:api` 429). Search probes on every keystroke, so an unknown
  /// answer is not asked for again until [_probeBackoff] has passed.
  DateTime? _probeFailedAt;
  static const _probeBackoff = Duration(seconds: 60);

  /// A login link to a document, as the contact its invitation belongs to.
  /// [entity] is the wire name: `invoice`, `quote`, `credit`,
  /// `recurring_invoice` or `purchase_order`; [invitationKey] the
  /// invitation's `key` (not its id, not its link).
  Future<String> documentUrl({
    required String entity,
    required String invitationKey,
  }) => _request({'context': 'portal', 'entity': entity, 'key': invitationKey});

  /// A login link to a contact's portal dashboard (a vendor contact's is its
  /// purchase-order list). [contactKey] is the contact's opaque
  /// `contact_key`, never its id.
  Future<String> contactUrl({required String contactKey}) =>
      _request({'context': 'portal', 'contact_key': contactKey});

  /// Learns [support] for the signed-in server without minting anything:
  /// `{context: portal}` alone fails validation (422, `contact_key`
  /// required) where the route exists and 404s where it doesn't. Memoized —
  /// one request per server per session however many screens ask — and never
  /// throws.
  Future<void> probe() {
    if (_support.value != null) return Future.value();
    final failedAt = _probeFailedAt;
    if (_probe == null &&
        failedAt != null &&
        DateTime.now().difference(failedAt) < _probeBackoff) {
      return Future.value();
    }
    return _probe ??= _runProbe(_api.baseUrl).whenComplete(() {
      _probe = null;
    });
  }

  Future<void> _runProbe(String server) async {
    try {
      await _api.postText(
        _path,
        body: const {'context': 'portal'},
        readOnly: true,
        timeout: timeout,
      );
      _record(server, true);
    } on ValidationException {
      _record(server, true);
    } on ServerException catch (e) {
      if (isUnsupported(e)) {
        _record(server, false);
      } else {
        _probeFailedAt = DateTime.now();
      }
    } catch (_) {
      // Offline, signed out: still unknown, asked again after the backoff.
      _probeFailedAt = DateTime.now();
    }
  }

  /// True for the answer an older server gives this route.
  static bool isUnsupported(Object error) =>
      error is ServerException &&
      (error.statusCode == 404 || error.statusCode == 405);

  Future<String> _request(Map<String, dynamic> body) async {
    final server = _api.baseUrl;
    final String raw;
    try {
      raw = await _api.postText(
        _path,
        body: body,
        readOnly: true,
        timeout: timeout,
      );
    } on ValidationException {
      _record(server, true);
      rethrow;
    } on ServerException catch (e) {
      if (isUnsupported(e)) _record(server, false);
      rethrow;
    }
    _record(server, true);
    return parsePortalUrl(raw);
  }

  /// An answer counts only for the server it came from, and only while that
  /// is still the signed-in one.
  void _record(String server, bool supported) {
    if (server.isEmpty || server != _api.baseUrl) return;
    _server = server;
    _support.value = supported;
  }

  void _onCredentials() {
    final server = _api.baseUrl;
    if (server == _server) return;
    _server = server;
    _probe = null;
    _probeFailedAt = null;
    _support.value = null;
  }
}

/// The URL in a `temporary_url` body: trimmed, unwrapped if the server ever
/// JSON-encodes the string, and accepted only as an absolute http(s) URL.
@visibleForTesting
String parsePortalUrl(String raw) {
  var text = raw.trim();
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is String) text = decoded.trim();
    } on FormatException {
      // Not JSON after all: judged as it is below.
    }
  }
  final uri = Uri.tryParse(text);
  if (uri == null ||
      !uri.hasAuthority ||
      (uri.scheme != 'https' && uri.scheme != 'http')) {
    throw const InvalidPortalUrlException();
  }
  return text;
}
