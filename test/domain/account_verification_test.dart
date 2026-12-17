import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/account_verification.dart';
import 'package:admin/domain/sync/mutation.dart';

/// A new hosted account sends no email until the user's email address is
/// confirmed and then the account's phone verified; the server says which in
/// its refusal (`SendEmailRequest`, the billing documents' `bulk` email).
void main() {
  AuthSession session({
    bool isHosted = true,
    bool? emailVerified,
    bool? smsVerified,
  }) => AuthSession(
    baseUrl: 'https://invoicing.co',
    isHosted: isHosted,
    accountId: 'a',
    companies: const [],
    currentCompanyId: '',
    userEmailVerified: emailVerified,
    accountSmsVerified: smsVerified,
  );

  group('pendingAccountVerification', () {
    // React's `VerifyPhone` waits for `email_verified_at`; `VerifyEmail`
    // shows until then.
    test('the email comes first, the phone only once it is confirmed', () {
      expect(
        pendingAccountVerification(
          session(emailVerified: false, smsVerified: false),
        ),
        AccountVerificationStep.email,
      );
      expect(
        pendingAccountVerification(
          session(emailVerified: true, smsVerified: false),
        ),
        AccountVerificationStep.phone,
      );
      expect(
        pendingAccountVerification(
          session(emailVerified: true, smsVerified: true),
        ),
        isNull,
      );
      // An unconfirmed email on a verified account is still asked for.
      expect(
        pendingAccountVerification(
          session(emailVerified: false, smsVerified: true),
        ),
        AccountVerificationStep.email,
      );
    });

    test('nothing is asked off hosted, or on a guess', () {
      expect(
        pendingAccountVerification(
          session(isHosted: false, emailVerified: false, smsVerified: false),
        ),
        isNull,
      );
      expect(pendingAccountVerification(session()), isNull);
      expect(pendingAccountVerification(null), isNull);
      // Unknown email state: the phone notice as before.
      expect(
        pendingAccountVerification(session(smsVerified: false)),
        AccountVerificationStep.phone,
      );
    });
  });

  group('accountVerificationRefusal', () {
    test("POST /emails' 422 names the phone in errors.error", () {
      expect(
        accountVerificationRefusal(
          message: 'The given data was invalid.',
          fieldErrors: const {
            'error': ['Please verify your account to send emails.'],
          },
        ),
        AccountVerificationStep.phone,
      );
    });

    test("the bulk email action's 400 names the phone in its message", () {
      expect(
        accountVerificationRefusal(
          message: 'Please verify your account to send emails.',
        ),
        AccountVerificationStep.phone,
      );
    });

    test('an unconfirmed email wins: the phone cannot be verified first', () {
      expect(
        accountVerificationRefusal(
          message: 'The given data was invalid.',
          fieldErrors: const {
            'error': [
              'Please visit the link in the account confirmation email to '
                  'verify your email address.',
              'Please verify your account to send emails.',
            ],
          },
        ),
        AccountVerificationStep.email,
      );
    });

    test('the refusal in the app language is recognised too', () {
      String translate(String key) => switch (key) {
        'authorization_sms_failure' =>
          'Veuillez vérifier votre compte pour envoyer des courriels.',
        _ => key,
      };
      expect(
        accountVerificationRefusal(
          message: 'The given data was invalid.',
          fieldErrors: const {
            'error': [
              'Veuillez vérifier votre compte pour envoyer des courriels.',
            ],
          },
          translate: translate,
        ),
        AccountVerificationStep.phone,
      );
    });

    test('any other refusal is not put down to verification', () {
      expect(
        accountVerificationRefusal(
          message: 'The given data was invalid.',
          fieldErrors: const {
            'error': ['Account email quota exceeded.'],
          },
        ),
        isNull,
      );
      expect(accountVerificationRefusal(message: 'Not allowed'), isNull);
    });

    // The server writes the company's language, the app may show another: a
    // refused email send is then read from what the session says is missing.
    test('an email send refused in another language reads the session', () {
      final unverified = session(emailVerified: true, smsVerified: false);
      expect(
        accountVerificationRefusal(
          message: 'The given data was invalid.',
          fieldErrors: const {
            'error': ['Bitte verifizieren Sie Ihr Konto.'],
          },
          kind: MutationKind.emailEntity,
          statusCode: 422,
          session: unverified,
        ),
        AccountVerificationStep.phone,
      );
      // Not for anything but an email send, nor once verified.
      expect(
        accountVerificationRefusal(
          message: 'Nicht erlaubt',
          kind: MutationKind.markSent,
          statusCode: 400,
          session: unverified,
        ),
        isNull,
      );
      expect(
        accountVerificationRefusal(
          message: 'Nicht erlaubt',
          kind: MutationKind.emailEntity,
          statusCode: 400,
          session: session(emailVerified: true, smsVerified: true),
        ),
        isNull,
      );
    });
  });
}
