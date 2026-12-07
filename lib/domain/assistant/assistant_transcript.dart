import 'dart:convert';

import 'package:admin/domain/assistant/assistant_tools.dart';

/// The AI assistant's conversation, kept in the exact shape the Messages API
/// is sent (docs/ai-assistant.md § Transcript).
///
/// Three rules the API enforces live here, so no caller can break them:
///
/// * **Append-only, byte-stable.** Each content block is stored once, as the
///   JSON string it was encoded as, and replayed verbatim. Opus 5.5 binds a
///   thinking block to everything before it; re-encoding a block (key order,
///   escapes, `{}` vs `[]`) or editing history drops reasoning and the cache.
/// * **One `tool_result` per `tool_use`.** Before any user text is added,
///   every `tool_use` of the last assistant turn has exactly one result;
///   anything unanswered (Stop, decline, round cap, company switch) is filled
///   in as an error. Results come before the text in the same message.
/// * **Only completed turns are stored.** A turn that stopped on
///   `max_tokens`, `refusal`, an unknown stop reason or a broken stream, or
///   that said and called nothing, is dropped whole and none of its tools run.
///   After a refusal the user text that triggered it is not replayed.
///
/// A server-side fallback (`fallback` block) means the blocks before the last
/// one came from the refused model: its `thinking`, `redacted_thinking` and
/// `tool_use` blocks are dropped and its text is kept; only `tool_use` blocks
/// after the last `fallback` run.
class AssistantTranscript {
  final List<AssistantMessage> _messages = [];

  List<AssistantMessage> get messages => List.unmodifiable(_messages);

  bool get isEmpty => _messages.isEmpty;

  /// `tool_use` ids of the last assistant turn that have no result yet.
  Set<String> get pendingToolUseIds {
    if (_messages.isEmpty || _messages.last.role != AssistantRole.assistant) {
      return const {};
    }
    return {
      for (final b in _messages.last.blocks)
        if (b.type == 'tool_use') b.decoded['id'] as String,
    };
  }

  /// Adds the user's next turn: the results for the last turn's tool calls,
  /// then (optionally) [context] and [text]. A pending `tool_use` missing
  /// from [results] is answered with [unansweredReason] as an error.
  ///
  /// [results] may name only pending ids; anything else is a caller bug.
  void addUserTurn({
    String? text,
    String? context,
    List<AssistantToolResult> results = const [],
    String unansweredReason = 'Not run: the user moved on.',
  }) {
    final pending = pendingToolUseIds;
    final byId = <String, AssistantToolResult>{};
    for (final r in results) {
      if (!pending.contains(r.toolUseId)) {
        throw ArgumentError('No pending tool_use ${r.toolUseId}');
      }
      if (byId.containsKey(r.toolUseId)) {
        throw ArgumentError('Two results for ${r.toolUseId}');
      }
      byId[r.toolUseId] = r;
    }

    final blocks = <AssistantBlock>[
      // In the order the tool calls were made.
      for (final id in _pendingInOrder())
        (byId[id] ??
                AssistantToolResult(
                  toolUseId: id,
                  content: unansweredReason,
                  isError: true,
                ))
            .toBlock(),
      if (context != null && context.isNotEmpty)
        AssistantBlock.encode({'type': 'text', 'text': context}),
      if (text != null && text.isNotEmpty)
        AssistantBlock.encode({'type': 'text', 'text': text}),
    ];
    if (blocks.isEmpty) throw ArgumentError('Empty user turn');

    // A refusal can leave a user message of tool results at the tail; the
    // next turn continues it rather than adding a second user message.
    if (_messages.isNotEmpty && _messages.last.role == AssistantRole.user) {
      final last = _messages.removeLast();
      _messages.add(
        AssistantMessage(AssistantRole.user, [...last.blocks, ...blocks]),
      );
    } else {
      _messages.add(AssistantMessage(AssistantRole.user, blocks));
    }
  }

  /// Records a finished assistant turn from the raw JSON of its content
  /// blocks and returns the tool calls to run.
  ///
  /// Nothing is stored (and nothing runs) unless [stopReason] is `end_turn`,
  /// `tool_use` or `stop_sequence` and the turn says or calls something.
  AssistantTurnOutcome addAssistantTurn(
    List<String> blockJson, {
    required String? stopReason,
  }) {
    if (_messages.isEmpty || _messages.last.role != AssistantRole.user) {
      throw StateError('An assistant turn must follow a user turn');
    }
    if (!const {'end_turn', 'tool_use', 'stop_sequence'}.contains(stopReason)) {
      if (stopReason == 'refusal') _dropRefusedUserText();
      return AssistantTurnOutcome.discarded(stopReason);
    }

    final blocks = [for (final j in blockJson) AssistantBlock(j)];
    final lastFallback = blocks.lastIndexWhere((b) => b.type == 'fallback');
    final afterFallback = <AssistantBlock>[
      for (final (i, b) in blocks.indexed)
        if (i > lastFallback ||
            !const {
              'thinking',
              'redacted_thinking',
              'tool_use',
            }.contains(b.type))
          b,
    ];
    // The API refuses an empty text block on replay, which would fail every
    // later turn. Dropping one before a thinking block edits what that block
    // is bound to, but the proxy replays with `drop_block`, so the cost is
    // that block's thinking, never the conversation.
    final kept = <AssistantBlock>[
      for (final b in afterFallback)
        if (!b.isBlankText) b,
    ];
    // Nothing said and nothing called (thinking alone, which the API can end
    // a turn with) is no answer.
    if (!kept.any((b) => b.type == 'text' || b.type == 'tool_use')) {
      return AssistantTurnOutcome.discarded(stopReason);
    }

    _messages.add(AssistantMessage(AssistantRole.assistant, kept));
    return AssistantTurnOutcome(
      stored: true,
      stopReason: stopReason,
      toolUses: [
        for (final b in kept)
          if (b.type == 'tool_use')
            AssistantToolUse(
              id: b.decoded['id'] as String,
              name: b.decoded['name'] as String,
              input: b.decoded['input'],
            ),
      ],
    );
  }

