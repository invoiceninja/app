import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/auth_service.dart';
import 'package:admin/domain/signup_attribution.dart';

/// A sign-up carries where the account came from: the web page's campaign
/// tags (`utm_*`, as React sends them) and referral code, and the install
/// channel (docs/signup-attribution.md). Imports only `auth_service`, so it
/// runs without the app graph.
void main() {
  late Uri url;
  late Map<String, dynamic> body;
  late Map<String, String> headers;

  AuthService service({
    SignupAttribution attribution = SignupAttribution.none,
    Future<String> Function()? installChannel,
  }) => AuthService(
    httpClient: MockClient((req) async {
      url = req.url;
      headers = req.headers;
      body = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'data': <Object>[]}),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }),
    attribution: attribution,
    installChannel: installChannel,
  );

  // What `main.dart` builds on web for `/?utm_source=google&utm_campaign=q1`.
  final web = SignupAttribution(
    referralCode: 'REF9',
    utm: signupUtmFrom(
      Uri.parse(
        'https://admin.invoicing.co/?utm_source=google&utm_campaign=q1',
      ),
      isWeb: true,
    ),
  );
  // What it builds on native for the same URL: nothing.
  final native = SignupAttribution(
    utm: signupUtmFrom(
      Uri.parse('https://admin.invoicing.co/?utm_source=google'),
      isWeb: false,
    ),
  );

  Future<void> signup(AuthService svc, {bool isHosted = true}) => svc.signup(
    baseUrl: 'https://invoicing.co',
    isHosted: isHosted,
    email: 'a@b.test',
    password: 'pw',
    referralCode: 'REF9',
  );

  Future<void> oauth(
    AuthService svc, {
    String provider = 'google',
    bool create = false,
  }) => svc.oauthLogin(
    baseUrl: 'https://invoicing.co',
    isHosted: true,
    provider: provider,
    accessToken: provider == 'google' ? 'tok' : null,
    idToken: provider == 'apple' ? 'jwt' : null,
    create: create,
  );

  group('on web, the campaign tags ride the sign-up query', () {
    test('signup', () async {
      await signup(service(attribution: web));
      expect(url.path, '/api/v1/signup');
      expect(url.queryParameters, {
        'rc': 'REF9',
        'utm_source': 'google',
        'utm_campaign': 'q1',
      });
    });

    test('the OAuth create, with the referral code', () async {
      await oauth(service(attribution: web), create: true);
      expect(url.queryParameters, {
        'create': 'true',
        'rc': 'REF9',
        'utm_source': 'google',
        'utm_campaign': 'q1',
      });
    });

    test('Apple, on a plain sign-in too: it creates accounts without '
        'create=true', () async {
      await oauth(service(attribution: web), provider: 'apple');
      expect(url.queryParameters['utm_source'], 'google');
      expect(url.queryParameters.containsKey('create'), isFalse);
      expect(body['platform'], isNotEmpty);
    });

    test('a plain Google sign-in carries none of it', () async {
      await oauth(service(attribution: web));
      expect(url.hasQuery, isFalse);
      expect(body.containsKey('platform'), isFalse);
    });
  });

  group('on native, nothing extra', () {
    test('signup keeps only rc', () async {
      await signup(service(attribution: native));
      expect(url.queryParameters, {'rc': 'REF9'});
    });

    test('the OAuth create keeps only the flag', () async {
      await oauth(service(attribution: native), create: true);
      expect(url.queryParameters, {'create': 'true'});
    });
  });

  group('signup_channel', () {
    test('a hosted sign-up sends it in the body', () async {
      await signup(service(installChannel: () async => 'google_play'));
      expect(body['signup_channel'], 'google_play');

      await oauth(
        service(installChannel: () async => 'app_store'),
        create: true,
      );
      expect(body['signup_channel'], 'app_store');
    });

    test('a self-hosted sign-up never does', () async {
      await signup(
        service(installChannel: () async => 'google_play'),
        isHosted: false,
      );
      expect(body.containsKey('signup_channel'), isFalse);
    });

    test('a plain Google sign-in never asks for it', () async {
      var asked = false;
      await oauth(
        service(
          installChannel: () async {
            asked = true;
            return 'google_play';
          },
        ),
      );
      expect(asked, isFalse);
      expect(body.containsKey('signup_channel'), isFalse);
    });

    test('a failing lookup still signs up, without a channel', () async {
      await signup(service(installChannel: () async => throw StateError('x')));
      expect(url.path, '/api/v1/signup');
      expect(body.containsKey('signup_channel'), isFalse);
    });

    test('it is a body field, never a header (web CORS refuses new '
        'headers)', () async {
      await signup(service(installChannel: () async => 'web'));
      expect(
        headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('x-client-channel')),
      );
    });
  });
}
