import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_transcript.dart';

AssistantToolUse _call(String id) =>
    AssistantToolUse(id: id, name: 'find_invoices', input: const {});

void main() {
  test('every open call is answered once, in the order it was made', () {
    final t = AssistantTranscript()..replied([_call('a'), _call('b')]);
    expect(t.openCalls, ['a', 'b']);

    final results = t.answer([
      const AssistantToolResult(toolUseId: 'b', content: '{}'),
    ], unansweredReason: 'The user moved on.');

    expect(
      [for (final r in results) r.toJson()],
      [
        {'tool_use_id': 'a', 'content': 'The user moved on.', 'is_error': true},
        {'tool_use_id': 'b', 'content': '{}'},
      ],
    );
    expect(t.openCalls, isEmpty);
    expect(t.answer(const []), isEmpty);
  });

  test('a result for another call, or two for one, is a caller bug', () {
    final t = AssistantTranscript()..replied([_call('a')]);
    const a = AssistantToolResult(toolUseId: 'a', content: '');
    const other = AssistantToolResult(toolUseId: 'nope', content: '');
    expect(() => t.answer([other]), throwsArgumentError);
    expect(() => t.answer([a, a]), throwsArgumentError);
    expect(t.openCalls, ['a']);
  });

  test('what the model declined does not count as typed', () {
    final t = AssistantTranscript()
      ..said('first')
      ..replied(const [])
      ..said('bad')
      ..said('worse')
      ..declined()
      ..said('next');
    expect(t.userTypedText, 'first\nnext');
  });

  group('a request', () {
    test('says only what it has, under a key of its own', () {
      final a = AssistantRequest(text: 'q');
      expect(a.toJson(), {'idempotency_key': a.key, 'text': 'q'});
      expect(a.key, hasLength(36));
      expect(a.key, isNot(AssistantRequest(text: 'q').key));

      final b = AssistantRequest(
        context: '<context>c</context>',
        results: const [
          AssistantToolResult(toolUseId: 'a', content: '[]', isError: true),
        ],
      );
      expect(b.toJson(), {
        'idempotency_key': b.key,
        'context': '<context>c</context>',
        'results': [
          {'tool_use_id': 'a', 'content': '[]', 'is_error': true},
        ],
      });
    });

    test('never taken, goes with the next under a new key', () {
      final a = AssistantRequest(
        text: 'one',
        context: 'old',
        results: const [AssistantToolResult(toolUseId: 'a', content: '1')],
      );
      final b = AssistantRequest(
        text: 'two',
        context: 'new',
        results: const [AssistantToolResult(toolUseId: 'b', content: '2')],
      );
      final both = a.followedBy(b);
      expect(both.text, 'one\n\ntwo');
      expect(both.context, 'new');
      expect(both.results.map((r) => r.toolUseId), ['a', 'b']);
      expect({a.key, b.key, both.key}, hasLength(3));
      expect(a.followedBy(AssistantRequest()).text, 'one');
      expect(a.followedBy(AssistantRequest()).context, 'old');
    });
  });

  test('the context block', () {
    expect(
      assistantContextBlock(
        isoDate: '2026-12-03',
        weekday: 'Thu',
        timezone: 'Europe/London',
        currencyCode: 'GBP',
        locale: 'en_GB',
      ),
      '<context>date 2026-12-03 (Thu) · tz Europe/London · currency GBP · '
      'locale en_GB</context>',
    );
  });
}
