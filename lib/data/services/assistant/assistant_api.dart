import 'dart:async';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/assistant/sse_parser.dart';

/// The server's AI assistant routes (docs/ai-assistant.md): the streaming
/// proxy to Anthropic, the per-user consent record and the write log.
///
/// Like [McpClient]'s writes, these are accepted exceptions to the outbox
/// and Drift-only rules: a chat is online by nature, its stream is shown as
/// it arrives, and nothing here is a record the app stores.
class AssistantApi {
  AssistantApi(this._api, {required this.sessionId});

  final ApiClient _api;

  /// One per install, sent as `X-Assistant-Session`: a new stream with the
  /// same id replaces the old one on the server, so a restarted app is never
  /// locked out by its own abandoned stream.
  final String sessionId;

  static const messagesPath = '/api/v1/assistant/messages';
  static const consentPath = '/api/v1/assistant/consent';
  static const writesPath = '/api/v1/assistant/writes';

  Map<String, String> get _headers => {'X-Assistant-Session': sessionId};

  /// Opens one model turn. [body] is `{messages, tools_hash}`; the server
  /// adds the model, system prompt and tools. Throws [AssistantRefusal] when
  /// the server will not start the turn.
  Future<AssistantStream> send(Object body) async {
    final result = await _api.openStream(
      messagesPath,
      body: body,
      headers: _headers,
      // Longer than the server's own wait for the model's first bytes (20 s)
      // plus its locks: the app never gives up on a turn the server goes on
      // with, streaming into a closed socket.
      connectTimeout: const Duration(seconds: 45),
    );
    return switch (result) {
      ApiStreamOpened(:final body, :final cancel) => AssistantStream._(
        body.transform(const SseParser()),
        cancel,
      ),
      ApiStreamRefused(:final response) => throw AssistantRefusal.from(
        response,
      ),
    };
  }

  /// Records this user's consent to [version] of the consent text. Only the
  /// current version is accepted (an older one is
  /// [AssistantErrorType.clientTooOld]).
  Future<void> giveConsent(int version) async {
    final res = await _api.postJsonRaw(
      consentPath,
      body: {'version': version},
      headers: _headers,
    );
    if (!res.isSuccess) throw AssistantRefusal.from(res);
  }

  /// Withdraws this user's consent ("Turn off for me").
  Future<void> withdrawConsent() async {
    final res = await _api.postJsonRaw(
      consentPath,
      method: 'DELETE',
      body: const <String, Object?>{},
      headers: _headers,
    );
    if (!res.isSuccess) throw AssistantRefusal.from(res);
  }

  /// Logs a write the user just approved, before it runs, and returns its
  /// `write_id`. The server checks its switches here, so a refusal
  /// ([AssistantErrorType.writeDisabled], [AssistantErrorType.clientTooOld])
  /// means the write must not run. Any failure to get a `write_id` — a
  /// refusal, a network error, a 5xx — means no write.
  Future<String> beginWrite({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  }) async {
    final res = await _api.postJsonRaw(
      writesPath,
      body: {
        'tool': tool,
        'ids': ids,
        'tool_use_id': toolUseId,
        'args_hash': argsHash,
      },
      headers: _headers,
    );
    if (!res.isSuccess) throw AssistantRefusal.from(res);
    final json = res.json;
    final id = json is Map ? json['write_id'] : null;
    if (id is! String || id.isEmpty) {
      throw const AssistantRefusal(
        AssistantErrorType.unknown,
        statusCode: 200,
        message: 'No write_id',
      );
    }
    return id;
  }

  /// Records how a logged write ended. Best effort: a failure here is
  /// swallowed, because the write itself has already happened or not.
  Future<void> finishWrite(
    String writeId, {
    required String outcome,
    List<String> executedIds = const [],
    List<String> skippedIds = const [],
  }) async {
    try {
      await _api.postJsonRaw(
        '$writesPath/${Uri.encodeComponent(writeId)}',
        // PUT, not PATCH: the server's CORS preflight does not allow PATCH.
        method: 'PUT',
        body: {
          'outcome': outcome,
          'executed_ids': executedIds,
          'skipped_ids': skippedIds,
        },
        headers: _headers,
      );
    } catch (_) {
      // Best effort by design (see above).
    }
  }
}

/// One model turn's events, and the way to stop it.
class AssistantStream {
  AssistantStream._(this.events, this._cancel);

  /// The Anthropic stream events as relayed (`message_start`,
  /// `content_block_delta`, …). Fails with a `NetworkException` on silence
  /// or a broken link.
  final Stream<SseEvent> events;

  final void Function() _cancel;

  /// Aborts the request; the server sees the disconnect and stops the turn.
  void cancel() => _cancel();
}

/// Every `error_type` the assistant routes answer with
/// (docs/ai-assistant.md, the error table).
enum AssistantErrorType {
  planRequired('plan_required'),
  assistantDisabled('assistant_disabled'),
  consentRequired('consent_required'),
  writeDisabled('write_disabled'),
  streamInProgress('stream_in_progress'),
  toolsChanged('tools_changed'),
  tooLong('too_long'),
  clientTooOld('client_too_old'),
  budgetExhausted('budget_exhausted'),
  rateLimited('rate_limited'),
  upstreamBusy('upstream_busy'),
  upstreamUnavailable('upstream_unavailable'),
  unknown('');

  const AssistantErrorType(this.wire);

  final String wire;
}

/// The server would not do what was asked; nothing ran.
class AssistantRefusal implements Exception {
  const AssistantRefusal(
    this.type, {
    required this.statusCode,
    this.message,
    this.retryAfter,
  });

  /// Reads a refusal from its `error_type`, falling back on the status for
  /// a proxy's bare error page.
  factory AssistantRefusal.from(ApiRawResponse res) {
    final wire = res.errorType;
    var type = AssistantErrorType.values.firstWhere(
      (t) => t != AssistantErrorType.unknown && t.wire == wire,
      orElse: () => AssistantErrorType.unknown,
    );
    if (type == AssistantErrorType.unknown) {
      type = switch (res.statusCode) {
        402 => AssistantErrorType.planRequired,
        413 => AssistantErrorType.tooLong,
        426 => AssistantErrorType.clientTooOld,
        429 => AssistantErrorType.rateLimited,
        502 || 503 || 504 => AssistantErrorType.upstreamUnavailable,
        _ => AssistantErrorType.unknown,
      };
    }
    return AssistantRefusal(
      type,
      statusCode: res.statusCode,
      message: res.message,
      retryAfter: res.retryAfter,
    );
  }

  final AssistantErrorType type;
  final int statusCode;
  final String? message;
  final Duration? retryAfter;

  @override
  String toString() =>
      'AssistantRefusal(${type.name}, $statusCode${message == null ? '' : ': $message'})';
}
