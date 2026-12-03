import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'package:admin/data/services/api_uri.dart';
import 'package:admin/app/debug_capture_store.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/company_switched_exception.dart';
import 'package:admin/data/services/http_client_factory.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/tls/certificate_trust_seam.dart';
import 'package:admin/data/services/tls/certificate_trust_store.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/utils/file_names.dart';
import 'package:admin/utils/perf_trace.dart';

final _log = Logger('ApiClient');

/// Result of a `list` call — payload + the keyset cursor of the last row, so
/// the caller can advance `sync_state` after upserting.
class ApiListResult<T> {
  ApiListResult({required this.data, this.cursorUpdatedAt, this.cursorId});
  final T data;
  final int? cursorUpdatedAt;
  final String? cursorId;
}

/// Wrapper around [http.Client] that owns all cross-cutting concerns: header
/// composition, version negotiation, single-flight 401 handling, typed
/// errors, and demo-mode short-circuits.
class ApiClient {
  ApiClient({
    required ValueListenable<ApiCredentials?> credentials,
    required PasswordCache passwordCache,
    required Future<void> Function() onUnauthorized,
    // Consulted (detached, inside the 401 single-flight) BEFORE
    // [onUnauthorized] fires. Return `false` to absorb this 401 — the callback
    // has already applied a non-destructive remedy and the session must
    // survive. Optional so the ~33 test files that build an ApiClient, and any
    // caller with no notion of company-scoped tokens, keep today's behavior.
    Future<bool> Function(ApiCredentials creds)? onUnauthorizedCandidate,
    // Called on every 2xx. Lets the auth layer retire the "this token is
    // unproven" state that [onUnauthorizedCandidate] keys on, so a token
    // revoked LATER in the session logs out immediately instead of costing one
    // spurious company rollback first. Hot path — keep implementations to a
    // field compare.
    void Function(ApiCredentials creds)? onAuthenticatedResponse,
    ValueSetter<String>? onServerVersion,
    void Function(({String minRequired, String current}))? onClientTooOld,
    http.Client? httpClient,
    Future<dynamic> Function(String)? decoder,
    Duration decodeTimeout = const Duration(seconds: 20),
    // Per-request wall clock for the core GET/POST/PUT path
    // ([_sendNoRedirect]: login, /refresh, postJson, getOne, outbox
    // dispatch). Without it a server that accepts the connection but never
    // responds hangs the app indefinitely (no client-side bound — the OS
    // TCP stack is the only backstop, which can stall for many minutes).
    // 60 s is generous enough for the ~3 MB /refresh on a slow link while
    // still surfacing a hung server as a NetworkException. Injectable so
    // tests can drive the timeout path without a real wait.
    Duration requestTimeout = const Duration(seconds: 60),
    DebugCaptureStore? debugCaptureStore,
    // Whether outbox mutations carry their `Idempotency-Key`. Off on web: the
    // API's CORS allow-list doesn't include the header, so the browser's
    // preflight rejected EVERY web write — while the server ignores the key
    // anyway (BACKEND.md). Re-enable once the server allows AND honours it.
    // Injectable so the header's presence can be tested off the web.
    bool? sendIdempotencyKey,
    // Whether the drain seeing the device offline just before an attempt
    // ([RequestScope.offlineBeforeSend]) proves a failed request unsent. Only
    // where the body probe is blind — web, whose `BrowserClient` reads every
    // body before `fetch`. Natively a body that was read went out, and
    // `connectivity_plus` misreports "none" on some setups, so the probe
    // decides there. Injectable so both can be tested off the web.
    bool? offlineMeansUnsent,
    // Names a refused server certificate when a handshake fails, and hears
    // that a server answered again (`noteReached`), which retires the shell's
    // certificate banner. Optional: null leaves both off.
    CertificateTrustStore? certificateTrust,
  }) : _credentialsListenable = credentials,
       _passwordCache = passwordCache,
       _onUnauthorized = onUnauthorized,
       _onUnauthorizedCandidate = onUnauthorizedCandidate,
       _onAuthenticatedResponse = onAuthenticatedResponse,
       _onServerVersion = onServerVersion,
       _onClientTooOld = onClientTooOld,
       _http = httpClient ?? createDefaultHttpClient(),
       _decoder = decoder ?? _defaultDecoder,
       _decodeTimeout = decodeTimeout,
       _requestTimeout = requestTimeout,
       _debugCaptureStore = debugCaptureStore,
       _sendIdempotencyKey = sendIdempotencyKey ?? !kIsWeb,
       _offlineMeansUnsent = offlineMeansUnsent ?? kIsWeb,
       _trust = certificateTrust;

  final ValueListenable<ApiCredentials?> _credentialsListenable;
  final PasswordCache _passwordCache;
  final Future<void> Function() _onUnauthorized;
  final Future<bool> Function(ApiCredentials creds)? _onUnauthorizedCandidate;
  final void Function(ApiCredentials creds)? _onAuthenticatedResponse;
  final ValueSetter<String>? _onServerVersion;
  final void Function(({String minRequired, String current}))? _onClientTooOld;
  final http.Client _http;
  final Future<dynamic> Function(String) _decoder;
  final Duration _decodeTimeout;
  final Duration _requestTimeout;
  final DebugCaptureStore? _debugCaptureStore;
  final bool _sendIdempotencyKey;
  final bool _offlineMeansUnsent;
  final CertificateTrustStore? _trust;

  /// Coalesces concurrent rejections — every parallel caller that 401s (or
  /// 403s "Invalid token") while a logout is in flight shares this one: the
  /// veto and the logout, until both are done.
  Future<void>? _flight;

  /// [_flight]'s verdict, once the veto has answered: true when the session
  /// is ending, false when the veto kept it. What
  /// [UnauthorizedException.sessionEnding] carries.
  Future<bool>? _flightEnding;

  /// One in-flight [_sessionCheck] per token, so a burst of 401s pings the
  /// server once.
  final Map<String, Future<_SessionCheck>> _sessionChecks = {};

  /// The request (`PUT host/path`, no query) whose 401 most recently went on
  /// to end the session — for the sign-in screen's "why you were signed out"
  /// (`SignOutNotice`). Read by the `onUnauthorized` callback.
  String? get lastSessionRejection => _lastSessionRejection;
  String? _lastSessionRejection;

  /// Whether that rejection was a 403 "Invalid token" — a token the server no
  /// longer knows (rotated or revoked) — rather than a 401, so the sign-in
  /// screen can say the session ended and the data is kept.
  bool get lastSessionRejectionWasDeadToken => _lastRejectionWasDeadToken;
  bool _lastRejectionWasDeadToken = false;

  ApiCredentials? get _creds => _credentialsListenable.value;

  /// The server the current credentials point at, or `''` signed out. For
  /// callers that cache a per-server answer (`PortalAccessApi.support`).
  String get baseUrl => _creds?.baseUrl ?? '';

