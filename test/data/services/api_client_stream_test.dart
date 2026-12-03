import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/sse_parser.dart';
import 'package:admin/data/services/password_cache.dart';

ApiClient _client(http.Client http_) => ApiClient(
  credentials: ValueNotifier<ApiCredentials?>(
    const ApiCredentials(baseUrl: 'https://test', token: 't'),
  ),
  passwordCache: PasswordCache(),
  onUnauthorized: () async {},
  httpClient: http_,
);

/// Answers with a body the test feeds by hand, and records the request and
/// whether it was aborted.
class _Streaming extends http.BaseClient {
  _Streaming({this.headers = const {}});

  final Map<String, String> headers;
  final body = StreamController<List<int>>();
  http.BaseRequest? request;
  String? sentBody;
  bool aborted = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    this.request = request;
    sentBody = utf8.decode(await request.finalize().toBytes());
    if (request case http.Abortable(:final abortTrigger?)) {
      unawaited(
        abortTrigger.then((_) {
          aborted = true;
          if (!body.isClosed) {
            body
              ..addError(http.RequestAbortedException(request.url))
              ..close();
          }
        }),
      );
    }
    return http.StreamedResponse(body.stream, 200, headers: headers);
  }
}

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
  });

  group('openStream', () {
    test('streams the body into SSE events', () async {
      final fake = _Streaming();
      final client = _client(fake);
      final result = await client.openStream(
        '/api/v1/assistant/messages',
        body: {'messages': <Object?>[]},
        headers: {'X-Assistant-Session': 's1'},
      );
      expect(result, isA<ApiStreamOpened>());
      // JSON first, so a refusal rendered by the server's handler is JSON.
      expect(
        fake.request!.headers['Accept'],
        'application/json, text/event-stream',
      );
      expect(fake.request!.headers['X-Assistant-Session'], 's1');
      expect(jsonDecode(fake.sentBody!), {'messages': <Object?>[]});

      final events = (result as ApiStreamOpened).body
          .transform(const SseParser())
          .toList();
      fake.body
        ..add(utf8.encode(': ping\n\nevent: message_start\n'))
        ..add(utf8.encode('data: {"a":1}\n\n'))
        ..add(utf8.encode('event: message_stop\ndata: {}\n\n'));
      await fake.body.close();
      expect((await events).map((e) => e.event), [
        'message_start',
        'message_stop',
      ]);
    });

    test('a RawJson body is sent exactly as written', () async {
      final fake = _Streaming();
      const raw = '{"messages":[{"input":{}}],"x":1.0}';
      await _client(fake).openStream('/x', body: const RawJson(raw));
      expect(fake.sentBody, raw);
    });

    test('a non-2xx is buffered and handed back with its error_type', () async {
      final client = _client(
        MockClient(
          (_) async => http.Response(
            '{"error_type":"budget_exhausted","message":"x"}',
            429,
            headers: {'retry-after': '3600'},
          ),
        ),
      );
      final result = await client.openStream('/x', body: const {});
      final refused = result as ApiStreamRefused;
      expect(refused.response.statusCode, 429);
      expect(refused.response.errorType, 'budget_exhausted');
      expect(refused.response.retryAfter, const Duration(hours: 1));
    });

    test('silence past the idle timeout fails and aborts', () async {
      final fake = _Streaming();
      final client = _client(fake);
      final result =
          await client.openStream(
                '/x',
                body: const {},
                idleTimeout: const Duration(milliseconds: 50),
              )
              as ApiStreamOpened;
      await expectLater(
        result.body.toList(),
        throwsA(
          isA<NetworkException>().having(
            (e) => e.message,
            'message',
            contains('No data'),
          ),
        ),
      );
      expect(fake.aborted, isTrue);
    });

    test('each chunk resets the idle timer', () async {
      final fake = _Streaming();
      final client = _client(fake);
      final result =
          await client.openStream(
                '/x',
                body: const {},
                idleTimeout: const Duration(milliseconds: 120),
              )
              as ApiStreamOpened;
      final all = result.body.toList();
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        fake.body.add([0x3a, 0x0a, 0x0a]);
      }
      await fake.body.close();
      expect(await all, hasLength(4));
      expect(fake.aborted, isFalse);
    });

    test('cancel aborts the request and ends the body cleanly', () async {
      final fake = _Streaming();
      final client = _client(fake);
      final result =
          await client.openStream('/x', body: const {}) as ApiStreamOpened;
      final done = result.body.toList();
      fake.body.add([1]);
      await Future<void>.delayed(Duration.zero);
      result
        ..cancel()
        ..cancel();
      // Stop is not a network error.
      expect(await done, [
        [1],
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(fake.aborted, isTrue);
    });

    test('cancel before anyone listens still closes the connection', () async {
      // `IOClient` acts on an abort only once its body has a listener.
      final fake = _Streaming();
      final result =
          await _client(fake).openStream('/x', body: const {})
              as ApiStreamOpened;
      result.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(fake.aborted, isTrue);
      expect(fake.body.hasListener, isFalse, reason: 'listened, then dropped');
      expect(await result.body.toList(), isEmpty);
    });

    test('cancelling the subscription aborts the request', () async {
      final fake = _Streaming();
      final result =
          await _client(fake).openStream('/x', body: const {})
              as ApiStreamOpened;
      final sub = result.body.listen((_) {});
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(fake.aborted, isTrue);
    });

    test('a transport error mid-stream is a NetworkException', () async {
      final fake = _Streaming();
      final client = _client(fake);
      final result =
          await client.openStream('/x', body: const {}) as ApiStreamOpened;
      final done = result.body.toList();
      fake.body.addError(http.ClientException('reset'));
      await expectLater(
        done,
        throwsA(
          isA<NetworkException>().having((e) => e.message, 'message', 'reset'),
        ),
      );
    });

    test('a 2xx stream still honours the minimum client version', () async {
      final fake = _Streaming(headers: {'x-minimum-client-version': '999.0.0'});
      await expectLater(
        _client(fake).openStream('/x', body: const {}),
        throwsA(isA<ClientTooOldException>()),
      );
      // The body nobody will read is dropped, so the connection closes.
      await Future<void>.delayed(Duration.zero);
      expect(fake.aborted, isTrue);
    });

    test('a connection that fails before sending is provably unsent', () async {
      final client = _client(
        MockClient.streaming(
          (req, _) async => throw http.ClientException('refused', req.url),
        ),
      );
      await expectLater(
        client.openStream('/x', body: const {}),
        throwsA(isA<RequestNotSentException>()),
      );
    });
  });
}
