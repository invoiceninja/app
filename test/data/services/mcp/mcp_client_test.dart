import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/data/services/password_cache.dart';

/// Wire shapes are the server's (`app/Mcp/Dispatcher.php`,
/// `tests/Feature/Mcp/McpApiTest.php`): a dispatched call answers
/// `result.structuredContent = {status, body}`, an inner 4xx is a 200 with
/// `result.isError`, an inner 5xx is text only, a guard refusal is plain
/// text, and protocol errors are a non-200 with `error.code`.
McpClient _mcp(
  Future<http.Response> Function(http.Request) handler, {
  void Function(Map<String, dynamic> body)? onBody,
}) => McpClient(
  ApiClient(
    credentials: ValueNotifier<ApiCredentials?>(
      const ApiCredentials(baseUrl: 'https://test', token: 't'),
    ),
    passwordCache: PasswordCache(),
    onUnauthorized: () async {},
    httpClient: MockClient((req) async {
      onBody?.call(jsonDecode(req.body) as Map<String, dynamic>);
      return handler(req);
    }),
  ),
);

http.Response _rpc(Map<String, Object?> result, [int status = 200]) =>
    http.Response(
      jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result}),
      status,
    );

Map<String, Object?> _text(String t) => {
  'content': [
    {'type': 'text', 'text': t},
  ],
};

