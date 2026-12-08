import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_ports.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/result_projector.dart';

import '../../../_assistant_turn_harness.dart';

/// Answers every read with [body].
class _Reads implements AssistantToolPort {
  _Reads(this.body);
  final Object? body;
  @override
  Future<AssistantToolOutcome> run(McpCall call) async =>
      AssistantToolSucceeded(body);
}

String _sse(List<Map<String, Object?>> events) => [
  for (final e in events) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n',
].join();

List<Map<String, Object?>> _toolTurn(
  String name,
  Map<String, Object?> input,
) => [
  {
    'type': 'message_start',
    'message': {'model': 'claude-opus-5-5'},
  },
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'signature_delta', 'signature': 'sig/1'},
  },
  {'type': 'content_block_stop', 'index': 0},
  {
    'type': 'content_block_start',
    'index': 1,
    'content_block': {
      'type': 'tool_use',
      'id': 'tu_1',
      'name': name,
      'input': <String, Object?>{},
    },
  },
  {
    'type': 'content_block_delta',
    'index': 1,
    'delta': {'type': 'input_json_delta', 'partial_json': jsonEncode(input)},
  },
  {'type': 'content_block_stop', 'index': 1},
  {
    'type': 'message_delta',
    'delta': {'stop_reason': 'tool_use'},
  },
  {'type': 'message_stop'},
];

List<Map<String, Object?>> _textTurn(String text) => [
  {
    'type': 'message_start',
    'message': {'model': 'claude-opus-5-5'},
  },
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'text', 'text': ''},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'text_delta', 'text': text},
  },
  {'type': 'content_block_stop', 'index': 0},
  {
    'type': 'message_delta',
    'delta': {'stop_reason': 'end_turn'},
  },
  {'type': 'message_stop'},
];

ApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(
          baseUrl: 'https://test',
          token: 't',
          companyId: 'co1',
        ),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: assistantTurnClient(handler),
    );

