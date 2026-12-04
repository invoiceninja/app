import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance.dart';
import 'package:admin/data/services/cloudflare/cloudflare_tunnel.dart';
import 'package:admin/ui/core/widgets/cloudflare_check.dart';

final _log = Logger('CloudflareTunnel');

/// Opens a [WebViewCloudflareTunnel] where `webview_flutter` runs — iOS,
/// Android and macOS — and nothing elsewhere: the web holds the clearance
/// itself, Linux has no web view, and WebView2 on Windows keeps the replay
/// (docs/cloudflare-challenge.md).
CloudflareTunnelOpener? cloudflareTunnelOpener() {
  if (kIsWeb) return null;
  if (defaultTargetPlatform != TargetPlatform.iOS &&
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.macOS) {
    return null;
  }
  return (url) => WebViewCloudflareTunnel(cloudflareCheckUrl(url));
}

/// Headers a page's `fetch()` may not set, which the web view sends itself
/// (its own User-Agent and cookies are the point), or which name a transport
/// detail of the Dart request.
const _kBrowserOwnedHeaders = {
  'user-agent',
  'cookie',
  'content-length',
  'host',
  'connection',
  'accept-encoding',
  'keep-alive',
  'transfer-encoding',
};

/// How long a request waits for the page to be ready, and for its answer.
const _kReadyTimeout = Duration(seconds: 45);
const _kAnswerTimeout = Duration(seconds: 130);

/// The page's side of the tunnel: `window.__inTunnel(id, method, url,
/// headers, body)` runs the request with `fetch()` on the page's own origin —
/// its cookies, its User-Agent, its TLS — and posts `{id, status, headers,
/// body}` (body base64) or `{id, error}` back on the `INTunnel` channel.
/// Redirects are not followed (`ApiClient` sends without), and an
/// `opaqueredirect` answer is reported as a 302. Defined once per page;
/// sent before every call, since a reload drops it.
const String _kBridgeScript = r'''
(function () {
  if (window.__inTunnel) return;
  function toB64(buf) {
    var bytes = new Uint8Array(buf), s = '', step = 0x8000;
    for (var i = 0; i < bytes.length; i += step) {
      s += String.fromCharCode.apply(null, bytes.subarray(i, i + step));
    }
    return btoa(s);
  }
  function fromB64(s) {
    var bin = atob(s), out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }
  function post(message) { INTunnel.postMessage(JSON.stringify(message)); }
  window.__inTunnel = function (id, method, url, headers, body) {
    var abort = new AbortController();
    var timer = setTimeout(function () { abort.abort(); }, 120000);
    var init = {
      method: method, headers: headers, credentials: 'include',
      redirect: 'manual', cache: 'no-store', signal: abort.signal
    };
    if (body !== null) init.body = fromB64(body);
    fetch(url, init).then(function (r) {
      return r.arrayBuffer().then(function (buf) {
        var h = [];
        r.headers.forEach(function (v, k) { h.push([k, v]); });
        post({
          id: id,
          status: r.type === 'opaqueredirect' ? 302 : r.status,
          reason: r.statusText,
          headers: h,
          body: toB64(buf)
        });
      });
    }).catch(function (e) {
      post({ id: id, error: String(e) });
    }).then(function () { clearTimeout(timer); });
  };
})();
''';

/// One answer from the page, as the bridge posts it.
@visibleForTesting
class CloudflareTunnelAnswer {
  const CloudflareTunnelAnswer({
    required this.id,
    this.status,
    this.reason,
    this.headers = const {},
    this.body,
    this.error,
  });

  final String id;
  final int? status;
  final String? reason;

  /// Lower-cased names; a name the page saw twice is joined with `, `, as
  /// `package:http` folds them.
  final Map<String, String> headers;
  final Uint8List? body;
  final String? error;

