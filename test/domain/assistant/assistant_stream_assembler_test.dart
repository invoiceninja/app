import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_stream_assembler.dart';

String _e(Map<String, Object?> event) => jsonEncode(event);

AssistantStreamAssembler _feed(List<Map<String, Object?>> events) {
  final a = AssistantStreamAssembler();
  for (final e in events) {
    a.add(e['type'] as String?, _e(e));
  }
  return a;
}

const _start = {
  'type': 'message_start',
  'message': {'model': 'claude-opus-5-5'},
};
const _stop = {'type': 'message_stop'};

Map<String, Object?> _blockStart(int i, Map<String, Object?> block) => {
  'type': 'content_block_start',
  'index': i,
  'content_block': block,
};

Map<String, Object?> _delta(int i, Map<String, Object?> delta) => {
  'type': 'content_block_delta',
  'index': i,
  'delta': delta,
};

Map<String, Object?> _blockStop(int i) => {
  'type': 'content_block_stop',
  'index': i,
};

void main() {
  test('assembles thinking, text and a tool call with its input', () {
    final a = _feed([
      _start,
      _blockStart(0, {'type': 'thinking', 'thinking': '', 'signature': ''}),
      _delta(0, {'type': 'thinking_delta', 'thinking': 'Look '}),
      _delta(0, {'type': 'thinking_delta', 'thinking': 'it up.'}),
      _delta(0, {'type': 'signature_delta', 'signature': 'c2ln'}),
      _blockStop(0),
      _blockStart(1, {'type': 'text', 'text': ''}),
      _delta(1, {'type': 'text_delta', 'text': 'Checking'}),
      _delta(1, {'type': 'text_delta', 'text': '…'}),
      _blockStop(1),
      _blockStart(2, {
        'type': 'tool_use',
        'id': 'tu_1',
        'name': 'find_invoices',
        'input': <String, Object?>{},
        'caller': {'type': 'direct'},
      }),
      _delta(2, {'type': 'input_json_delta', 'partial_json': '{"status":'}),
      _delta(2, {'type': 'input_json_delta', 'partial_json': '"overdue"}'}),
      _blockStop(2),
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'tool_use'},
      },
      _stop,
    ]);

    expect(a.isComplete, isTrue);
    expect(a.stopReason, 'tool_use');
    expect(a.model, 'claude-opus-5-5');
    final blocks = a.blocks.map((b) => jsonDecode(b) as Map).toList();
    expect(blocks[0], {
      'type': 'thinking',
      'thinking': 'Look it up.',
      'signature': 'c2ln',
    });
    expect(blocks[1], {'type': 'text', 'text': 'Checking…'});
    expect(blocks[2], {
      'type': 'tool_use',
      'id': 'tu_1',
      'name': 'find_invoices',
      'input': {'status': 'overdue'},
      'caller': {'type': 'direct'},
    });
  });

  test('a tool call with no input deltas keeps an empty object', () {
    final a = _feed([
      _start,
      _blockStart(0, {
        'type': 'tool_use',
        'id': 'tu_1',
        'name': 'get_aging_totals',
        'input': <String, Object?>{},
      }),
      _blockStop(0),
      _stop,
    ]);
    expect(a.blocks.single, contains('"input":{}'));
  });

  test('truncated tool input stays text, so the mapper refuses it', () {
    final a = _feed([
      _start,
      _blockStart(0, {'type': 'tool_use', 'id': 't', 'name': 'x', 'input': {}}),
      _delta(0, {'type': 'input_json_delta', 'partial_json': '{"ids":["a'}),
      _blockStop(0),
      _stop,
    ]);
    expect((jsonDecode(a.blocks.single) as Map)['input'], '{"ids":["a');
  });

  test('blocks that arrive whole are kept whole', () {
    final a = _feed([
      _start,
      _blockStart(0, {'type': 'redacted_thinking', 'data': 'opaque'}),
      _blockStop(0),
      _blockStart(1, {
        'type': 'fallback',
        'from': {'model': 'a'},
        'to': {'model': 'b'},
      }),
      _blockStop(1),
      _stop,
    ]);
    expect(a.blocks.map((b) => (jsonDecode(b) as Map)['type']), [
      'redacted_thinking',
      'fallback',
    ]);
  });

  test('a stream that ends without message_stop is not complete', () {
    final a = _feed([
      _start,
      _blockStart(0, {'type': 'text', 'text': ''}),
      _delta(0, {'type': 'text_delta', 'text': 'half'}),
    ]);
    expect(a.isComplete, isFalse);
  });

  test('an error event fails the turn and ignores what follows', () {
    final a = AssistantStreamAssembler();
    final update = a.add(
      'error',
      _e({
        'type': 'error',
        'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
      }),
    );
    expect(update, isA<AssistantStreamFailed>());
    expect(a.error!.type, 'overloaded_error');
    a.add('message_stop', _e(_stop));
    expect(a.isComplete, isFalse);
  });

  test('reports text and tool starts for the UI', () {
    final a = AssistantStreamAssembler();
    a.add(null, _e(_start));
    a.add(null, _e(_blockStart(0, {'type': 'text', 'text': ''})));
    final text = a.add(
      null,
      _e(_delta(0, {'type': 'text_delta', 'text': 'Hi'})),
    );
    expect((text! as AssistantTextDelta).delta, 'Hi');
    final tool = a.add(
      null,
      _e(
        _blockStart(1, {
          'type': 'tool_use',
          'id': 'tu_9',
          'name': 'find_clients',
        }),
      ),
    );
    expect((tool! as AssistantToolStarted).name, 'find_clients');
    expect(a.add('ping', '{"type":"ping"}'), isNull);
    expect(a.add(null, 'not json'), isNull);
  });
}