  /// GET — `path` is relative (e.g. `/api/v1/clients`).
  ///
  /// Query parameters in [query] are URL-encoded; standard list params are
  /// `page`, `per_page`, `search`, `since_updated_at`, `since_id`, plus any
  /// entity-specific filters.
  Future<ApiListResult<dynamic>> getList(
    String path, {
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    final query = <String, String>{
      'page': '$page',
      'per_page': '$perPage',
      if (search != null && search.isNotEmpty) 'filter': search,
      if (sinceUpdatedAt != null) 'updated_at': '$sinceUpdatedAt',
      if (sinceId != null) 'since_id': sinceId,
      ...filters,
    };
    final body = await _send(method: 'GET', path: path, query: query);
    final parsed = await _decodeBody(body);
    int? cursorAt;
    String? cursorId;
    if (parsed is Map && parsed['data'] is List) {
      final list = parsed['data'] as List;
      if (list.isNotEmpty) {
        final last = list.last;
        if (last is Map) {
          final rawAt = last['updated_at'] is int
              ? last['updated_at'] as int
              : int.tryParse('${last['updated_at']}');
          cursorAt = _sanitizeCursor(rawAt, path: path);
          cursorId = last['id']?.toString();
        }
      }
    }
    return ApiListResult(
      data: parsed,
      cursorUpdatedAt: cursorAt,
      cursorId: cursorId,
    );
  }

  // Clamp the server-supplied `updated_at` cursor to a plausible range.
  // Why: the keyset cursor is opaque to us and a buggy/malicious response
  // could pin the cursor in the year 9999 (skipping every subsequent page) or
  // hand back a negative timestamp that the server then rejects on the next
  // request. Drop the cursor in those cases — the caller will fall back to a
  // fresh paginate from the top, which is correct (just slower).
  static int? _sanitizeCursor(int? raw, {required String path}) {
    if (raw == null) return null;
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    const oneDaySeconds = 86400;
    final upperBound = nowSeconds + oneDaySeconds;
    if (raw < 0 || raw > upperBound) {
      _log.warning(
        'Discarding implausible updated_at cursor ($raw) from $path',
      );
      return null;
    }
    return raw;
  }

  /// How many rows a list query matches on the server, without fetching them.
  ///
  /// Asks for one row and reads `meta.pagination.total`, which every list
  /// endpoint's paginator reports for the query as filtered. Null when the
  /// response carries no such figure — an answer to treat as "not known",
  /// never as zero.
  ///
  /// Deliberately not [getList]: nothing here is a page of anything, so it
  /// takes no cursor and returns none for a caller to store by mistake.
  Future<int?> getListTotal(
    String path, {
    Map<String, String> filters = const {},
  }) async {
    final body = await _send(
      method: 'GET',
      path: path,
      query: {'page': '1', 'per_page': '1', ...filters},
    );
    final parsed = await _decodeBody(body);
    if (parsed is! Map) return null;
    final meta = parsed['meta'];
    final pagination = meta is Map ? meta['pagination'] : null;
    final total = pagination is Map ? pagination['total'] : null;
    if (total is int) return total < 0 ? null : total;
    final asInt = int.tryParse('$total');
    return (asInt == null || asInt < 0) ? null : asInt;
  }

  /// GET a single resource.
  Future<dynamic> getOne(String path) async {
    final body = await _send(method: 'GET', path: path);
    return _decodeBody(body);
  }

  /// GET with arbitrary query parameters. Used for one-shot list pulls where
  /// keyset cursor semantics (the [getList] code path) would be in the way —
  /// dashboard list cards, for example. No idempotency key, no outbox.
  Future<dynamic> getOneWithQuery(
    String path, {
    Map<String, String>? query,
  }) async {
    final body = await _send(method: 'GET', path: path, query: query);
    return _decodeBody(body);
  }

  /// POST a JSON body without outbox / idempotency-key semantics. For endpoints
  /// that are POSTs in shape but read-only in effect (e.g. the dashboard's
  /// `charts/totals_v2`, `charts/chart_summary_v2`), set [readOnly] = true so
  /// the demo-mode short-circuit doesn't reject them.
  ///
  /// If the endpoint requires the user's password (e.g. `disable_two_factor`),
  /// pass [requiresPassword] = true: same contract as [mutate] — include the
  /// `X-API-PASSWORD-BASE64` header when the cache is populated, or throw
  /// [PasswordRequiredException] so the UI can prompt and retry.
  ///
  /// 401 single-flight, version negotiation, and exception mapping all flow
  /// through `_send` — same contract as [getOne] / [mutate].
  ///
  /// [timeout] replaces the client's request timeout for a call the server
  /// legitimately works on for minutes (`POST /self-update`).
  ///
  /// [unauthorizedIsAnswer] skips the whole 401 path — the permission sniff,
  /// the `/ping` check and the forced logout — and throws a plain
  /// `ServerException(401)` the caller reads as an answer. For an endpoint
  /// whose 401 means "not for you" rather than "signed out": DocuNinja's
  /// login handshake (`/api/docuninja/login`) answers every user without a
  /// DocuNinja account that way, and must never end the session
  /// (docs/docuninja.md).
  Future<dynamic> postJson(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool readOnly = false,
    bool requiresPassword = false,
    Duration? timeout,
    bool unauthorizedIsAnswer = false,
  }) async {
    if (!readOnly && Env.demoMode) {
      throw const DemoModeException();
    }
    final credential = requiresPassword ? _protectedCredential() : null;
    final raw = await _send(
      method: 'POST',
      path: path,
      query: query,
      body: body,
      password: credential?.password,
      oauthToken: credential?.oauthToken,
      timeout: timeout,
      unauthorizedIsAnswer: unauthorizedIsAnswer,
    );
    if (raw.isEmpty) return null;
    return _decodeBody(raw);
  }

  /// POST a JSON body and return the response body as text, undecoded.
  ///
  /// For an endpoint that answers with a bare string rather than JSON —
  /// `one_time_token/temporary_url` returns the signed portal URL as a plain
  /// `text/html` body, which [postJson] would fail to decode (and whose
  /// `FormatException` would quote the URL into an error). Errors map exactly
  /// as [postJson]'s do: the status handling lives in [_send].
  Future<String> postText(
    String path, {
    Map<String, dynamic>? body,
    bool readOnly = false,
    Duration? timeout,
  }) async {
    if (!readOnly && Env.demoMode) {
      throw const DemoModeException();
    }
    return _send(method: 'POST', path: path, body: body, timeout: timeout);
  }

  /// POST a JSON body and hand back every answer the session survives, 2xx
  /// or not, as an [ApiRawResponse] — for a caller whose errors carry their
  /// own `error_type` (the AI assistant's routes, the MCP endpoint's
  /// JSON-RPC errors), which [postJson]'s exception mapping would flatten.
  ///
  /// Still thrown, as everywhere: a transport failure, a redirect, a 401 or
  /// dead-token 403 ([_postFlight]: permission denial, forced logout) and
  /// [ClientTooOldException]. Nothing is written to the debug capture store,
  /// because the assistant's bodies hold what the user typed and what the
  /// model read.
  Future<ApiRawResponse> postJsonRaw(
    String path, {
    required Object body,
    String method = 'POST',
    Map<String, String> headers = const {},
    bool readOnly = false,
    Duration? timeout,
  }) async {
    if (!readOnly && Env.demoMode) throw const DemoModeException();
    final creds = _requireCreds();
    final uri = apiUri(creds.baseUrl, path);
    final response = await _sendNoRedirect(
      method: method,
      uri: uri,
      headers: {
        ..._buildHeaders(creds: creds, contentTypeJson: true),
        ...headers,
      },
      body: _encodeBody(body),
      timeout: timeout,
    );
    await _postFlight(response, creds, method: method, uri: uri);
    return ApiRawResponse._(
      response.statusCode,
      response.headers,
      response.body,
    );
  }

  /// POST a JSON body and open the response as a byte stream (Server-Sent
  /// Events, read with `SseParser`). A non-2xx is buffered and returned as
  /// [ApiStreamRefused], exactly as [postJsonRaw] would return it, after the
  /// same [_postFlight]; a 2xx is [ApiStreamOpened], whose body stream:
  ///
  /// * fails with [NetworkException] after [idleTimeout] without a byte (the
  ///   server sends a `: ping` every 15 s, so silence means a dead link), and
  ///   aborts the request;
  /// * fails with [NetworkException] on a transport error mid-stream;
  /// * stops when [ApiStreamOpened.cancel] is called, which aborts the
  ///   request so the server sees the disconnect.
  ///
  /// Sent on the injected client, so certificate pinning, the Cloudflare
  /// clearance and the web's `fetch` streaming all apply. Not captured in
  /// the debug store (see [postJsonRaw]).
  Future<ApiStreamResult> openStream(
    String path, {
    required Object body,
    Map<String, String> headers = const {},
    Duration connectTimeout = const Duration(seconds: 30),
    Duration idleTimeout = const Duration(seconds: 60),
  }) async {
    if (Env.demoMode) throw const DemoModeException();
    final creds = _requireCreds();
    final uri = apiUri(creds.baseUrl, path);
    final abort = Completer<void>();
    void abortNow() {
      if (!abort.isCompleted) abort.complete();
    }

    final request =
        _ProbedRequest(
            'POST',
            uri,
            utf8.encode(_encodeBody(body)),
            abort.future,
          )
          ..followRedirects = false
          ..headers.addAll({
            ..._buildHeaders(creds: creds, contentTypeJson: true),
            // JSON first: Laravel reads only the first type, and a refusal
            // rendered by its handler must come back as JSON, never as a
            // redirect. A 2xx streams either way.
            'Accept': 'application/json, text/event-stream',
            ...headers,
          });
    final ticket = _trust?.rejectionSerial ?? 0;
    final http.StreamedResponse streamed;
    try {
      streamed = await _http.send(request).timeout(connectTimeout);
    } on TimeoutException {
      abortNow();
      throw _transportFailure(
        request,
        'Request timed out after ${connectTimeout.inSeconds}s',
      );
    } on http.ClientException catch (e) {
      throw _transportFailure(request, e.message);
    } on CloudflareChallengeException {
      rethrow;
    } catch (e) {
      if (!request.bodyRead) {
        final certificate = untrustedCertificateFrom(
          e,
          uri: uri,
          trust: _trust,
          ticket: ticket,
        );
        if (certificate != null) throw certificate;
      }
      throw _transportFailure(request, e.toString());
    }

    final status = streamed.statusCode;
    if (status < 200 || status >= 300) {
      final http.Response response;
      try {
        response = await http.Response.fromStream(
          streamed,
        ).timeout(connectTimeout);
      } on TimeoutException {
        abortNow();
        throw _transportFailure(request, 'Error body timed out');
      } on http.ClientException catch (e) {
        throw _transportFailure(request, e.message);
      }
      if (status >= 300 && status < 400) {
        throw ServerException(
          status,
          'Unexpected redirect (Location: ${response.headers['location'] ?? '<none>'})',
        );
      }
      await _postFlight(response, creds, method: 'POST', uri: uri);
      return ApiStreamRefused(
        ApiRawResponse._(status, response.headers, response.body),
      );
    }

    // `IOClient` acts on an abort only once the body has a listener, so a
    // body nobody will read is listened to and dropped: that closes the
    // socket, and the server sees the disconnect and stops the turn.
    var listened = false;
    var cancelled = false;
    void dropUnread() {
      if (listened) return;
      listened = true;
      streamed.stream.listen(null, onError: (Object _) {}).cancel();
    }

    try {
      _postFlightHeaders(streamed, creds, method: 'POST', uri: uri);
    } catch (_) {
      abortNow();
      dropUnread();
      rethrow;
    }

    final bytes = StreamController<List<int>>();
    bytes.onListen = () {
      if (listened) {
        // Cancelled before anyone listened: an empty body.
        bytes.close();
        return;
      }
      listened = true;
      var ended = false;
      final sub = streamed.stream
          .timeout(
            idleTimeout,
            onTimeout: (sink) {
              abortNow();
              sink
                ..addError(
                  NetworkException(
                    'No data for ${idleTimeout.inSeconds}s; connection lost',
                  ),
                )
                ..close();
            },
          )
          .listen(
            (chunk) {
              if (!bytes.isClosed) bytes.add(chunk);
            },
            onError: (Object e) {
              // Our own cancel ends the body; it is not a failure.
              if (cancelled || bytes.isClosed) return;
              bytes.addError(
                e is ApiException
                    ? e
                    : NetworkException(
                        e is http.ClientException ? e.message : e.toString(),
                      ),
              );
            },
            onDone: () {
              ended = true;
              bytes.close();
            },
          );
      bytes
        ..onPause = sub.pause
        ..onResume = sub.resume
        ..onCancel = () {
          // A listener that stops early aborts; a body that ended needs none.
          if (!ended) abortNow();
          return sub.cancel();
        };
    };
    return ApiStreamOpened._(streamed.headers, bytes.stream, () {
      if (cancelled) return;
      cancelled = true;
      abortNow();
      dropUnread();
      if (!bytes.isClosed) bytes.close();
    });
  }

