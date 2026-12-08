import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/data/services/company_switched_exception.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// The loop's model port over the server: one conversation there. A message
/// is sent with a POST (202), and its reply arrives on the user's socket
/// channel, with the fetch as the fallback ([AssistantTurnStream]).
///
/// Each request runs in a fresh [RequestScope] for [companyId], so one sent
/// after a company switch is refused rather than sent with the other
/// company's token, and a scope's write flags never mix two requests.
class AssistantApiModelPort implements AssistantModelPort {
  AssistantApiModelPort(
    this._api, {
    this.companyId = '',
    this.socket,
    this.timings = const AssistantTurnTimings(),
    Set<String>? started,
  }) : _started = started ?? {};

  final AssistantApi _api;
  final String companyId;

  /// Where replies are broadcast; null polls every one.
  final AssistantTurnSocket? socket;
  final AssistantTurnTimings timings;

  /// Every message this app sent, in any conversation: a reply to one of them
  /// still in progress is this app's to stop.
  final Set<String> _started;

  String? _conversationId;
  String? _messageId;

  Future<T> _scoped<T>(Future<T> Function() body) =>
      RequestScope(companyId).run(body);

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) => _open(
    () => _api.send(
      request,
      toolsHash: toolsHash,
      conversationId: _conversationId,
    ),
  );

  @override
  Future<AssistantModelStream> retry() {
    final id = _messageId;
    if (id == null) throw StateError('Nothing was sent');
    return _open(() => _api.retry(id));
  }

  @override
  Future<void> stop(String messageId) =>
      _refusing(() => _scoped(() => _stopped(messageId)));

  /// Stops [messageId]; one whose conversation is gone is stopped too.
  Future<void> _stopped(String messageId) async {
    try {
      await _api.stop(messageId);
    } on AssistantRefusal catch (e) {
      if (e.type != AssistantErrorType.conversationNotFound) rethrow;
    }
  }

  @override
  void forget() {
    final id = _conversationId;
    if (id == null) return;
    _conversationId = null;
    // It is deleted within a day anyway.
    _scoped(() => _api.deleteConversation(id)).ignore();
  }

  Future<AssistantModelStream> _open(
    Future<AssistantTicket> Function() post,
  ) async {
    // Listening before the POST: a fast reply's first parts can beat the 202
    // back.
    final socket = this.socket;
    final inbox = socket == null
        ? null
        : AssistantTurnInbox(socket.assistantTurns);
    var handedOver = false;
    try {
      final ticket = await _refusing(() => _post(post));
      final id = ticket.messageId;
      _conversationId = ticket.conversationId;
      _messageId = id;
      _started.add(id);
      handedOver = true;
      return AssistantTurnStream(
        messageId: id,
        attempt: ticket.attempt,
        fetch: () => _scoped(() => _api.fetch(id)),
        // After a company switch this is refused before it is sent
        // (CompanySwitchedException): `ApiClient` sends only with the live
        // company's token, and the server finds a message only for its own
        // company, so such a reply runs to its end.
        stop: () => _scoped(() => _api.stop(id)),
        inbox: inbox,
        socketLive: socket?.carries(ticket.channel) ?? false,
        timings: timings,
      );
    } finally {
      if (!handedOver) inbox?.close();
    }
  }

  /// [post], after stopping a reply of this app's that is in its way: one
  /// whose stop was lost, or that a company switch left behind.
  Future<AssistantTicket> _post(Future<AssistantTicket> Function() post) async {
    try {
      return await _scoped(post);
    } on AssistantRefusal catch (e) {
      final id = e.messageId;
      if (e.type != AssistantErrorType.messageInProgress ||
          !_started.contains(id)) {
        rethrow;
      }
      await _scoped(() => _stopped(id!));
      return _scoped(post);
    }
  }

  static Future<T> _refusing<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on AssistantRefusal catch (e) {
      throw AssistantModelRefused(
        e.type == AssistantErrorType.unknown ? 'unknown' : e.type.wire,
        retryAfter: e.retryAfter,
        messageId: e.messageId,
        fromServer: e.fromServer,
        mayHaveLanded: !e.fromServer,
      );
    } on ClientTooOldException {
      throw const AssistantModelRefused('client_too_old');
    } on RequestNotSentException {
      throw const AssistantModelRefused('offline', fromServer: false);
    } on NetworkException {
      throw const AssistantModelRefused(
        'offline',
        fromServer: false,
        mayHaveLanded: true,
      );
    } on CompanySwitchedException {
      throw const AssistantModelRefused('company_switched', fromServer: false);
    }
  }
}

/// The loop's tool port over the MCP endpoint, for reads. Writes go
/// through the approval flow (phase 2), never through here.
class McpToolPort implements AssistantToolPort {
  McpToolPort(this._mcp, {this.companyId = ''});

  final McpClient _mcp;

