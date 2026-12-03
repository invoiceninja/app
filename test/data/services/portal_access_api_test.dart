// The `temporary_url` wire contract and the server-support answer
// (docs/viewing-the-portal-as-a-contact.md).

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/portal_access_api.dart';

const _signed =
    'https://portal.test/client/invitation_login/abc?expires=1&signature=f00';

void main() {
  late List<http.Request> requests;
  late http.Response Function(http.Request) respond;
  late ValueNotifier<ApiCredentials?> credentials;
  late PortalAccessApi api;

  setUp(() {
    requests = [];
    respond = (_) => http.Response(_signed, 200);
    credentials = ValueNotifier<ApiCredentials?>(
      const ApiCredentials(baseUrl: 'https://test', token: 't'),
    );
    api = PortalAccessApi(
      ApiClient(
        credentials: credentials,
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient((req) async {
          requests.add(req);
          return respond(req);
        }),
      ),
      credentials: credentials,
    );
  });

  Map<String, dynamic> bodyOf(http.Request r) =>
      jsonDecode(r.body) as Map<String, dynamic>;

  http.Response json(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  group('request shapes', () {
    test('a document is its wire entity and the invitation key', () async {
      final url = await api.documentUrl(
        entity: 'recurring_invoice',
        invitationKey: 'inv_key',
      );
      expect(url, _signed);
      final req = requests.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/api/v1/one_time_token/temporary_url');
      expect(bodyOf(req), {
        'context': 'portal',
        'entity': 'recurring_invoice',
        'key': 'inv_key',
      });
    });

    test('a dashboard is the contact key alone', () async {
      await api.contactUrl(contactKey: 'ck');
      expect(bodyOf(requests.single), {
        'context': 'portal',
        'contact_key': 'ck',
      });
    });
  });

  group('the body', () {
    test('surrounding whitespace is trimmed', () async {
      respond = (_) => http.Response('\n  $_signed  \n', 200);
      expect(await api.contactUrl(contactKey: 'ck'), _signed);
    });

    test('a JSON-quoted string is unwrapped', () async {
      respond = (_) => http.Response(jsonEncode(_signed), 200);
      expect(await api.contactUrl(contactKey: 'ck'), _signed);
    });

    test('anything but an absolute http(s) URL is refused, without '
        'quoting it', () async {
      for (final body in ['', 'not a url', 'javascript:alert(1)', '/rel']) {
        respond = (_) => http.Response(body, 200);
        await expectLater(
          api.contactUrl(contactKey: 'ck'),
          throwsA(isA<InvalidPortalUrlException>()),
        );
      }
      expect(
        const InvalidPortalUrlException().toString(),
        isNot(contains('http')),
      );
    });
  });

  group('errors and support', () {
    test('an older server (404 or 405) marks support false and throws an '
        'error isUnsupported recognises', () async {
      for (final status in [404, 405]) {
        respond = (_) =>
            json(status, {'message': 'Method not supported for this route'});
        Object? thrown;
        try {
          await api.contactUrl(contactKey: 'ck');
        } catch (e) {
          thrown = e;
        }
        expect(PortalAccessApi.isUnsupported(thrown!), isTrue);
        expect(api.support.value, isFalse);
      }
    });

    test('a 422 is a ValidationException carrying the server reason, and '
        'proves support', () async {
      respond = (_) => json(422, {
        'message': 'The given data was invalid.',
        'errors': {
          'contact_key': ['You are not authorized to view this contact'],
        },
      });
      await expectLater(
        api.contactUrl(contactKey: 'ck'),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.fieldErrors['contact_key'],
            'fieldErrors',
            ['You are not authorized to view this contact'],
          ),
        ),
      );
      expect(api.support.value, isTrue);
      expect(
        PortalAccessApi.isUnsupported(const ValidationException('', {})),
        isFalse,
      );
    });

    test('a 500 neither proves nor disproves support', () async {
      respond = (_) => http.Response('boom', 500);
      await expectLater(api.contactUrl(contactKey: 'ck'), throwsA(anything));
      expect(api.support.value, isNull);
    });

    test('a success proves support', () async {
      await api.contactUrl(contactKey: 'ck');
      expect(api.support.value, isTrue);
    });
  });

  group('probe', () {
    test('sends the context alone; a 422 means supported', () async {
      respond = (_) => json(422, {
        'message': 'The given data was invalid.',
        'errors': {
          'contact_key': ['The contact key field is required.'],
        },
      });
      await api.probe();
      expect(bodyOf(requests.single), {'context': 'portal'});
      expect(api.support.value, isTrue);
    });

    test('a 404 means unsupported', () async {
      respond = (_) =>
          json(404, {'message': 'Method not supported for this route'});
      await api.probe();
      expect(api.support.value, isFalse);
    });

    test('never throws, and leaves support unknown on a failure', () async {
      respond = (_) => throw http.ClientException('offline');
      await api.probe();
      expect(api.support.value, isNull);
    });

    test('an unknown answer is not asked for again on every call — search '
        'probes per keystroke — until the backoff passes or the server '
        'changes', () async {
      respond = (_) => http.Response('busy', 500);
      await api.probe();
      await api.probe();
      await api.probe();
      expect(requests, hasLength(1));

      credentials.value = const ApiCredentials(
        baseUrl: 'https://other',
        token: 't',
      );
      respond = (_) =>
          json(422, {'message': 'x', 'errors': <String, Object>{}});
      await api.probe();
      expect(requests, hasLength(2));
      expect(api.support.value, isTrue);
    });

    test('is memoized: one request however many callers, none once '
        'answered', () async {
      respond = (_) =>
          json(422, {'message': 'x', 'errors': <String, Object>{}});
      await Future.wait([api.probe(), api.probe(), api.probe()]);
      await api.probe();
      expect(requests, hasLength(1));
    });

    test('a sign-in on another server forgets the answer', () async {
      respond = (_) =>
          json(422, {'message': 'x', 'errors': <String, Object>{}});
      await api.probe();
      expect(api.support.value, isTrue);
      credentials.value = const ApiCredentials(
        baseUrl: 'https://other',
        token: 't',
      );
      expect(api.support.value, isNull);
      respond = (_) => json(404, {'message': 'x'});
      await api.probe();
      expect(api.support.value, isFalse);
      expect(requests.last.url.host, 'other');
    });

    test('a token change on the same server keeps the answer', () async {
      respond = (_) =>
          json(422, {'message': 'x', 'errors': <String, Object>{}});
      await api.probe();
      credentials.value = const ApiCredentials(
        baseUrl: 'https://test',
        token: 't2',
      );
      expect(api.support.value, isTrue);
    });
  });
}