  /// POST a JSON body and return the raw response bytes. For endpoints that
  /// reply with binary content (e.g. `/api/v1/client_statement` → PDF). Sniffs
  /// the response `Content-Type` against [expectedContentType] (defaults to
  /// `application/pdf`); a 2xx with a different content type is treated as a
  /// server-side error and raised as [ServerException] with a short prefix of
  /// the body for the log, so a misrouted JSON error envelope doesn't get
  /// passed to PDF rendering. [readOnly] = true skips the demo-mode short
  /// circuit (statement fetches are reads in effect).
  Future<Uint8List> postRaw(
    String path, {
    Map<String, dynamic>? body,
    bool readOnly = false,
    String expectedContentType = 'application/pdf',
  }) async {
    if (!readOnly && Env.demoMode) {
      throw const DemoModeException();
    }
    final creds = _requireCreds();
    final uri = apiUri(creds.baseUrl, path);
    final headers = _buildHeaders(creds: creds, contentTypeJson: body != null);
    final encoded = body == null ? null : jsonEncode(body);
    final response = await _sendNoRedirect(
      method: 'POST',
      uri: uri,
      headers: headers,
      body: encoded,
    );
    await _postFlight(response, creds, method: 'POST', uri: uri);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final ct = response.headers['content-type'] ?? '';
      final actualType = ct.split(';').first.trim().toLowerCase();
      if (actualType != expectedContentType.toLowerCase()) {
        // Some servers reply 200 + JSON envelope for soft errors. Surface as a
        // ServerException with a short body sample so the cause is logged
        // without dumping a megabyte of PDF garbage on a real mis-shape.
        final preview = response.body.length > 200
            ? '${response.body.substring(0, 200)}…'
            : response.body;
        throw ServerException(
          response.statusCode,
          'Unexpected content-type: "$ct" (body: $preview)',
        );
      }
      return response.bodyBytes;
    }
    _raiseFromResponse(response);
  }

  /// GET an endpoint that returns binary content (e.g. the dedicated
  /// `/api/v1/invoices/{id}/delivery_note` PDF route). Mirrors [postRaw]'s
  /// content-type guard so a 200 + JSON envelope surfaces as a
  /// [ServerException] instead of being handed to a PDF renderer as garbage.
  /// [readOnly] = true skips the demo-mode short-circuit — these endpoints are
  /// reads in effect.
  ///
  /// A null [expectedContentType] takes the body whatever its type. That is for
  /// a route whose bytes are a user's own file — `/documents/{id}/download` is
  /// a Laravel `streamDownload`, which sets no content type at all, and the
  /// file itself can be any of the uploadable types. Its errors still arrive
  /// as non-2xx JSON, so they still go through [_raiseFromResponse].
  ///
  /// [keepServerFileName] remembers the response's `Content-Disposition` name
  /// for the returned bytes (`serverFileNameOf`) — for a route whose name is
  /// the document's own, the one its email attachment and portal download get.
  /// Off by default: a route that names its file generically, or one whose
  /// caller must name it apart (a saved version), keeps the caller's name.
  Future<Uint8List> getRaw(
    String path, {
    bool readOnly = false,
    String? expectedContentType = 'application/pdf',
    bool keepServerFileName = false,
  }) async {
    if (!readOnly && Env.demoMode) {
      throw const DemoModeException();
    }
    final creds = _requireCreds();
    final uri = apiUri(creds.baseUrl, path);
    final headers = _buildHeaders(creds: creds, contentTypeJson: false);
    final response = await _sendNoRedirect(
      method: 'GET',
      uri: uri,
      headers: headers,
    );
    await _postFlight(response, creds, method: 'GET', uri: uri);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (expectedContentType != null) {
        final ct = response.headers['content-type'] ?? '';
        final actualType = ct.split(';').first.trim().toLowerCase();
        if (actualType != expectedContentType.toLowerCase()) {
          final preview = response.body.length > 200
              ? '${response.body.substring(0, 200)}…'
              : response.body;
          throw ServerException(
            response.statusCode,
            'Unexpected content-type: "$ct" (body: $preview)',
          );
        }
      }
      final bytes = response.bodyBytes;
      if (keepServerFileName) {
        rememberServerFileName(bytes, response.headers['content-disposition']);
      }
      return bytes;
    }
    _raiseFromResponse(response);
  }

  /// Like [postRaw], but tuned for the queued export poll where a 2xx **JSON**
  /// body means "job still running" (the server replies with a small status
  /// envelope until the file is ready) — NOT an error. Returns
  /// [RawOrPending.pending] in that case instead of throwing, so the caller
  /// can keep polling. Any non-2xx still goes through [_raiseFromResponse]
  /// (so a real 4xx/5xx — and the entity-missing → ConflictException "still
  /// queued" mapping — behave exactly as everywhere else and are not
  /// swallowed as "pending").
  ///
  /// **The caller names the types it will take, not the one it wants.** The
  /// export endpoint decides the file's type itself (`ReportExportController`
  /// sniffs the bytes: XLSX, PDF, else CSV) and forgets the hash once it has
  /// answered, so a single expected type had two failure modes at once: asking
  /// for a PDF of a report that renders CSV read the finished file as
  /// "pending", threw it away, and then polled a hash the server no longer
  /// had until the budget ran out.
  ///
  /// A 2xx that is neither on the list nor a status envelope — a proxy's HTML
  /// page, a captive portal — throws rather than being saved as the file.
  Future<RawOrPending> postRawOrPending(
    String path, {
    Map<String, dynamic>? body,
    bool readOnly = false,
    required Set<String> acceptedContentTypes,
  }) async {
    if (!readOnly && Env.demoMode) {
      throw const DemoModeException();
    }
    final creds = _requireCreds();
    final uri = apiUri(creds.baseUrl, path);
    final headers = _buildHeaders(creds: creds, contentTypeJson: body != null);
    final encoded = body == null ? null : jsonEncode(body);
    final response = await _sendNoRedirect(
      method: 'POST',
      uri: uri,
      headers: headers,
      body: encoded,
    );
    await _postFlight(response, creds, method: 'POST', uri: uri);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final ct = response.headers['content-type'] ?? '';
      final actualType = ct.split(';').first.trim().toLowerCase();
      if (acceptedContentTypes.contains(actualType)) {
        return RawOrPending.ready(response.bodyBytes, contentType: actualType);
      }
      // The job hasn't finished: the server is returning its JSON status
      // envelope. (No content-type at all is read the same way — the
      // envelope is the only thing this endpoint sends without one.)
      if (actualType.isEmpty || actualType == 'application/json') {
        return const RawOrPending.pending();
      }
      throw ServerException(
        response.statusCode,
        'Unexpected content type: $actualType',
      );
    }
    _raiseFromResponse(response);
  }

  /// POST / PUT / DELETE mutation. The caller supplies the outbox row's
  /// [idempotencyKey] so retries are safe. If the endpoint requires the user's
  /// password, [requiresPassword] makes us include it (or throws
  /// [PasswordRequiredException] when the cache is empty).
  Future<dynamic> mutate({
    required String method,
    required String path,
    required String idempotencyKey,
    Map<String, String>? query,
    Map<String, dynamic>? body,
    bool requiresPassword = false,
  }) async {
    if (Env.demoMode && method.toUpperCase() != 'GET') {
      throw const DemoModeException();
    }
    final credential = requiresPassword ? _protectedCredential() : null;
    final raw = await _send(
      method: method,
      path: path,
      query: query,
      idempotencyKey: idempotencyKey,
      body: body,
      password: credential?.password,
      oauthToken: credential?.oauthToken,
    );
    if (raw.isEmpty) return null;
    return _decodeBody(raw);
  }

  /// Multipart upload. Shape is defined now (M1) so M2's document feature
  /// drops in without a redesign. Not exercised in M1 tests.
  Future<dynamic> uploadMultipart({
    required String path,
    required Map<String, String> fields,
    required List<http.MultipartFile> files,
    required String idempotencyKey,
    Duration timeout = const Duration(minutes: 10),
  }) async {
    if (Env.demoMode) throw const DemoModeException();
    final creds = _requireCreds();
    final uri = apiUri(creds.baseUrl, path);
    final abort = Completer<void>();
    final req = _ProbedMultipartRequest('POST', uri, abort.future)
      ..followRedirects = false
      ..fields.addAll(fields)
      ..files.addAll(files)
      ..headers.addAll(
        _buildHeaders(creds: creds, idempotencyKey: idempotencyKey),
      );
    final http.Response response;
    final ticket = _trust?.rejectionSerial ?? 0;
    try {
      final streamed = await _http.send(req).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      // Map transport failures to NetworkException (an ApiException) so
      // callers that only catch ApiException — e.g. the Restore tab — surface
      // a proper error instead of an uncaught async error. Aborted, not just
      // abandoned, and classified sent / not sent — both as `_sendNoRedirect`.
      if (!abort.isCompleted) abort.complete();
      throw _transportFailure(
        req,
        'Upload timed out after ${timeout.inSeconds}s',
      );
    } on http.ClientException catch (e) {
      throw _transportFailure(req, e.message);
    } catch (e) {
      // A refused certificate escapes `IOClient` raw — name it, as
      // `_sendNoRedirect` does; anything else is rethrown untouched.
      final certificate = untrustedCertificateFrom(
        e,
        uri: uri,
        trust: _trust,
        ticket: ticket,
      );
      if (certificate != null) throw certificate;
      rethrow;
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      // Same defense as `_sendNoRedirect`: refuse redirects so the
      // multipart body + auth headers can't leak to a redirect target.
      throw ServerException(
        response.statusCode,
        'Unexpected redirect (Location: ${response.headers['location'] ?? '<none>'})',
      );
    }
    await _postFlight(response, creds, method: 'POST', uri: uri);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return jsonDecode(response.body);
    }
    _raiseFromResponse(response);
  }

  /// Streams [file] to [path] as a series of `multipart/form-data` POSTs, one
  /// per `chunkBytes` slice. Each request carries the same [idempotencyKey] so
  /// a retry coalesces server-side; each chunk's query string carries
  /// `chunk_number` / `total_chunks` and (when truthy) the entries from
  /// [commonQueryTrue]. The fields in [commonFields] are sent with every
  /// chunk, plus a `metadata` JSON blob shaped like:
  ///
  /// ```json
  /// {"totalChunks": N, "currentChunk": i, "fileHash": "<sha256>",
  ///  "fileName": "<basename>", "chunkSize": <actual slice length>}
  /// ```
  ///
  /// `fileHash` is SHA-256 over `min(fileLength, chunkBytes)` bytes — for
  /// files ≤ 2 MB this covers the whole file; for larger ones, only the first
  /// chunk. Matches the React `UploadCompanyImport` shape so the server's
  /// resume / idempotency logic kicks in identically.
  ///
  /// [isCancelled] is checked between chunks; on `true` the loop bails by
  /// throwing [UploadCancelledException]. Caller should treat that as a
  /// silent stop.
  ///
  /// Returns the decoded JSON envelope of the **final** chunk's response —
  /// earlier chunks' bodies are discarded once they 2xx.
  Future<dynamic> uploadMultipartChunked({
    required String path,
    required UploadSource source,
    required Map<String, String> commonFields,
    required Map<String, String> commonQueryTrue,
    required String idempotencyKey,
    void Function(int sent, int total)? onProgress,
    bool Function()? isCancelled,
    int chunkBytes = 2 * 1024 * 1024,
    Duration timeoutPerChunk = const Duration(minutes: 2),
  }) async {
    if (Env.demoMode) throw const DemoModeException();
    final creds = _requireCreds();
    final fileName = source.fileName;
    final length = await source.length();
    final total = length == 0 ? 1 : (length / chunkBytes).ceil();

    // SHA-256 over the first min(length, chunkBytes) bytes. Single read at the
    // start so we don't re-read the source once per chunk just for the hash.
    final hashBytes = await source.readRange(0, math.min(length, chunkBytes));
    final fileHash = sha256.convert(hashBytes).toString();

    final queryTrue = <String, String>{
      for (final entry in commonQueryTrue.entries)
        if (entry.value == 'true') entry.key: 'true',
    };

    dynamic last;
    var sent = 0;
    onProgress?.call(0, length == 0 ? 1 : length);
    for (var i = 0; i < total; i++) {
      if (isCancelled?.call() ?? false) {
        throw const UploadCancelledException();
      }
      final start = i * chunkBytes;
      final end = math.min(start + chunkBytes, length);
      final chunk = i == 0 && length <= chunkBytes
          ? Uint8List.fromList(hashBytes)
          : await source.readRange(start, end);
      final metadata = jsonEncode({
        'totalChunks': total,
        'currentChunk': i,
        'fileHash': fileHash,
        'fileName': fileName,
        'chunkSize': chunk.length,
      });
      final uri = apiUri(creds.baseUrl, path).replace(
        queryParameters: {
          'chunk_number': '$i',
          'total_chunks': '$total',
          ...queryTrue,
        },
      );
      _log.fine(
        'uploadMultipartChunked: chunk $i/$total ($fileName, ${chunk.length}B)',
      );
      final req = http.MultipartRequest('POST', uri)
        ..followRedirects = false
        ..fields.addAll(commonFields)
        ..fields['metadata'] = metadata
        ..files.add(
          http.MultipartFile.fromBytes('file', chunk, filename: fileName),
        )
        ..headers.addAll(
          _buildHeaders(creds: creds, idempotencyKey: idempotencyKey),
        );
      final http.Response response;
      final ticket = _trust?.rejectionSerial ?? 0;
      try {
        final streamed = await _http.send(req).timeout(timeoutPerChunk);
        response = await http.Response.fromStream(
          streamed,
        ).timeout(timeoutPerChunk);
      } on TimeoutException {
        // Transport failure mid-restore → NetworkException (an ApiException)
        // so the Restore tab's `on ApiException` shows an error toast instead
        // of dead-ending on an uncaught async error. Mirrors `_sendNoRedirect`.
        throw NetworkException(
          'Upload timed out after ${timeoutPerChunk.inSeconds}s',
        );
      } on http.ClientException catch (e) {
        throw NetworkException(e.message);
      } catch (e) {
        final certificate = untrustedCertificateFrom(
          e,
          uri: uri,
          trust: _trust,
          ticket: ticket,
        );
        if (certificate != null) throw certificate;
        rethrow;
      }
      if (response.statusCode >= 300 && response.statusCode < 400) {
        throw ServerException(
          response.statusCode,
          'Unexpected redirect (Location: ${response.headers['location'] ?? '<none>'})',
        );
      }
      await _postFlight(response, creds, method: 'POST', uri: uri);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _raiseFromResponse(response);
      }
      sent += chunk.length;
      onProgress?.call(sent, length == 0 ? 1 : length);
      if (i == total - 1) {
        final body = response.body;
        if (body.isNotEmpty) last = jsonDecode(body);
      }
    }
    return last;
  }

  Future<String> _send({
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, dynamic>? body,
    String? idempotencyKey,
    String? password,
    String? oauthToken,
    Duration? timeout,
    bool unauthorizedIsAnswer = false,
  }) async {
    final creds = _requireCreds();
    var uri = apiUri(creds.baseUrl, path);
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(queryParameters: {...uri.queryParameters, ...query});
    }
    final headers = _buildHeaders(
      creds: creds,
      idempotencyKey: idempotencyKey,
      passwordBase64: password == null
          ? null
          : base64Encode(utf8.encode(password)),
      oauthPassword: oauthToken,
      contentTypeJson: body != null,
    );
    final encoded = body == null ? null : jsonEncode(body);
    final stopwatch = Stopwatch()..start();
    final captureId = _debugCaptureStore?.beginRequest(
      method: method.toUpperCase(),
      url: uri.toString(),
      headers: headers,
      requestBody: encoded,
    );
    http.Response response;
    try {
      response = await traceAsync(
        'http ${method.toUpperCase()} $path',
        () => _sendNoRedirect(
          method: method.toUpperCase(),
          uri: uri,
          headers: headers,
          body: encoded,
          timeout: timeout,
        ),
      );
    } catch (e) {
      _debugCaptureStore?.failRequest(
        captureId,
        duration: stopwatch.elapsed,
        error: e,
      );
      rethrow;
    }
    final elapsed = stopwatch.elapsed;
    // Read once. `http.Response.body` is an uncached getter that decodes the
    // bytes on every access, and this used to run it twice per request — once
    // for a capture store that drops it while capture is off — on the UI
    // isolate, for a body as large as a full `/refresh`.
    final responseBody = traceSync(
      'http.bodyDecode',
      () => response.body,
      args: {'bytes': response.bodyBytes.length},
    );
    _debugCaptureStore?.completeRequest(
      captureId,
      statusCode: response.statusCode,
      duration: elapsed,
      responseBody: responseBody,
      responseHeaders: response.headers,
    );
    await _postFlight(
      response,
      creds,
      method: method.toUpperCase(),
      uri: uri,
      unauthorizedIsAnswer: unauthorizedIsAnswer,
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return responseBody;
    }
    _raiseFromResponse(response);
  }

  /// Send a request without following redirects. Without this guard, the
  /// default `http.Client()` follows 3xx Location headers automatically and
  /// re-sends the original headers — including `X-API-Token` and
  /// `X-API-PASSWORD-BASE64` — to the redirect target. A hostile server (or
  /// one that redirects to an attacker-controlled host the attacker holds a
  /// valid TLS cert for) could harvest the bearer token and password in one
  /// hop. The Invoice Ninja API never legitimately 3xx's, so we surface a
  /// redirect as a server error instead.
  Future<http.Response> _sendNoRedirect({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
    Duration? timeout,
  }) async {
    final budget = timeout ?? _requestTimeout;
    // Aborted — not merely abandoned — when the budget runs out: `.timeout()`
    // alone stops waiting but leaves the request running, so a write that had
    // "timed out" could still reach the server after its outbox row was
    // re-queued, and its retry then did it twice.
    final abort = Completer<void>();
    // `utf8.encode` is byte-identical to `http.Request.body=` here: the JSON
    // content type already names UTF-8, and http leaves JSON types' charset
    // alone.
    final request =
        _ProbedRequest(
            method,
            uri,
            body == null ? const <int>[] : utf8.encode(body),
            abort.future,
          )
          ..followRedirects = false
          ..headers.addAll(headers);
    final ticket = _trust?.rejectionSerial ?? 0;
    try {
      final streamed = await _http.send(request).timeout(budget);
      final response = await http.Response.fromStream(streamed).timeout(budget);
      if (response.statusCode >= 300 && response.statusCode < 400) {
        // No legitimate Invoice Ninja API endpoint redirects. Either the
        // server is mis-configured or someone is trying to harvest the
        // token via a Location header. Refuse rather than chase.
        throw ServerException(
          response.statusCode,
          'Unexpected redirect (Location: ${response.headers['location'] ?? '<none>'})',
        );
      }
      return response;
    } on TimeoutException {
      // A server that accepted the socket but never (fully) responded.
      // Surface as a NetworkException like any other transport failure so
      // callers/sync treat it uniformly instead of hanging.
      if (!abort.isCompleted) abort.complete();
      throw _transportFailure(
        request,
        'Request timed out after ${budget.inSeconds}s',
      );
    } on http.ClientException catch (e) {
      throw _transportFailure(request, e.message);
    } on ServerException {
      rethrow;
    } on CloudflareChallengeException {
      // Cloudflare's "Verify you are human" in the server's place
      // (`CloudflareClearanceClient`): provably not sent, and already its
      // own type — wrapping it would lose the address the check opens.
      rethrow;
    } catch (e) {
      // A refused certificate is a handshake failure, so the request was
      // provably not sent; `untrustedCertificateFrom` names the certificate
      // (or at least drops the raw `HandshakeException` text).
      if (!request.bodyRead) {
        final certificate = untrustedCertificateFrom(
          e,
          uri: uri,
          trust: _trust,
          ticket: ticket,
        );
        if (certificate != null) throw certificate;
      }
      throw _transportFailure(request, e.toString());
    }
  }

  /// Classify a transport failure. [RequestNotSentException] only when the
  /// request provably never went out — its body was never read (the
  /// connection failed first; see [_BodyProbe]) or, on web, where that probe
  /// is blind, the drain saw the device offline right before sending
  /// ([RequestScope.offlineBeforeSend], `offlineMeansUnsent`). Anything else
  /// may have been applied by the server, so it stays a plain
  /// [NetworkException]: outcome unknown.
  NetworkException _transportFailure(_BodyProbe request, String message) {
    final notSent =
        !request.bodyRead ||
        (_offlineMeansUnsent &&
            (RequestScope.current?.offlineBeforeSend ?? false));
    return notSent
        ? RequestNotSentException(message)
        : NetworkException(message);
  }

  /// [method] + [uri] are threaded in purely so a forced logout can name the
  /// request that caused it — see the 401 branch below.
  Future<void> _postFlight(
    http.Response response,
    ApiCredentials creds, {
    required String method,
    required Uri uri,
    bool unauthorizedIsAnswer = false,
  }) async {
    _postFlightHeaders(response, creds, method: method, uri: uri);
    await _postFlightRejections(
      response,
      creds,
      method: method,
      uri: uri,
      unauthorizedIsAnswer: unauthorizedIsAnswer,
    );
  }

  /// The part of [_postFlight] that reads only the status and headers, so a
  /// response whose body is still streaming ([openStream]) gets it too. A
  /// non-2xx is always buffered first and goes through the whole
  /// [_postFlight]: the rejection checks read its body.
  void _postFlightHeaders(
    http.BaseResponse response,
    ApiCredentials creds, {
    required String method,
    required Uri uri,
  }) {
    // Any response at all means the TLS handshake with this server passed.
    _trust?.noteReached(uri.host, uri.port);
    // First, before anything below can throw: from here on the server has
    // applied this write, so a failure later in the attempt — an undecodable
    // body, the client-too-old header, a follow-up request — must not be
    // mistaken for a request that never landed (see `RequestScope`).
    if (method != 'GET' &&
        response.statusCode >= 200 &&
        response.statusCode < 300) {
      RequestScope.current?.markCommitted();
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      _onAuthenticatedResponse?.call(creds);
    }
    final appVersion = response.headers['x-app-version'];
    if (appVersion != null && _onServerVersion != null) {
      _onServerVersion(appVersion);
    }
    final minClient = response.headers['x-minimum-client-version'];
    if (minClient != null &&
        compareSemver(AppVersion.kClientVersion, minClient) < 0) {
      // Surface a global signal first so the shell can redirect to the
      // "please update" screen regardless of which screen made the call.
      _onClientTooOld?.call((
        minRequired: minClient,
        current: AppVersion.kClientVersion,
      ));
      throw ClientTooOldException(
        minRequiredVersion: minClient,
        currentVersion: AppVersion.kClientVersion,
        statusCode: response.statusCode,
      );
    }
  }

  /// The 401 / dead-token 403 half of [_postFlight]; reads the body.
  Future<void> _postFlightRejections(
    http.Response response,
    ApiCredentials creds, {
    required String method,
    required Uri uri,
    required bool unauthorizedIsAnswer,
  }) async {
    if (response.statusCode == 401 && !unauthorizedIsAnswer) {
      // Defensive: a 401 carrying `error_type: "plan_required"` is a
      // plan-gating signal, not a logged-out signal. Surface it as such
      // before triggering the unauthorized-logout machinery. The body
      // decode is conditional on a JSON content-type so we don't waste
      // a parse on text/html error pages.
      final contentType = response.headers['content-type'] ?? '';
      if (contentType.contains('application/json')) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic> &&
              decoded['error_type']?.toString().toLowerCase() ==
                  'plan_required') {
            final message =
                decoded['message']?.toString() ?? 'Plan upgrade required';
            throw PlanRequiredException(message);
          }
        } on FormatException {
          /* non-JSON body — fall through to the normal 401 path */
        }
      }
      // A permission denial is a 401 on this server too, and it says nothing
      // about the session — see [PermissionDeniedException]. Checked before
      // anything below can reach for a logout, or for the company-switch
      // rollback, which used to answer this same 401 by undoing the switch.
      final denial = _permissionDenialMessage(response, contentType);
      if (denial != null) {
        // `info`, not `warning`: an expected answer, and one a screen can get
        // on every open — it has no business filling the diagnostics log.
        _log.info('permission denied: $method ${uri.host}${uri.path}');
        throw PermissionDeniedException(denial);
      }
      // Only force logout when the 401 belongs to the *current* credential
      // set. A request issued under a credential set that has since been
      // replaced (e.g. mid-flight when the user switched companies) can come
      // back 401 because we sent the new company's token against the old
      // company's URL — that 401 says nothing about whether the live session
      // is still valid, so swallow it instead of dropping the user back to
      // /login.
      //
      // No live credentials at all is stale too: the session already ended
      // (another request's rejection), and a late answer must not log, rewrite
      // the reason, or run the logout again over a sign-in just finishing.
      var current = _credentialsListenable.value;
      var isStaleCredential = current == null || current.token != creds.token;
      var deadToken = false;
      if (!isStaleCredential) {
        final check = await _sessionCheck(creds);
        if (check == _SessionCheck.valid) {
          // The token still opens `/ping`, so this 401 refused one request,
          // not the session. On this server a dead token is a 403
          // (`TokenAuth`); a 401 is an `AuthorizationException`, and ~15 form
          // requests throw it with their own words — `UpdateTaskRequest`'s
          // translated "Insufficient permissions, or task may be locked", on
          // every timer start and stop by a user who may not edit that task,
          // signed them out, and the parked row signed them out again after
          // each sign-in.
          _log.info(
            '401 under a live session (ping OK), treated as a refusal: '
            '$method ${uri.host}${uri.path}',
          );
          final message = _jsonMessage(response, contentType);
          throw message == null
              ? const PermissionDeniedException()
              : PermissionDeniedException(message);
        }
        // Asked again: the ping takes time, and a company switch while it was
        // out makes this 401 just as stale — a logout now would end the
        // session the user just switched into.
        current = _credentialsListenable.value;
        isStaleCredential = current == null || current.token != creds.token;
        // The ping's own 403 "Invalid token" says what this 401 did not: the
        // token is dead, so the sign-in screen says so.
        deadToken = check == _SessionCheck.deadToken;
      }
      _rejectCredential(
        response,
        creds,
        current: current,
        isStaleCredential: isStaleCredential,
        method: method,
        uri: uri,
        deadToken: deadToken,
      );
    }
    // A dead token is a 403 on this server, not a 401: `TokenAuth` answers a
    // token it cannot find with 403 "Invalid token", the hosted `SetDb` with
    // 403 "Invalid Token" — and the server rotates a user's shared token on
    // their sign-in anywhere else once it is 30 days old
    // (`CompanyTokenRotator`), so this device's token dies under it. Before
    // this, the 403 fell through to a plain `ServerException`, and every
    // request after it failed with "Invalid token" forever (docs/sync.md).
    // No `/ping`: the message names the token, not one request's permission.
    if (response.statusCode == 403 &&
        !unauthorizedIsAnswer &&
        creds.token.isNotEmpty &&
        _isInvalidTokenRefusal(response)) {
      final current = _credentialsListenable.value;
      _rejectCredential(
        response,
        creds,
        current: current,
        isStaleCredential: current == null || current.token != creds.token,
        method: method,
        uri: uri,
        deadToken: true,
      );
    }
  }

  /// The end of a rejected credential — a 401 the `/ping` did not rescue, or
  /// a 403 "Invalid token": swallowed when [creds] is no longer the live
  /// credential set, else logged and handed to [_handleUnauthorized] (veto,
  /// single-flight logout). Always throws [UnauthorizedException], which an
  /// outbox drain reads as "park the row, send nothing".
  Never _rejectCredential(
    http.Response response,
    ApiCredentials creds, {
    required ApiCredentials? current,
    required bool isStaleCredential,
    required String method,
    required Uri uri,
    bool deadToken = false,
  }) {
    if (isStaleCredential) {
      // Expected race (company-switch / logout): the rejection says nothing
      // about the live session, so swallow it rather than dropping to /login.
      // Logged at `fine` (not `warning`) so it stays out of the WARNING+
      // diagnostics log; the thrown exception carries the flag so callers
      // can skip re-logging it too.
      _log.fine(
        'Discarding stale-credential ${response.statusCode} '
        '(request token no longer active)',
      );
      throw UnauthorizedException.staleCredential(
        // No live credentials: the session has already ended.
        sessionEnding: current == null ? Future.value(true) : null,
      );
    } else {
      // Fire logout detached, NOT awaited. A 401 can be raised on a request
      // issued from inside an outbox drain (`SyncRepository.drainOnce`, whose
      // future is registered in `_inFlight`). `onUnauthorized` -> `auth.logout`
      // -> `onBeforeLogout` = `sync.cancel`, and `cancel()` awaits every
      // `_inFlight` future — including the very drain blocked here. Awaiting
      // logout would close that cycle into a permanent self-deadlock. Throwing
      // `UnauthorizedException` immediately lets the drain unwind (its catch
      // parks the row without sending), the `_inFlight` slot clears, and the
      // concurrently-running `logout()` then settles `sync.cancel()` and
      // proceeds to wipe the DB — so the logout-before-wipe ordering still
      // holds. `_handleUnauthorized` coalesces parallel 401s and swallows its
      // own errors, so the detached future is safe to drop.
      //
      // Log BEFORE firing: this is the only involuntary session-ending path
      // in the app, and it used to be completely silent — a forced logout
      // showed up in the diagnostics log only as the downstream
      // `Not authenticated` failures of whatever ran next, naming neither
      // the endpoint nor the company. The query string is deliberately
      // dropped (it can carry a user's `filter=` search term) and tokens
      // are fingerprinted, never written out; the body is the single most
      // diagnostic field, since the server's own 401 message distinguishes
      // an invalid token from a permissions rejection.
      final body = response.body;
      _log.warning(
        'forced logout on ${response.statusCode}: $method ${uri.host}${uri.path} '
        'company=${creds.companyId.isEmpty ? '<unknown>' : creds.companyId} '
        'reqToken=${_tokenFingerprint(creds.token)} '
        'liveToken=${_tokenFingerprint(current?.token)} '
        'body=${body.length > 200 ? '${body.substring(0, 200)}…' : body}',
      );
      _lastSessionRejection = '$method ${uri.host}${uri.path}';
      // Sticky for one single-flight: a burst mixing 401s and 403s records
      // the dead token whichever answer landed last.
      _lastRejectionWasDeadToken =
          deadToken || (_flight != null && _lastRejectionWasDeadToken);
      // Outside this request's scope: the handling is not part of an
      // outbox row's attempt, and the rollback's heal makes requests under
      // the previous company's token that the row's scope would refuse as
      // a company switch.
      final sessionEnding = RequestScope.outside(
        () => _handleUnauthorized(creds),
      );
      throw UnauthorizedException.rejected(sessionEnding);
    }
  }

  /// Stable, non-reversible 8-char id for a token, for logs only. Enough to
  /// answer "did this request go out under the token we still hold?" without
  /// ever writing a credential to disk.
  static String _tokenFingerprint(String? t) => (t == null || t.isEmpty)
      ? '<none>'
      : sha256.convert(utf8.encode(t)).toString().substring(0, 8);

  /// [_tokenFingerprint] of the credentials in force right now.
  ///
  /// Exposed so an in-memory response cache can be scoped to the identity that
  /// produced it. The token is per **(company, user)**, and at least one
  /// endpoint narrows its result by the acting user rather than 403-ing
  /// (`POST /activities/entity` does `where('user_id', ...)` for anyone who
  /// `cannot('view', $entity)`), so a company-scoped key would let one user's
  /// response be served to another on the same install. A fingerprint rather
  /// than the token itself: caches get dumped into diagnostics, and a
  /// credential must never travel with them.
  String get credentialFingerprint => _tokenFingerprint(_creds?.token);

  /// Returns whether the session is ending over this rejection, decided when
  /// the veto answers (not when the logout finishes): false when the veto
  /// absorbed it — a company switch rolled back.
  Future<bool> _handleUnauthorized(ApiCredentials creds) {
    // Coalesce parallel 401s into a single onUnauthorized call. Clear the
    // future when it completes so a subsequent session (after re-login) can
    // trigger a fresh logout if its token also goes stale.
    //
    // The coalescing is load-bearing for the company-switch remedy, not just
    // an optimization: a rejected token is discovered by a ~14-request
    // prefetch fan-out, so many 401s land within milliseconds. Those arriving
    // while the veto runs share this future instead of re-entering it; those
    // arriving after it carry a token that is no longer live, so the
    // stale-credential branch above swallows them without reaching here.
    final pending = _flightEnding;
    if (_flight != null && pending != null) return pending;
    final ending = Completer<bool>();
    _flightEnding = ending.future;
    _flight =
        () async {
          try {
            final candidate = _onUnauthorizedCandidate;
            var shouldEnd = true;
            if (candidate != null) {
              // Fail SAFE: absorbing a 401 must be an affirmative decision, never
              // a side effect of an error. If the veto itself throws (its remedy
              // writes to the keychain), fall through to the logout rather than
              // leaving the app authenticated with a token the server rejects.
              try {
                shouldEnd = await candidate(creds);
              } catch (e, st) {
                _log.warning(
                  'onUnauthorizedCandidate threw; proceeding to logout',
                  e,
                  st,
                );
                shouldEnd = true;
              }
            }
            ending.complete(shouldEnd);
            if (!shouldEnd) return;
            await _onUnauthorized();
          } catch (e, st) {
            _log.warning('onUnauthorized threw', e, st);
          } finally {
            if (!ending.isCompleted) ending.complete(true);
          }
        }().whenComplete(() {
          _flight = null;
          _flightEnding = null;
        });
    return ending.future;
  }

  /// Whether [creds]' token still opens `GET /api/v1/ping` — asked before an
  /// unrecognised 401 is allowed to end the session. Sent straight through
  /// [_sendNoRedirect] (its answer must not re-enter this 401 handling) and
  /// outside any outbox row's scope, like [_handleUnauthorized]. Anything but
  /// a 2xx — a 401 or 403, no connection, a timeout — is not [valid], which
  /// signs the user out exactly as before; only a proof keeps the session.
  /// A 403 "Invalid token" is [_SessionCheck.deadToken], so the sign-in
  /// screen can say the token died.
  Future<_SessionCheck> _sessionCheck(ApiCredentials creds) {
    final token = creds.token;
    final check = _sessionChecks[token] ??= RequestScope.outside(() async {
      try {
        final response = await _sendNoRedirect(
          method: 'GET',
          uri: apiUri(creds.baseUrl, '/api/v1/ping'),
          headers: _buildHeaders(creds: creds, contentTypeJson: false),
        );
        if (response.statusCode >= 200 && response.statusCode < 300) {
          _onAuthenticatedResponse?.call(creds);
          return _SessionCheck.valid;
        }
        return response.statusCode == 403 && _isInvalidTokenRefusal(response)
            ? _SessionCheck.deadToken
            : _SessionCheck.refused;
      } catch (e) {
        _log.fine('session check after a 401 failed', e);
        return _SessionCheck.refused;
      }
    });
    // A block, not `=> remove(token)`: `remove` would return `check`, and
    // `whenComplete` waits for a future its callback returns — itself, here.
    return check.whenComplete(() {
      if (identical(_sessionChecks[token], check)) _sessionChecks.remove(token);
    });
  }

  /// The JSON `message` of [response], or null.
  static String? _jsonMessage(http.Response response, String contentType) {
    if (!contentType.contains('application/json')) return null;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final message = decoded['message'];
      return message is String && message.trim().isNotEmpty
          ? message.trim()
          : null;
    } on FormatException {
      return null;
    }
  }

  /// Whether a 403 is the server refusing the token itself ([kInvalidTokenMessage],
  /// either casing) rather than one request.
  static bool _isInvalidTokenRefusal(http.Response response) =>
      _jsonMessage(
        response,
        response.headers['content-type'] ?? '',
      )?.toLowerCase() ==
      kInvalidTokenMessage;

  /// The server's message when a 401 is a permission denial rather than a
  /// rejected session, else null. Exact match on the one message a policy or
  /// `authorize()` failure produces; a 401 that says anything else — or
  /// nothing parseable — stays a 401.
  static String? _permissionDenialMessage(
    http.Response response,
    String contentType,
  ) {
    if (!contentType.contains('application/json')) return null;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final message = decoded['message'];
      if (message is! String) return null;
      return message.trim().toLowerCase() == kPermissionDeniedMessage
          ? message.trim()
          : null;
    } on FormatException {
      return null;
    }
  }

  Never _raiseFromResponse(http.Response response) {
    final status = response.statusCode;
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      /* non-JSON body */
    }
    // Phase 17: surface the response body when the server returned a
    // non-JSON 5xx (PHP stack trace, Symfony error page, etc.) so the
    // user sees the actual cause instead of a bare "HTTP 500". JSON
    // `{"message": "..."}` responses already had a message; keep that
    // path unchanged. Truncate the inline preview to keep banners
    // readable; the full body still lands in the diagnostics log via
    // the _log.warning below.
    String message;
    if (json?['message'] != null) {
      message = json!['message'].toString();
    } else if (status >= 500 && response.body.isNotEmpty) {
      final body = response.body;
      final preview = body.length > 240 ? '${body.substring(0, 240)}…' : body;
      message = '${response.reasonPhrase ?? 'HTTP $status'} — $preview';
    } else {
      message = response.reasonPhrase ?? 'HTTP $status';
    }
    // Log the full body (capped) for diagnostics-log capture — lets the
    // user pull a server-side stack trace from Settings → Advanced →
    // System Logs without copy-pasting from the banner. Skip when the
    // server gave us a clean JSON message (already covered by the
    // banner). Cap at 4 KB so a runaway HTML dump doesn't bloat the
    // on-disk log.
    if (status >= 500 && json?['message'] == null && response.body.isNotEmpty) {
      final body = response.body;
      final capped = body.length > 4096 ? '${body.substring(0, 4096)}…' : body;
      _log.warning('HTTP $status from ${response.request?.url}: $capped');
    }

    final errorType = json?['error_type']?.toString().toLowerCase();
    switch (status) {
      case 400:
        // Invoice Ninja overloads 400 for two conditions that are NOT generic
        // client errors, and both are identified by the message body because
        // the server sends no machine-readable discriminator:
        //
        //  * `ModelNotFoundException` — the entity is gone. The framework
        //    default would be 404, but `app/Exceptions/Handler.php` renders it
        //    as 400 (`"No query results for model [App\Models\Quote] <id>"`).
        //  * `ChecksEntityStatus::disallowUpdate()` — the record is
        //    soft-deleted (`is_deleted = true`) and must be restored first.
        //
        // Both strings are hardcoded English literals server-side (not
        // `ctrans`), so they're locale-stable. If a future server build adds
        // an `error_type`, prefer it and drop these sniffs.
        final lower = message.toLowerCase();
        if (lower.contains(kEntityMissingMessageFragment)) {
          throw NotFoundException(message);
        }
        if (lower.contains(kRecordDeletedMessageFragment)) {
          throw RecordDeletedException(message);
        }
        throw ServerException(status, message);
      case 402:
        // RFC 7231 Payment Required. The cleanest signal for plan-gated
        // endpoints — when the server flips to emitting it, no further
        // client changes needed.
        throw PlanRequiredException(message);
      case 403:
        final isPasswordRequired =
            message.toLowerCase().contains('password') ||
            errorType?.contains('password') == true;
        if (isPasswordRequired) {
          throw const PasswordRequiredException();
        }
        // Authoritative plan-required signal: parallel to the password
        // sniff above, the server can mark a 403 with `error_type:
        // "plan_required"` to distinguish "you're on the wrong plan"
        // from "you're not authorized for this resource".
        if (errorType == 'plan_required') {
          throw PlanRequiredException(message);
        }
        throw ServerException(status, message, json);
      case 412:
        // Invoice Ninja signals "password-protected route — resend with
        // X-API-PASSWORD-BASE64" via 412 Precondition Failed (body is
        // `{"message":"Invalid Password","errors":{}}`). Matches the
        // legacy admin-portal `'$error'.contains('412')` convention; the
        // 403 branch above stays as a defensive sniff in case a future
        // server build flips back. The User Details flow specifically
        // routes around this by reading from /refresh; this mapping
        // covers any future call site that hits a password-protected
        // endpoint directly.
        throw const PasswordRequiredException();
      case 404:
        // NOT "entity missing" on this server. Invoice Ninja emits 404 only
        // from `NotFoundHttpException` / `MethodNotAllowedHttpException`
        // (`{"message":"Route does not exist"}` / `"Method not supported for
        // this route"`) — i.e. *we* built a bad URL or verb. Entity-missing
        // arrives as a 400 (see the `case 400` sniff above).
        //
        // This used to map to NotFoundException, which told the user "the
        // record was deleted on the server" and — if they took the sheet's
        // only forward option, Discard — hard-deleted their local row via
        // `deleteLocalRecord`. A client-side routing bug must never destroy
        // user data, so a bare 404 is now a plain permanent 4xx: the row dies
        // into the Outbox with the server's message intact.
        throw ServerException(status, message);
      case 409:
        throw ConflictException(message, json);
      case 422:
        final raw = json?['errors'];
        final fieldErrors = <String, List<String>>{};
        if (raw is Map<String, dynamic>) {
          for (final entry in raw.entries) {
            final v = entry.value;
            if (v is List) {
              fieldErrors[entry.key] = v.map((e) => e.toString()).toList();
            } else if (v is String) {
              fieldErrors[entry.key] = [v];
            }
          }
        }
        throw ValidationException(message, fieldErrors, body: json);
      case 429:
        final retryAfterHeader = response.headers['retry-after'];
        Duration? retryAfter;
        if (retryAfterHeader != null) {
          final secs = int.tryParse(retryAfterHeader);
          if (secs != null) retryAfter = Duration(seconds: secs);
        }
        throw RateLimitedException(
          retryAfter: retryAfter,
          message: message,
          body: json,
        );
      default:
        if (status >= 500) throw ServerException(status, message);
        throw ServerException(status, message);
    }
  }

  Map<String, String> _buildHeaders({
    required ApiCredentials creds,
    String? idempotencyKey,
    String? passwordBase64,
    String? oauthPassword,
    bool contentTypeJson = false,
  }) {
    return {
      'Accept': 'application/json',
      if (contentTypeJson) 'Content-Type': 'application/json; charset=UTF-8',
      'X-API-Token': creds.token,
      'X-CLIENT-PLATFORM': Env.clientPlatform,
      'X-CLIENT-VERSION': AppVersion.kClientVersion,
      'X-Requested-With': 'com.invoiceninja.admin',
      if (creds.isHosted && creds.apiSecret.isNotEmpty)
        'X-API-SECRET': creds.apiSecret,
      if (idempotencyKey != null && _sendIdempotencyKey)
        'Idempotency-Key': idempotencyKey,
      if (passwordBase64 != null) 'X-API-PASSWORD-BASE64': passwordBase64,
      if (oauthPassword != null) 'X-API-OAUTH-PASSWORD': oauthPassword,
    };
  }

  /// The credential a password-protected request carries: the cached
  /// password, or a cached OAuth token (Apple's identity token), or — for an
  /// OAuth user the server lets through without one ([PasswordCache.isExempt])
  /// — nothing at all. Throws [PasswordRequiredException] when none of those
  /// holds, so the UI can prompt and retry. A 412 on an exempt send takes the
  /// same prompt path, so the server stays the arbiter.
  ({String? password, String? oauthToken}) _protectedCredential() {
    final password = _passwordCache.read();
    final oauthToken = password == null
        ? _passwordCache.readOAuthToken()
        : null;
    if (password == null && oauthToken == null && !_passwordCache.isExempt) {
      throw const PasswordRequiredException();
    }
    return (password: password, oauthToken: oauthToken);
  }

  ApiCredentials _requireCreds() {
    final c = _creds;
    if (c == null || !c.isAuthenticated) {
      throw const UnauthorizedException('Not authenticated');
    }
    // An outbox row's request goes out under its OWN company's token or not
    // at all. The drain checks the active company before each row, but a
    // switch can land after that check — while the row is being marked in
    // flight, or between a handler's two requests — and these credentials
    // are the LIVE ones, so the row would have been sent under the other
    // workspace's token. Nothing has been sent when this throws; the drain
    // puts the row back for its own company.
    final scope = RequestScope.current;
    if (scope != null &&
        scope.companyId.isNotEmpty &&
        c.companyId.isNotEmpty &&
        scope.companyId != c.companyId) {
      throw CompanySwitchedException(
        expected: scope.companyId,
        active: c.companyId,
        entityType: 'an outbox request',
      );
    }
    return c;
  }

  // Bodies at or under this size decode synchronously on the main isolate.
  // For small payloads (e.g. a `per_page=50` list page) the `compute()`
  // isolate-spawn cost dwarfs the actual `jsonDecode` time, and a burst of
  // concurrent spawns (sidebar prefetch) starves each other past
  // [_decodeTimeout]. Larger bodies still go off-isolate with the guard.
  static const _kInlineDecodeMaxBytes = 256 * 1024;

  // Parse a response body off the main isolate with a hard timeout.
  // Why: a pathological JSON payload (multi-MB, deeply nested) can hang the
  // worker indefinitely; without a ceiling, the calling list view spins
  // forever and the user has to kill the app.
  Future<dynamic> _decodeBody(String body) async {
    if (identical(_decoder, _defaultDecoder) &&
        body.length <= _kInlineDecodeMaxBytes) {
      // Small body + default decoder: skip the compute() isolate hop
      // entirely — synchronous decode is faster than the spawn and can't
      // contend. An injected decoder (tests) always falls through to the
      // timeout-guarded path below regardless of size.
      return traceSync(
        'json.decode',
        () => _decodeJson(body),
        args: {'chars': body.length, 'on': 'ui'},
      );
    }
    try {
      return await traceAsync(
        'json.decode',
        () => _decoder(body).timeout(_decodeTimeout),
        args: {'chars': body.length, 'on': 'isolate'},
      );
    } on TimeoutException {
      throw const NetworkException('Response parse timed out');
    }
  }

  static Future<dynamic> _defaultDecoder(String body) =>
      compute(_decodeJson, body);
}

