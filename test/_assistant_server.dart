import 'dart:async';
import 'dart:convert';

import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';

/// The server's side of the AI assistant's conversation, for tests: what it
/// keeps and sends the model (`App\\Services\\Assistant\\AssistantTranscript`
/// and `AssistantReply`, whose own tests are there), so a test can script the
/// model's events and read what the model was sent.

/// A scripted model: each turn is the upstream's events, or a refusal.
class ScriptedAssistantModel implements AssistantModelPort {
  ScriptedAssistantModel(this.turns);

  final List<Object> turns;

  /// The messages the model was sent, each time it was asked.
  final sent = <String>[];

  /// What the app sent the server, refused or not.
  final requests = <AssistantRequest>[];

  /// The replies asked for again.
  int retries = 0;

  /// The replies of others' it stopped.
  final stopped = <String>[];
  bool forgotten = false;
  ScriptedAssistantReply? current;

  AssistantServerTranscript _server = AssistantServerTranscript();

  /// What the server keeps.
  List<AssistantMessage> get messages => _server.messages;

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) async {
    requests.add(request);
    final took = _server.copy()..take(request);
    sent.add(took.encodeMessages());
    final turn = turns.removeAt(0);
    if (turn is AssistantModelRefused) {
      if (turn.mayHaveLanded) _landed = took;
      throw turn;
    }
    _server = took;
    return _start(turn as List<Map<String, Object?>>);
  }

  AssistantServerTranscript? _landed;

  /// The request no answer came back for reached the server after all.
  void land() => _server = _landed!;

  @override
  Future<AssistantModelStream> retry() async {
    retries++;
    sent.add(_server.encodeMessages());
    final turn = turns.removeAt(0);
    if (turn is AssistantModelRefused) throw turn;
    return _start(turn as List<Map<String, Object?>>);
  }

  ScriptedAssistantReply _start(List<Map<String, Object?>> script) =>
      current = ScriptedAssistantReply(script, _server);

  @override
  Future<void> stop(String messageId) async => stopped.add(messageId);

  @override
  void forget() => forgotten = true;
}

/// A reply made of the upstream's events; `__hang` never ends.
class ScriptedAssistantReply implements AssistantModelStream {
  ScriptedAssistantReply(
    List<Map<String, Object?>> script,
    AssistantServerTranscript server,
  ) {
    _reply.future.ignore();
    scheduleMicrotask(() async {
      final assembler = AssistantStreamAssembler();
      for (final e in script) {
        if (cancelled || e['type'] == '__hang') return;
        final update = assembler.add(e['type'] as String?, jsonEncode(e));
        if (update is AssistantTextDelta) _text.add(update.delta);
        await Future<void>.delayed(Duration.zero);
      }
      if (cancelled) return;
      _reply.complete(assistantReplyOf(assembler, server));
      await _text.close();
    });
  }

  final _text = StreamController<String>();
  final _reply = Completer<AssistantModelReply>();
  bool cancelled = false;

  @override
  Stream<String> get text => _text.stream;

  @override
  Future<AssistantModelReply> get reply => _reply.future;

  @override
  Future<void> stop() async {
    if (_reply.isCompleted) return;
    cancelled = true;
    _reply.complete(const AssistantModelReply(AssistantReplyStatus.stopped));
    unawaited(_text.close());
  }
}

/// How the server ends the reply [assembler] put together, kept in [server].
AssistantModelReply assistantReplyOf(
  AssistantStreamAssembler assembler,
  AssistantServerTranscript server,
) {
  if (!assembler.isComplete) {
    return const AssistantModelReply(
      AssistantReplyStatus.failed,
      errorType: 'upstream_unavailable',
    );
  }
  final outcome = server.addAssistantTurn(
    assembler.blocks,
    stopReason: assembler.stopReason,
  );
  return AssistantModelReply(
    outcome.stored
        ? AssistantReplyStatus.done
        : assembler.stopReason == 'refusal'
        ? AssistantReplyStatus.refused
        : AssistantReplyStatus.failed,
    toolUses: outcome.toolUses,
    stopReason: assembler.stopReason,
  );
}

AssistantBlock _result(AssistantToolResult r) =>
    AssistantBlock.encode({'type': 'tool_result', ...r.toJson()});

class AssistantServerTranscript {
  AssistantServerTranscript();

  final List<AssistantMessage> _messages = [];

  AssistantServerTranscript copy() =>
      AssistantServerTranscript().._messages.addAll(_messages);

  /// The user's message: [request], after any the model has not answered.
  void take(AssistantRequest request) => addUserTurn(
    text: request.text,
    context: request.context,
    results: [
      for (final r in request.results)
        if (pendingToolUseIds.contains(r.toolUseId)) r,
    ],
  );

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
        _result(
          byId[id] ??
              AssistantToolResult(
                toolUseId: id,
                content: unansweredReason,
                isError: true,
              ),
        ),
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
              : _result(
                  AssistantToolResult(
                    toolUseId: b.decoded['tool_use_id'] as String,
                    content: 'Result withheld.',
                    isError: true,
                  ),
                ),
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

class AssistantStreamAssembler {
  final Map<int, Map<String, dynamic>> _open = {};
  final Map<int, StringBuffer> _partialJson = {};
  final List<(int, String)> _done = [];
  String? _stopReason;
  String? _model;
  bool _stopped = false;
  AssistantStreamError? _error;

