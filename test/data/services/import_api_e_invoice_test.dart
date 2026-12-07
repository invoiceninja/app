import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/password_cache.dart';

void main() {
  test('an e-invoice goes up as React sends it', () async {
    late http.Request captured;
    final client = ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(baseUrl: 'https://test', token: 't'),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((req) async {
        captured = req;
        return http.Response('{"message":"Processing...."}', 200);
      }),
    );

    await ImportApi(client).importEInvoice(
      http.MultipartFile.fromBytes(
        'documents[]',
        utf8.encode('<Invoice/>'),
        filename: 'bill.xml',
      ),
    );

    final body = utf8.decode(captured.bodyBytes);
    String? field(String name) => RegExp(
      'name="${RegExp.escape(name)}"[^\r]*\r\n(?:[^\r]+\r\n)*\r\n([^\r]*)',
    ).firstMatch(body)?.group(1);
    expect(captured.method, 'POST');
    expect(captured.url.path, '/api/v1/edocument/upload');
    expect(field('_method'), 'PUT');
    expect(field('import_type'), 'expense');
    expect(field('documents[]'), '<Invoice/>');
    expect(body, contains('filename="bill.xml"'));
  });
}