dynamic _decodeJson(String body) => jsonDecode(body);

/// Result of [ApiClient.postRawOrPending]: either the finished binary
/// ([bytes] non-null) or a "still processing, poll again" signal
/// ([isPending] true). Never both.
class RawOrPending {
  const RawOrPending.ready(this.bytes, {this.contentType}) : isPending = false;
  const RawOrPending.pending()
    : bytes = null,
      contentType = null,
      isPending = true;

  final Uint8List? bytes;

  /// The response's media type, lower-cased and without parameters. Set only
  /// when [bytes] is.
  final String? contentType;
  final bool isPending;
}

/// A request body that is already JSON text, sent as it is. The assistant's
/// conversation is spliced from the model's blocks exactly as they arrived,
/// and encoding it again would rebuild them.
class RawJson {
  const RawJson(this.text);
  final String text;
}

String _encodeBody(Object body) =>
    body is RawJson ? body.text : jsonEncode(body);

/// A response handed back whole by [ApiClient.postJsonRaw], 2xx or not.
class ApiRawResponse {
  ApiRawResponse._(this.statusCode, this.headers, this.text);

  final int statusCode;
  final Map<String, String> headers;

  /// The body as text, undecoded.
  final String text;

  bool get isSuccess => statusCode >= 200 && statusCode < 300;

