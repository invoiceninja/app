import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';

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
    );

void main() {
  const ticket = {
    'conversation_id': 'c1',
    'message_id': 'm1',
    'channel': 'private-user-acc-u1',
    'event': 'assistant.turn',
  };
  final question = AssistantRequest(text: 'q', context: 'ctx', key: 'k1');

  test('a message is sent on its own, in its conversation', () async {
    final seen = <http.Request>[];
    final api = _api((r) async {
      seen.add(r);
      return http.Response(jsonEncode(ticket), 202);
    });
    final sent = await api.send(question, toolsHash: 'h');
    expect(sent.conversationId, 'c1');
    expect(sent.messageId, 'm1');
    expect(sent.channel, 'private-user-acc-u1');
    await api.send(question, toolsHash: 'h', conversationId: 'c1');

    expect(seen.first.method, 'POST');
    expect(seen.first.url.path, AssistantApi.messagesPath);
    expect(jsonDecode(seen.first.body), {
      'idempotency_key': 'k1',
      'text': 'q',
      'context': 'ctx',
      'tools_hash': 'h',
    });
    expect(jsonDecode(seen.last.body), containsPair('conversation_id', 'c1'));
  });

  test('a 2xx that names no message is a refusal', () async {
    for (final body in ['', '[]', '{"turn_id":"t1"}']) {
      final api = _api((_) async => http.Response(body, 202));
      await expectLater(
        api.send(question, toolsHash: 'h'),
        throwsA(
          isA<AssistantRefusal>().having(
            (r) => r.type,
            'type',
            AssistantErrorType.unknown,
          ),
        ),
      );
    }
  });

  test('a reply is fetched, stopped and asked for again by its id', () async {
    final seen = <String>[];
    final api = _api((r) async {
      seen.add('${r.method} ${r.url.path}');
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(
            r.method == 'POST'
                ? ticket
                : {
                    'status': 'done',
                    'stop_reason': 'tool_use',
                    'error_type': null,
                    'retry_after': null,
                    'text': 'Acmé 💶',
                    'tool_calls': [
                      {
                        'id': 'tu_1',
                        'name': 'find_invoices',
                        'input': {'a': <String, Object?>{}, 'b': 1.0},
                      },
                      {'name': 'no id'},
                    ],
                  },
          ),
        ),
        r.method == 'POST' ? 202 : 200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final state = await api.fetch('m/1');
    expect(state.text, 'Acmé 💶');
    expect(state.end!.status, AssistantReplyStatus.done);
    expect(state.end!.stopReason, 'tool_use');
    final call = state.end!.toolUses.single;
    expect((call.id, call.name), ('tu_1', 'find_invoices'));
    expect(call.input, {'a': <String, Object?>{}, 'b': 1.0});
    await api.stop('m/1');
    expect((await api.retry('m/1')).messageId, 'm1');
    expect(seen, [
      'GET ${AssistantApi.messagesPath}/m%2F1',
      'DELETE ${AssistantApi.messagesPath}/m%2F1',
      'POST ${AssistantApi.messagesPath}/m%2F1/retry',
    ]);
  });

  test('each status the server gives', () {
    AssistantReplyState? read(String status, [Map<String, Object?>? more]) =>
        AssistantReplyState.fromJson({'status': status, ...?more});
    for (final status in ['queued', 'running']) {
      expect(read(status, {'text': 'Hi'})!.end, isNull);
      expect(read(status, {'text': 'Hi'})!.text, 'Hi');
    }
    expect(read('done')!.end!.status, AssistantReplyStatus.done);
    expect(read('stopped')!.end!.status, AssistantReplyStatus.stopped);
    expect(read('refused')!.end!.status, AssistantReplyStatus.refused);
    expect(read('from_the_future')!.end!.status, AssistantReplyStatus.failed);
    final failed = read('failed', {
      'error_type': 'UPSTREAM_BUSY',
      'retry_after': 20,
    })!.end!;
    expect(failed.status, AssistantReplyStatus.failed);
    expect(failed.errorType, 'upstream_busy');
    expect(failed.retryAfter, const Duration(seconds: 20));
    expect(AssistantReplyState.fromJson(const {'text': 'x'}), isNull);
    expect(AssistantReplyState.fromJson('nope'), isNull);
  });

  test('a conversation that was deleted is told apart', () async {
    final api = _api(
      (_) async =>
          http.Response('{"error_type":"conversation_not_found"}', 404),
    );
    for (final call in [
      () => api.fetch('m1'),
      () => api.stop('m1'),
      () => api.retry('m1'),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<AssistantRefusal>().having(
            (r) => r.type,
            'type',
            AssistantErrorType.conversationNotFound,
          ),
        ),
      );
    }
  });

  test('a conversation is deleted by its id', () async {
    late http.Request req;
    final api = _api((r) async {
      req = r;
      return http.Response('', 204);
    });
    await api.deleteConversation('c/1');
    expect(
      '${req.method} ${req.url.path}',
      'DELETE ${AssistantApi.conversationsPath}/c%2F1',
    );
  });

  test('a refusal names the reply in its way, and whether the assistant '
      'itself refused', () async {
    Future<AssistantRefusal> refusal(int status, String body) async {
      try {
        await _api(
          (_) async => http.Response(body, status),
        ).send(question, toolsHash: 'h');
      } on AssistantRefusal catch (e) {
        return e;
      }
      throw StateError('Not refused');
    }

    final busy = await refusal(
      409,
      '{"error_type":"message_in_progress","message_id":"m9"}',
    );
    expect(busy.type, AssistantErrorType.messageInProgress);
    expect(busy.messageId, 'm9');
    expect(busy.fromServer, isTrue);
    expect(
      (await refusal(503, '{"error_type":"upstream_busy"}')).fromServer,
      isTrue,
    );
    // A gateway's page: the request may have got through.
    expect((await refusal(504, '<html>')).fromServer, isFalse);
    expect((await refusal(429, '{"message":"Too many"}')).fromServer, isFalse);
  });

  for (final (status, wire, type) in [
    (403, 'consent_required', AssistantErrorType.consentRequired),
    (403, 'assistant_disabled', AssistantErrorType.assistantDisabled),
    (409, 'message_in_progress', AssistantErrorType.messageInProgress),
    (413, 'too_long', AssistantErrorType.tooLong),
    (422, 'invalid_request', AssistantErrorType.invalidRequest),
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
        api.send(question, toolsHash: 'h'),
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
      api.send(question, toolsHash: 'h'),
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
    );
    await broken.finishWrite('w1', outcome: 'failed');
  });
}
