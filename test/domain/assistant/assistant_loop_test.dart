import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// A scripted model: each turn is a list of events, or a refusal.
class _Model implements AssistantModelPort {
  _Model(this.turns);
  final List<Object> turns;
  final sent = <String>[];
  _Stream? current;

  @override
  Future<AssistantModelStream> open({
    required String messagesJson,
    required String toolsHash,
  }) async {
    sent.add(messagesJson);
    final turn = turns.removeAt(0);
    if (turn is AssistantModelRefused) throw turn;
    return current = _Stream(turn as List<Map<String, Object?>>);
  }
}

class _Stream implements AssistantModelStream {
  _Stream(List<Map<String, Object?>> script) {
    scheduleMicrotask(() async {
      for (final e in script) {
        if (controller.isClosed) return;
        if (e['type'] == '__hang') return;
        controller.add((event: e['type'] as String?, data: jsonEncode(e)));
        await Future<void>.delayed(Duration.zero);
      }
      await controller.close();
    });
  }

  final controller = StreamController<({String? event, String data})>();
  bool cancelled = false;

  @override
  Stream<({String? event, String data})> get events => controller.stream;

  @override
  void cancel() {
    cancelled = true;
    controller.close();
  }
}

/// A model whose turn opens only when the test says so.
class _SlowModel implements AssistantModelPort {
  _SlowModel(this.opened, this.release);
  final Completer<void> opened;
  final Completer<void> release;
  _Stream? stream;

  @override
  Future<AssistantModelStream> open({
    required String messagesJson,
    required String toolsHash,
  }) async {
    opened.complete();
    await release.future;
    return stream = _Stream([
      {'type': '__hang'},
    ]);
  }
}

class _Tools implements AssistantToolPort {
  _Tools(this.answer);
  final Future<AssistantToolOutcome> Function(McpCall) answer;
  final calls = <McpCall>[];
  int running = 0;
  int maxRunning = 0;

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    calls.add(call);
    running++;
    if (running > maxRunning) maxRunning = running;
    try {
      return await answer(call);
    } finally {
      running--;
    }
  }
}

List<Map<String, Object?>> _turn({
  String? text,
  List<(String id, String name, Map<String, Object?> input)> tools = const [],
  String? stopReason,
  bool stop = true,
}) {
  var i = 0;
  return [
    {
      'type': 'message_start',
      'message': {'model': 'claude-opus-5-5'},
    },
    if (text != null) ...[
      {
        'type': 'content_block_start',
        'index': i,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': i,
        'delta': {'type': 'text_delta', 'text': text},
      },
      {'type': 'content_block_stop', 'index': i++},
    ],
    for (final (id, name, input) in tools) ...[
      {
        'type': 'content_block_start',
        'index': i,
        'content_block': {
          'type': 'tool_use',
          'id': id,
          'name': name,
          'input': <String, Object?>{},
        },
      },
      {
        'type': 'content_block_delta',
        'index': i,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': jsonEncode(input),
        },
      },
      {'type': 'content_block_stop', 'index': i++},
    ],
    {
      'type': 'message_delta',
      'delta': {
        'stop_reason': stopReason ?? (tools.isEmpty ? 'end_turn' : 'tool_use'),
      },
    },
    if (stop) {'type': 'message_stop'},
  ];
}

Map<String, Object?> _page(int n) => {
  'data': [
    for (var i = 0; i < n; i++)
      {'id': 'i$i', 'number': '000$i', 'client_id': 'c1', 'amount': 10},
  ],
  'meta': {
    'pagination': {'total': n, 'current_page': 1},
  },
};

AssistantLoop _loop(
  _Model model,
  _Tools tools, {
  AssistantPhase phase = AssistantPhase.readOnly,
  int maxRounds = 12,
}) => AssistantLoop(
  model: model,
  tools: tools,
  projector: AssistantResultProjector(
    clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
    companyCurrencyId: '1',
  ),
  toolsHash: 'h1',
  phase: phase,
  maxRounds: maxRounds,
);

