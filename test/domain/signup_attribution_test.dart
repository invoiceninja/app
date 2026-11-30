import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/signup_attribution.dart';

/// The page URL → campaign tags parse that `main.dart` runs once at boot on
/// web (docs/signup-attribution.md).
void main() {
  group('signupUtmFrom', () {
    test('reads the tags ahead of the # (the hash URL strategy)', () {
      final utm = signupUtmFrom(
        Uri.parse(
          'https://admin.invoicing.co/?utm_source=google&utm_medium=cpc'
          '&utm_campaign=q1&utm_content=ad1&utm_term=invoice#/signup',
        ),
        isWeb: true,
      );
      expect(utm, {
        'utm_source': 'google',
        'utm_medium': 'cpc',
        'utm_campaign': 'q1',
        'utm_content': 'ad1',
        'utm_term': 'invoice',
      });
    });

    test('ignores tags inside the fragment: a route query, not the page', () {
      final utm = signupUtmFrom(
        Uri.parse('https://admin.invoicing.co/#/signup?utm_source=x'),
        isWeb: true,
      );
      expect(utm, isEmpty);
    });

    test('drops missing, empty and blank values, and unknown keys', () {
      final utm = signupUtmFrom(
        Uri.parse(
          'https://admin.invoicing.co/?utm_source=&utm_medium=%20%20'
          '&utm_campaign=spring&gclid=abc&rc=ref#/login',
        ),
        isWeb: true,
      );
      expect(utm, {'utm_campaign': 'spring'});
    });

    test('trims and caps each value', () {
      final long = 'a' * 300;
      final utm = signupUtmFrom(
        Uri.parse('https://h/?utm_source=%20news%20&utm_term=$long'),
        isWeb: true,
      );
      expect(utm['utm_source'], 'news');
      expect(utm['utm_term'], hasLength(kSignupUtmMaxLength));
    });

    test('native builds have no page URL, so no tags', () {
      final utm = signupUtmFrom(
        Uri.parse('https://h/?utm_source=x'),
        isWeb: false,
      );
      expect(utm, isEmpty);
    });

    test('a malformed escape reads as no tags, never a throw', () {
      expect(
        signupUtmFrom(Uri.parse('https://h/?utm_source=%E0%A4%A'), isWeb: true),
        isEmpty,
      );
    });
  });

  group('SignupAttribution.queryParameters', () {
    test('rc first when set, then the tags', () {
      const a = SignupAttribution(
        referralCode: 'REF9',
        utm: {'utm_source': 'x'},
      );
      expect(a.queryParameters, {'rc': 'REF9', 'utm_source': 'x'});
    });

    test('no referral code, no rc key', () {
      expect(SignupAttribution.none.queryParameters, isEmpty);
    });
  });
}
