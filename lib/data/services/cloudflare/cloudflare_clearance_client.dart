import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance.dart';
import 'package:admin/data/services/cloudflare/cloudflare_tunnel.dart';

/// The app's transport for a server behind a Cloudflare zone that challenges
/// visitors (invoiceninja/invoiceninja#13484, docs/cloudflare-challenge.md).
/// Wraps the client both `ApiClient` and `AuthService` send through, so
/// login, `/refresh`, the outbox and file transfers all get it.
///
/// * **A challenge is recognised here** ([isCloudflareChallenge]), before
///   anything reads the HTML page as JSON or a 403 as a refusal: the request
///   fails as [CloudflareChallengeException], a `RequestNotSentException` —
///   Cloudflare never forwarded it, so the outbox re-parks it untouched — and
///   the store learns the origin is waiting.
/// * **While an origin waits, requests fail at once** without reaching
///   Cloudflare, but for one real probe every
///   [CloudflareClearanceStore.probeEvery]: a queue of edits is not a burst
///   of challenged requests, and a network the zone allows is still noticed.
/// * **A passed check is replayed**: the web view's Cloudflare cookies and its
///   exact User-Agent go on every request to that origin. Nothing is added
///   for an origin without one, so hosted Invoice Ninja and every
///   unchallenged server see the app as before.
/// * **A dead clearance is dropped, not retried** — only the one the request
///   actually carried, so a slow request that left before a new check passed
///   cannot throw the new clearance away.
/// * **A zone that refuses the replay is served through a tunnel**: the same
///   request is sent again with `fetch()` inside a hidden web view that shares
///   the check's cookies ([CloudflareTunnel]), and every later request to the
///   origin goes that way. Safe to send again: Cloudflare never forwarded the
///   refused one.
class CloudflareClearanceClient extends http.BaseClient {
  CloudflareClearanceClient(this._inner, this._store);

  final http.Client _inner;
  final CloudflareClearanceStore _store;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url;
    final waiting = _store.outstandingFor(url);
    if (waiting != null && !_store.mayProbe(url)) {
      throw CloudflareChallengeException(
        url: url,
        statusCode: 0,
        rayId: waiting.rayId,
      );
    }
    final tunnel = _store.tunnelFor(url);
    if (tunnel != null) {
      return _viaTunnel(tunnel, request, await request.finalize().toBytes());
    }
    final clearance = _store.clearanceFor(url);
    // Kept only where a refusal could send it again through a tunnel: a
    // replayed clearance on a device that has one.
    Uint8List? body;
    var outgoing = request;
    if (clearance != null) {
      if (_store.canTunnel) {
        body = await request.finalize().toBytes();
        outgoing = copyRequest(request, body);
      }
      outgoing.headers['user-agent'] = clearance.userAgent;
      final replay = clearance.cookieHeader;
      if (replay.isNotEmpty) {
        final existing = outgoing.headers['cookie'];
        outgoing.headers['cookie'] = existing == null || existing.isEmpty
            ? replay
            : '$existing; $replay';
      }
    }
    final response = await _inner.send(outgoing);
    if (isCloudflareChallenge(response.headers)) {
      // The page is HTML nobody will read; let the connection go.
      await response.stream.drain<void>().catchError((_) {});
      final rayId = response.headers['cf-ray'];
      _store.noteChallenge(url, sent: clearance, rayId: rayId);
      if (body != null &&
          _store.outstandingFor(url)?.wait == CloudflareWait.refused) {
        final opened = _store.openTunnel(url);
        if (opened != null) return _viaTunnel(opened, request, body);
      }
      throw CloudflareChallengeException(
        url: url,
        statusCode: response.statusCode,
        rayId: rayId,
      );
    }
    _store.noteReached(url, sent: clearance);
    if (clearance != null) {
      _store.noteResponseCookies(
        url,
        clearance,
        splitSetCookieHeader(response.headers['set-cookie']),
      );
    }
    return response;
  }

  Future<http.StreamedResponse> _viaTunnel(
    CloudflareTunnel tunnel,
    http.BaseRequest request,
    Uint8List body,
  ) async {
    final url = request.url;
    final http.StreamedResponse response;
    try {
      response = await tunnel.send(request, body);
    } on CloudflareChallengeException catch (e) {
      // The tunnel's own page is the challenge: its clearance lapsed.
      _store.noteTunnelChallenge(url, rayId: e.rayId);
      rethrow;
    }
    if (isCloudflareChallenge(response.headers)) {
      await response.stream.drain<void>().catchError((_) {});
      final rayId = response.headers['cf-ray'];
      _store.noteTunnelChallenge(url, rayId: rayId);
      throw CloudflareChallengeException(
        url: url,
        statusCode: response.statusCode,
        rayId: rayId,
      );
    }
    _store.noteReached(url);
    return response;
  }

  @override
  void close() {
    _inner.close();
  }
}

/// [request] again, as a plain request carrying [body] — its finalized bytes
/// — so it can be sent a second time. Headers are copied after `finalize()`,
/// which is where a multipart request sets its boundary.
http.Request copyRequest(http.BaseRequest request, Uint8List body) {
  final copy = http.Request(request.method, request.url)
    ..followRedirects = request.followRedirects
    ..maxRedirects = request.maxRedirects
    ..persistentConnection = request.persistentConnection
    ..headers.addAll(request.headers);
  if (body.isNotEmpty) copy.bodyBytes = body;
  // `bodyBytes` adds a charset to a text content type; keep the original.
  final type = request.headers['content-type'];
  if (type != null) copy.headers['content-type'] = type;
  return copy;
}
