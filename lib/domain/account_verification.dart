import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/sync/mutation.dart';

/// What a hosted account still has to do before the server sends its email,
/// in the order the server asks for it: the user's email address first
/// (`email_verified_at`), then the account's phone (`account_sms_verified`).
/// React shows one banner for each (`VerifyEmail`, then `VerifyPhone`); the
/// app shows them in the sidebar (`VerifyPhoneFooter`), on Send Email, and on
/// an email the server refused for it.
enum AccountVerificationStep { email, phone }

/// The step the session says is outstanding, or null when none is (always
/// null off hosted, and when the payload said nothing).
AccountVerificationStep? pendingAccountVerification(AuthSession? s) {
  if (s == null) return null;
  if (s.needsEmailVerification) return AccountVerificationStep.email;
  if (s.needsPhoneVerification) return AccountVerificationStep.phone;
  return null;
}

/// Whether the session already says [step] is done — a send refused for it
/// before can now go again (from the Outbox's Retry; nothing re-sends it on
/// its own).
bool accountVerificationDone(AccountVerificationStep step, AuthSession? s) =>
    switch (step) {
      AccountVerificationStep.email => s?.userEmailVerified == true,
      AccountVerificationStep.phone => s?.accountSmsVerified == true,
    };

/// The server's words for each refusal, in English: `SendEmailRequest` adds
/// `texts.verify_email` / `texts.authorization_sms_failure` to a 422's
/// `errors.error` (translated into the company's language), and the billing
/// documents' `bulk` email action answers a 400 with the phone one, in
/// English always.
const kEmailNotVerifiedRefusal =
    'Please visit the link in the account confirmation email to verify your '
    'email address.';
const kPhoneNotVerifiedRefusal = 'Please verify your account to send emails.';

/// The translation keys of those two refusals, whose words in the app's
/// language a refusal in the company's language most likely matches.
const kEmailNotVerifiedRefusalKey = 'verify_email';
const kPhoneNotVerifiedRefusalKey = 'authorization_sms_failure';

/// Which verification a refused email send was refused for, or null when it
/// was refused for something else. Presentation only: the row's fate is the
/// sync engine's, unchanged (docs/sync.md).
///
/// Read from the server's words — [message] and every [fieldErrors] line —
/// in English or as [translate] renders the refusal's key (the app's
/// language; the server writes the company's). When neither matches (the two
/// languages differ) a 400 / 422 refusal of an email send ([kind]) is put
/// down to the step [session] says is outstanding, since the server checks
/// those first. The email step wins when both are there: the phone can't be
/// verified before it.
AccountVerificationStep? accountVerificationRefusal({
  required String message,
  Map<String, List<String>> fieldErrors = const {},
  MutationKind? kind,
  int? statusCode,
  AuthSession? session,
  String Function(String key)? translate,
}) {
  final lines = [
    message,
    for (final v in fieldErrors.values) ...v,
  ].map(_normalize).where((l) => l.isNotEmpty).toList();
  bool says(String english, String key) {
    final words = {
      _normalize(english),
      if (translate != null) _normalize(translate(key)),
    }..removeWhere((w) => w.isEmpty || w == _normalize(key));
    return lines.any(words.contains);
  }

  if (says(kEmailNotVerifiedRefusal, kEmailNotVerifiedRefusalKey)) {
    return AccountVerificationStep.email;
  }
  if (says(kPhoneNotVerifiedRefusal, kPhoneNotVerifiedRefusalKey)) {
    return AccountVerificationStep.phone;
  }
  if (kind == MutationKind.emailEntity &&
      (statusCode == 400 || statusCode == 422)) {
    return pendingAccountVerification(session);
  }
  return null;
}

/// Case, surrounding space and a closing full stop don't tell two refusals
/// apart.
String _normalize(String s) {
  var t = s.trim().toLowerCase();
  while (t.endsWith('.') || t.endsWith('。')) {
    t = t.substring(0, t.length - 1).trimRight();
  }
  return t;
}
