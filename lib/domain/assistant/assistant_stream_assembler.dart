import 'dart:convert';

/// Rebuilds one model turn from its Messages API stream events
/// (docs/ai-assistant.md § Streaming).
///
/// Each content block starts with `content_block_start` (the block with its
/// empty fields), grows by `content_block_delta`s and ends with
/// `content_block_stop`; the assembled block is encoded once, as the JSON the
/// transcript stores and replays. Thinking blocks keep their `signature`
/// exactly, and a `fallback` or `redacted_thinking` block arrives whole.
///
/// The assembler also reports what the UI shows while the turn streams: the
/// text so far and each tool call as it starts.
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
