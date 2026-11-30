/// Where a new account came from, sent with the sign-up so the server can
/// store it on the account (docs/signup-attribution.md).
///
/// A leaf: it imports nothing, so `lib/data/services/auth_service.dart` can
/// hold one without reaching the UI layer.
class SignupAttribution {
  const SignupAttribution({this.referralCode = '', this.utm = const {}});

  /// No attribution at all: every native build, and a web page opened
  /// without a referral code or campaign tags.
  static const SignupAttribution none = SignupAttribution();

  /// The `?rc=` referral code the serving page carried (`ServingServer`),
  /// or empty.
  final String referralCode;

  /// The page's campaign tags, already filtered by [signupUtmFrom]: only
  /// [kSignupUtmKeys], each present and non-empty.
  final Map<String, String> utm;

  /// The query parameters a sign-up request carries for this attribution:
  /// `rc` when there is a referral code, then each campaign tag. The server
  /// reads both from the query string (`AccountController::store` passes
  /// `$request->all()` to `CreateAccount`), exactly as React sends them
  /// (`Register.tsx`).
  Map<String, String> get queryParameters => {
    if (referralCode.isNotEmpty) 'rc': referralCode,
    ...utm,
  };
}

/// The campaign tags the server stores on an account
/// (`CreateAccountRequest`, `Account::$fillable`), in React's order.
const List<String> kSignupUtmKeys = [
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_content',
  'utm_term',
];

/// The server's columns are `varchar(255)` with no length rule, so a longer
/// value is a truncation or a 500. A campaign tag is never anywhere near this.
const int kSignupUtmMaxLength = 100;

/// The campaign tags on the web page the app was opened from — the part of
/// [pageUrl] before the `#`, because the app's URL strategy is hash
/// (`admin.invoicing.co/?utm_source=x#/signup`). A tag inside the fragment is
/// a route's query, not the page's, and is ignored.
///
/// Read once at boot from `Uri.base`, before anything can rewrite the page
/// URL, and held in memory for the session — never persisted. Native builds
/// ([isWeb] false) have no page URL and always get `{}`.
Map<String, String> signupUtmFrom(Uri pageUrl, {required bool isWeb}) {
  if (!isWeb) return const {};
  final Map<String, String> query;
  try {
    query = pageUrl.queryParameters;
  } on FormatException {
    // A malformed escape in the query: no campaign is better than no boot.
    return const {};
  }
  final utm = <String, String>{};
  for (final key in kSignupUtmKeys) {
    final value = query[key]?.trim() ?? '';
    if (value.isEmpty) continue;
    utm[key] = value.length > kSignupUtmMaxLength
        ? value.substring(0, kSignupUtmMaxLength)
        : value;
  }
  return utm;
}