  /// The `messages` array, encoded by splicing each stored block's original
  /// JSON — never re-encoding it.
  String encodeMessages() {
    final out = StringBuffer('[');
    for (final (i, m) in _messages.indexed) {
      if (i > 0) out.write(',');
      out
        ..write('{"role":"')
        ..write(m.role.name)
        ..write('","content":[')
        ..write(m.blocks.map((b) => b.json).join(','))
        ..write(']}');
    }
    out.write(']');
    return out.toString();
  }

  /// Everything the user typed (not context, not tool results) — the
  /// baseline for the taint check.
  String get userTypedText => [
    for (final m in _messages)
      if (m.role == AssistantRole.user)
        for (final b in m.blocks)
          if (b.type == 'text' && !b.isContext) b.decoded['text'] as String,
  ].join('\n');

  List<String> _pendingInOrder() {
    if (_messages.isEmpty || _messages.last.role != AssistantRole.assistant) {
      return const [];
    }
    return [
      for (final b in _messages.last.blocks)
        if (b.type == 'tool_use') b.decoded['id'] as String,
    ];
  }

  /// A refusal drops the user text that caused it. When the refused turn
  /// followed tool results, their content may be the cause (text planted in
  /// a record), and replaying it would refuse every later turn too — so each
  /// result is kept, as the API requires, but withheld. A change's outcome is
  /// kept as it was: the app wrote it, so it can't be the cause, and without
  /// it the model wouldn't know the change was made and could propose it
  /// again.
  void _dropRefusedUserText() {
    final last = _messages.removeLast();
    final writes = <String>{
      if (_messages.isNotEmpty &&
          _messages.last.role == AssistantRole.assistant)
        for (final b in _messages.last.blocks)
          if (b.type == 'tool_use' &&
              (assistantTool(b.decoded['name'] as String)?.isWrite ?? false))
            b.decoded['id'] as String,
    };
    final results = [
      for (final b in last.blocks)
        if (b.type == 'tool_result')
          writes.contains(b.decoded['tool_use_id'])
              ? b
              : AssistantToolResult(
                  toolUseId: b.decoded['tool_use_id'] as String,
                  content: kAssistantResultWithheld,
                  isError: true,
                ).toBlock(),
    ];
    if (results.isNotEmpty) {
      _messages.add(AssistantMessage(AssistantRole.user, results));
    }
  }
}

/// What a tool result becomes when the turn after it was refused.
const kAssistantResultWithheld =
    'Result withheld: the reply that followed it was refused.';

enum AssistantRole { user, assistant }

class AssistantMessage {
  AssistantMessage(this.role, List<AssistantBlock> blocks)
    : blocks = List.unmodifiable(blocks);

  final AssistantRole role;
  final List<AssistantBlock> blocks;
}

/// One content block, held as the JSON string it was encoded as.
class AssistantBlock {
  AssistantBlock(this.json);

  /// Encodes [block] once; the string is what every later request replays.
  factory AssistantBlock.encode(Map<String, Object?> block) =>
      AssistantBlock(jsonEncode(block));

  final String json;
  late final Map<String, dynamic> decoded =
      jsonDecode(json) as Map<String, dynamic>;

  String get type => decoded['type'] as String;

  bool get isContext =>
      type == 'text' && (decoded['text'] as String).startsWith('<context>');

  bool get isBlankText =>
      type == 'text' && ((decoded['text'] as String?) ?? '').trim().isEmpty;
}

class AssistantToolUse {
  const AssistantToolUse({
    required this.id,
    required this.name,
    required this.input,
  });

  final String id;
  final String name;
  final Object? input;
}

class AssistantToolResult {
  const AssistantToolResult({
    required this.toolUseId,
    required this.content,
    this.isError = false,
  });

  final String toolUseId;

  /// The text the model reads (a projected JSON result or an explanation).
  final String content;
  final bool isError;

  AssistantBlock toBlock() => AssistantBlock.encode({
    'type': 'tool_result',
    'tool_use_id': toolUseId,
    'content': content,
    if (isError) 'is_error': true,
  });
}

class AssistantTurnOutcome {
  const AssistantTurnOutcome({
    required this.stored,
    required this.stopReason,
    required this.toolUses,
  });

  const AssistantTurnOutcome.discarded(this.stopReason)
    : stored = false,
      toolUses = const [];

  /// False when the turn was dropped (bad stop reason, or nothing said or
  /// called).
  final bool stored;
  final String? stopReason;

  /// The calls to run, in order. Empty when [stored] is false.
  final List<AssistantToolUse> toolUses;
}

/// The context block that opens a user turn, in the fixed format the system
/// prompt describes.
String assistantContextBlock({
  required String isoDate,
  required String weekday,
  required String timezone,
  required String currencyCode,
  required String locale,
  String? screen,
}) {
  final parts = [
    'date $isoDate ($weekday)',
    'tz $timezone',
    'currency $currencyCode',
    'locale $locale',
    if (screen != null && screen.isNotEmpty) 'viewing $screen',
  ];
  return '<context>${parts.join(' · ')}</context>';
}
