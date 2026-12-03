import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';

class _Model implements AssistantModelPort {
  _Model(this.turns);
  final List<Object> turns;
  final contexts = <String>[];
  _Stream? current;

  @override
  Future<AssistantModelStream> open({
    required String messagesJson,
    required String toolsHash,
  }) async {
    final messages = jsonDecode(messagesJson) as List;
    final first = ((messages.last as Map)['content'] as List).first as Map;
    if (first['type'] == 'text') contexts.add(first['text'] as String);
    final turn = turns.removeAt(0);
    if (turn is AssistantModelRefused) throw turn;
    return current = _Stream(turn as List<Map<String, Object?>>);
  }
}

class _Stream implements AssistantModelStream {
  _Stream(List<Map<String, Object?>> script) {
    scheduleMicrotask(() async {
      for (final e in script) {
        if (controller.isClosed || e['type'] == '__hang') return;
        controller.add((event: e['type'] as String?, data: jsonEncode(e)));
        await Future<void>.delayed(Duration.zero);
      }
      await controller.close();
    });
  }

  final controller = StreamController<({String? event, String data})>();

  @override
  Stream<({String? event, String data})> get events => controller.stream;

  @override
  void cancel() => controller.close();
}

class _Tools implements AssistantToolPort {
  @override
  Future<AssistantToolOutcome> run(McpCall call) async =>
      const AssistantToolSucceeded({
        'data': [
          {'id': 'A', 'client_id': 'c1'},
          {'id': 'B', 'client_id': 'c1'},
        ],
        'meta': {
          'pagination': {'total': 2},
        },
      });
}

List<Map<String, Object?>> _turn({String? text, String? tool}) => [
  {'type': 'message_start', 'message': <String, Object?>{}},
  if (text != null) ...[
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
  ],
  if (tool != null) ...[
    {
      'type': 'content_block_start',
      'index': 1,
      'content_block': {
        'type': 'tool_use',
        'id': 'tu_1',
        'name': tool,
        'input': <String, Object?>{},
      },
    },
    {'type': 'content_block_stop', 'index': 1},
  ],
  {
    'type': 'message_delta',
    'delta': {'stop_reason': tool == null ? 'end_turn' : 'tool_use'},
  },
  {'type': 'message_stop'},
];

AssistantViewModel _vm(_Model model, {int maxRounds = 12}) =>
    AssistantViewModel(
      newLoop: () => AssistantLoop(
        model: model,
        tools: _Tools(),
        projector: AssistantResultProjector(clientLookup: (_) => null),
        toolsHash: 'h',
        phase: AssistantPhase.readOnly,
        maxRounds: maxRounds,
      ),
      contextBlock: (_) => '<context>date 2026-12-03 (Thu)</context>',
    );

void main() {
  test('a question streams into one reply with its tool rows', () async {
    final model = _Model([
      _turn(text: 'Looking. ', tool: 'find_invoices'),
      _turn(text: 'Two: [[results:r1]]'),
    ]);
    final vm = _vm(model);
    var notified = 0;
    vm.addListener(() => notified++);

    await vm.send('  What is overdue?  ');

    expect(vm.items, hasLength(2));
    expect((vm.items.first as AssistantUserItem).text, 'What is overdue?');
    final reply = vm.items.last as AssistantReplyItem;
    expect(reply.text.toString(), 'Looking. Two: [[results:r1]]');
    expect(reply.streaming, isFalse);
    expect(reply.notice, isNull);
    expect(reply.tools.single.state, AssistantToolState.done);
    expect(reply.tools.single.count, 2);
    expect(vm.result('r1')!.rows, hasLength(2));
    expect(model.contexts.single, startsWith('<context>'));
    expect(notified, greaterThan(3));
  });

  test('the record on screen rides in the context', () async {
    final model = _Model([_turn(text: 'ok')]);
    final vm = AssistantViewModel(
      newLoop: () => AssistantLoop(
        model: model,
        tools: _Tools(),
        projector: AssistantResultProjector(clientLookup: (_) => null),
        toolsHash: 'h',
        phase: AssistantPhase.readOnly,
      ),
      contextBlock: (screen) => '<context>viewing $screen</context>',
    );
    await vm.send('what is this?', screen: 'invoice A1');
    expect(model.contexts.single, '<context>viewing invoice A1</context>');
  });

  test('blank text and a second send while working are ignored', () async {
    final model = _Model([_turn(text: 'hi')]);
    final vm = _vm(model);
    await vm.send('   ');
    expect(vm.items, isEmpty);
    final first = vm.send('one');
    await vm.send('two');
    await first;
    expect(vm.items.whereType<AssistantUserItem>().map((i) => i.text), ['one']);
  });

  test('a server refusal ends the reply with its notice', () async {
    for (final (code, notice) in [
      ('budget_exhausted', AssistantNotice.limit),
      ('upstream_busy', AssistantNotice.busy),
      ('consent_required', AssistantNotice.consentRequired),
      ('offline', AssistantNotice.offline),
      ('something_new', AssistantNotice.error),
    ]) {
      final vm = _vm(_Model([AssistantModelRefused(code)]));
      await vm.send('q');
      expect(
        (vm.items.last as AssistantReplyItem).notice,
        notice,
        reason: code,
      );
    }
  });

  test('the round cap offers Continue, which resumes', () async {
    final again = _turn(tool: 'list_tax_rates');
    final vm = _vm(_Model([again, again, _turn(text: 'done')]), maxRounds: 2);
    await vm.send('q');
    expect(vm.canContinue, isTrue);
    await vm.continueRun();
    expect(vm.canContinue, isFalse);
    expect((vm.items.last as AssistantReplyItem).text.toString(), 'done');
  });

  test('stop ends the reply as stopped', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
    ]);
    final vm = _vm(model);
    final run = vm.send('q');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.stop();
    await run;
    expect(
      (vm.items.last as AssistantReplyItem).notice,
      AssistantNotice.stopped,
    );
    expect(vm.isWorking, isFalse);
  });

  test('a new chat forgets the conversation', () async {
    final vm = _vm(_Model([_turn(text: 'a'), _turn(text: 'b')]));
    await vm.send('first');
    vm.newChat();
    expect(vm.items, isEmpty);
    await vm.send('second');
    expect(vm.items, hasLength(2));
  });

  test('a reply New chat replaced changes nothing in the new chat', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
      _turn(text: 'fresh'),
    ]);
    final vm = _vm(model);
    final old = vm.send('old question');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.newChat();
    await old;
    await vm.send('new question');
    final reply = vm.items.last as AssistantReplyItem;
    expect(reply.text.toString(), 'fresh');
    expect(reply.notice, isNull);
    expect(vm.items, hasLength(2));
  });

  test('a refusal is reported with its code', () async {
    final codes = <String>[];
    final vm = AssistantViewModel(
      newLoop: () => AssistantLoop(
        model: _Model([const AssistantModelRefused('consent_required')]),
        tools: _Tools(),
        projector: AssistantResultProjector(clientLookup: (_) => null),
        toolsHash: 'h',
        phase: AssistantPhase.readOnly,
      ),
      contextBlock: (_) => '',
      onRefused: codes.add,
    );
    await vm.send('q');
    expect(codes, ['consent_required']);
  });

  test('no notification after dispose', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
    ]);
    final vm = _vm(model);
    final run = vm.send('q');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.dispose();
    await run;
  });
}