void main() {
  test('reads, projects the result and answers', () async {
    final model = _Model([
      _turn(
        text: 'Checking',
        tools: [
          ('tu_1', 'find_invoices', {'status': 'overdue'}),
        ],
      ),
      _turn(text: 'Two are overdue.'),
    ]);
    final tools = _Tools((_) async => AssistantToolSucceeded(_page(2)));
    final events = <AssistantLoopEvent>[];

    final end = await _loop(model, tools).send('overdue?', onEvent: events.add);

    expect(end, AssistantLoopEnd.answered);
    expect(tools.calls.single.query['overdue'], 'true');
    // The second turn replays the first and carries the projected result.
    final second = jsonDecode(model.sent[1]) as List;
    expect(second, hasLength(3));
    final result = (second[2] as Map)['content'] as List;
    final content =
        jsonDecode((result.single as Map)['content'] as String) as Map;
    expect((content['meta'] as Map)['complete'], isTrue);
    expect(((content['rows'] as List).first as Map)['client_name'], 'Acme');
    expect(
      events.whereType<AssistantToolFinished>().single.projection!.rows,
      hasLength(2),
    );
    expect(events.whereType<AssistantTextArrived>().map((e) => e.delta), [
      'Checking',
      'Two are overdue.',
    ]);
  });

  test('runs at most four reads at once, results in call order', () async {
    final model = _Model([
      _turn(
        tools: [
          for (var i = 0; i < 6; i++) ('tu_$i', 'get_invoice', {'id': 'A$i'}),
        ],
      ),
      _turn(text: 'done'),
    ]);
    final tools = _Tools((call) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return AssistantToolSucceeded({
        'data': {'id': call.parameters['invoice'], 'client_id': 'c1'},
      });
    });

    await _loop(model, tools).send('q', onEvent: (_) {});

    expect(tools.maxRunning, 4);
    final results =
        ((jsonDecode(model.sent[1]) as List)[2] as Map)['content'] as List;
    expect(results.map((r) => (r as Map)['tool_use_id']), [
      for (var i = 0; i < 6; i++) 'tu_$i',
    ]);
  });

  test('bad input and unknown tools become errors the model reads', () async {
    final model = _Model([
      _turn(
        tools: [
          ('tu_1', 'find_invoices', {'status': 'lost'}),
          ('tu_2', 'delete_everything', <String, Object?>{}),
        ],
      ),
      _turn(text: 'Sorry.'),
    ]);
    final tools = _Tools((_) async => const AssistantToolSucceeded(null));

    await _loop(model, tools).send('q', onEvent: (_) {});

    expect(tools.calls, isEmpty);
    final results =
        ((jsonDecode(model.sent[1]) as List)[2] as Map)['content'] as List;
    expect(results.every((r) => (r as Map)['is_error'] == true), isTrue);
  });

  test('a write is never run, in any phase, before approval exists', () async {
    for (final phase in AssistantPhase.values) {
      final model = _Model([
        _turn(
          tools: [
            (
              'tu_1',
              'mark_invoices_paid',
              {
                'invoice_ids': ['A1'],
              },
            ),
          ],
        ),
        _turn(text: 'ok'),
      ]);
      final tools = _Tools((_) async => const AssistantToolSucceeded(null));
      await _loop(model, tools, phase: phase).send('q', onEvent: (_) {});
      expect(tools.calls, isEmpty, reason: phase.name);
    }
  });

  test('a failed read is explained to the model', () async {
    final model = _Model([
      _turn(
        tools: [
          ('tu_1', 'get_client', {'id': 'C1'}),
        ],
      ),
      _turn(text: 'It failed.'),
    ]);
    final tools = _Tools(
      (_) async => const AssistantToolFailed('You can not view this client.'),
    );
    final events = <AssistantLoopEvent>[];

    await _loop(model, tools).send('q', onEvent: events.add);

    final result =
        (((jsonDecode(model.sent[1]) as List)[2] as Map)['content'] as List)
                .single
            as Map;
    expect(result['content'], 'You can not view this client.');
    expect(result['is_error'], isTrue);
    expect(events.whereType<AssistantToolFinished>().single.error, isNotNull);
  });

  test('a server refusal ends the run with its code', () async {
    final loop = _loop(
      _Model([
        const AssistantModelRefused(
          'budget_exhausted',
          retryAfter: Duration(hours: 1),
        ),
      ]),
      _Tools((_) async => const AssistantToolSucceeded(null)),
    );
    expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.refused);
    expect(loop.lastRefusal!.code, 'budget_exhausted');
  });

  test('a stream cut before message_stop stores and runs nothing', () async {
    final tools = _Tools((_) async => const AssistantToolSucceeded(null));
    final loop = _loop(
      _Model([
        _turn(
          tools: [('tu_1', 'find_clients', <String, Object?>{})],
          stop: false,
        ),
      ]),
      tools,
    );
    expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.interrupted);
    expect(tools.calls, isEmpty);
    expect(loop.transcript.messages, hasLength(1));
  });

  test('a refusal stop is discarded', () async {
    final loop = _loop(
      _Model([_turn(text: 'no', stopReason: 'refusal')]),
      _Tools((_) async => const AssistantToolSucceeded(null)),
    );
    expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.discarded);
    expect(loop.lastDiscardReason, 'refusal');
  });

  test('the round cap pauses, and resume continues', () async {
    final again = _turn(
      tools: [('tu_x', 'list_tax_rates', <String, Object?>{})],
    );
    final model = _Model([again, again, _turn(text: 'done')]);
    final tools = _Tools(
      (_) async => AssistantToolSucceeded({
        'data': <Object?>[],
        'meta': {
          'pagination': {'total': 0},
        },
      }),
    );
    final loop = _loop(model, tools, maxRounds: 2);

    expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.roundCap);
    expect(await loop.resume(onEvent: (_) {}), AssistantLoopEnd.answered);
    expect(model.sent, hasLength(3));
  });

  test('stop cancels the stream mid-turn', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
    ]);
    final loop = _loop(
      model,
      _Tools((_) async => const AssistantToolSucceeded(null)),
    );
    final run = loop.send('q', onEvent: (_) {});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    loop.stop();
    expect(await run, AssistantLoopEnd.stopped);
    expect(model.current!.cancelled, isTrue);
    expect(loop.isRunning, isFalse);
  });

  test('stop pressed while the turn is opening cancels it', () async {
    final opened = Completer<void>();
    final release = Completer<void>();
    final model = _SlowModel(opened, release);
    final loop = AssistantLoop(
      model: model,
      tools: _Tools((_) async => const AssistantToolSucceeded(null)),
      projector: AssistantResultProjector(clientLookup: (_) => null),
      toolsHash: 'h',
      phase: AssistantPhase.readOnly,
    );
    final run = loop.send('q', onEvent: (_) {});
    await opened.future;
    loop.stop();
    release.complete();
    expect(await run, AssistantLoopEnd.stopped);
    expect(model.stream!.cancelled, isTrue);
  });

  test('a new message answers tool calls left unanswered', () async {
    final model = _Model([_turn(text: 'later')]);
    final loop = _loop(
      model,
      _Tools((_) async => const AssistantToolSucceeded(null)),
    );
    // A tool call whose results never came (the app was stopped).
    loop.transcript
      ..addUserTurn(text: 'first')
      ..addAssistantTurn([
        jsonEncode({
          'type': 'tool_use',
          'id': 'tu_1',
          'name': 'find_clients',
          'input': <String, Object?>{},
        }),
      ], stopReason: 'tool_use');

    await loop.send('second', onEvent: (_) {});

    final last = (jsonDecode(model.sent.single) as List).last as Map;
    expect((last['content'] as List).map((b) => (b as Map)['type']), [
      'tool_result',
      'text',
    ]);
  });
}