  /// See [AssistantApiModelPort.companyId].
  final String companyId;

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    // The floor here too: the write runner builds its own reads.
    final refused = checkMcpFloor(call);
    if (refused != null) return AssistantToolFailed(refused);
    final args = call.toToolsCallParams()['arguments'] as Map<String, Object?>;
    try {
      final result = await RequestScope(
        companyId,
      ).run(() => _mcp.callTool(call.tool, args, isWrite: false));
      if (result.isError) {
        return AssistantToolFailed(
          _explain(result),
          denied: _isDenied(result.status),
        );
      }
      return AssistantToolSucceeded(result.body);
    } on McpException catch (e) {
      return AssistantToolFailed(switch (e.failure) {
        McpFailure.disabled => 'Records can not be read on this server.',
        McpFailure.refused => 'The server refused this app: ${e.message}',
        McpFailure.protocol => 'The server could not run the lookup.',
      });
    } on NetworkException {
      return const AssistantToolFailed('The server could not be reached.');
    } on PermissionDeniedException catch (e) {
      return AssistantToolFailed('Not allowed: ${e.message}', denied: true);
    } on CompanySwitchedException {
      return const AssistantToolFailed('The user switched to another company.');
    }
  }

  static bool _isDenied(int? status) => status == 403 || status == 401;

  static String _explain(McpResult result) {
    final status = result.status;
    final message = result.message?.trim();
    if (_isDenied(status)) {
      return 'The user is not allowed to see this.';
    }
    if (status == 400 &&
        (message ?? '').toLowerCase().contains('no query results')) {
      return kAssistantNoSuchRecord;
    }
    // Past the size MCP answers (`mcp.max_response_bytes`), with advice only a
    // programmer could follow.
    if ((message ?? '').contains('not a bounded JSON result')) {
      return 'There is too much to read in one lookup.';
    }
    if (message != null && message.isNotEmpty) {
      return assistantScrubText(message, max: 300);
    }
    return status == null
        ? 'The lookup was refused.'
        : 'The lookup failed (HTTP $status).';
  }
}

/// The write runner's call port over MCP: one write, never retried, each in
/// a fresh [RequestScope] for [companyId].
class McpWritePort implements AssistantWriteCallPort {
  McpWritePort(this._mcp, {required this.companyId});

  final McpClient _mcp;
  final String companyId;

  @override
  Future<AssistantWriteCallResult> run(McpCall call) async {
    // Checked again at the last step: the runner re-builds a bulk call with
    // the ids it keeps, and adds a create's default taxes.
    final refused = checkMcpFloor(call);
    if (refused != null) return AssistantWriteCallFailed(refused);
    final args = call.toToolsCallParams()['arguments'] as Map<String, Object?>;
    try {
      final result = await RequestScope(
        companyId,
      ).run(() => _mcp.callTool(call.tool, args, isWrite: true));
      if (result.outcomeUnknown) {
        // The record a create made, when the server could still name it.
        return AssistantWriteCallUnknown(entityId: result.entityId);
      }
      // It just took the same request: which is the one it saved is read back.
      if (result.status == 429 &&
          call.operation == 'store' &&
          (result.message ?? '').toLowerCase().contains('duplicate request')) {
        return const AssistantWriteCallUnknown();
      }
      if (result.isError) {
        // A refused field says why; the message only that one was.
        final field = result.fieldErrors.values
            .expand((messages) => messages)
            .firstOrNull;
        final message = assistantCleanText(
          field ?? result.message ?? '',
          max: 300,
        );
        return AssistantWriteCallFailed(
          message.isEmpty
              ? 'The server refused it (HTTP ${result.status ?? '?'}).'
              : message,
          status: result.status,
        );
      }
      return AssistantWriteCallDone(result.body);
    } on RequestNotSentException {
      return const AssistantWriteCallFailed('The server could not be reached.');
    } on UnauthorizedException {
      // Refused before it ran (no credentials, or a 401).
      return const AssistantWriteCallFailed('The session has ended.');
    } on DemoModeException {
      return const AssistantWriteCallFailed('Changes are off in demo mode.');
    } on McpException catch (e) {
      // Refused before it ran (disabled, origin, protocol); a failure that
      // may have run comes back as outcomeUnknown instead.
      return AssistantWriteCallFailed(e.message);
    } on PermissionDeniedException catch (e) {
      return AssistantWriteCallFailed('Not allowed: ${e.message}');
    } on CompanySwitchedException {
      return const AssistantWriteCallFailed(
        'The user switched to another company.',
      );
    }
  }
}

/// The write runner's log over `/assistant/writes`, each request in a fresh
/// [RequestScope] for [companyId].
class AssistantApiWriteLog implements AssistantWriteLog {
  AssistantApiWriteLog(this._api, {required this.companyId});

  final AssistantApi _api;
  final String companyId;

