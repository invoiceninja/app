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

import '../../_assistant_server.dart';

typedef _Model = ScriptedAssistantModel;

/// A model that takes a message only when the test says so.
class _SlowModel extends ScriptedAssistantModel {
  _SlowModel(this.opened, this.release)
    : super([
        <Map<String, Object?>>[
          {'type': '__hang'},
        ],
      ]);
  final Completer<void> opened;
  final Completer<void> release;

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) async {
    opened.complete();
    await release.future;
    return super.send(request, toolsHash: toolsHash);
  }
}

/// Holds each request until its gate opens, with a refusal or null.
class _HeldModel extends ScriptedAssistantModel {
  _HeldModel(super.turns);
  final posted = <AssistantRequest>[];
  final gates = <Completer<AssistantModelRefused?>>[];

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) async {
    posted.add(request);
    final gate = Completer<AssistantModelRefused?>();
    gates.add(gate);
    final refusal = await gate.future;
    if (refusal != null) throw refusal;
    return super.send(request, toolsHash: toolsHash);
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
    final model = _Model([
      _turn(
        tools: [('tu_1', 'find_clients', <String, Object?>{})],
        stop: false,
      ),
    ]);
    final loop = _loop(model, tools);
    expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.interrupted);
    expect(tools.calls, isEmpty);
    expect(model.messages, hasLength(1));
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
    // Not held up by it...
    expect(await run, AssistantLoopEnd.stopped);
    expect(loop.isRunning, isFalse);
    expect(model.current, isNull);
    // ...and stopped once it was taken, before the next is sent.
    release.complete();
    await Future<void>.delayed(Duration.zero);
    expect(model.current!.cancelled, isTrue);
  });

  test('stop works again while an earlier one is still being made', () async {
    const lost = AssistantModelRefused(
      'offline',
      fromServer: false,
      mayHaveLanded: true,
    );
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    for (final firstWasLost in [false, true]) {
      final model = _HeldModel([_turn(text: '1'), _turn(text: '2')]);
      final loop = _loop(
        model,
        _Tools((_) async => const AssistantToolSucceeded(null)),
      );
      final one = loop.send('one', onEvent: (_) {});
      await settle();
      if (firstWasLost) {
        // Its answer never came: it goes again before the next is sent.
        model.gates.single.complete(lost);
        expect(await one, AssistantLoopEnd.refused);
      } else {
        // It is still on its way out.
        loop.stop();
        expect(await one, AssistantLoopEnd.stopped);
      }

      // Held up by the first, and stopped all the same.
      final two = loop.send('two', onEvent: (_) {});
      await settle();
      loop.stop();
      expect(await two, AssistantLoopEnd.stopped);
      expect(loop.isRunning, isFalse);

      // Nothing said is lost, or sent twice.
      final three = loop.send('three', onEvent: (_) {});
      await settle();
      model.gates.last.complete(null);
      await settle();
      await settle();
      model.gates.last.complete(null);
      expect(await three, AssistantLoopEnd.answered, reason: '$firstWasLost');
      expect(model.posted.map((r) => r.text), [
        'one',
        if (firstWasLost) 'one',
        'two\n\nthree',
      ]);
      expect(model.posted.map((r) => r.key).toSet(), hasLength(2));
    }
  });

  group('what the server has not taken is never lost', () {
    const read = ('tu_1', 'find_clients', <String, Object?>{});
    _Tools tools() => _Tools((_) async => AssistantToolSucceeded(_page(1)));
    const refused = AssistantModelRefused('upstream_busy');
    const offline = AssistantModelRefused('offline', fromServer: false);
    const lost = AssistantModelRefused(
      'offline',
      fromServer: false,
      mayHaveLanded: true,
    );

    test('a message it refused is sent again as it was', () async {
      final model = _Model([offline, _turn(text: 'Hi')]);
      final loop = _loop(model, tools());
      expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.refused);
      expect(loop.unsentText, 'q');
      expect(await loop.resume(onEvent: (_) {}), AssistantLoopEnd.answered);
      expect(loop.unsentText, '');
      expect(model.requests.map((r) => r.key).toSet(), hasLength(1));
      expect(model.retries, 0);
    });

    test('one it refused goes with the next, as one', () async {
      final model = _Model([offline, _turn(text: 'Hi')]);
      final loop = _loop(model, tools());
      await loop.send('one', context: 'c1', onEvent: (_) {});
      expect(
        await loop.send('two', context: 'c2', onEvent: (_) {}),
        AssistantLoopEnd.answered,
      );
      final sent = model.requests.last;
      expect((sent.text, sent.context), ('one\n\ntwo', 'c2'));
      expect(model.requests, hasLength(2));
      expect(sent.key, isNot(model.requests.first.key));
    });

    test('one that may have landed is settled before the next', () async {
      final model = _Model([lost, _turn(text: 'One'), _turn(text: 'Two')]);
      final loop = _loop(model, tools());
      await loop.send('one', onEvent: (_) {});
      final heard = StringBuffer();
      expect(
        await loop.send(
          'two',
          onEvent: (e) {
            if (e is AssistantTextArrived) heard.write(e.delta);
          },
        ),
        AssistantLoopEnd.answered,
      );
      // The same request, with its own key, then the new one alone.
      expect(model.requests.map((r) => r.text), ['one', 'one', 'two']);
      expect(model.requests[1].key, model.requests[0].key);
      expect('$heard', 'Two');
    });

    test('while there is no telling, both wait', () async {
      final model = _Model([lost, lost, _turn(text: '1'), _turn(text: '2')]);
      final loop = _loop(model, tools());
      await loop.send('one', onEvent: (_) {});
      expect(await loop.send('two', onEvent: (_) {}), AssistantLoopEnd.refused);
      expect(loop.unsentText, 'one\n\ntwo');
      expect(await loop.resume(onEvent: (_) {}), AssistantLoopEnd.answered);
      expect(model.requests.map((r) => r.text), ['one', 'one', 'one', 'two']);
      expect(model.requests.take(3).map((r) => r.key).toSet(), hasLength(1));
    });

    test(
      'a try that never left says nothing of one that may have landed',
      () async {
        // Lost, then offline: by Retry, or by the next message.
        for (final typed in [false, true]) {
          final model = _Model([
            lost,
            offline,
            _turn(text: '1'),
            _turn(text: '2'),
          ]);
          final loop = _loop(model, tools());
          await loop.send('one', onEvent: (_) {});
          if (typed) {
            await loop.send('two', onEvent: (_) {});
            await loop.resume(onEvent: (_) {});
          } else {
            await loop.resume(onEvent: (_) {});
            await loop.send('two', onEvent: (_) {});
          }
          expect(model.requests.map((r) => r.text), [
            'one',
            'one',
            'one',
            'two',
          ]);
          expect(
            model.requests.take(3).map((r) => r.key).toSet(),
            hasLength(1),
          );
        }
      },
    );

    test('once the server says no, it did not land', () async {
      final model = _Model([lost, refused, _turn(text: 'both')]);
      final loop = _loop(model, tools());
      await loop.send('one', onEvent: (_) {});
      await loop.resume(onEvent: (_) {});
      await loop.send('two', onEvent: (_) {});
      expect(model.requests.last.text, 'one\n\ntwo');
    });

    test('given back, it is not sent again', () async {
      final model = _Model([refused, _turn(text: 'Hi')]);
      final loop = _loop(model, tools());
      await loop.send('one', onEvent: (_) {});
      expect(loop.takeBack(), 'one');
      expect(loop.takeBack(), '');
      await loop.send('two', onEvent: (_) {});
      expect(model.requests.last.text, 'two');
    });

    test(
      'what a change came to survives a lost answer, and is sent once',
      () async {
        for (final refusal in [refused, offline, lost]) {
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
            refusal,
            if (refusal.mayHaveLanded) _turn(text: 'Done.'),
            _turn(text: 'Sure.'),
          ]);
          final loop = _loop(model, tools(), phase: AssistantPhase.pitchWrites);
          expect(
            await loop.send('pay', onEvent: (_) {}),
            AssistantLoopEnd.awaitingApproval,
          );
          loop.settleWrite(
            'tu_1',
            const AssistantToolResult(toolUseId: 'tu_1', content: 'Paid 0042.'),
            approved: true,
          );
          expect(
            await loop.continueAfterWrites(onEvent: (_) {}),
            AssistantLoopEnd.refused,
          );
          expect(
            await loop.send('thanks', onEvent: (_) {}),
            AssistantLoopEnd.answered,
          );
          // However it went, the server was told, and never that it wasn't.
          final results = [
            for (final r in model.requests) ...r.results,
          ].map((r) => (r.toolUseId, r.content)).toSet();
          expect(results, {('tu_1', 'Paid 0042.')});
          expect(
            jsonEncode(model.messages.last.blocks.map((b) => b.json).toList()),
            isNot(contains('Not run')),
          );
          expect('Paid 0042.'.allMatches(model.sent.last), hasLength(1));
        }
      },
    );

    test('results a stop left go with the next message', () async {
      final release = Completer<void>();
      final model = _Model([
        _turn(tools: [read]),
        _turn(text: 'OK'),
      ]);
      final loop = _loop(
        model,
        _Tools((_) async {
          await release.future;
          return const AssistantToolSucceeded(null);
        }),
      );
      final run = loop.send(
        'q',
        onEvent: (e) {
          if (e is AssistantToolRunning) loop.stop();
        },
      );
      expect(await run, AssistantLoopEnd.stopped);
      release.complete();
      await loop.send('never mind', onEvent: (_) {});
      final sent = model.requests.last;
      expect(sent.text, 'never mind');
      expect(sent.results.single.toolUseId, 'tu_1');
      expect(sent.results.single.content, contains('stopped'));
    });

    test('results the round cap held back are sent by Continue', () async {
      final model = _Model([
        _turn(tools: [read]),
        _turn(text: 'OK'),
      ]);
      final loop = _loop(model, tools(), maxRounds: 1);
      expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.roundCap);
      expect(await loop.resume(onEvent: (_) {}), AssistantLoopEnd.answered);
      expect(model.requests.last.results.single.toolUseId, 'tu_1');
    });
  });

  test(
    'a message the server took is asked about again, not sent again',
    () async {
      final model = _Model([
        _turn(text: 'half', stop: false),
        _turn(text: 'whole'),
      ]);
      final loop = _loop(
        model,
        _Tools((_) async => const AssistantToolSucceeded(null)),
      );
      expect(
        await loop.send('q', onEvent: (_) {}),
        AssistantLoopEnd.interrupted,
      );
      expect(await loop.resume(onEvent: (_) {}), AssistantLoopEnd.answered);
      expect(model.requests, hasLength(1));
      expect(model.retries, 1);
    },
  );

  test('another app\'s reply is stopped first, when asked', () async {
    final model = _Model([
      const AssistantModelRefused('message_in_progress', messageId: 'm9'),
      _turn(text: 'Hi'),
    ]);
    final loop = _loop(
      model,
      _Tools((_) async => const AssistantToolSucceeded(null)),
    );
    expect(await loop.send('q', onEvent: (_) {}), AssistantLoopEnd.refused);
    expect(loop.lastRefusal!.messageId, 'm9');
    expect(
      await loop.resume(onEvent: (_) {}, stopping: 'm9'),
      AssistantLoopEnd.answered,
    );
    expect(model.stopped, ['m9']);
    expect(model.requests.map((r) => r.key).toSet(), hasLength(1));
  });

  test(
    'nothing is sent before the server has stopped the last reply',
    () async {
      final gate = Completer<void>();
      final model = _GatedModel(gate);
      final loop = _loop(
        model,
        _Tools((_) async => const AssistantToolSucceeded(null)),
      );
      final run = loop.send(
        'one',
        onEvent: (e) {
          if (e is AssistantTextArrived) loop.stop();
        },
      );
      expect(await run, AssistantLoopEnd.stopped);
      final next = loop.send('two', onEvent: (_) {});
      await Future<void>.delayed(Duration.zero);
      expect(model.requests, hasLength(1));
      gate.complete();
      expect(await next, AssistantLoopEnd.answered);
      expect(model.requests, hasLength(2));
    },
  );

  test('a new message answers tool calls left unanswered', () async {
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
      _turn(text: 'later'),
    ]);
    final loop = _loop(
      model,
      _Tools((_) async => const AssistantToolSucceeded(null)),
      phase: AssistantPhase.pitchWrites,
    );
    await loop.send('first', onEvent: (_) {});
    await loop.send('second', onEvent: (_) {});

    final last = (jsonDecode(model.sent.last) as List).last as Map;
    expect((last['content'] as List).map((b) => (b as Map)['type']), [
      'tool_result',
      'text',
    ]);
  });
}

/// A model whose replies the server is slow to stop.
class _GatedModel extends ScriptedAssistantModel {
  _GatedModel(this.gate)
    : super([
        [
          ..._turn(text: 'half').take(3),
          {'type': '__hang'},
        ],
        _turn(text: 'Hi'),
      ]);
  final Completer<void> gate;

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) async =>
      _GatedReply(await super.send(request, toolsHash: toolsHash), gate);
}

class _GatedReply implements AssistantModelStream {
  _GatedReply(this.inner, this.gate);
  final AssistantModelStream inner;
  final Completer<void> gate;

  @override
  Stream<String> get text => inner.text;
  @override
  Future<AssistantModelReply> get reply => inner.reply;
  @override
  Future<void> stop() async {
    await inner.stop();
    await gate.future;
  }
}
