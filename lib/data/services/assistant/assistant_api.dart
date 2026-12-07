import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';

/// The server's AI assistant routes (docs/ai-assistant.md): a model turn
/// (started here, delivered on the socket and fetched from the turn's
/// cache), the per-user consent record and the write log.
///
/// Like [McpClient]'s writes, these are accepted exceptions to the outbox
/// and Drift-only rules: a chat is online by nature, its reply is shown as
/// it arrives, and nothing here is a record the app stores.
class AssistantApi {
  AssistantApi(this._api, {required this.sessionId});

  final ApiClient _api;

  /// One per install, sent as `X-Assistant-Session`: a new turn with the
  /// same id replaces the old one on the server, so a restarted app is never
  /// locked out by its own abandoned turn.
  final String sessionId;

  static const messagesPath = '/api/v1/assistant/messages';
  static const turnsPath = '/api/v1/assistant/turns';
  static const consentPath = '/api/v1/assistant/consent';
  static const writesPath = '/api/v1/assistant/writes';

  Map<String, String> get _headers => {'X-Assistant-Session': sessionId};

  /// Starts one model turn. [body] is `{messages, tools_hash}`; the server
  /// adds the model, system prompt and tools, queues the turn and answers
  /// 202 with its id. Throws [AssistantRefusal] when the server will not
  /// start the turn — every refusal it can decide before queueing comes
  /// back here, as it did when the reply was the response.
  Future<AssistantTurnTicket> send(Object body) async {
    final res = await _api.postJsonRaw(
      messagesPath,
      body: body,
      headers: _headers,
    );
    if (!res.isSuccess) throw AssistantRefusal.from(res);
    final json = res.json;
    final turnId = json is Map ? json['turn_id'] : null;
    if (turnId is! String || turnId.isEmpty) {
      throw AssistantRefusal(
        AssistantErrorType.unknown,
        statusCode: res.statusCode,
        message: 'No turn_id',
      );
    }
    final channel = (json as Map)['channel'];
    final event = json['event'];
    return AssistantTurnTicket(
      turnId: turnId,
      channel: channel is String ? channel : '',
      event: event is String && event.isNotEmpty ? event : kAssistantTurnEvent,
    );
  }

  /// The turn's stored messages after [after], from the server's cache: the
  /// way to fill a gap in what the socket delivered, and the whole delivery
  /// where there is no socket. Throws [AssistantRefusal] on a non-2xx (a 404
  /// `turn_not_found` for a turn that expired or isn't this user's).
  Future<AssistantTurnPage> fetchTurn(String turnId, {int after = 0}) async {
    final res = await _api.postJsonRaw(
      '$turnsPath/${Uri.encodeComponent(turnId)}?after=$after',
      method: 'GET',
      headers: _headers,
      readOnly: true,
    );
    if (!res.isSuccess) throw AssistantRefusal.from(res);
    final json = res.json;
    final raw = json is Map ? json['messages'] : null;
    return AssistantTurnPage(
      messages: [
        if (raw is List)
          for (final m in raw)
            if (AssistantTurnMessage.fromJson(m) case final message?) message,
      ],
      done: json is Map && json['done'] == true,
    );
  }

  /// Asks the server to stop the turn (the user's Stop). It ends
  /// `cancelled`; a turn already gone (404) is stopped too.
  Future<void> cancelTurn(String turnId) async {
    final res = await _api.postJsonRaw(
      '$turnsPath/${Uri.encodeComponent(turnId)}',
      method: 'DELETE',
      headers: _headers,
    );
    if (!res.isSuccess && res.statusCode != 404) {
      throw AssistantRefusal.from(res);
    }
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

/// A started turn: its id, and the socket channel and event its messages
/// are broadcast on.
class AssistantTurnTicket {
  const AssistantTurnTicket({
    required this.turnId,
    required this.channel,
    required this.event,
  });

  final String turnId;
  final String channel;
  final String event;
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

  /// The request itself was refused: for a turn, the chat's history, which
  /// every later message would send again.
  invalidRequest('invalid_request'),
  budgetExhausted('budget_exhausted'),
  rateLimited('rate_limited'),
  upstreamBusy('upstream_busy'),
  upstreamUnavailable('upstream_unavailable'),

  /// The turn fetch or stop named a turn that expired or isn't this user's.
  turnNotFound('turn_not_found'),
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
