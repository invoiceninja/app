import 'package:admin/data/services/api_client.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';

/// The server's AI assistant routes (docs/ai-assistant.md): a conversation's
/// messages and their replies (written there, delivered on the socket and
/// fetched), the per-user consent record and the write log.
///
/// Like [McpClient]'s writes, these are accepted exceptions to the outbox
/// and Drift-only rules: a chat is online by nature, its reply is shown as
/// it arrives, and nothing here is a record the app stores.
class AssistantApi {
  AssistantApi(this._api);

  final ApiClient _api;

  static const messagesPath = '/api/v1/assistant/messages';
  static const conversationsPath = '/api/v1/assistant/conversations';
  static const consentPath = '/api/v1/assistant/consent';
  static const writesPath = '/api/v1/assistant/writes';

  /// Adds [request] to [conversationId] (null starts one) and has its reply
  /// written. Sent again with the same key, it is answered the same. Throws
  /// [AssistantRefusal] when the server will not.
  Future<AssistantTicket> send(
    AssistantRequest request, {
    required String toolsHash,
    String? conversationId,
  }) async => _ticket(
    await _api.postJsonRaw(
      messagesPath,
      body: {
        ...request.toJson(),
        'conversation_id': ?conversationId,
        'tools_hash': toolsHash,
      },
    ),
  );

  /// Has the reply to [messageId] written again, when it stopped or failed;
  /// any other stays as it is.
  Future<AssistantTicket> retry(String messageId) async => _ticket(
    await _api.postJsonRaw(
      '${_message(messageId)}/retry',
      body: const <String, Object?>{},
    ),
  );

  /// Where [messageId]'s reply has got to. Throws [AssistantRefusal] on a
  /// non-2xx (a 404 `conversation_not_found` once it was deleted).
  Future<AssistantReplyState> fetch(String messageId) async => _state(
    await _api.postJsonRaw(_message(messageId), method: 'GET', readOnly: true),
  );

  /// Stops [messageId]'s reply; one that ended stays as it did.
  Future<AssistantReplyState> stop(String messageId) async =>
      _state(await _api.postJsonRaw(_message(messageId), method: 'DELETE'));

  /// Deletes a conversation.
  Future<void> deleteConversation(String id) async {
    final res = await _api.postJsonRaw(
      '$conversationsPath/${Uri.encodeComponent(id)}',
      method: 'DELETE',
    );
    if (!res.isSuccess) throw AssistantRefusal.from(res);
  }

  static String _message(String id) =>
      '$messagesPath/${Uri.encodeComponent(id)}';

  static AssistantTicket _ticket(ApiRawResponse res) {
    if (!res.isSuccess) throw AssistantRefusal.from(res);
    final json = res.json;
    if (json case {
      'conversation_id': final String conversationId,
      'message_id': final String messageId,
    }) {
      final channel = json['channel'];
      final attempt = json['attempt'];
      return AssistantTicket(
        conversationId: conversationId,
        messageId: messageId,
        channel: channel is String ? channel : '',
        attempt: attempt is num ? attempt.toInt() : 1,
      );
    }
    throw AssistantRefusal(
      AssistantErrorType.unknown,
      statusCode: res.statusCode,
      message: 'No message_id',
    );
  }

  static AssistantReplyState _state(ApiRawResponse res) {
    if (!res.isSuccess) throw AssistantRefusal.from(res);
    final state = AssistantReplyState.fromJson(res.json);
    if (state != null) return state;
    throw AssistantRefusal(
      AssistantErrorType.unknown,
      statusCode: res.statusCode,
      message: 'No status',
    );
  }

  /// Records this user's consent to [version] of the consent text. Only the
  /// current version is accepted (an older one is
  /// [AssistantErrorType.clientTooOld]).
  Future<void> giveConsent(int version) async {
    final res = await _api.postJsonRaw(consentPath, body: {'version': version});
    if (!res.isSuccess) throw AssistantRefusal.from(res);
  }

  /// Withdraws this user's consent ("Turn off for me").
  Future<void> withdrawConsent() async {
    final res = await _api.postJsonRaw(
      consentPath,
      method: 'DELETE',
      body: const <String, Object?>{},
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
      );
    } catch (_) {
      // Best effort by design (see above).
    }
  }
}

