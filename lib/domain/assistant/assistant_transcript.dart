import 'package:uuid/uuid.dart';

/// What the app keeps of the AI assistant's conversation, which the server
/// stores (docs/ai-assistant.md § Transcript): the model's calls that have no
/// result yet, and what the user typed.
class AssistantTranscript {
  final List<String> _typed = [];

  /// How many of [_typed] the model has replied to.
  int _answered = 0;

  List<String> _openCalls = const [];

  /// The last reply's calls that have no result yet, in the order they were
  /// made.
  List<String> get openCalls => List.unmodifiable(_openCalls);

  /// Everything the user typed (not the context, not tool results): the
  /// baseline for the taint check.
  String get userTypedText => _typed.join('\n');

  /// The user said [text].
  void said(String text) => _typed.add(text);

  /// The model replied, making [calls].
  void replied(List<AssistantToolUse> calls) {
    _answered = _typed.length;
    _openCalls = [for (final c in calls) c.id];
  }

  /// The model declined what it was sent: the server drops the words that
  /// caused it, so nothing in them counts as typed.
  void declined() => _typed.length = _answered;

  /// A result for each open call, in order: [results], and
  /// [unansweredReason], as an error, for one they leave out. Nothing is open
  /// after.
  ///
  /// [results] may name only open calls; anything else is a caller bug.
  List<AssistantToolResult> answer(
    List<AssistantToolResult> results, {
    String unansweredReason = 'Not run: the user moved on.',
  }) {
    final byId = <String, AssistantToolResult>{};
    for (final r in results) {
      if (!_openCalls.contains(r.toolUseId)) {
        throw ArgumentError('No open call ${r.toolUseId}');
      }
      if (byId.containsKey(r.toolUseId)) {
        throw ArgumentError('Two results for ${r.toolUseId}');
      }
      byId[r.toolUseId] = r;
    }
    final out = [
      for (final id in _openCalls)
        byId[id] ??
            AssistantToolResult(
              toolUseId: id,
              content: unansweredReason,
              isError: true,
            ),
    ];
    _openCalls = const [];
    return out;
  }
}

/// One message to the model: the user's words, the results of the calls it
/// made, or both.
class AssistantRequest {
  AssistantRequest({
    this.text = '',
    this.context = '',
    this.results = const [],
    String? key,
  }) : key = key ?? const Uuid().v4();

  /// Names this request to the server, which takes it once however often it
  /// is sent.
  final String key;
  final String text;

  /// The `<context>` block that goes with [text].
  final String context;
  final List<AssistantToolResult> results;

  /// This request and [next], as one: the server never took this one.
  AssistantRequest followedBy(AssistantRequest next) => AssistantRequest(
    text: [text, next.text].where((t) => t.isNotEmpty).join('\n\n'),
    context: next.context.isEmpty ? context : next.context,
    results: [...results, ...next.results],
  );

  Map<String, Object?> toJson() => {
    'idempotency_key': key,
    if (text.isNotEmpty) 'text': text,
    if (context.isNotEmpty) 'context': context,
    if (results.isNotEmpty) 'results': [for (final r in results) r.toJson()],
  };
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

  Map<String, Object?> toJson() => {
    'tool_use_id': toolUseId,
    'content': content,
    if (isError) 'is_error': true,
  };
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