  /// The body decoded as JSON, or null when it is empty or not JSON (an HTML
  /// error page from a proxy).
  late final Object? json = () {
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }();

  /// The server's machine-readable reason (`{"error_type": "..."}`),
  /// lower-cased, or null.
  String? get errorType {
    final body = json;
    if (body is! Map) return null;
    return body['error_type']?.toString().toLowerCase();
  }

  /// The server's `message`, or null.
  String? get message {
    final body = json;
    if (body is! Map) return null;
    return body['message']?.toString();
  }

  /// `Retry-After` in seconds, when the server sent one.
  Duration? get retryAfter {
    final secs = int.tryParse(headers['retry-after'] ?? '');
    return secs == null ? null : Duration(seconds: secs);
  }
}

/// What [ApiClient.openStream] got back.
sealed class ApiStreamResult {
  const ApiStreamResult();
}

/// A 2xx: the body is streaming.
final class ApiStreamOpened extends ApiStreamResult {
  const ApiStreamOpened._(this.headers, this.body, this._cancel);

  final Map<String, String> headers;

  /// The body's bytes. Fails with [NetworkException] on silence or a broken
  /// link.
  final Stream<List<int>> body;

  final void Function() _cancel;

  /// Abort the request; the body then ends without an error. Safe to call
  /// before anyone listens to [body], more than once, and after it ended.
  /// Cancelling a subscription to [body] aborts the request too.
  void cancel() => _cancel();
}