/// A message the server took: where it is, and the socket channel its reply
/// is broadcast on.
class AssistantTicket {
  const AssistantTicket({
    required this.conversationId,
    required this.messageId,
    required this.channel,
    this.attempt = 1,
  });

  final String conversationId;
  final String messageId;

  /// Which try at the reply this is: Retry asks for another.
  final int attempt;
  final String channel;
}

/// A reply, as the server has it: [end] once it ended.
class AssistantReplyState {
  const AssistantReplyState({required this.text, this.end});

  final String text;
  final AssistantModelReply? end;

  /// Reads one, or null when it isn't one.
  static AssistantReplyState? fromJson(Object? json) {
    if (json is! Map) return null;
    final status = switch (json['status']) {
      'queued' || 'running' => null,
      'done' => AssistantReplyStatus.done,
      'stopped' => AssistantReplyStatus.stopped,
      'refused' => AssistantReplyStatus.refused,
      // `failed`, and anything newer.
      String() => AssistantReplyStatus.failed,
      _ => null,
    };
    if (json['status'] is! String) return null;
    final calls = json['tool_calls'];
    final error = json['error_type'];
    final reason = json['stop_reason'];
    final retryAfter = json['retry_after'];
    return AssistantReplyState(
      text: json['text'] is String ? json['text'] as String : '',
      end: status == null
          ? null
          : AssistantModelReply(
              status,
              toolUses: [
                if (calls is List)
                  for (final c in calls)
                    if (c case {
                      'id': final String id,
                      'name': final String name,
                    })
                      AssistantToolUse(id: id, name: name, input: c['input']),
              ],
              errorType: error is String ? error.toLowerCase() : null,
              stopReason: reason is String ? reason : null,
              retryAfter: retryAfter is num && retryAfter >= 0
                  ? Duration(seconds: retryAfter.toInt())
                  : null,
            ),
    );
  }
}

/// Every `error_type` the assistant routes answer with
/// (docs/ai-assistant.md, the error table).
enum AssistantErrorType {
  planRequired('plan_required'),
  assistantDisabled('assistant_disabled'),
  consentRequired('consent_required'),
  writeDisabled('write_disabled'),
  messageInProgress('message_in_progress'),
  toolsChanged('tools_changed'),
  tooLong('too_long'),
  clientTooOld('client_too_old'),

  /// The request itself was refused: it does not fit the conversation, and
  /// neither would any later one.
  invalidRequest('invalid_request'),
  budgetExhausted('budget_exhausted'),
  rateLimited('rate_limited'),
  upstreamBusy('upstream_busy'),

  /// Paused for everyone until a spend limit resets: never why.
  paused('paused'),
  upstreamUnavailable('upstream_unavailable'),

  /// The conversation was deleted (a day after its last message, or by the
  /// user), or isn't this user's.
  conversationNotFound('conversation_not_found'),
  unknown('');

  const AssistantErrorType(this.wire);

  final String wire;

  /// The type an `error_type` names, or [unknown].
  static AssistantErrorType fromWire(String? wire) => values.firstWhere(
    (t) => t != unknown && t.wire == wire,
    orElse: () => unknown,
  );
}

/// The server would not do what was asked; nothing ran.
class AssistantRefusal implements Exception {
  const AssistantRefusal(
    this.type, {
    required this.statusCode,
    this.message,
    this.retryAfter,
    this.messageId,
    this.fromServer = true,
  });

  /// Reads a refusal from its `error_type`, falling back on the status for
  /// a proxy's bare error page.
  factory AssistantRefusal.from(ApiRawResponse res) {
    var type = AssistantErrorType.fromWire(res.errorType);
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
      messageId: switch (res.json) {
        {'message_id': final String id} => id,
        _ => null,
      },
      fromServer: res.errorType != null,
    );
  }

  final AssistantErrorType type;
  final int statusCode;
  final String? message;
  final Duration? retryAfter;

  /// The reply in progress, for [AssistantErrorType.messageInProgress].
  final String? messageId;

  /// The assistant's own answer, rather than one in its place (a proxy's error
  /// page, a throttle): the request was not taken.
  final bool fromServer;

  @override
  String toString() =>
      'AssistantRefusal(${type.name}, $statusCode${message == null ? '' : ': $message'})';
}