void main() {
  test('sends one tools/call and reads structuredContent', () async {
    late Map<String, dynamic> sent;
    late http.Request req;
    final mcp = _mcp((r) async {
      req = r;
      return _rpc({
        ..._text('{}'),
        'structuredContent': {
          'status': 200,
          'body': {'data': <Object?>[]},
        },
      });
    }, onBody: (b) => sent = b);
    final result = await mcp.callTool('invoices', {
      'operation': 'index',
    }, isWrite: false);
    expect(req.url.path, '/api/v1/mcp');
    expect(sent['method'], 'tools/call');
    expect(sent['params'], {
      'name': 'invoices',
      'arguments': {'operation': 'index'},
    });
    expect(result.isError, isFalse);
    expect(result.status, 200);
    expect(result.body, {'data': <Object?>[]});
  });

  test('ids increase per call', () async {
    final ids = <Object?>[];
    final mcp = _mcp(
      (_) async => _rpc({
        'structuredContent': {'status': 200, 'body': null},
      }),
      onBody: (b) => ids.add(b['id']),
    );
    await mcp.callTool('a', {}, isWrite: false);
    await mcp.callTool('a', {}, isWrite: false);
    expect(ids, [1, 2]);
  });

  test('an inner 422 is an error with its field errors', () async {
    final mcp = _mcp(
      (_) async => _rpc({
        ..._text('x'),
        'isError': true,
        'structuredContent': {
          'status': 422,
          'body': {
            'message': 'The given data was invalid.',
            'errors': {
              'ids': ['Invoice 0002 cannot be paid'],
            },
          },
        },
      }),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.isError, isTrue);
    expect(r.outcomeUnknown, isFalse);
    expect(r.status, 422);
    expect(r.message, 'The given data was invalid.');
    expect(r.fieldErrors, {
      'ids': ['Invoice 0002 cannot be paid'],
    });
  });

  test(
    'a refusal with no words of its own says nothing of the answer',
    () async {
      final mcp = _mcp(
        (_) async => _rpc({
          ..._text('{"status":422,"body":{"iban":"DE89370400440532013000"}}'),
          'isError': true,
          'structuredContent': {
            'status': 422,
            'body': {'iban': 'DE89370400440532013000'},
          },
        }),
      );
      final r = await mcp.callTool('invoices', {}, isWrite: false);
      expect((r.isError, r.status, r.message), (true, 422, null));
    },
  );

  test('an inner 5xx on a write is outcome unknown', () async {
    final mcp = _mcp(
      (_) async => _rpc({
        ..._text(
          '{"status":500,"message":"The application could not complete '
          'this operation."}',
        ),
        'isError': true,
      }),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.outcomeUnknown, isTrue);
    expect(r.status, 500);
  });

  test('an inner 5xx on a read is a plain error', () async {
    final mcp = _mcp(
      (_) async =>
          _rpc({..._text('{"status":503,"message":"x"}'), 'isError': true}),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: false);
    expect(r.isError, isTrue);
    expect(r.outcomeUnknown, isFalse);
  });

  test('an oversized write response may have completed', () async {
    final mcp = _mcp(
      (_) async => _rpc({
        ..._text('x'),
        'isError': true,
        'structuredContent': {
          'status': 200,
          'message': 'The REST response is not a bounded JSON result.',
          'operation_may_have_completed': true,
          'entity_id': 'Wpmbk5ezJn',
        },
      }),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.outcomeUnknown, isTrue);
    expect(r.entityId, 'Wpmbk5ezJn');
  });

  test('a guard refusal is an error and nothing ran', () async {
    final mcp = _mcp(
      (_) async => _rpc({
        ..._text('Path parameters must be exactly: invoice'),
        'isError': true,
      }),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.isError, isTrue);
    expect(r.outcomeUnknown, isFalse);
    expect(r.message, 'Path parameters must be exactly: invoice');
  });

  test('a JSON-RPC error throws a protocol failure', () async {
    final mcp = _mcp(
      (_) async => http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'error': {'code': -32602, 'message': 'Invalid params'},
        }),
        400,
      ),
    );
    await expectLater(
      mcp.callTool('clients', {}, isWrite: false),
      throwsA(
        isA<McpException>()
            .having((e) => e.failure, 'failure', McpFailure.protocol)
            .having((e) => e.code, 'code', -32602),
      ),
    );
  });

  test('a JSON-RPC internal error on a write may have run', () async {
    final mcp = _mcp(
      (_) async => http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'error': {'code': -32603, 'message': 'Internal error'},
        }),
        500,
      ),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.outcomeUnknown, isTrue);
  });

  test('a done write answered with a too-old header is outcome unknown', () {
    // The header is read whatever the status, so the write may have run.
    final mcp = _mcp(
      (_) async => http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'result': {
            'structuredContent': {'status': 200, 'body': <String, Object?>{}},
          },
        }),
        200,
        headers: {'x-minimum-client-version': '999.0.0'},
      ),
    );
    return Future.wait([
      expectLater(
        mcp.callTool('invoices', {}, isWrite: true),
        completion(
          isA<McpResult>().having((r) => r.outcomeUnknown, 'unknown', isTrue),
        ),
      ),
      expectLater(
        mcp.callTool('invoices', {}, isWrite: false),
        throwsA(isA<ClientTooOldException>()),
      ),
    ]);
  });

  test('a 404 means MCP is off on this server', () async {
    final mcp = _mcp(
      (_) async => http.Response('{"message":"Route does not exist"}', 404),
    );
    await expectLater(
      mcp.callTool('clients', {}, isWrite: false),
      throwsA(
        isA<McpException>().having(
          (e) => e.failure,
          'failure',
          McpFailure.disabled,
        ),
      ),
    );
  });

  test('a refused origin is its own failure', () async {
    final mcp = _mcp(
      (_) async => http.Response('{"message":"Origin not allowed."}', 403),
    );
    await expectLater(
      mcp.callTool('clients', {}, isWrite: false),
      throwsA(
        isA<McpException>()
            .having((e) => e.failure, 'failure', McpFailure.refused)
            .having((e) => e.message, 'message', 'Origin not allowed.'),
      ),
    );
  });

  test('an outer 5xx on a write is outcome unknown', () async {
    final mcp = _mcp((_) async => http.Response('<html>', 502));
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.outcomeUnknown, isTrue);
  });

  test('a lost response on a write is outcome unknown', () async {
    final mcp = McpClient(
      ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          const ApiCredentials(baseUrl: 'https://test', token: 't'),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient.streaming((req, body) async {
          await body.toBytes();
          throw http.ClientException('reset', req.url);
        }),
      ),
    );
    final r = await mcp.callTool('invoices', {}, isWrite: true);
    expect(r.outcomeUnknown, isTrue);
    await expectLater(
      mcp.callTool('invoices', {}, isWrite: false),
      throwsA(isA<NetworkException>()),
    );
  });
}