/// A non-2xx the session survived; [response] carries the status, the
/// `error_type` and `Retry-After`.
final class ApiStreamRefused extends ApiStreamResult {
  const ApiStreamRefused(this.response);

  final ApiRawResponse response;
}

/// Records whether the transport has started reading a request's body.
///
/// `IOClient` opens the connection — DNS, TCP, TLS — BEFORE it reads the
/// body, so a failure while [bodyRead] is still false proves nothing reached
/// the server: the one signal about a transport failure that can't be
/// mistaken. `BrowserClient` reads the body before calling `fetch`, so on web
/// it is always true and every failure stays "outcome unknown", which is the
/// conservative answer.
///
/// A write's body being read also marks the [RequestScope] it was created in
/// ([RequestScope.markWriteSent]) — captured at construction, so the mark
/// does not depend on which zone the transport happens to listen from.
mixin _BodyProbe on http.BaseRequest {
  bool _bodyRead = false;
  final RequestScope? _scope = RequestScope.current;

  bool get bodyRead => _bodyRead;

  http.ByteStream _probed(Stream<List<int>> body) => http.ByteStream(
    Stream<List<int>>.multi((controller) {
      _bodyRead = true;
      if (method != 'GET') _scope?.markWriteSent();
      controller.addStream(body).whenComplete(controller.close);
    }),
  );
}

/// The JSON / raw request `_sendNoRedirect` sends: an `http.Request`
/// equivalent that can be aborted and knows whether it was sent.
class _ProbedRequest extends http.BaseRequest with http.Abortable, _BodyProbe {
  _ProbedRequest(super.method, super.url, this._body, this.abortTrigger) {
    contentLength = _body.length;
  }

  final List<int> _body;

  @override
  final Future<void>? abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return _probed(
      _body.isEmpty ? const Stream<List<int>>.empty() : Stream.value(_body),
    );
  }
}

/// [http.MultipartRequest] that can be aborted and knows whether it was sent.
class _ProbedMultipartRequest extends http.MultipartRequest
    with http.Abortable, _BodyProbe {
  _ProbedMultipartRequest(super.method, super.url, this.abortTrigger);

  @override
  final Future<void>? abortTrigger;

  @override
  http.ByteStream finalize() => _probed(super.finalize());
}

/// What `GET /api/v1/ping` said about a token ([ApiClient._sessionCheck]).
enum _SessionCheck {
  /// A 2xx: the token works.
  valid,

  /// A 403 "Invalid token": the server no longer knows it.
  deadToken,

  /// Anything else — another status, no connection, a timeout.
  refused,
}
