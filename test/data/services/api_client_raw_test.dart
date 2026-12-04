import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/password_cache.dart';

ApiClient _client(http.Client http_) => ApiClient(
  credentials: ValueNotifier<ApiCredentials?>(
    const ApiCredentials(baseUrl: 'https://test', token: 't'),
  ),
  passwordCache: PasswordCache(),
  onUnauthorized: () async {},
  httpClient: http_,
);

void main() {
  group('postJsonRaw', () {
    test('returns a 2xx with its JSON and sends the extra headers', () async {
      late http.Request seen;
      final client = _client(
        MockClient((req) async {
          seen = req;
          return http.Response('{"ok":true}', 200);
        }),
      );
      final res = await client.postJsonRaw(
        '/api/v1/mcp',
        body: {'jsonrpc': '2.0'},
        headers: {'X-Assistant-Session': 's1'},
      );
      expect(res.isSuccess, isTrue);
      expect(res.json, {'ok': true});
      expect(seen.headers['X-API-Token'], 't');
      expect(seen.headers['X-Assistant-Session'], 's1');
      expect(jsonDecode(seen.body), {'jsonrpc': '2.0'});
    });

    test('a RawJson body is sent exactly as written', () async {
      late http.Request seen;
      final client = _client(
        MockClient((req) async {
          seen = req;
          return http.Response('{}', 202);
        }),
      );
      const raw = '{"b":1,  "a":"x"}';
      await client.postJsonRaw('/x', body: const RawJson(raw));
      expect(seen.body, raw);
    });

    test('hands back a refusal instead of throwing', () async {
      final client = _client(
        MockClient(
          (_) async => http.Response(
            '{"message":"Busy","error_type":"STREAM_IN_PROGRESS"}',
            409,
            headers: {'retry-after': '7'},
          ),
        ),
      );
      final res = await client.postJsonRaw('/x', body: const {});
      expect(res.isSuccess, isFalse);
      expect(res.statusCode, 409);
      expect(res.errorType, 'stream_in_progress');
      expect(res.message, 'Busy');
      expect(res.retryAfter, const Duration(seconds: 7));
    });

    test('a non-JSON error page keeps its text', () async {
      final client = _client(
        MockClient((_) async => http.Response('<html>502</html>', 503)),
      );
      final res = await client.postJsonRaw('/x', body: const {});
      expect(res.json, isNull);
      expect(res.errorType, isNull);
      expect(res.text, '<html>502</html>');
    });

    test('a redirect is refused, never followed', () async {
      final client = _client(
        MockClient(
          (_) async =>
              http.Response('', 302, headers: {'location': 'https://evil'}),
        ),
      );
      await expectLater(
        client.postJsonRaw('/x', body: const {}),
        throwsA(isA<ServerException>()),
      );
    });

    test('the minimum-client-version header still applies', () async {
      final client = _client(
        MockClient(
          (_) async => http.Response(
            '{}',
            200,
            headers: {'x-minimum-client-version': '999.0.0'},
          ),
        ),
      );
      await expectLater(
        client.postJsonRaw('/x', body: const {}),
        throwsA(isA<ClientTooOldException>()),
      );
    });

    test('a GET or DELETE without a body sends none, with its query', () async {
      final seen = <http.Request>[];
      final client = _client(
        MockClient((req) async {
          seen.add(req);
          return http.Response('{"done":false}', 200);
        }),
      );
      final res = await client.postJsonRaw(
        '/api/v1/assistant/turns/t1?after=3',
        method: 'GET',
        readOnly: true,
      );
      await client.postJsonRaw('/api/v1/assistant/turns/t1', method: 'DELETE');
      expect(res.json, {'done': false});
      expect(seen.map((r) => r.method), ['GET', 'DELETE']);
      expect(seen.first.url.path, '/api/v1/assistant/turns/t1');
      expect(seen.first.url.queryParameters, {'after': '3'});
      for (final r in seen) {
        expect(r.body, isEmpty);
        expect(
          r.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('content-type')),
        );
      }
    });
  });
}