void main() {
  group('the clients a read names', () {
    /// What was loaded from the device, and what was fetched onto it.
    Future<(List<String>, List<String>)> read(
      McpCall call,
      Object? body,
    ) async {
      final held = {'here'};
      final loaded = <String>[], fetched = <String>[];
      final clients = AssistantClientCache((ids) async {
        loaded.addAll(ids);
        return {
          for (final id in ids)
            if (held.contains(id)) id: AssistantClientInfo(name: id),
        };
      });
      await ClientPrefetchingToolPort(
        _Reads(body),
        clients,
        fetch: (ids) async {
          fetched.addAll(ids);
          held.addAll(ids);
        },
      ).run(call);
      for (final id in fetched) {
        expect(clients.lookup(id)?.name, id);
      }
      return (loaded, fetched);
    }

    test('are loaded; one record\'s is fetched where it isn\'t here', () async {
      final show = assistantShowCall(AssistantDoc.invoice, 'A1');
      final (loaded, fetched) = await read(show, {
        'data': {'client_id': 'here'},
      });
      expect(loaded, ['here']);
      expect(fetched, isEmpty);
      expect(
        (await read(show, {
          'data': {'client_id': 'gone'},
        })).$2,
        ['gone'],
      );
      // A page of them isn't worth a page of requests.
      expect(
        (await read(const McpCall(tool: 'invoices', operation: 'index'), {
          'data': [
            {'client_id': 'gone'},
          ],
        })).$2,
        isEmpty,
      );
    });

    test('are only those shown of the many that ever paid', () async {
      Map<String, Object?> client(String id, int late) => {
        'client_id': id,
        'total_invoices': 4,
        'late_invoices': late,
        'avg_payment_days': 9,
      };
      final body = {
        'clients': [
          client('here', 1),
          client('gone', 3),
          for (var i = 0; i < 500; i++) client('c$i', 0),
        ],
      };
      McpCall call([String? client]) => mapAssistantToolCall('late_payers', {
        'client_id': ?client,
      }, phase: AssistantPhase.readOnly);
      final (loaded, fetched) = await read(call(), body);
      expect(loaded.toSet(), {'here', 'gone'});
      expect(fetched, ['gone']);
      expect((await read(call('c7'), body)).$2, ['c7']);
    });
  });

  test('a read too large for MCP says so in words the model can use', () async {
    final outcome = await McpToolPort(
      McpClient(
        _api(
          (_) async => http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'result': {
                'isError': true,
                'content': [
                  {'type': 'text', 'text': 'x'},
                ],
                'structuredContent': {
                  'status': 200,
                  'message':
                      'The REST response is not a bounded JSON result. Use REST '
                      'for files or reduce the page size.',
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      ),
    ).run(const McpCall(tool: 'charts', operation: 'client_payment_analytics'));
    expect(
      (outcome as AssistantToolFailed).message,
      'There is too much to read in one lookup.',
    );
  });

  test(
    'the whole chain: proxy turn, MCP read, projected result, answer',
    () async {
      final proxyBodies = <String>[];
      final mcpCalls = <Map<String, dynamic>>[];
      final turns = [
        _toolTurn('find_invoices', {'status': 'overdue'}),
        _textTurn('One invoice is overdue: [[invoice:Inv1]].'),
      ];

      final api = _api((req) async {
        if (req.url.path == AssistantApi.messagesPath) {
          proxyBodies.add(req.body);
          return http.Response(
            _sse(turns.removeAt(0)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        if (req.url.path == McpClient.path) {
          mcpCalls.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'result': {
                'structuredContent': {
                  'status': 200,
                  'body': {
                    'data': [
                      {
                        'id': 'Inv1',
                        'number': '0001',
                        'client_id': 'c1',
                        'balance': 1520,
                        'private_notes': 'never sent to the model',
                      },
                    ],
                    'meta': {
                      'pagination': {'total': 1, 'current_page': 1},
                    },
                  },
                },
              },
            }),
            200,
          );
        }
        return http.Response('', 404);
      });

      final loop = AssistantLoop(
        model: AssistantApiModelPort(AssistantApi(api)),
        tools: McpToolPort(McpClient(api)),
        projector: AssistantResultProjector(
          clientLookup: (_) =>
              const AssistantClientInfo(name: 'Pinecrest', currencyId: '1'),
        ),
        toolsHash: 'h1',
        phase: AssistantPhase.readOnly,
      );

      final end = await loop.send('What is overdue?', onEvent: (_) {});

      expect(end, AssistantLoopEnd.answered);
      // The MCP call is the mapped one.
      final args = (mcpCalls.single['params'] as Map)['arguments'] as Map;
      expect((args['query'] as Map)['overdue'], 'true');
      // The second message carries the projected result, without the private
      // notes, and nothing of what came before: the server keeps that.
      final second = jsonDecode(proxyBodies[1]) as Map;
      expect(second['tools_hash'], 'h1');
      expect(second['conversation_id'], 'conversation-1');
      expect(second.containsKey('text'), isFalse);
      expect(proxyBodies[1], contains('Pinecrest'));
      expect(proxyBodies[1], isNot(contains('never sent to the model')));
      expect(proxyBodies[1], isNot(contains('What is overdue?')));
      expect(jsonDecode(proxyBodies[0]), isNot(contains('conversation_id')));
    },
  );

  test('a proxy refusal reaches the loop as its code', () async {
    final api = _api(
      (_) async =>
          http.Response('{"error_type":"consent_required","message":"x"}', 403),
    );
    final port = AssistantApiModelPort(AssistantApi(api));
    await expectLater(
      port.send(_question, toolsHash: 'h'),
      throwsA(
        isA<AssistantModelRefused>().having(
          (e) => e.code,
          'code',
          'consent_required',
        ),
      ),
    );
  });

  test('a reply that fails ends the loop refused, with the server\'s reason '
      'and wait', () async {
    final api = _api((req) async {
      if (req.url.path == AssistantApi.messagesPath) return _ticket('m9');
      return http.Response(
        jsonEncode({
          'status': 'failed',
          'error_type': 'upstream_busy',
          'retry_after': 15,
        }),
        200,
      );
    });
    final loop = AssistantLoop(
      model: AssistantApiModelPort(AssistantApi(api)),
      tools: McpToolPort(McpClient(api)),
      projector: AssistantResultProjector(clientLookup: (_) => null),
      toolsHash: 'h',
      phase: AssistantPhase.readOnly,
    );
    final end = await loop.send('Hi', onEvent: (_) {});
    expect(end, AssistantLoopEnd.refused);
    expect(loop.lastRefusal?.code, 'upstream_busy');
    expect(loop.lastRefusal?.retryAfter, const Duration(seconds: 15));
  });

  test('over a joined socket the text arrives there; a stop is a DELETE in '
      'the conversation\'s company', () async {
    final seen = <String>[];
    final api = _api((req) async {
      seen.add('${req.method} ${req.url.path}');
      return req.url.path == AssistantApi.messagesPath
          ? _ticket('m2', channel: 'private-user-a-u')
          : http.Response('{"status":"stopped"}', 200);
    });
    final socket = _FakeSocket(joined: 'private-user-a-u');
    final port = AssistantApiModelPort(
      AssistantApi(api),
      companyId: 'co1',
      socket: socket,
    );
    final stream = await port.send(_question, toolsHash: 'h');
    final text = <String>[];
    final read = stream.text.forEach(text.add);
    socket.add(const AssistantReplyPart(messageId: 'm2', text: 'Hi'));
    await Future<void>.delayed(Duration.zero);
    await stream.stop();
    await read;
    expect(text, ['Hi']);
    expect((await stream.reply).status, AssistantReplyStatus.stopped);
    expect(seen, [
      'POST ${AssistantApi.messagesPath}',
      'DELETE ${AssistantApi.messagesPath}/m2',
    ]);
  });

  test('a socket joined on another channel is not trusted: polled', () async {
    final seen = <String>[];
    final api = _api((req) async {
      seen.add('${req.method} ${req.url.path}');
      return req.method == 'POST'
          ? _ticket('m3', channel: 'private-user-b-u')
          : http.Response('{"status":"running"}', 200);
    });
    final port = AssistantApiModelPort(
      AssistantApi(api),
      companyId: 'co1',
      socket: _FakeSocket(joined: 'private-user-a-u'),
    );
    final stream = await port.send(_question, toolsHash: 'h');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await stream.stop();
    // Fetched at once, not after the socket's four seconds.
    expect(seen.take(2), [
      'POST ${AssistantApi.messagesPath}',
      'GET ${AssistantApi.messagesPath}/m3',
    ]);
  });

  test('a conversation goes on, is asked again and deleted by its ids', () async {
    final seen = <String>[];
    final api = _api((req) async {
      seen.add(
        '${req.method} ${req.url.path} '
        '${req.body.isEmpty ? '' : (jsonDecode(req.body) as Map)['conversation_id'] ?? ''}',
      );
      if (req.method == 'POST') return _ticket('m${seen.length}');
      return http.Response('{"status":"done"}', 200);
    });
    final port = AssistantApiModelPort(AssistantApi(api), companyId: 'co1');
    // Nothing there yet.
    port.forget();
    for (final open in [
      () => port.send(_question, toolsHash: 'h'),
      () => port.send(_question, toolsHash: 'h'),
      port.retry,
    ]) {
      final stream = await open();
      await stream.text.drain<void>();
      expect((await stream.reply).status, AssistantReplyStatus.done);
    }
    port.forget();
    // Once.
    port.forget();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(seen.where((s) => !s.startsWith('GET')), [
      'POST ${AssistantApi.messagesPath} ',
      'POST ${AssistantApi.messagesPath} c1',
      'POST ${AssistantApi.messagesPath}/m3/retry ',
      'DELETE ${AssistantApi.conversationsPath}/c1 ',
    ]);
  });

  test('a reply of its own in the way is stopped, and the message sent; '
      'another app\'s is not', () async {
    final seen = <String>[];
    final bodies = <String>[];
    var busy = '';
    final api = _api((req) async {
      seen.add('${req.method} ${req.url.path}');
      if (req.method == 'DELETE') {
        busy = '';
        return http.Response('{"status":"stopped"}', 200);
      }
      if (req.method == 'GET') return http.Response('{"status":"done"}', 200);
      bodies.add(req.body);
      return busy.isEmpty
          ? _ticket('m1')
          : http.Response(
              '{"error_type":"message_in_progress","message_id":"$busy"}',
              409,
            );
    });
    // Another conversation's port (before a company switch) started it.
    final started = <String>{};
    AssistantApiModelPort port() => AssistantApiModelPort(
      AssistantApi(api),
      companyId: 'co1',
      started: started,
    );
    await (await port().send(_question, toolsHash: 'h')).stop();
    seen.clear();
    bodies.clear();

    busy = 'm1';
    await (await port().send(_question, toolsHash: 'h')).stop();
    expect(seen.take(3), [
      'POST ${AssistantApi.messagesPath}',
      'DELETE ${AssistantApi.messagesPath}/m1',
      'POST ${AssistantApi.messagesPath}',
    ]);
    expect(bodies.first, bodies.last);

    busy = 'm7';
    seen.clear();
    await expectLater(
      port().send(_question, toolsHash: 'h'),
      throwsA(
        isA<AssistantModelRefused>()
            .having((e) => e.code, 'code', 'message_in_progress')
            .having((e) => e.messageId, 'messageId', 'm7'),
      ),
    );
    expect(seen, ['POST ${AssistantApi.messagesPath}']);
    await port().stop('m7');
    expect(seen.last, 'DELETE ${AssistantApi.messagesPath}/m7');
  });

  test('a reply whose conversation is gone counts as stopped', () async {
    var busy = false;
    final api = _api((req) async {
      if (req.method == 'GET') return http.Response('{"status":"done"}', 200);
      if (req.method == 'DELETE') {
        busy = false;
        return http.Response('{"error_type":"conversation_not_found"}', 404);
      }
      return busy
          ? http.Response(
              '{"error_type":"message_in_progress","message_id":"m1"}',
              409,
            )
          : _ticket('m1');
    });
    final port = AssistantApiModelPort(AssistantApi(api), companyId: 'co1');
    await (await port.send(_question, toolsHash: 'h')).stop();
    await port.stop('m1');
    busy = true;
    final stream = await port.send(_question, toolsHash: 'h');
    expect((await stream.reply).status, AssistantReplyStatus.done);
  });

  test('a request after a company switch is refused, not sent', () async {
    var sent = 0;
    final api = _api((_) async {
      sent++;
      return http.Response('', 200);
    });
    // The session's credentials belong to another company than the port's.
    final port = AssistantApiModelPort(
      AssistantApi(api),
      companyId: 'other-company',
    );
    await expectLater(
      port.send(_question, toolsHash: 'h'),
      throwsA(
        isA<AssistantModelRefused>().having(
          (e) => e.code,
          'code',
          'company_switched',
        ),
      ),
    );
    final read = await McpToolPort(
      McpClient(api),
      companyId: 'other-company',
    ).run(const McpCall(tool: 'clients', operation: 'index'));
    expect(read, isA<AssistantToolFailed>());
    expect(sent, 0);
  });

  test('an unreachable server is offline, not a crash, and may have taken the '
      'message unless it surely was not sent', () async {
    Future<AssistantModelRefused> refusal(
      Future<http.Response> Function(http.Request) handler,
    ) async {
      try {
        await AssistantApiModelPort(
          AssistantApi(_api(handler)),
        ).send(_question, toolsHash: 'h');
      } on AssistantModelRefused catch (e) {
        return e;
      }
      throw StateError('Not refused');
    }

    final down = await refusal(
      (req) async => throw http.ClientException('down', req.url),
    );
    expect(
      (down.code, down.mayHaveLanded, down.fromServer),
      ('offline', true, false),
    );
    final gateway = await refusal((_) async => http.Response('<html>', 504));
    expect(
      (gateway.code, gateway.mayHaveLanded),
      ('upstream_unavailable', true),
    );
    final busy = await refusal(
      (_) async => http.Response('{"error_type":"upstream_busy"}', 503),
    );
    expect(
      (busy.code, busy.mayHaveLanded, busy.fromServer),
      ('upstream_busy', false, true),
    );
  });

  test('a record the user may not see is told from one that couldn\'t be '
      'read', () async {
    for (final (status, denied) in [(403, true), (400, false), (500, false)]) {
      final read = await McpToolPort(
        McpClient(
          _api(
            (_) async => http.Response(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': 1,
                'result': {
                  'isError': true,
                  'structuredContent': {'status': status, 'message': 'No.'},
                },
              }),
              200,
            ),
          ),
        ),
      ).run(const McpCall(tool: 'clients', operation: 'index'));
      expect((read as AssistantToolFailed).denied, denied, reason: '$status');
    }
  });

  test('MCP failures read as sentences the model can explain', () async {
    Future<AssistantToolOutcome> run(http.Response response) =>
        McpToolPort(McpClient(_api((_) async => response))).run(
          const McpCall(
            tool: 'clients',
            operation: 'show',
            parameters: {'client': 'c1'},
          ),
        );

    final forbidden = await run(
      http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'result': {
            'isError': true,
            'structuredContent': {
              'status': 403,
              'body': {'message': 'This action is unauthorized.'},
            },
          },
        }),
        200,
      ),
    );
    expect(
      (forbidden as AssistantToolFailed).message,
      'The user is not allowed to see this.',
    );

    final off = await run(http.Response('{"message":"x"}', 404));
    expect((off as AssistantToolFailed).message, contains('can not be read'));
  });

  group('McpWritePort', () {
    const call = McpCall(
      tool: 'invoices',
      operation: 'bulk',
      data: {
        'action': 'mark_paid',
        'ids': ['A'],
      },
    );
    Future<AssistantWriteCallResult> run(
      Future<http.Response> Function(http.Request) handler,
    ) => McpWritePort(McpClient(_api(handler)), companyId: '').run(call);

    http.Response result(int status, Object body, {bool isError = false}) =>
        http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'result': {
              'isError': isError,
              'structuredContent': {'status': status, 'body': body},
            },
          }),
          200,
        );

    test('a 200 is done, with its body', () async {
      final out = await run(
        (_) async => result(200, {
          'data': [
            {'id': 'A'},
          ],
        }),
      );
      expect(out, isA<AssistantWriteCallDone>());
    });

    test('an inner 422 failed, with the server\'s message', () async {
      final out = await run(
        (_) async => result(422, {
          'message': 'This invoice cannot be marked as paid',
        }, isError: true),
      );
      expect(
        (out as AssistantWriteCallFailed).message,
        'This invoice cannot be marked as paid',
      );
    });

    test('a refused field says why, cleaned and cut short', () async {
      final out = await run(
        (_) async => result(422, {
          'message': 'The given data was invalid.',
          'errors': {
            'contacts.0.email': [
              'The email\u0007 must be a valid address. ${'x' * 400}',
              'Another',
            ],
            'name': ['Yet another'],
          },
        }, isError: true),
      );
      final message = (out as AssistantWriteCallFailed).message;
      expect(message, startsWith('The email must be a valid address.'));
      expect(message.length, 301);
      expect(out.status, 422);
    });

    test('a request the server just took is unknown, not failed: it is read '
        'back', () async {
      Future<AssistantWriteCallResult> store(String tool, String message) =>
          McpWritePort(
            McpClient(
              _api(
                (_) async => result(429, {'message': message}, isError: true),
              ),
            ),
            companyId: '',
          ).run(
            McpCall(
              tool: tool,
              operation: 'store',
              data: const {
                'client_id': 'C1',
                'amount': 1,
                'date': '2026-12-04',
                'email_receipt': 'false',
              },
            ),
          );
      expect(
        await store('payments', 'Duplicate request'),
        isA<AssistantWriteCallUnknown>(),
      );
      // Too many requests is not that.
      expect(
        await store('payments', 'Too Many Attempts.'),
        isA<AssistantWriteCallFailed>(),
      );
    });

    test('a connection lost after sending is unknown, never failed', () async {
      final out = await run(
        (req) async => throw http.ClientException('reset', req.url),
      );
      expect(out, isA<AssistantWriteCallUnknown>());
    });

    test('an unknown outcome keeps the record id the server named', () async {
      final out = await run(
        (_) async => http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'result': {
              'isError': true,
              'structuredContent': {
                'status': 500,
                'operation_may_have_completed': true,
                'entity_id': 'NEW1',
                'message': 'Server error',
              },
            },
          }),
          200,
        ),
      );
      expect((out as AssistantWriteCallUnknown).entityId, 'NEW1');
    });
  });
}

final _question = AssistantRequest(text: 'q');

http.Response _ticket(String messageId, {String channel = ''}) => http.Response(
  jsonEncode({
    'conversation_id': 'c1',
    'message_id': messageId,
    'channel': channel,
    'event': 'assistant.turn',
  }),
  202,
);

/// A user channel, joined on [joined].
class _FakeSocket implements AssistantTurnSocket {
  _FakeSocket({required this.joined});

  final String joined;
  final _messages = StreamController<AssistantReplyPart>.broadcast();

  void add(AssistantReplyPart m) => _messages.add(m);

  @override
  Stream<AssistantReplyPart> get assistantTurns => _messages.stream;

  @override
  bool carries(String channel) => channel.isEmpty || channel == joined;
}