  /// The stop reason from `message_delta`, once it arrived.
  String? get stopReason => _stopReason;

  /// The model that produced the message (a fallback may change it).
  String? get model => _model;

  /// Whether `message_stop` arrived: only a stopped turn may be stored.
  bool get isComplete => _stopped && _error == null;

  /// The stream's own `error` event, if one arrived.
  AssistantStreamError? get error => _error;

  /// The finished blocks as JSON, in stream order.
  List<String> get blocks {
    final sorted = [..._done]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, json) in sorted) json];
  }

  /// Applies one event. Returns what changed, for the UI; null for an event
  /// that changes nothing it shows.
  AssistantStreamUpdate? add(String? event, String data) {
    if (_stopped) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final type = decoded['type'] as String? ?? event;
    switch (type) {
      case 'message_start':
        final message = decoded['message'];
        if (message is Map) _model = message['model'] as String?;
        return null;
      case 'content_block_start':
        final index = decoded['index'];
        final block = decoded['content_block'];
        if (index is! int || block is! Map<String, dynamic>) return null;
        _open[index] = Map<String, dynamic>.of(block);
        if (block['type'] == 'tool_use') {
          _partialJson[index] = StringBuffer();
          return AssistantStreamUpdate.toolStarted(
            id: block['id'] as String? ?? '',
            name: block['name'] as String? ?? '',
          );
        }
        if (block['type'] == 'fallback') {
          return const AssistantStreamUpdate.fallback();
        }
        return null;
      case 'content_block_delta':
        return _delta(decoded);
      case 'content_block_stop':
        final index = decoded['index'];
        if (index is! int) return null;
        _close(index);
        return null;
      case 'message_delta':
        final delta = decoded['delta'];
        if (delta is Map && delta['stop_reason'] is String) {
          _stopReason = delta['stop_reason'] as String;
        }
        return null;
      case 'message_stop':
        // A block the stream never closed is closed with what it has.
        for (final index in [..._open.keys]) {
          _close(index);
        }
        _stopped = true;
        return null;
      case 'error':
        final err = decoded['error'];
        _error = AssistantStreamError(
          type: err is Map ? '${err['type'] ?? 'error'}' : 'error',
          message: err is Map ? '${err['message'] ?? ''}' : '',
        );
        _stopped = true;
        return AssistantStreamUpdate.failed(_error!);
      default:
        // `ping` and anything newer.
        return null;
    }
  }

  AssistantStreamUpdate? _delta(Map<String, dynamic> event) {
    final index = event['index'];
    final delta = event['delta'];
    if (index is! int || delta is! Map) return null;
    final block = _open[index];
    if (block == null) return null;
    switch (delta['type']) {
      case 'text_delta':
        final text = '${delta['text'] ?? ''}';
        block['text'] = '${block['text'] ?? ''}$text';
        return AssistantStreamUpdate.text(text);
      case 'thinking_delta':
        block['thinking'] =
            '${block['thinking'] ?? ''}${delta['thinking'] ?? ''}';
        return const AssistantStreamUpdate.thinking();
      case 'signature_delta':
        block['signature'] =
            '${block['signature'] ?? ''}${delta['signature'] ?? ''}';
        return null;
      case 'input_json_delta':
        _partialJson[index]?.write(delta['partial_json'] ?? '');
        return null;
      default:
        return null;
    }
  }

  void _close(int index) {
    final block = _open.remove(index);
    if (block == null) return;
    final partial = _partialJson.remove(index);
    if (partial != null) {
      final raw = partial.toString();
      Object? input = <String, dynamic>{};
      if (raw.trim().isNotEmpty) {
        try {
          input = jsonDecode(raw);
        } on FormatException {
          // Truncated input: kept as the raw text, so the mapper refuses it
          // as invalid instead of running a call built from half an object.
          input = raw;
        }
      }
      block['input'] = input;
    }
    _done.add((index, jsonEncode(block)));
  }
}

/// What the stream changed, for the transcript view.
sealed class AssistantStreamUpdate {
  const AssistantStreamUpdate();

  const factory AssistantStreamUpdate.text(String delta) = AssistantTextDelta;
  const factory AssistantStreamUpdate.thinking() = AssistantThinkingDelta;
  const factory AssistantStreamUpdate.toolStarted({
    required String id,
    required String name,
  }) = AssistantToolStarted;
  const factory AssistantStreamUpdate.fallback() = AssistantFallbackStarted;
  const factory AssistantStreamUpdate.failed(AssistantStreamError error) =
      AssistantStreamFailed;
}

class AssistantTextDelta extends AssistantStreamUpdate {
  const AssistantTextDelta(this.delta);
  final String delta;
}

class AssistantThinkingDelta extends AssistantStreamUpdate {
  const AssistantThinkingDelta();
}

class AssistantToolStarted extends AssistantStreamUpdate {
  const AssistantToolStarted({required this.id, required this.name});
  final String id;
  final String name;
}

/// The reply restarts on a fallback model: text shown so far stays, but the
/// model starts over from here.
class AssistantFallbackStarted extends AssistantStreamUpdate {
  const AssistantFallbackStarted();
}

class AssistantStreamFailed extends AssistantStreamUpdate {
  const AssistantStreamFailed(this.error);
  final AssistantStreamError error;
}

class AssistantStreamError {
  const AssistantStreamError({required this.type, required this.message});
  final String type;
  final String message;
}
