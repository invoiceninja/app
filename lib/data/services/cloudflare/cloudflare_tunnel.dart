import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A browser that passed a Cloudflare zone's check, sending the app's
/// requests itself (invoiceninja/invoiceninja#13484,
/// docs/cloudflare-challenge.md).
///
/// For a zone that refuses the replayed clearance — Bot Fight Mode scores the
/// connection, and `dart:io`'s TLS handshake and headers are not the web
/// view's — the request is run with `fetch()` inside a hidden web view on the
/// server's origin, so Cloudflare sees the browser it cleared. The web view
/// shares its cookie store with the check screen's, so the clearance the
/// user earned there is the one it sends.
///
/// Implemented by the UI layer (`cloudflare_tunnel_view.dart`), which owns
/// the web view; the data layer only sends through it.
abstract class CloudflareTunnel {
  /// Sends [request] with [body] (its finalized bytes; empty for none)
  /// through the web view and returns the server's answer. Throws
  /// `CloudflareChallengeException` when the web view itself is challenged
  /// (its clearance expired), and `http.ClientException` when the request
  /// may have left but no answer came back, as `dart:io` would.
  Future<http.StreamedResponse> send(http.BaseRequest request, Uint8List body);

  /// The user passed the check again: load the page afresh with the new
  /// clearance.
  void reload();

  /// Fails anything in flight and lets the web view go.
  void close();
}

/// Opens a [CloudflareTunnel] on the server at [url] (any request URL there:
/// the page it loads is `cloudflareCheckUrl(url)`), or null where this
/// device has no web view that can run one (the web, Linux, Windows).
typedef CloudflareTunnelOpener = CloudflareTunnel? Function(Uri url);