  /// [message] as the `INTunnel` channel delivers it; null for anything else.
  static CloudflareTunnelAnswer? parse(String message) {
    final Object? decoded;
    try {
      decoded = jsonDecode(message);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final id = decoded['id'];
    if (id is! String) return null;
    final error = decoded['error'];
    if (error != null) return CloudflareTunnelAnswer(id: id, error: '$error');
    final status = decoded['status'];
    if (status is! int) return null;
    final headers = <String, String>{};
    final raw = decoded['headers'];
    if (raw is List) {
      for (final pair in raw) {
        if (pair is! List || pair.length != 2) continue;
        final name = '${pair[0]}'.toLowerCase();
        final value = '${pair[1]}';
        headers[name] = headers.containsKey(name)
            ? '${headers[name]}, $value'
            : value;
      }
    }
    final Uint8List body;
    try {
      body = base64Decode('${decoded['body'] ?? ''}');
    } on FormatException {
      return null;
    }
    return CloudflareTunnelAnswer(
      id: id,
      status: status,
      reason: decoded['reason'] is String ? decoded['reason'] as String : null,
      headers: headers,
      body: body,
    );
  }
}

/// What the tunnel's page came to once a load finished.
enum _TunnelPage { ready, challenge, failed }

/// The JavaScript that sends one request through the page: the bridge, then
/// the call. Every argument goes through `jsonEncode`, so nothing in a URL,
/// header or body can break out of its string.
@visibleForTesting
String cloudflareTunnelCall(
  String id,
  http.BaseRequest request,
  Uint8List body,
) {
  final headers = <String, String>{
    for (final e in request.headers.entries)
      if (!_kBrowserOwnedHeaders.contains(e.key.toLowerCase())) e.key: e.value,
  };
  final sendsBody =
      body.isNotEmpty && request.method != 'GET' && request.method != 'HEAD';
  return '$_kBridgeScript\nwindow.__inTunnel('
      '${jsonEncode(id)}, ${jsonEncode(request.method)}, '
      '${jsonEncode(request.url.toString())}, ${jsonEncode(headers)}, '
      '${sendsBody ? jsonEncode(base64Encode(body)) : 'null'});';
}

/// A hidden `webview_flutter` web view on the server's `/api/v1/ping`, sending
/// the app's requests with `fetch()` (see [CloudflareTunnel]). Kept mounted,
/// one pixel and under the app, by [CloudflareTunnelLayer]: a WKWebView
/// outside any window can stop running its script.
///
/// Its cookies are the check screen's — iOS and macOS share the default
/// `WKWebsiteDataStore`, Android one `CookieManager` — so the clearance the
/// user earned there is the one it sends.
class WebViewCloudflareTunnel implements CloudflareTunnel {
  WebViewCloudflareTunnel(this._page) {
    _web
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('INTunnel', onMessageReceived: _onAnswer)
      ..setNavigationDelegate(
        NavigationDelegate(
          // The main frame stays on the server; the challenge's own frame
          // (should the clearance lapse) is Cloudflare's.
          onNavigationRequest: (request) =>
              !request.isMainFrame || _sameOrigin(request.url)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageStarted: (_) => _ready = null,
          onPageFinished: (_) => unawaited(_look()),
          onWebResourceError: (error) {
            if (!(error.isForMainFrame ?? false)) return;
            // WebKit's reports of a load another replaced (Cloudflare's
            // redirect after a check) are not a failure.
            if (error.errorCode == -999 || error.errorCode == 102) return;
            _log.fine('The tunnel page did not load: ${error.description}');
            _settle(_TunnelPage.failed);
          },
        ),
      );
    final platform = _web.platform;
    if (platform is AndroidWebViewController) {
      unawaited(
        AndroidWebViewCookieManager(
          const PlatformWebViewCookieManagerCreationParams(),
        ).setAcceptThirdPartyCookies(platform, true),
      );
    }
    unawaited(_web.loadRequest(_page));
  }

  final Uri _page;
  final _web = WebViewController();
  final Map<String, Completer<CloudflareTunnelAnswer>> _pending = {};

  /// Request ids no frame can guess: on iOS a script channel is reachable
  /// from every frame, Cloudflare's challenge frame included, so a
  /// predictable id would let one answer for the server.
  final _random = Random.secure();
  String _newId() => [
    for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16),
  ].join();
  bool _closed = false;

  /// What the page came to once loaded; null while a load is in progress.
  Completer<_TunnelPage>? _ready;
  final List<Completer<_TunnelPage>> _waiters = [];

  bool _sameOrigin(String address) {
    try {
      return Uri.parse(address).origin == _page.origin;
    } on Object {
      return false;
    }
  }

