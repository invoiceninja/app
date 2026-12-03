import 'dart:convert';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';

/// The loop's model port over the server's proxy.
class AssistantApiModelPort implements AssistantModelPort {
  AssistantApiModelPort(this._api);

  final AssistantApi _api;

  @override
  Future<AssistantModelStream> open({
    required String messagesJson,
    required String toolsHash,
  }) async {
    try {
      // Spliced, never re-encoded: the blocks replay exactly as they came.
      final stream = await _api.send(
        RawJson(
          '{"tools_hash":${jsonEncode(toolsHash)},"messages":$messagesJson}',
        ),
      );
      return _ModelStream(stream);
    } on AssistantRefusal catch (e) {
      throw AssistantModelRefused(
        e.type == AssistantErrorType.unknown ? 'unknown' : e.type.wire,
        retryAfter: e.retryAfter,
      );
    } on ClientTooOldException {
      throw const AssistantModelRefused('client_too_old');
    } on NetworkException {
      throw const AssistantModelRefused('offline');
    }
  }
}

class _ModelStream implements AssistantModelStream {
  _ModelStream(this._stream);

  final AssistantStream _stream;

  @override
  Stream<({String? event, String data})> get events =>
      _stream.events.map((e) => (event: e.event, data: e.data));

  @override
  void cancel() => _stream.cancel();
}

/// The loop's tool port over the MCP endpoint, for reads. Writes go
/// through the approval flow (phase 2), never through here.
class McpToolPort implements AssistantToolPort {
  McpToolPort(this._mcp);

  final McpClient _mcp;

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    final args = call.toToolsCallParams()['arguments'] as Map<String, Object?>;
    try {
      final result = await _mcp.callTool(call.tool, args, isWrite: false);
      if (result.isError) {
        return AssistantToolFailed(_explain(result));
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
      return AssistantToolFailed('Not allowed: ${e.message}');
    }
  }

  static String _explain(McpResult result) {
    final status = result.status;
    final message = result.message?.trim();
    if (status == 403 || status == 401) {
      return 'The user is not allowed to see this.';
    }
    if (status == 400 &&
        (message ?? '').toLowerCase().contains('no query results')) {
      return 'No such record.';
    }
    if (message != null && message.isNotEmpty) return message;
    return status == null
        ? 'The lookup was refused.'
        : 'The lookup failed (HTTP $status).';
  }
}
