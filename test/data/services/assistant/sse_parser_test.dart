import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/assistant/sse_parser.dart';

Future<List<SseEvent>> _parse(List<List<int>> chunks) =>
    Stream<List<int>>.fromIterable(
      chunks,
    ).transform(const SseParser()).toList();

List<int> _b(String s) => utf8.encode(s);

void main() {
  test('parses a named event with JSON data', () async {
    final events = await _parse([
      _b('event: message_start\ndata: {"type":"message_start"}\n\n'),
    ]);
    expect(events, hasLength(1));
    expect(events.single.event, 'message_start');
    expect(events.single.data, '{"type":"message_start"}');
  });

  test('drops keepalive comments', () async {
    final events = await _parse([
      _b(': ping\n\n'),
      _b('event: ping\ndata: {}\n\n'),
      _b(': ping\n'),
    ]);
    expect(events.map((e) => e.event), ['ping']);
  });

  test('joins multi-line data with newlines', () async {
    final events = await _parse([_b('data: a\ndata: b\n\n')]);
    expect(events.single.data, 'a\nb');
    expect(events.single.event, isNull);
  });

  test('a chunk split anywhere parses the same', () async {
    const raw =
        'event: content_block_delta\r\n'
        'data: {"text":"café — ok"}\r\n\r\n'
        'event: message_stop\ndata: {}\n\n';
    final bytes = _b(raw);
    final whole = await _parse([bytes]);
    final oneByte = await _parse([
      for (final b in bytes) [b],
    ]);
    expect(
      oneByte.map((e) => [e.event, e.data]),
      whole.map((e) => [e.event, e.data]),
    );
    expect(whole.first.data, '{"text":"café — ok"}');
  });

  test('strips exactly one leading space', () async {
    final events = await _parse([_b('data:  two\ndata:none\n\n')]);
    expect(events.single.data, ' two\nnone');
  });

  test('an event without data is not dispatched', () async {
    final events = await _parse([_b('event: lonely\n\n')]);
    expect(events, isEmpty);
  });

  test('an unterminated event at end of stream is discarded', () async {
    final events = await _parse([
      _b('event: a\ndata: 1\n\nevent: b\ndata: {"half":'),
    ]);
    expect(events.map((e) => e.event), ['a']);
  });

  test('carries the id field and ignores retry/unknown fields', () async {
    final events = await _parse([
      _b('id: 7\nretry: 100\nfoo: bar\ndata: x\n\n'),
    ]);
    expect(events.single.id, '7');
    expect(events.single.data, 'x');
  });
}