  /// Reads the page once it finished loading: ready, or the challenge.
  Future<void> _look() async {
    for (var i = 0; i < 6 && !_closed; i++) {
      try {
        final page = CloudflarePageState.parse(
          await _web.runJavaScriptReturningResult(CloudflarePageState.script),
        );
        if (page != null && page.origin == _page.origin && page.loaded) {
          _settle(page.challenge ? _TunnelPage.challenge : _TunnelPage.ready);
          return;
        }
      } on Object catch (e) {
        _log.fine('Reading the tunnel page: $e');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  void _settle(_TunnelPage state) {
    _ready = Completer<_TunnelPage>()..complete(state);
    for (final w in _waiters) {
      if (!w.isCompleted) w.complete(state);
    }
    _waiters.clear();
  }

  Future<_TunnelPage> _whenReady() async {
    final ready = _ready;
    if (ready != null && ready.isCompleted) {
      final state = await ready.future;
      if (state != _TunnelPage.failed) return state;
      // The last load failed (offline, say): try the page again.
      reload();
    }
    final waiter = Completer<_TunnelPage>();
    _waiters.add(waiter);
    return waiter.future.timeout(
      _kReadyTimeout,
      onTimeout: () => _TunnelPage.failed,
    );
  }

  void _onAnswer(JavaScriptMessage message) {
    final answer = CloudflareTunnelAnswer.parse(message.message);
    if (answer == null) return;
    final pending = _pending.remove(answer.id);
    if (pending != null && !pending.isCompleted) pending.complete(answer);
  }

  @override
  Future<http.StreamedResponse> send(
    http.BaseRequest request,
    Uint8List body,
  ) async {
    final url = request.url;
    if (_closed) throw http.ClientException('The tunnel is closed', url);
    switch (await _whenReady()) {
      case _TunnelPage.ready:
        break;
      case _TunnelPage.challenge:
        // The web view's own clearance lapsed: the request was not sent, and
        // the user passes the check again.
        throw CloudflareChallengeException(url: url, statusCode: 0);
      case _TunnelPage.failed:
        throw RequestNotSentException(
          'The Cloudflare tunnel page did not load for ${url.host}',
        );
    }
    final id = _newId();
    final answer = Completer<CloudflareTunnelAnswer>();
    _pending[id] = answer;
    try {
      await _web.runJavaScript(cloudflareTunnelCall(id, request, body));
    } on Object catch (e) {
      _pending.remove(id);
      // The script did not run, so neither did the fetch.
      throw RequestNotSentException('The tunnel could not send: $e');
    }
    final CloudflareTunnelAnswer got;
    try {
      got = await answer.future.timeout(_kAnswerTimeout);
    } on TimeoutException {
      _pending.remove(id);
      throw http.ClientException('No answer through the tunnel', url);
    }
    final error = got.error;
    if (error != null) throw http.ClientException(error, url);
    final bytes = got.body ?? Uint8List(0);
    return http.StreamedResponse(
      Stream.value(bytes),
      got.status!,
      contentLength: bytes.length,
      request: request,
      headers: got.headers,
      reasonPhrase: got.reason,
    );
  }

  @override
  void reload() {
    if (_closed) return;
    _ready = null;
    unawaited(_web.loadRequest(_page));
  }

  @override
  void close() {
    _closed = true;
    for (final p in _pending.values) {
      if (!p.isCompleted) {
        p.complete(const CloudflareTunnelAnswer(id: '', error: 'closed'));
      }
    }
    _pending.clear();
    _settle(_TunnelPage.failed);
  }

  /// The web view, for [CloudflareTunnelLayer] to keep mounted.
  Widget build(BuildContext context) => WebViewWidget(controller: _web);
}

/// Keeps every open tunnel's web view mounted: one pixel in the top corner,
/// painted under the app (put it first in the root `Stack`), out of hit
/// testing and the semantics tree. Empty when no tunnel is open.
class CloudflareTunnelLayer extends StatelessWidget {
  const CloudflareTunnelLayer({super.key, required this.store});

  final CloudflareClearanceStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final views = [
        for (final t in store.tunnels)
          if (t is WebViewCloudflareTunnel)
            SizedBox(width: 1, height: 1, child: t.build(context)),
      ];
      if (views.isEmpty) return const SizedBox.shrink();
      return IgnorePointer(
        child: ExcludeSemantics(
          child: Column(mainAxisSize: MainAxisSize.min, children: views),
        ),
      );
    },
  );
}
