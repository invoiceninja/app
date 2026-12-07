import 'dart:convert';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_exception.dart';

/// The server's MCP endpoint (`POST /api/v1/mcp`, laravel/mcp, stateless
/// JSON-RPC), called with the signed-in user's own token. The AI assistant
/// is its only caller: every curated tool maps to exactly one `tools/call`
/// here (docs/ai-assistant.md).
///
/// One of the accepted exceptions to the outbox rule: an assistant write
/// runs only after the user taps its card, online, and its outcome is shown
/// at once, so it is never queued. A write is never retried by this class.
class McpClient {
  McpClient(this._api);

  final ApiClient _api;
  int _nextId = 1;

  static const path = '/api/v1/mcp';

  /// Runs `tools/call` for [name] with [arguments] (`{operation, parameters,
  /// query, data}`). [isWrite] decides what an unclear ending means: for a
  /// write it is [McpResult.outcomeUnknown] (the change may have happened),
  /// for a read it is an error.
  ///
  /// Throws [McpException] when the endpoint itself refused the call (off,
  /// origin not allowed, a protocol error) — nothing ran. A transport
  /// failure on a read, or one that provably never left the device, is
  /// rethrown as the [NetworkException] it is.
  Future<McpResult> callTool(
    String name,
    Map<String, Object?> arguments, {
    required bool isWrite,
  }) async {
    final ApiRawResponse response;
    try {
      response = await _api.postJsonRaw(
        path,
        readOnly: !isWrite,
        body: {
          'jsonrpc': '2.0',
          'id': _nextId++,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': arguments},
        },
      );
    } on RequestNotSentException {
      rethrow;
    } on NetworkException catch (e) {
      if (!isWrite) rethrow;
      return McpResult.unknown(e.message);
    } on ClientTooOldException catch (e) {
      // Raised from the response's headers, whatever its status: a write
      // may already have run.
      if (!isWrite) rethrow;
      return McpResult.unknown(e.toString());
    }
    return _read(response, isWrite: isWrite);
  }

  McpResult _read(ApiRawResponse response, {required bool isWrite}) {
    final json = response.json;
    final rpcError = json is Map ? json['error'] : null;
    if (rpcError is Map) {
      final code = rpcError['code'] is int ? rpcError['code'] as int : null;
      final message = rpcError['message']?.toString() ?? 'MCP error';
      // An internal error (-32603) can come from inside the dispatch, after
      // a write ran; every other JSON-RPC error is a refusal before it.
      if (isWrite && code == -32603) return McpResult.unknown(message);
      throw McpException(McpFailure.protocol, message, code: code);
    }
    if (!response.isSuccess) {
      if (response.statusCode == 404) {
        throw const McpException(McpFailure.disabled, 'MCP is off');
      }
      if (response.statusCode == 403) {
        throw McpException(McpFailure.refused, response.message ?? 'Forbidden');
      }
      // A 5xx after the request reached the server: for a write the
      // dispatch may have run before it failed.
      if (response.statusCode >= 500 && isWrite) {
        return McpResult.unknown('HTTP ${response.statusCode}');
      }
      throw McpException(
        McpFailure.protocol,
        response.message ?? 'HTTP ${response.statusCode}',
      );
    }
    final result = json is Map ? json['result'] : null;
    if (result is! Map) {
      if (isWrite) return McpResult.unknown('Unreadable MCP response');
      throw const McpException(McpFailure.protocol, 'Unreadable MCP response');
    }
    final isError = result['isError'] == true;
    // `structuredContent` is `{status, body}` for a dispatched call; a
    // refusal before dispatch, or an inner 5xx, carries only text.
    var structured = result['structuredContent'];
    final text = _firstText(result['content']);
    if (structured is! Map && text != null) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) structured = decoded;
      } on FormatException {
        // A plain-text refusal from the endpoint's own guard.
      }
    }
    if (structured is! Map) {
      if (!isError) {
        if (isWrite) return McpResult.unknown('Unreadable MCP result');
        throw const McpException(McpFailure.protocol, 'Unreadable MCP result');
      }
      // Refused before dispatch (`InputGuard`, path checks): nothing ran.
      return McpResult(isError: true, message: text ?? 'Refused');
    }
    final status = structured['status'] is int
        ? structured['status'] as int
        : null;
    final mayHaveCompleted = structured['operation_may_have_completed'] == true;
    if (isWrite &&
        isError &&
        (mayHaveCompleted || (status != null && status >= 500))) {
      return McpResult.unknown(
        structured['message']?.toString() ?? 'HTTP $status',
        status: status,
        entityId: structured['entity_id']?.toString(),
      );
    }
    return McpResult(
      isError: isError,
      status: status,
      body: structured['body'],
      // Never the text, which is the whole answer.
      message: isError ? _innerMessage(structured) : null,
    );
  }

  static String? _firstText(Object? content) {
    if (content is! List) return null;
    for (final item in content) {
      if (item is Map && item['type'] == 'text' && item['text'] is String) {
        return item['text'] as String;
      }
    }
    return null;
  }

  static String? _innerMessage(Map<Object?, Object?> structured) {
    final body = structured['body'];
    if (body is Map && body['message'] != null) {
      return body['message'].toString();
    }
    return structured['message']?.toString();
  }
}

/// What one `tools/call` came back with.
class McpResult {
  const McpResult({
    required this.isError,
    this.status,
    this.body,
    this.message,
    this.outcomeUnknown = false,
    this.entityId,
  });

  const McpResult.unknown(this.message, {this.status, this.entityId})
    : isError = true,
      body = null,
      outcomeUnknown = true;

  /// The inner REST answer was not a 2xx, or the endpoint refused the call.
  final bool isError;

  /// The inner REST status, when the call was dispatched.
  final int? status;

  /// The inner REST body (decoded JSON).
  final Object? body;

  /// Why it failed, when it did.
  final String? message;

  /// A write whose effect is not known: it may have happened. The caller
  /// re-reads the records to settle it and never retries on its own.
  final bool outcomeUnknown;

  /// The record a write created, when the server could name it.
  final String? entityId;

  /// The inner REST 422's field errors, `{field: [messages]}`.
  Map<String, List<String>> get fieldErrors {
    final b = body;
    final errors = b is Map ? b['errors'] : null;
    if (errors is! Map) return const {};
    return {
      for (final e in errors.entries)
        e.key.toString(): e.value is List
            ? [for (final m in e.value as List) m.toString()]
            : [e.value.toString()],
    };
  }
}

enum McpFailure {
  /// `MCP_ENABLED` is off on this server (the route 404s).
  disabled,

  /// The endpoint refused this client: origin not allowed, conflicting
  /// credentials.
  refused,

  /// A JSON-RPC error, or a response this client cannot read.
  protocol,
}

/// The MCP endpoint refused the call; nothing ran.
class McpException implements Exception {
  const McpException(this.failure, this.message, {this.code});

  final McpFailure failure;
  final String message;

  /// The JSON-RPC error code, for a protocol error.
  final int? code;

  @override
  String toString() => 'McpException(${failure.name}): $message';
}
