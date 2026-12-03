import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/logging.dart';

/// `redact` feeds the diagnostics log, the debug-capture ring and Sentry
/// (`runWithCrashReporting`), so a Stripe secret must not survive it in any
/// shape it can arrive in (docs/in-person-payments.md).
void main() {
  test('a PaymentIntent client secret is redacted by key and by value', () {
    const secret = 'pi_3PabcDEF123_secret_XyZ987abc';

    final json = redact('{"id":"pi_3PabcDEF123","client_secret":"$secret"}');
    expect(json, isNot(contains('secret_XyZ')));
    expect(json, contains('"client_secret":"<redacted>"'));
    expect(json, contains('"id":"pi_3PabcDEF123"'));

    final text = redact('retrievePaymentIntent($secret) failed');
    expect(text, 'retrievePaymentIntent(<redacted>) failed');
  });

  test('a Terminal connection token is redacted wherever it appears', () {
    expect(redact('token pst_test_YWNjdF8xMjM0_abc'), 'token <redacted>');
    expect(
      redact('{"secret":"pst_live_YWNjdF8xMjM0"}'),
      '{"secret":"<redacted>"}',
    );
  });

  test('a secret inside a percent-encoded URL or query is redacted', () {
    expect(
      redact('u=%22pi_3Pabc_secret_XyZ%22&client_secret%3Dpi_9Q_secret_Ab1'),
      'u=%22<redacted>%22&client_secret%3D<redacted>',
    );
    expect(redact('x%3Apst_live_YWNj-dF8+/='), 'x%3A<redacted>');
  });

  test('ids that only look like a secret are left alone', () {
    const plain = 'pi_3PabcDEF123 ch_3PabcDEF123 pst_unknown tml_FAKE';
    expect(redact(plain), plain);
  });

  // docs/viewing-the-portal-as-a-contact.md: each of these opens a portal as
  // its contact, and a debug capture is meant to be shared.
  test('a signed portal login is redacted: its hash and signature', () {
    final out = redact(
      'https://p.test/client/invitation_login/AbC123?expires=9&signature=f00d',
    );
    expect(
      out,
      'https://p.test/client/invitation_login/<redacted>?expires=9'
      '&signature=<redacted>',
    );
  });

  test('a key_login link is redacted, escaped slashes included', () {
    expect(
      redact('"link":"https://p.test/vendor/key_login/K9"'),
      '"link":"https://p.test/vendor/key_login/<redacted>"',
    );
    expect(
      redact(r'"link":"https:\/\/p.test\/client\/key_login\/K9"'),
      r'"link":"https:\/\/p.test\/client\/key_login\/<redacted>"',
    );
  });

  test('a client_hash and a contact_key are redacted', () {
    expect(
      redact('/client/invoice/k?silent=true&client_hash=H1&x=1'),
      '/client/invoice/k?silent=true&client_hash=<redacted>&x=1',
    );
    expect(
      redact('{"contact_key":"K","client_hash":"H","name":"n"}'),
      '{"contact_key":"<redacted>","client_hash":"<redacted>","name":"n"}',
    );
  });

  test('other portal paths are left alone', () {
    const plain = 'https://p.test/client/invoice/abc?silent=true';
    expect(redact(plain), plain);
  });
}
