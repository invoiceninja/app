import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance_client.dart';
import 'package:admin/data/services/cloudflare/cloudflare_tunnel.dart';

/// A zone that refuses the replayed clearance (Bot Fight Mode scores the
/// connection) is served through a web view that sends the requests itself
/// (invoiceninja/invoiceninja#13484, docs/cloudflare-challenge.md).
class _FakeTunnel implements CloudflareTunnel {
  _FakeTunnel(this.answer);

  http.Response Function(http.BaseRequest request, Uint8List body) answer;
  final sent = <(String, Uri, String)>[];
  var reloads = 0;
  var closed = false;
  Object? throwOnSend;

  @override
  Future<http.StreamedResponse> send(
    http.BaseRequest request,
    Uint8List body,
  ) async {
    final thrown = throwOnSend;
    if (thrown != null) throw thrown;
    sent.add((request.method, request.url, utf8.decode(body)));
    final r = answer(request, body);
    return http.StreamedResponse(
      Stream.value(r.bodyBytes),
      r.statusCode,
      headers: r.headers,
      request: request,
    );
  }

  @override
  void reload() => reloads++;

  @override
  void close() => closed = true;
}

void main() {
  const server = 'https://invoice.example.com';
  final api = Uri.parse('$server/api/v1/invoices');

  http.Response challenge() => http.Response(
    '<html></html>',
    403,
    headers: {'cf-mitigated': 'challenge', 'cf-ray': 'a5fe07a00bea473b-PHX'},
  );

  CloudflareClearance clearance(DateTime at) => CloudflareClearance(
    userAgent: 'Mozilla/5.0 (iPhone) AppleWebKit Safari',
    cookies: const {'cf_clearance': 'abc'},
    obtainedAt: at,
  );

  test('a refused replay is sent again through the tunnel, body and all, and '
      'answers the caller as if nothing happened', () async {
    var now = DateTime(2026, 12, 4, 12);
    final tunnel = _FakeTunnel((_, _) => http.Response('{"data":[]}', 200));
    final opened = <Uri>[];
    final store = CloudflareClearanceStore(now: () => now)
      ..tunnelOpener = (url) {
        opened.add(url);
        return tunnel;
      }
      ..adopt(Uri.parse(server), clearance(now));
    var dartSends = 0;
    final client = CloudflareClearanceClient(
      MockClient((_) async {
        dartSends++;
        return challenge();
      }),
      store,
    );
    now = now.add(const Duration(seconds: 5));

    final response = await client.post(api, body: '{"client_id":"x"}');

    expect(response.statusCode, 200);
    expect(response.body, '{"data":[]}');
    expect(dartSends, 1);
    expect(opened, [api]);
    expect(tunnel.sent, [('POST', api, '{"client_id":"x"}')]);
    expect(store.outstandingFor(api), isNull, reason: 'nothing to verify');
    expect(
      store.clearanceFor(api),
      isNull,
      reason: 'the web view sends its own',
    );

    // Every later request goes straight through the tunnel.
    await client.get(api);
    expect(dartSends, 1);
    expect(tunnel.sent, hasLength(2));
  });

  test('without a tunnel on this device the zone stays "refused"', () async {
    var now = DateTime(2026, 12, 4, 12);
    final store = CloudflareClearanceStore(now: () => now)
      ..adopt(Uri.parse(server), clearance(now));
    final client = CloudflareClearanceClient(
      MockClient((_) async => challenge()),
      store,
    );
    now = now.add(const Duration(seconds: 5));
    await expectLater(
      client.get(api),
      throwsA(isA<CloudflareChallengeException>()),
    );
    expect(store.outstandingFor(api)!.wait, CloudflareWait.refused);
  });

  test('a challenge through the tunnel asks the user again, and a passed '
      'check reloads the tunnel rather than replaying a cookie', () async {
    var now = DateTime(2026, 12, 4, 12);
    final tunnel = _FakeTunnel((_, _) => http.Response('{}', 200));
    final store = CloudflareClearanceStore(now: () => now)
      ..tunnelOpener = ((_) => tunnel)
      ..adopt(Uri.parse(server), clearance(now));
    final client = CloudflareClearanceClient(
      MockClient((_) async => challenge()),
      store,
    );
    now = now.add(const Duration(seconds: 5));
    await client.get(api); // refused, then through the tunnel

    tunnel.answer = (_, _) => challenge();
    await expectLater(
      client.get(api),
      throwsA(isA<CloudflareChallengeException>()),
    );
    expect(store.outstandingFor(api)!.wait, CloudflareWait.expired);
    expect(store.outstandingFor(api)!.rayId, 'a5fe07a00bea473b-PHX');

    store.adopt(Uri.parse(server), clearance(now));
    expect(tunnel.reloads, 1);
    expect(store.outstandingFor(api), isNull);
    expect(store.clearanceFor(api), isNull);
    expect(store.tunnelFor(api), same(tunnel));
  });

  test(
    "the tunnel's own page being the challenge waits for the user too",
    () async {
      final tunnel = _FakeTunnel((_, _) => http.Response('{}', 200))
        ..throwOnSend = CloudflareChallengeException(url: api, statusCode: 0);
      final store = CloudflareClearanceStore()..tunnelOpener = ((_) => tunnel);
      store.openTunnel(api);
      final client = CloudflareClearanceClient(
        MockClient((_) async => http.Response('{}', 200)),
        store,
      );
      await expectLater(
        client.get(api),
        throwsA(isA<CloudflareChallengeException>()),
      );
      expect(store.outstandingFor(api), isNotNull);
    },
  );

  test('a copy keeps the method, headers and a multipart boundary', () async {
    final multipart = http.MultipartRequest('POST', api)
      ..headers['X-API-TOKEN'] = 't'
      ..fields['name'] = 'receipt';
    final bytes = await multipart.finalize().toBytes();
    final copy = copyRequest(multipart, bytes);
    expect(copy.method, 'POST');
    expect(copy.headers['X-API-TOKEN'], 't');
    expect(copy.headers['content-type'], startsWith('multipart/form-data'));
    expect(copy.headers['content-type'], multipart.headers['content-type']);
    expect(copy.bodyBytes, bytes);
  });
}
