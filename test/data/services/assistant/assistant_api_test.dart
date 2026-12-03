import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/password_cache.dart';

AssistantApi _api(Future<http.Response> Function(http.Request) handler) =>
    AssistantApi(
      ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          const ApiCredentials(baseUrl: 'https://test', token: 't'),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient(handler),
      ),
      sessionId: 'install-1',
    );

void main() {
  test('a turn streams SSE events and carries the session header', () async {
    late http.Request req;
    final api = _api((r) async {
      req = r;
      return http.Response(
        'event: message_start\ndata: {"type":"message_start"}\n\n'
        ': ping\n\n'
        'event: message_stop\ndata: {"type":"message_stop"}\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    final stream = await api.send({'messages': <Object?>[], 'tools_hash': 'h'});
    final events = await stream.events.toList();
    expect(events.map((e) => e.event), ['message_start', 'message_stop']);
    expect(req.url.path, AssistantApi.messagesPath);
    expect(req.headers['X-Assistant-Session'], 'install-1');
    expect(jsonDecode(req.body), {'messages': <Object?>[], 'tools_hash': 'h'});
  });

  for (final (status, wire, type) in [
    (403, 'consent_required', AssistantErrorType.consentRequired),
    (403, 'assistant_disabled', AssistantErrorType.assistantDisabled),
    (409, 'stream_in_progress', AssistantErrorType.streamInProgress),
    (413, 'too_long', AssistantErrorType.tooLong),
    (426, 'client_too_old', AssistantErrorType.clientTooOld),
    (429, 'budget_exhausted', AssistantErrorType.budgetExhausted),
    (503, 'upstream_busy', AssistantErrorType.upstreamBusy),
  ]) {
    test('$status $wire is refused as ${type.name}', () async {
      final api = _api(
        (_) async => http.Response(
          jsonEncode({'message': 'm', 'error_type': wire}),
          status,
          headers: {'retry-after': '30'},
        ),
      );
      await expectLater(
        api.send(const {}),
        throwsA(
          isA<AssistantRefusal>()
              .having((r) => r.type, 'type', type)
              .having((r) => r.statusCode, 'status', status)
              .having(
                (r) => r.retryAfter,
                'retryAfter',
                const Duration(seconds: 30),
              ),
        ),
      );
    });
  }

  test('a proxy error page falls back on its status', () async {
    final api = _api(
      (_) async => http.Response('<html>bad gateway</html>', 502),
    );
    await expectLater(
      api.send(const {}),
      throwsA(
        isA<AssistantRefusal>().having(
          (r) => r.type,
          'type',
          AssistantErrorType.upstreamUnavailable,
        ),
      ),
    );
  });

  test('consent posts the version; withdrawing sends DELETE', () async {
    final seen = <String>[];
    final api = _api((r) async {
      seen.add('${r.method} ${r.url.path} ${r.body}');
      return http.Response('{}', 200);
    });
    await api.giveConsent(3);
    await api.withdrawConsent();
    expect(seen, [
      'POST ${AssistantApi.consentPath} {"version":3}',
      'DELETE ${AssistantApi.consentPath} {}',
    ]);
  });

  test('beginWrite returns the write id', () async {
    late Map<String, dynamic> sent;
    final api = _api((r) async {
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      return http.Response('{"write_id":"w_1"}', 200);
    });
    final id = await api.beginWrite(
      tool: 'mark_invoices_paid',
      ids: ['a', 'b'],
      toolUseId: 'tu_1',
      argsHash: 'h',
    );
    expect(id, 'w_1');
    expect(sent, {
      'tool': 'mark_invoices_paid',
      'ids': ['a', 'b'],
      'tool_use_id': 'tu_1',
      'args_hash': 'h',
    });
  });

  test('a switched-off write is refused, so it never runs', () async {
    final api = _api(
      (_) async => http.Response('{"error_type":"write_disabled"}', 403),
    );
    await expectLater(
      api.beginWrite(tool: 'x', ids: const [], toolUseId: 't', argsHash: 'h'),
      throwsA(
        isA<AssistantRefusal>().having(
          (r) => r.type,
          'type',
          AssistantErrorType.writeDisabled,
        ),
      ),
    );
  });

  test('a 2xx without a write id is still no write', () async {
    final api = _api((_) async => http.Response('{}', 200));
    await expectLater(
      api.beginWrite(tool: 'x', ids: const [], toolUseId: 't', argsHash: 'h'),
      throwsA(isA<AssistantRefusal>()),
    );
  });

  test('finishWrite is best effort', () async {
    late http.Request req;
    final ok = _api((r) async {
      req = r;
      return http.Response('{}', 200);
    });
    await ok.finishWrite('w/1', outcome: 'done', executedIds: ['a']);
    expect(req.method, 'PUT');
    expect(req.url.path, '${AssistantApi.writesPath}/w%2F1');

    final broken = AssistantApi(
      ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          const ApiCredentials(baseUrl: 'https://test', token: 't'),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient(
          (r) async => throw http.ClientException('down', r.url),
        ),
      ),
      sessionId: 's',
    );
    await broken.finishWrite('w1', outcome: 'failed');
  });
}
