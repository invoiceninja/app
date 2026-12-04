import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:admin/ui/core/widgets/cloudflare_tunnel_view.dart';

/// The page's half of the Cloudflare tunnel (docs/cloudflare-challenge.md):
/// what goes into the web view, and what comes back.
void main() {
  final url = Uri.parse('https://invoice.example.com/api/v1/invoices?page=2');

  group('the call sent into the page', () {
    test('drops the headers the browser owns and keeps the rest', () {
      final request = http.Request('GET', url)
        ..headers.addAll({
          'X-API-TOKEN': 'token',
          'User-Agent': 'Dart',
          'cookie': 'cf_clearance=x',
          'content-length': '0',
        });
      final js = cloudflareTunnelCall('r1', request, Uint8List(0));
      expect(js, contains('"X-API-TOKEN":"token"'));
      expect(js, isNot(contains('Dart')));
      expect(js, isNot(contains('cf_clearance')));
      expect(js, contains('window.__inTunnel("r1", "GET", '));
      expect(js, endsWith(', null);'), reason: 'a GET sends no body');
    });

    test('sends a body as base64, and nothing in it can leave its string', () {
      final body = Uint8List.fromList(utf8.encode('"); alert(1); ("'));
      final js = cloudflareTunnelCall('r2', http.Request('POST', url), body);
      expect(js, contains('"${base64Encode(body)}"'));
      expect(js, isNot(contains('alert(1)')));
    });
  });

  group('an answer from the page', () {
    test('reads the status, folds repeated headers and decodes the body', () {
      final answer = CloudflareTunnelAnswer.parse(
        jsonEncode({
          'id': 'r1',
          'status': 200,
          'reason': 'OK',
          'headers': [
            ['Content-Type', 'application/json'],
            ['x-app-version', '5.14.1'],
            ['vary', 'Origin'],
            ['vary', 'Accept'],
          ],
          'body': base64Encode(utf8.encode('{"data":[]}')),
        }),
      )!;
      expect(answer.id, 'r1');
      expect(answer.status, 200);
      expect(answer.headers['content-type'], 'application/json');
      expect(answer.headers['vary'], 'Origin, Accept');
      expect(utf8.decode(answer.body!), '{"data":[]}');
      expect(answer.error, isNull);
    });

    test('carries a failed fetch as an error', () {
      final answer = CloudflareTunnelAnswer.parse(
        '{"id":"r3","error":"TypeError: Load failed"}',
      )!;
      expect(answer.error, 'TypeError: Load failed');
      expect(answer.status, isNull);
    });

    test('ignores anything that is not an answer', () {
      expect(CloudflareTunnelAnswer.parse('hello'), isNull);
      expect(CloudflareTunnelAnswer.parse('{"status":200}'), isNull);
      expect(
        CloudflareTunnelAnswer.parse('{"id":"r1","status":200,"body":"%%"}'),
        isNull,
      );
    });
  });
}
