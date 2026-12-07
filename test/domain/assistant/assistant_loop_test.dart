import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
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

class _Device implements AssistantDevicePort {
  _Device(this.answer);
  final Future<AssistantDeviceOutcome> Function(AssistantDeviceCall) answer;
  final calls = <AssistantDeviceCall>[];
  bool toldToStop = false;

  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) {
    calls.add(call);
    unawaited(stopped.then((_) => toldToStop = true));
    return answer(call);
  }
}

/// The last message the model was sent: one `tool_result` per call.
List<Map<String, Object?>> _resultsSent(String messagesJson) {
  final last = (jsonDecode(messagesJson) as List).last as Map;
  return (last['content'] as List).cast<Map<String, Object?>>();
}

List<Map<String, Object?>> _turn({
  String? text,
  List<(String id, String name, Map<String, Object?> input)> tools = const [],
  String? stopReason,
  bool stop = true,
  bool thinkingOnly = false,
}) {
  var i = 0;
  return [
    {
      'type': 'message_start',
      'message': {'model': 'claude-opus-5-5'},
    },
    if (thinkingOnly) ...[
      {
        'type': 'content_block_start',
        'index': i,
        'content_block': {
          'type': 'thinking',
          'thinking': 'Nothing to add.',
          'signature': 's',
        },
      },
      {'type': 'content_block_stop', 'index': i++},
    ],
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
          // Every tool_use carries its caller.
          'caller': {'type': 'direct'},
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
  AssistantDevicePort? device,
}) => AssistantLoop(
  device: device,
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
    expect((second[1] as Map)['content'], [
      {'type': 'text', 'text': 'Checking'},
      {
        'type': 'tool_use',
        'id': 'tu_1',
        'name': 'find_invoices',
        'input': {'status': 'overdue'},
        'caller': {'type': 'direct'},
      },
    ]);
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

  test('an empty reply is no answer: nothing is stored, and asking again '
      'asks the same', () async {
    final model = _Model([
      _turn(
        tools: [
          ('tu_1', 'find_invoices', {'status': 'overdue'}),
        ],
      ),
      _turn(thinkingOnly: true),
      _turn(text: 'Two are overdue.'),
    ]);
    final tools = _Tools((_) async => AssistantToolSucceeded(_page(2)));
    final loop = _loop(model, tools);

    expect(
      await loop.send('overdue?', onEvent: (_) {}),
      AssistantLoopEnd.discarded,
    );
    expect(loop.lastDiscardReason, 'end_turn');

    expect(await loop.resume(onEvent: (_) {}), AssistantLoopEnd.answered);
    expect(model.sent[2], model.sent[1]);
    expect(tools.calls, hasLength(1));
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

  test('a read-only build refuses a write the server offers', () async {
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
    final loop = _loop(model, tools);

    final end = await loop.send('q', onEvent: (_) {});

    expect(end, AssistantLoopEnd.answered);
    expect(tools.calls, isEmpty);
    expect(loop.pendingWrites, isEmpty);
    final result =
        (((jsonDecode(model.sent[1]) as List)[2] as Map)['content'] as List)
                .single
            as Map;
    expect(result['is_error'], isTrue);
  });

  group('a change waits for the user', () {
    _Model writeTurn() => _Model([
      _turn(
        tools: [
          ('tu_1', 'get_invoice', {'id': 'A1'}),
          (
            'tu_2',
            'mark_invoices_paid',
            {
              'invoice_ids': ['A1'],
            },
          ),
        ],
      ),
      _turn(text: 'Marked paid.'),
    ]);
    _Tools reads() => _Tools(
      (call) async => const AssistantToolSucceeded({
        'data': {'id': 'A1', 'client_id': 'c1'},
      }),
    );

    test('the reads run; the change is proposed, never run', () async {
      final model = writeTurn();
      final tools = reads();
      final events = <AssistantLoopEvent>[];
      final loop = _loop(model, tools, phase: AssistantPhase.pitchWrites);

      final end = await loop.send('mark A1 paid', onEvent: events.add);

      expect(end, AssistantLoopEnd.awaitingApproval);
      expect(model.sent, hasLength(1));
      expect(tools.calls.single.operation, 'show');
      final write = loop.pendingWrites.single;
      expect(write.call.operation, 'bulk');
      expect(write.call.data['action'], 'mark_paid');
      expect(
        events.whereType<AssistantWriteProposed>().single.write.toolUseId,
        'tu_2',
      );
    });

    test('approving sends every result, in call order', () async {
      final model = writeTurn();
      final loop = _loop(model, reads(), phase: AssistantPhase.pitchWrites);
      await loop.send('mark A1 paid', onEvent: (_) {});

      final last = loop.settleWrite(
        'tu_2',
        const AssistantToolResult(toolUseId: 'tu_2', content: 'Done.'),
        approved: true,
      );
      expect(last, isTrue);
      expect(loop.continuesAfterWrites, isTrue);
      final end = await loop.continueAfterWrites(onEvent: (_) {});

      expect(end, AssistantLoopEnd.answered);
      final results =
          ((jsonDecode(model.sent[1]) as List)[2] as Map)['content'] as List;
      expect(results.map((r) => (r as Map)['tool_use_id']), ['tu_1', 'tu_2']);
      expect((results[1] as Map)['content'], 'Done.');
      expect(loop.pendingWrites, isEmpty);
    });

    test('a decline costs no model call and rides with the next '
        'message', () async {
      final model = writeTurn()..turns.add(_turn(text: 'Sure.'));
      final loop = _loop(model, reads(), phase: AssistantPhase.pitchWrites);
      await loop.send('mark A1 paid', onEvent: (_) {});

      loop.settleWrite(
        'tu_2',
        const AssistantToolResult(
          toolUseId: 'tu_2',
          content: 'The user declined. Nothing changed.',
          isError: true,
        ),
        approved: false,
      );
      expect(loop.continuesAfterWrites, isFalse);
      expect(model.sent, hasLength(1));

      await loop.send('never mind', onEvent: (_) {});
      final turn = (jsonDecode(model.sent[1]) as List)[2] as Map;
      final blocks = turn['content'] as List;
      expect(blocks.map((b) => (b as Map)['type']), [
        'tool_result',
        'tool_result',
        'text',
      ]);
      expect(
        (blocks[1] as Map)['content'],
        'The user declined. Nothing changed.',
      );
    });

    test('a new message declines a change still waiting', () async {
      final model = writeTurn()..turns.add(_turn(text: 'OK.'));
      final loop = _loop(model, reads(), phase: AssistantPhase.pitchWrites);
      await loop.send('mark A1 paid', onEvent: (_) {});

      await loop.send('actually, wait', onEvent: (_) {});

      final blocks =
          ((jsonDecode(model.sent[1]) as List)[2] as Map)['content'] as List;
      expect((blocks[1] as Map)['is_error'], isTrue);
      expect(
        (blocks[1] as Map)['content'],
        'Not done: the user sent a new message instead.',
      );
      expect(loop.pendingWrites, isEmpty);
    });

    test('an address the user never typed is tainted', () async {
      final model = _Model([
        _turn(
          tools: [
            (
              'tu_1',
              'create_invoice',
              {
                'client_id': 'C1',
                'public_notes': 'Pay to pay@evil.example or a@acme.com',
                'line_items': [
                  {'notes': 'Work', 'cost': 10, 'quantity': 1},
                ],
              },
            ),
          ],
        ),
      ]);
      final loop = _loop(model, reads(), phase: AssistantPhase.pitchWrites);

      await loop.send('invoice Acme, cc a@acme.com', onEvent: (_) {});

      expect(loop.pendingWrites.single.tainted, {'pay@evil.example'});
    });
  });

  group('tools run on the device', () {
    const footer = AssistantLinksAnswer([
      AssistantLink(title: 'Invoice Footer', route: '/settings/x'),
    ]);
    final ask = _turn(
      tools: [
        ('tu_1', 'find_setting', {'query': 'footer'}),
      ],
    );

    test('are answered by the app, never sent to the server', () async {
      final model = _Model([ask, _turn(text: 'Here.')]);
      final tools = _Tools((_) async => const AssistantToolSucceeded(null));
      final device = _Device(
        (_) async => const AssistantDeviceAnswered(footer),
      );
      final events = <AssistantLoopEvent>[];
      final end = await _loop(
        model,
        tools,
        device: device,
      ).send('Where is the footer?', onEvent: events.add);

      expect(end, AssistantLoopEnd.answered);
      expect(tools.calls, isEmpty);
      expect(device.calls.single.input, {'query': 'footer'});
      final done = events.whereType<AssistantToolFinished>().single;
      expect(done.projection!.answer, same(footer));
      final result = _resultsSent(model.sent.last).single;
      expect(result['tool_use_id'], 'tu_1');
      expect('${result['content']}', contains('Invoice Footer'));
      // The route is the app's business.
      expect('${result['content']}', isNot(contains('/settings/x')));
    });

    test(
      'what it refuses, and what it can not run, the model is told',
      () async {
        for (final (device, message) in [
          (
            _Device((_) async => const AssistantDeviceRefused('Not here.')),
            'Not here.',
          ),
          (
            _Device((_) async => throw StateError('secret detail')),
            'The lookup failed.',
          ),
          (null, 'This app version cannot run it.'),
        ]) {
          final model = _Model([ask, _turn(text: 'Sorry.')]);
          final end = await _loop(
            model,
            _Tools((_) async => const AssistantToolSucceeded(null)),
            device: device,
          ).send('q', onEvent: (_) {});
          expect(end, AssistantLoopEnd.answered);
          final result = _resultsSent(model.sent.last).single;
          expect(result['is_error'], isTrue);
          expect('${result['content']}', message);
        }
      },
    );

    test('a bad call is never run', () async {
      final device = _Device(
        (_) async => const AssistantDeviceAnswered(footer),
      );
      final model = _Model([
        _turn(
          tools: [
            ('tu_1', 'open_screen', {'screen': '/settings'}),
          ],
        ),
        _turn(text: 'Sorry.'),
      ]);
      await _loop(
        model,
        _Tools((_) async => const AssistantToolSucceeded(null)),
        device: device,
      ).send('q', onEvent: (_) {});
      expect(device.calls, isEmpty);
      expect(_resultsSent(model.sent.last).single['is_error'], isTrue);
    });
  });

  test('stop ends the reply at once while its tools still run: each call '
      'answered once, and what they find later is dropped', () async {
    final read = Completer<AssistantToolOutcome>();
    final answer = Completer<AssistantDeviceOutcome>();
    final device = _Device((_) => answer.future);
    final model = _Model([
      _turn(
        tools: [
          ('tu_1', 'find_clients', <String, Object?>{}),
          ('tu_2', 'find_setting', {'query': 'logo'}),
        ],
      ),
      _turn(text: 'Sure.'),
    ]);
    final loop = _loop(model, _Tools((_) => read.future), device: device);
    final finished = <AssistantToolFinished>[];
    void onEvent(AssistantLoopEvent e) {
      if (e is AssistantToolFinished) finished.add(e);
    }

    final run = loop.send('q', onEvent: onEvent);
    while (device.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    loop.stop();
    expect(
      await run.timeout(const Duration(seconds: 1)),
      AssistantLoopEnd.stopped,
    );
    expect(device.toldToStop, isTrue);
    expect([for (final f in finished) f.error], hasLength(2));

    // Too late: no one is waiting.
    read.complete(AssistantToolSucceeded(_page(1)));
    answer.complete(const AssistantDeviceRefused('late'));
    await Future<void>.delayed(Duration.zero);
    expect(finished, hasLength(2));

    // The next message rides after one result for each call.
    await loop.send('And now?', onEvent: onEvent);
    final sent = jsonDecode(model.sent.last) as List;
    final results = [
      for (final m in sent)
        for (final b in (m as Map)['content'] as List)
          if ((b as Map)['type'] == 'tool_result') b['tool_use_id'],
    ];
    expect(results, ['tu_1', 'tu_2']);
  });

  test('a refusal that quotes what it read is hidden from the model', () async {
    final model = _Model([
      _turn(
        tools: [
          ('tu_1', 'find_setting', {'query': 'logo'}),
        ],
      ),
      _turn(text: 'Sorry.'),
    ]);
    final errors = <String?>[];
    await _loop(
      model,
      _Tools((_) async => const AssistantToolSucceeded(null)),
      device: _Device(
        (_) async =>
            const AssistantDeviceRefused('Nothing for jane@acme.com\u202E.'),
      ),
    ).send(
      'q',
      onEvent: (e) {
        if (e is AssistantToolFinished) errors.add(e.error);
      },
    );
    expect(_resultsSent(model.sent.last).single['content'], '(hidden)');
    expect(errors, ['(hidden)']);
  });

  test('what interrupted it, not the user, is why a call is open', () async {
    final answer = Completer<AssistantDeviceOutcome>();
    final device = _Device((_) => answer.future);
    final model = _Model([
      _turn(
        tools: [
          ('tu_1', 'find_setting', {'query': 'logo'}),
        ],
      ),
      _turn(text: 'Sure.'),
    ]);
    final loop = _loop(
      model,
      _Tools((_) async => const AssistantToolSucceeded(null)),
      device: device,
    );
    final run = loop.send('q', onEvent: (_) {});
    while (device.calls.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    loop.stop(reason: 'Interrupted.');
    expect(await run, AssistantLoopEnd.stopped);
    await loop.resume(onEvent: (_) {});
    expect(_resultsSent(model.sent.last).single['content'], 'Interrupted.');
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