  @override
  Future<String> begin({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  }) async {
    try {
      return await RequestScope(companyId).run(
        () => _api.beginWrite(
          tool: tool,
          ids: ids,
          toolUseId: toolUseId,
          argsHash: argsHash,
        ),
      );
    } on AssistantRefusal catch (e) {
      throw AssistantWriteLogRefused(
        e.type == AssistantErrorType.unknown ? 'unknown' : e.type.wire,
      );
    } on ClientTooOldException {
      throw const AssistantWriteLogRefused('client_too_old');
    } on NetworkException {
      throw const AssistantWriteLogRefused('offline');
    } on CompanySwitchedException {
      throw const AssistantWriteLogRefused('company_switched');
    }
  }

  @override
  Future<void> finish(
    String writeId, {
    required String outcome,
    List<String> executedIds = const [],
    List<String> skippedIds = const [],
  }) async {
    try {
      await RequestScope(companyId).run(
        () => _api.finishWrite(
          writeId,
          outcome: outcome,
          executedIds: executedIds,
          skippedIds: skippedIds,
        ),
      );
    } catch (_) {
      // Best effort: the write itself already happened or not.
    }
  }
}

/// Client names and currencies for result rows, from this device's records.
/// The projector reads it synchronously, so [ClientPrefetchingToolPort]
/// fills it before a list is projected.
class AssistantClientCache {
  AssistantClientCache(this._load);

  /// Looks the clients up locally; a client this device has not synced is
  /// simply missing (the row then has no name, and no total is given).
  final Future<Map<String, AssistantClientInfo>> Function(Set<String> ids)
  _load;
  final Map<String, AssistantClientInfo> _known = {};

  AssistantClientInfo? lookup(String id) => _known[id];

  Future<void> load(Set<String> ids) async {
    final missing = ids.where((id) => !_known.containsKey(id)).toSet();
    if (missing.isEmpty) return;
    _known.addAll(await _load(missing));
  }
}

/// What this device calls the vendors, categories and statuses a read names,
/// filled as
/// [AssistantClientCache] is.
class AssistantNameCache {
  AssistantNameCache(this._load);

  /// Names by `type:id`; one this device can't name is missing.
  final Future<Map<String, String>> Function(Set<AssistantRecordRef> refs)
  _load;
  final Map<String, String> _known = {};

  String? lookup(String type, String id) => _known['$type:$id'];

  Future<void> load(Set<AssistantRecordRef> refs) async {
    final missing = refs.where((r) => lookup(r.type, r.id) == null).toSet();
    if (missing.isEmpty) return;
    _known.addAll(await _load(missing));
  }
}

/// Loads the clients, and the vendors, categories and statuses, a read names
/// before the loop projects it.
class ClientPrefetchingToolPort implements AssistantToolPort {
  ClientPrefetchingToolPort(
    this._inner,
    this._clients, {
    this.names,
    this.fetch,
    this.onRecord,
  });

  final AssistantToolPort _inner;
  final AssistantClientCache _clients;
  final AssistantNameCache? names;

  static const _named = {
    'expenses': {'vendor_id': 'vendor', 'category_id': 'expense_category'},
    'tasks': {'status_id': 'task_status'},
  };

  /// Brings clients this device lacks onto it, for a read of one record or a
  /// short list of clients: a name and a currency are then half the answer.
  final Future<void> Function(Set<String> ids)? fetch;

  /// Reads what else this device knows that a whole record is projected with.
  final Future<void> Function()? onRecord;

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    final outcome = await _inner.run(call);
    if (outcome is AssistantToolSucceeded && outcome.body is Map) {
      final body = outcome.body! as Map;
      final payers = call.operation == 'client_payment_analytics';
      final data = body['data'];
      final rows = data is List ? data : [data];
      try {
        if (call.operation == 'show') await onRecord?.call();
        final ids = {
          // Only those shown: the server lists every client that ever paid.
          if (payers)
            for (final p in assistantLatePayers(body, client: call.onlyClient))
              p.clientId
          else ...{
            for (final row in rows)
              if (row is Map && row['client_id'] is String)
                row['client_id'] as String,
            // A client row's own currency may come from its group, which
            // this device resolves.
            if (call.tool == 'clients')
              for (final row in rows)
                if (row is Map && row['id'] is String) row['id'] as String,
          },
        }..remove('');
        await _clients.load(ids);
        final missing = {
          for (final id in ids)
            if (_clients.lookup(id) == null) id,
        };
        if (missing.isNotEmpty && (payers || call.operation == 'show')) {
          await fetch?.call(missing);
          await _clients.load(missing);
        }
        if (_named[call.tool] case final named?) {
          await names?.load({
            for (final row in rows)
              if (row is Map)
                for (final MapEntry(key: field, value: type) in named.entries)
                  if (row[field] case final String id when id.isNotEmpty)
                    (type: type, id: id),
          });
        }
      } catch (_) {
        // Names are a nicety; the result stands without them.
      }
    }
    return outcome;
  }
}
