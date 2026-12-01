import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/serving_server.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/api_uri.dart';
import 'package:admin/data/services/apple_sign_in.dart';
import 'package:admin/data/services/auth_service.dart';
import 'package:admin/data/services/google_oauth.dart';
import 'package:admin/data/services/web_sign_in.dart';
import 'package:admin/data/services/passkey_authenticator.dart';
import 'package:admin/data/services/passkey_readiness.dart';
import 'package:admin/data/services/tls/certificate_trust_store.dart';
import 'package:admin/ui/core/widgets/notify.dart' show formatNotifyError;
import 'package:admin/ui/features/auth/view_models/social_sign_in.dart';
import 'package:admin/utils/local_network_host.dart';
import 'package:admin/data/services/passkey_failure.dart';

final _passkeyLog = Logger('LoginViewModel.passkey');

/// The two pages of the login form, mirroring React's `Login.tsx`: the email
/// (plus, here, the server) first, then only the credentials that account
/// needs.
enum LoginStep { email, credentials }

/// Which action is in flight, so the view spins only the button that was
/// pressed. [LoginViewModel.busy] is "any of them".
enum LoginAction {
  continueToCredentials,
  login,
  passkey,
  google,
  microsoft,
  apple,
  recover,
}

/// Result of one step of the login screen's lost-authenticator (SMS) reset.
/// The dialog resolves [errorKey] via `context.tr(errorKey!, errorParams)`;
/// a null key with a non-null [errorMessage] is server text shown as-is.
/// [fieldErrors] carries a 422's per-field messages (the server's
/// `exists:users,email` rule puts the real reason there, not in `message`).
/// [unreachable] means the request may or may not have reached the server.
typedef TwoFactorResetResult = ({
  bool ok,
  String? errorKey,
  Map<String, String> errorParams,
  String? errorMessage,
  Map<String, List<String>> fieldErrors,
  bool unreachable,
});

/// State machine for the two-step login screen.
///
/// **Step 1** ([LoginStep.email]): hosted/self-hosted toggle, the server URL
/// (self-hosted), the email, and Continue — which asks `/login/precheck` what
/// this account needs. The social sign-in buttons live here too.
///
/// **Step 2** ([LoginStep.credentials]): the password, plus the TOTP field
/// and the self-hosted API secret only when the precheck says they apply (or
/// could not say — see [continueToCredentials]).
///
/// Errors come in two kinds. Request-level errors ([errorKey] /
/// [errorMessage]) are toasted by the view; field-level ones ([emailErrorKey],
/// [urlErrorKey], [otpErrorKey], [fieldErrors]) render under their field and
/// are never also toasted.
class LoginViewModel extends ChangeNotifier {
  LoginViewModel({
    required this.auth,
    this.certificateTrust,
    this.passkeyReadiness,
    this.passkeyAuthenticator = const PlatformPasskeyAuthenticator(),
    this.served,
    bool? isWeb,
    bool? pageIsSecure,
    bool? isDemoBuild,
  }) : _isWeb = isWeb ?? kIsWeb,
       _pageIsSecure = pageIsSecure ?? (kIsWeb && Uri.base.scheme == 'https'),
       _isDemoBuild = isDemoBuild ?? Env.isDemoBuild {
    // A page an Invoice Ninja server served signs in to that server, hosted or
    // not; the view drops the server choice (docs/web-deploy.md).
    final page = served;
    if (page != null) isHosted = page.isHosted;
    // Dev-machine credential pre-fill. Allowed in debug + profile builds so
    // perf testing with `flutter run --profile` keeps working, but blocked in
    // release so a stray `--dart-define-from-file=dev.json` at release build
    // time can never bake credentials into a shipped binary.
    if (!kReleaseMode) {
      if (Env.devEmail.isNotEmpty) email = Env.devEmail.trim();
      if (Env.devPassword.isNotEmpty) password = Env.devPassword;
    }
    // Warm the hosted answer while the user types an email, so the passkey
    // button is there when the credentials step opens rather than a moment
    // later. Only the cache is touched; the step's own check sets the state.
    passkeyReadiness
        ?.isReady(
          apiBaseUrl: served?.apiUrl ?? Env.hostedApiUrl,
          isHosted: served?.isHosted ?? true,
        )
        .catchError((Object _) => false)
        .ignore();
  }

  final AuthRepository auth;

  /// The server that served this web page, if one did ([ServingServer]). It
  /// fixes the server: [setHosted] does nothing, and every request goes to its
  /// [ServingServer.apiUrl] — never `Env.hostedApiUrl`, which would send a
  /// staging or demo page's sign-in to production.
  final ServingServer? served;

  /// Whether a passkey can sign in against the chosen server on this device
  /// (docs/passkeys.md). Null — a test, or a host without it — hides the
  /// passkey button.
  final PasskeyReadiness? passkeyReadiness;

  /// The OS / browser passkey sheet.
  final PasskeyAuthenticator passkeyAuthenticator;

  /// Where a self-hosted server's refused certificate can be trusted, and
  /// what is trusted already. Null leaves the explanation without the offer.
  final CertificateTrustStore? certificateTrust;

  /// The browser hides why a connection failed, so on web a self-hosted
  /// network error also suggests the certificate. Injectable for tests.
  final bool _isWeb;

  /// This is a web page loaded over https, whose browser refuses any
  /// `http://` request to a server off this machine (mixed content).
  /// Injectable for tests.
  final bool _pageIsSecure;

  /// True = use `Env.hostedApiUrl`; false = use [urlOverride]. When [served],
  /// the page's server is used either way and this keeps only its other
  /// meanings (the session's hosted flag, no `X-API-SECRET`).
  bool isHosted = true;

  final bool _isDemoBuild;

  /// Whether step 1 offers the Hosted / Self-hosted choice and the server
  /// URL. Not on a page an Invoice Ninja server served (it signs in to that
  /// server), and not on the public web demo: a visitor who lands on its
  /// login (a failed bootstrap, a sign-out) must not take the shared demo
  /// page for their own app instance and point it at their server.
  bool get offersServerChoice => served == null && !_isDemoBuild;

  LoginStep _step = LoginStep.email;
  LoginStep get step => _step;

  /// Whether to offer the Google button. Android needs a configured
  /// `serverClientId`; iOS resolves its own. The view hides the button when
  /// false so we never show one that can't complete.
  bool get googleEnabled => GoogleOAuth.isEnabled;

  /// Whether to offer the Apple button — see [AppleSignIn.isSupported].
  bool get appleEnabled => AppleSignIn.isSupported;

  /// Whether to offer the Microsoft button: web only, on the hosted page or a
  /// self-hosted server that sets `MICROSOFT_CLIENT_ID` ([WebSignIn]).
  bool get microsoftEnabled => WebSignIn.microsoftEnabled;

  /// Whether to offer any provider button. Google and Apple are hosted-only;
  /// Microsoft follows the page that served this one.
  bool get socialEnabled =>
      (isHosted && (googleEnabled || appleEnabled)) || microsoftEnabled;

  /// Whether to offer "Login with a Passkey" on the credentials step: only
  /// once [passkeyReadiness] has proven it can work against this server —
  /// before the server and hosting changes it depends on are deployed, a
  /// ceremony would fail after the OS had already used a credential.
  bool get passkeyEnabled => _passkeyReady && !Env.demoMode;
  bool _passkeyReady = false;

  /// The server the last readiness answer is for; a newer question drops an
  /// older answer that lands late.
  String _passkeyReadyFor = '';

  String urlOverride = '';
  String email = '';
  String password = '';
  String oneTimePassword = '';

  /// Optional `X-API-SECRET` for self-hosted servers that set `API_SECRET`.
  /// Sent only on the self-hosted login / recover requests; never persisted
  /// (the server enforces it only on the pre-auth routes). Ignored when hosted
  /// — the field is hidden and the service falls back to `Env.hostedApiSecret`.
  String secret = '';

  LoginAction? _busyAction;
  LoginAction? get busyAction => _busyAction;
  bool get busy => _busyAction != null;

  /// Set in [dispose] so an in-flight request can bail instead of notifying a
  /// dead notifier. Mirrors the guard on `GenericListViewModel` /
  /// `GenericDetailViewModel`.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  // ── Login precheck ─────────────────────────────────────────────────
  // `POST /login/precheck` tells us whether this email needs a TOTP code and
  // whether the server enforces an API secret, so step 2 shows only the
  // fields that apply. Null = not asked yet, or the server could not answer —
  // either way step 2 shows everything, so a missing/older endpoint degrades
  // to the one-page form's behavior.
  LoginPrecheck? _precheck;
  LoginPrecheck? get precheck => _precheck;

  /// Email address we already hold an answer for, under the current server
  /// config — so Change → Continue on an unchanged address doesn't re-hit
  /// `/login/precheck` (hosted throttles it at 4/min per IP).
  ///
  /// Set only when the server actually answered. A null answer is never
  /// cached: it is as often transient (hosted's 429, a 5xx) as permanent (an
  /// older server's 404), and caching a transient one would leave this
  /// address on the optional-OTP fallback — no Disable 2FA — until the user
  /// edits it. Re-asking an older server costs one request per Continue.
  /// [_invalidatePrecheck] clears it whenever the server or the email changes.
  String _precheckedEmail = '';

  /// Show the TOTP field unless the server has told us this account has no
  /// TOTP. Optimistic on purpose — never hide a field we aren't sure about.
  bool get showOtpField => _precheck?.requiresOtp ?? true;

  /// True only once the server has said this account uses TOTP — the view
  /// then labels the field as required and offers the SMS reset.
  bool get otpConfirmed => _precheck?.requiresOtp ?? false;

  /// Show the self-hosted API-secret field unless the server has told us it
  /// isn't configured. Same optimistic rule as [showOtpField].
  bool get showSecretField => _precheck?.secretRequired ?? true;

  /// True once the server has said it enforces an API secret — lets the view
  /// label the field "required" rather than "(optional)".
  bool get secretIsRequired => _precheck?.secretRequired ?? false;

  // ── Errors ─────────────────────────────────────────────────────────

  // Request-level error, toasted by the view. When [errorKey] is set the view
  // resolves it via `context.tr(errorKey!, errorParams)`; a null key with a
  // non-null [errorMessage] means the message came back from the server
  // pre-formatted and is shown as-is.
  String? _errorKey;
  String? get errorKey => _errorKey;
  Map<String, String> _errorParams = const {};
  Map<String, String> get errorParams => _errorParams;
  String? _errorMessage;
  String? get errorMessage => _errorMessage;
  bool get hasRequestError => _errorKey != null || _errorMessage != null;

  /// A second line for the request-level toast, as a localization key.
  String? _errorDetailKey;
  String? get errorDetailKey => _errorDetailKey;

  /// The server to offer opening in the browser beside a web network error
  /// — accepting a self-signed certificate there is the only fix a web page
  /// can't make for the user.
  String? _openServerUrl;
  String? get openServerUrl => _openServerUrl;

  /// A self-hosted server's certificate this device refused on the last
  /// request. The view explains it in a dialog instead of a toast, and offers
  /// to trust it when [canTrustCertificate].
  UntrustedCertificateException? _untrustedCertificate;
  UntrustedCertificateException? get untrustedCertificate =>
      _untrustedCertificate;

  /// Whether [untrustedCertificate] may be trusted: only ever for a
  /// self-hosted server, never the hosted service's certificate.
  bool get canTrustCertificate {
    final refused = _untrustedCertificate;
    final store = certificateTrust;
    return refused != null &&
        store != null &&
        !isHosted &&
        !store.isHosted(refused.host);
  }

  /// Cloudflare's "Verify you are human" in the server's place, on a
  /// self-hosted server behind a zone that challenges visitors
  /// (docs/cloudflare-challenge.md). The view opens the check, then repeats
  /// the step that hit it.
  CloudflareChallengeException? _cloudflareChallenge;
  CloudflareChallengeException? get cloudflareChallenge => _cloudflareChallenge;

  /// The user closed the check, or it passed; either way the step's own
  /// outcome is next.
  void clearCloudflareChallenge() {
    if (_cloudflareChallenge == null) return;
    _cloudflareChallenge = null;
    _notify();
  }

  // Client-side validation, rendered inline — localization keys.
  String? _emailErrorKey;
  String? get emailErrorKey => _emailErrorKey;
  String? _urlErrorKey;
  String? get urlErrorKey => _urlErrorKey;
  Map<String, String> _urlErrorParams = const {};

  /// The placeholders [urlErrorKey] fills (`:url`).
  Map<String, String> get urlErrorParams => _urlErrorParams;

  /// The server address a redirect pointed at (`ServerRedirectException`),
  /// offered under the URL field with a button that adopts it
  /// ([useSuggestedUrl]). Null when there is none.
  String? _urlSuggestion;
  String? get urlSuggestion => _urlSuggestion;

  /// Bumped when the VM, not the user, changes [urlOverride]
  /// ([useSuggestedUrl]), so the view re-creates the field with the new text.
  int _urlFieldRevision = 0;
  int get urlFieldRevision => _urlFieldRevision;

  /// What a wrong-server answer was, as one untranslated line a self-hosted
  /// user can paste into a support post or their proxy's issue tracker (the
  /// request, the status, the redirect target with its query values
  /// redacted). Offered as Copy details under the URL field; null when there
  /// is nothing more to say than [urlErrorKey].
  String? _urlErrorDetail;
  String? get urlErrorDetail => _urlErrorDetail;

  void _clearUrlError() {
    _urlErrorKey = null;
    _urlErrorParams = const {};
    _urlSuggestion = null;
    _urlErrorDetail = null;
  }

  void _showWrongServer(_WrongServer wrong) {
    _urlErrorKey = wrong.key;
    _urlErrorParams = wrong.params;
    _urlSuggestion = wrong.suggestion;
    _urlErrorDetail = wrong.detail;
  }

  String? _otpErrorKey;
  String? get otpErrorKey => _otpErrorKey;

  /// Server validation (422) messages keyed by field, rendered inline. Only
  /// ever holds server text, never localization keys.
  Map<String, List<String>> _fieldErrors = const {};
  Map<String, List<String>> get fieldErrors => _fieldErrors;

  /// Field keys `LoginRequest` validates that the credentials step renders
  /// [fieldErrors] under. A 422 that names none of them is toasted instead, so
  /// it can never vanish. Not `one_time_password`: the server never keys a
  /// field error by it — a wrong code is the field-less 422 handled in
  /// [submit], which also checks the OTP field is actually on screen.
  static const _renderedFieldErrors = {'email', 'password'};

  void _setError({String? key, Map<String, String>? params, String? message}) {
    _errorKey = key;
    _errorParams = params ?? const {};
    _errorMessage = message;
  }

  void _clearErrors() {
    _errorKey = null;
    _errorParams = const {};
    _errorMessage = null;
    _errorDetailKey = null;
    _openServerUrl = null;
    _untrustedCertificate = null;
    _cloudflareChallenge = null;
    _emailErrorKey = null;
    _clearUrlError();
    _otpErrorKey = null;
    _fieldErrors = const {};
  }

  /// Drop a precheck answer that no longer applies.
  ///
  /// The answer is per **(server, email)** — changing either invalidates it.
  /// Clearing [_precheckedEmail] is the part that makes the next Continue ask
  /// again; without it the stale answer stands and, when the new server
  /// *does* set `API_SECRET`, the secret field never appears and there is
  /// nowhere to type it.
  void _invalidatePrecheck() {
    _precheckedEmail = '';
    _precheck = null;
  }

  void setHosted(bool value) {
    if (served != null || isHosted == value) return;
    isHosted = value;
    _clearUrlError();
    // Different origin → the previous host's answer no longer applies.
    _invalidatePrecheck();
    _forgetPasskeyReadiness();
    _notify();
  }

  void setUrlOverride(String value) {
    final next = value.trim();
    if (next == urlOverride) return;
    final trustedBefore = trustedCertificateForUrl?.key;
    final insecureBefore = warnsInsecureUrl;
    urlOverride = next;
    // The answer belongs to the previous server.
    _invalidatePrecheck();
    _forgetPasskeyReadiness();
    if (_urlErrorKey != null ||
        trustedCertificateForUrl?.key != trustedBefore ||
        warnsInsecureUrl != insecureBefore) {
      _clearUrlError();
      _notify();
    }
  }

  /// Adopts [urlSuggestion] as the server URL (the view then continues).
  void useSuggestedUrl() {
    final suggestion = _urlSuggestion;
    if (suggestion == null || busy) return;
    setUrlOverride(suggestion);
    _clearUrlError();
    _urlFieldRevision++;
    _notify();
  }

  /// Whether the URL field should say its connection is not encrypted: an
  /// `http://` address to a server off the local network. Allowed, as the
  /// legacy app allowed it, but the password and every invoice then cross
  /// the internet readable by anyone on the way.
  bool get warnsInsecureUrl {
    if (isHosted || !offersServerChoice) return false;
    final url = resolveSelfHostedBaseUrl(
      urlOverride,
      allowInsecureHttpAnywhere: true,
    ).url;
    final uri = url == null ? null : Uri.tryParse(url);
    return uri != null &&
        uri.scheme.toLowerCase() == 'http' &&
        !isLocalNetworkHost(uri.host);
  }

  /// What this device already trusts for the server in the URL field — the
  /// line under it, and the only way to forget a trust before signing in
  /// (Device Settings isn't reachable from here).
  TrustedCertificate? get trustedCertificateForUrl {
    final store = certificateTrust;
    if (store == null || isHosted || served != null || store.pins.isEmpty) {
      return null;
    }
    final url = resolveSelfHostedBaseUrl(
      urlOverride,
      allowInsecureHttpAnywhere: true,
    ).url;
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return null;
    return store.pinFor(uri.host, uri.port);
  }

  Future<void> forgetTrustedCertificate() async {
    final pin = trustedCertificateForUrl;
    if (pin == null) return;
    await certificateTrust?.revoke(pin.host, pin.port);
    _notify();
  }

  /// Trust [untrustedCertificate] for its server. The view then repeats the
  /// step that hit it. False — and nothing trusted — when it can't be.
  Future<bool> trustCertificate() async {
    final refused = _untrustedCertificate;
    final allowed = canTrustCertificate;
    _untrustedCertificate = null;
    if (refused == null || !allowed) {
      _notify();
      return false;
    }
    final ok = await certificateTrust!.trust(
      refused.host,
      refused.port,
      refused.certificate,
    );
    _notify();
    return ok;
  }

  /// The user closed the certificate dialog without trusting it.
  void dismissUntrustedCertificate() {
    if (_untrustedCertificate == null) return;
    _untrustedCertificate = null;
    _notify();
  }

  /// Route a request's transport failure. A refused certificate on a
  /// self-hosted server is held for the dialog; the hosted service's gets an
  /// explanation of its own (an intercepting network, a wrong clock) and is
  /// never offered for trust. Anything else is the network toast — plus, on
  /// web, where the browser reports a refused certificate as just another
  /// network error, a hint and a way to open the server.
  void _onNetworkError(NetworkException e, {String? baseUrl}) {
    if (e is CloudflareChallengeException) {
      // Never on hosted or the demo: there it is Cloudflare's to lift, and
      // the message says so rather than offering a check.
      if (isHostedOrDemoHost(e.url.host)) {
        _setError(key: 'cloudflare_challenge_hosted');
        return;
      }
      _cloudflareChallenge = e;
      return;
    }
    if (e is UntrustedCertificateException) {
      final hosted =
          isHosted ||
          (certificateTrust?.isHosted(e.host) ??
              isHostedCertificateHost(e.host));
      if (hosted) {
        _setError(
          key: 'untrusted_certificate_hosted',
          params: {'host': e.host},
        );
        _errorDetailKey = 'untrusted_certificate_hosted_detail';
        return;
      }
      // Already trusted and still refused can only mean the store itself
      // failed; asking again would loop, so it falls through to the toast.
      if (certificateTrust?.pinFor(e.host, e.port)?.facts != e.certificate) {
        _untrustedCertificate = e;
        return;
      }
    }
    _setError(
      key: 'network_error_with_message',
      params: {'message': e.message},
    );
    // Not for a served page: the browser just loaded it from this server, so
    // its certificate is not what failed.
    if (_isWeb && !isHosted && served == null && baseUrl != null) {
      _errorDetailKey = 'web_certificate_hint';
      _openServerUrl = baseUrl;
    }
  }

  void setEmail(String value) {
    final next = value.trim();
    if (next == email) return;
    email = next;
    // The answer belongs to the previous address.
    _invalidatePrecheck();
    if (_emailErrorKey != null || _fieldErrors.containsKey('email')) {
      _emailErrorKey = null;
      _fieldErrors = Map.of(_fieldErrors)..remove('email');
      _notify();
    }
  }

  void setPassword(String value) {
    password = value;
    // Retyping answers the error under the field.
    if (_fieldErrors.containsKey('password')) {
      _fieldErrors = Map.of(_fieldErrors)..remove('password');
      _notify();
    }
  }

  void setOneTimePassword(String value) {
    oneTimePassword = value.trim();
    if (_otpErrorKey != null || _fieldErrors.containsKey('one_time_password')) {
      _otpErrorKey = null;
      _fieldErrors = Map.of(_fieldErrors)..remove('one_time_password');
      _notify();
    }
  }

  void setSecret(String value) {
    secret = value.trim();
  }

  /// Step 1 → step 2. Validates the email and the server URL inline, then
  /// asks `/login/precheck` what this account needs.
  ///
  /// Unlike React — which only ever talks to the server that served it, and
  /// so stays on step 1 whenever the precheck fails — this client talks to
  /// self-hosted servers of any version. So only two failures keep the user
  /// here: an unreachable server (a toast; usually a typo'd URL) and a
  /// rejected address (inline). Anything else the server does — 404 on an
  /// older version, 429, 5xx, a malformed body — moves on with every
  /// optional field shown.
  Future<bool> continueToCredentials() async {
    if (busy) return false;
    _clearErrors();
    final target = email;
    if (target.isEmpty || !target.contains('@')) {
      _emailErrorKey = 'email_is_invalid';
      _notify();
      return false;
    }
    final resolved = _resolveBaseUrl();
    final baseUrl = resolved.url;
    if (baseUrl == null) {
      _urlErrorKey = resolved.errorKey;
      _notify();
      return false;
    }
    // Change → Continue on the same (server, email) reuses the answer —
    // React re-asks here; hosted's 4/min precheck throttle makes that costly.
    if (target == _precheckedEmail) {
      _step = LoginStep.credentials;
      _checkPasskeyReadiness(baseUrl);
      _notify();
      return true;
    }
    final hosted = isHosted;
    final url = urlOverride;
    _busyAction = LoginAction.continueToCredentials;
    _notify();
    try {
      // No secret: `/login/precheck` sits outside `api_secret_check`, and a
      // header value `dart:io` rejects (a pasted non-ASCII secret) would
      // otherwise fail Continue with the secret echoed in the toast.
      final result = await auth.precheckLogin(
        baseUrl: baseUrl,
        isHosted: hosted,
        email: target,
      );
      if (_disposed) return false;
      // The user changed the address or the server while this was in flight:
      // the answer belongs to a question nobody is asking any more. Stay put
      // and say nothing — pressing Continue again asks the right one.
      if (target != email || hosted != isHosted || url != urlOverride) {
        return false;
      }
      _precheck = result;
      // Only a real answer is cached — see [_precheckedEmail].
      _precheckedEmail = result == null ? '' : target;
      _step = LoginStep.credentials;
      _checkPasskeyReadiness(baseUrl);
      return true;
    } on NetworkException catch (e) {
      // Before `ApiException`, which it extends.
      if (!_explainUnreachableUrl(e, baseUrl)) {
        _onNetworkError(e, baseUrl: baseUrl);
      }
      return false;
    } on ValidationException catch (e) {
      _fieldErrors = e.fieldErrors.containsKey('email')
          ? e.fieldErrors
          : {
              ...e.fieldErrors,
              'email': [e.message],
            };
      return false;
    } on ApiException catch (e) {
      // The URL field is on screen: a wrong address is said under it.
      var wrong = _wrongServerAnswer(e, baseUrl, _precheckRoute);
      if (wrong != null && wrong.suggestion == null) {
        // Where a redirect pointed, on this host under its scheme and port
        // (an http → https rule that drops the path), or a page of the web
        // app pasted as the address (`/clients/abc`): offer the first of
        // them Invoice Ninja answers at. A same-host redirect's list already
        // holds the paths above, under the scheme the server sends them to.
        final redirected = e is ServerRedirectException
            ? redirectBaseCandidates(baseUrl, e.request, e.location)
            : const <String>[];
        final found = await _firstAnswering(
          redirected.isNotEmpty ? redirected : serverBaseCandidates(baseUrl),
          target,
        );
        if (_disposed) return false;
        if (target != email || hosted != isHosted || url != urlOverride) {
          return false;
        }
        if (found != null) {
          wrong = (
            key: 'server_url_moved',
            params: {'url': found},
            suggestion: found,
            detail: null,
          );
        }
      }
      if (wrong != null) {
        _showWrongServer(wrong);
      } else {
        _setError(message: e.message);
      }
      return false;
    } on Object catch (e) {
      // Login is the one screen a user cannot route around — never let an
      // unexpected throw end on a spinner that silently stops.
      _setError(message: formatNotifyError(e));
      return false;
    } finally {
      _busyAction = null;
      _notify();
    }
  }

  /// Step 2 → step 1 (the "Change" link and Android back). Keeps the email
  /// (React's e2e test pins that), the secret, and the cached precheck answer
  /// — the answer still belongs to this (server, email), and asking again
  /// would spend hosted's precheck throttle for nothing. React clears it.
  void backToEmail() {
    if (busy || _step == LoginStep.email) return;
    _step = LoginStep.email;
    password = '';
    oneTimePassword = '';
    _clearErrors();
    _notify();
  }

  /// Resolve the base URL for a request. Hosted builds skip validation (the
  /// URL is a compile-time const).
  ///
  /// `http://` is allowed to any server, as the legacy app allowed it (the
  /// field warns, [warnsInsecureUrl]), except from a page loaded over https,
  /// whose browser would block it. The policy itself lives in the pure
  /// [resolveSelfHostedBaseUrl] so it stays testable.
  ({String? url, String? errorKey}) _resolveBaseUrl() {
    final page = served;
    // The page's own origin: no http-only-on-LAN rule, it is where this page
    // was loaded from.
    if (page != null) return (url: page.apiUrl, errorKey: null);
    if (isHosted) return (url: Env.hostedApiUrl, errorKey: null);
    final resolved = resolveSelfHostedBaseUrl(
      urlOverride,
      allowInsecureHttpAnywhere: kDebugMode,
    );
    // A page loaded over https may not call an http server: the browser
    // blocks it before it is sent, and reports only a network error. Only
    // this machine (`localhost`, `127.0.0.1`, `::1`) is exempt.
    final uri = resolved.url == null ? null : Uri.tryParse(resolved.url!);
    if (_pageIsSecure &&
        uri != null &&
        uri.scheme.toLowerCase() == 'http' &&
        !_isLoopbackHost(uri.host)) {
      return (url: null, errorKey: 'http_server_blocked_on_secure_page');
    }
    return resolved;
  }

  /// [_resolveBaseUrl] for a step-2 request. The URL field isn't on screen
  /// there (Continue already validated it), so a failure is request-level.
  String? _checkedBaseUrl() {
    final resolved = _resolveBaseUrl();
    if (resolved.url == null) _setError(key: resolved.errorKey);
    return resolved.url;
  }

  /// Step 1 on a native self-hosted sign-in could not reach the server: said
  /// under the URL field, where the fix nearly always is, rather than as a
  /// toast of the socket's own words. A host typed without a scheme was tried
  /// as `https://`, so a server that only speaks `http://` (a LAN box on port
  /// 8080) is offered that address too. False — the toast — for a refused
  /// certificate (its own dialog), the hosted service, and the web, whose
  /// toast offers to open the server for a self-signed certificate.
  bool _explainUnreachableUrl(NetworkException e, String baseUrl) {
    if (isHosted ||
        served != null ||
        _isWeb ||
        e is UntrustedCertificateException ||
        // Reached: Cloudflare answered for the server.
        e is CloudflareChallengeException) {
      return false;
    }
    final uri = Uri.tryParse(baseUrl);
    _urlErrorKey = 'server_url_unreachable';
    _urlErrorParams = {
      'host': uri == null || uri.host.isEmpty ? baseUrl : uri.authority,
    };
    final typed = urlOverride.trim().toLowerCase();
    if (uri != null &&
        uri.scheme == 'https' &&
        !typed.startsWith('https://') &&
        !typed.startsWith('http://')) {
      _urlSuggestion = uri.replace(scheme: 'http').toString();
    }
    return true;
  }

  /// A self-hosted server's answer that means the URL is wrong, as an
  /// explanation; null for any other answer (and for the hosted service,
  /// whose URL the user does not type).
  ///
  ///  * a redirect to the same route under another address — the `https://`
  ///    one, a moved server — says that address ([urlSuggestion]);
  ///  * any other redirect says where it went ([explainSignInRedirect]), so
  ///    a self-hosted user can tell a login gate in front of the server from
  ///    a web server rule, and offers the raw answer ([urlErrorDetail]);
  ///  * a POST that arrived as a GET (a browser follows a 301 that way, and
  ///    never says where) says the server redirected the sign-in;
  ///  * a 404 / 405, or an answer that is not Invoice Ninja's JSON (a web
  ///    page), says no Invoice Ninja server answered there.
  ///
  /// [route] is the path that was asked, for the detail line.
  _WrongServer? _wrongServerAnswer(
    ApiException e,
    String baseUrl,
    String route,
  ) {
    if (isHosted || served != null || e is! ServerException) return null;
    if (e is ServerRedirectException) {
      final suggested = e.suggestedBaseUrl;
      if (suggested != null && suggested != baseUrl) {
        return (
          key: 'server_url_moved',
          params: {'url': suggested},
          suggestion: suggested,
          detail: null,
        );
      }
      final request = e.request ?? apiUri(baseUrl, route);
      final explained = explainSignInRedirect(request, e.location);
      return (
        key: explained.key,
        params: explained.params,
        suggestion: null,
        detail: signInRedirectDetail(request, e.statusCode, e.location),
      );
    }
    if (AuthService.isPostArrivedAsGet(e.statusCode, e.message)) {
      return (
        key: 'server_url_redirected',
        params: const {},
        suggestion: null,
        detail:
            'POST ${apiUri(baseUrl, route)} → ${e.statusCode} ${e.message} '
            '(a redirect was followed as a GET)',
      );
    }
    if (e is UnexpectedResponseException ||
        e.statusCode == 404 ||
        e.statusCode == 405) {
      return (
        key: 'server_url_not_invoice_ninja',
        params: {'url': baseUrl},
        suggestion: null,
        detail: null,
      );
    }
    return null;
  }

  static const _precheckRoute = '/api/v1/login/precheck';
  static const _loginRoute = '/api/v1/login';

  /// The first of [candidates] — base URLs on the typed address's own host
  /// ([redirectBaseCandidates], [serverBaseCandidates]) — where Invoice Ninja
  /// answers the precheck for [email], or null. Asked only after the typed
  /// address gave an answer that means it is not the server, and only on the
  /// same host, so nothing new learns the address. A real answer is
  /// required: a path that merely fails open (an older server without the
  /// route) is not proof enough to offer it.
  Future<String?> _firstAnswering(List<String> candidates, String email) async {
    if (candidates.isEmpty) return null;
    final answers = await Future.wait([
      for (final candidate in candidates)
        auth
            .precheckLogin(baseUrl: candidate, isHosted: false, email: email)
            .then<bool>((r) => r != null)
            .catchError((Object _) => false),
    ]);
    for (var i = 0; i < candidates.length; i++) {
      if (answers[i]) return candidates[i];
    }
    return null;
  }

  /// The server told us this account has TOTP, so `/login` without a code is
  /// a certain 400 — and one of hosted's four login attempts a minute. Say so
  /// under the field instead. Safe to block on: the answer comes from the
  /// server's own record for this user (and [confirmTwoFactorReset] drops it
  /// when a reset may have changed that record).
  ///
  /// Deliberately no equivalent for the API secret: `secret_required` is
  /// `(bool) config('ninja.api_secret')`, but `ApiSecretCheck` is skipped
  /// entirely in hosted mode, so a hosted server reached through the
  /// Self-Hosted toggle can report a secret it will never check (BACKEND.md).
  /// The secret field is labelled required and Enter moves to it; a wrong or
  /// missing one comes back from the server as a 403.
  bool _missingRequiredOtp() {
    if (!otpConfirmed || oneTimePassword.isNotEmpty) return false;
    _otpErrorKey = 'please_enter_a_value';
    return true;
  }

  /// Email + password (+ OTP / secret). Hot path.
  Future<bool> submit() async {
    if (busy) return false;
    _clearErrors();
    if (_missingRequiredOtp()) {
      _notify();
      return false;
    }
    final baseUrl = _checkedBaseUrl();
    if (baseUrl == null) {
      _notify();
      return false;
    }
    _busyAction = LoginAction.login;
    _notify();
    try {
      await auth.login(
        baseUrl: baseUrl,
        isHosted: isHosted,
        email: email,
        password: password,
        oneTimePassword: oneTimePassword.isEmpty ? null : oneTimePassword,
        secret: (isHosted || secret.isEmpty) ? null : secret,
      );
      return true;
    } on ValidationException catch (e) {
      if (e.fieldErrors.keys.any(_renderedFieldErrors.contains)) {
        _fieldErrors = e.fieldErrors;
      } else if (e.fieldErrors.isEmpty && showOtpField) {
        // A wrong TOTP code is a 422 with a message and no `errors` object
        // (`LoginController::verifyTwoFactor`) — the only field-less 422 this
        // form can provoke, so put it where the fix is. A *missing* code is a
        // 400, indistinguishable from bad credentials, and stays a toast.
        _fieldErrors = {
          'one_time_password': [e.message],
        };
      } else {
        _setError(message: e.message);
      }
      return false;
    } on UnauthorizedException catch (e) {
      _setError(message: e.message);
      return false;
    } on NetworkException catch (e) {
      _onNetworkError(e, baseUrl: baseUrl);
      return false;
    } on ApiException catch (e) {
      final wrong = _wrongServerAnswer(e, baseUrl, _loginRoute);
      if (wrong != null && offersServerChoice) {
        // The fix is the address, so go back to where it is typed: a toast
        // would vanish, drop the suggestion and its button, and leave the
        // field off screen. Rare — the precheck usually says it first — but
        // the precheck fails open. Continue asks again for the new address.
        // As [backToEmail] does, less the password: the fix is usually the
        // scheme, and the password stays right for the same server. A code
        // would be stale by the next login, and the passkey readiness
        // belongs to the address that failed.
        _step = LoginStep.email;
        oneTimePassword = '';
        _invalidatePrecheck();
        _forgetPasskeyReadiness();
        _showWrongServer(wrong);
      } else if (wrong != null) {
        _setError(key: wrong.key, params: wrong.params);
      } else {
        _setError(message: e.message);
      }
      return false;
    } on Object catch (e) {
      // Login is the one screen a user cannot route around, and it was the one
      // screen with no catch-all: anything that isn't an `ApiException` subtype
      // escaped, `finally` cleared the busy flag, and the view (which has no
      // try/catch either) turned it into an unhandled zone error. In release
      // the button simply un-spun and said nothing, forever. Real throwers:
      // `GoogleOAuth.signIn` is a platform channel (`PlatformException` code 10
      // DEVELOPER_ERROR on a SHA-1 / client-id mismatch, or
      // `MissingPluginException`), `_persistAndActivate` writes to the keychain
      // and to Drift, and an unexpected response shape gives a `TypeError`.
      // Every other mutation in the app gets this net from
      // `runMutationWithNotify`.
      _setError(message: formatNotifyError(e));
      return false;
    } finally {
      _busyAction = null;
      _notify();
    }
  }

  /// The server changed: hide the button, and drop any answer still in
  /// flight for the old one (it would otherwise land and show it again).
  void _forgetPasskeyReadiness() {
    _passkeyReady = false;
    _passkeyReadyFor = '';
  }

  /// Asks [passkeyReadiness] about [baseUrl] and shows or hides the passkey
  /// button with the answer. Never throws; a late answer for a server the
  /// form has moved away from is dropped.
  void _checkPasskeyReadiness(String baseUrl) {
    final readiness = passkeyReadiness;
    if (readiness == null) return;
    final key = '$isHosted|$baseUrl';
    _passkeyReadyFor = key;
    readiness
        .isReady(apiBaseUrl: baseUrl, isHosted: isHosted)
        .then((ready) {
          if (_disposed || _passkeyReadyFor != key || ready == _passkeyReady) {
            return;
          }
          _passkeyReady = ready;
          _notify();
        })
        .catchError((Object _) {});
  }

  /// Sign in with a passkey instead of the password (docs/passkeys.md).
  ///
  /// The server skips TOTP for a passkey, so a required code field does not
  /// hold this back, and no password is sent — with one the server treats the
  /// request as a password login. Returns false without an error when the
  /// user dismissed the OS sheet.
  ///
  /// A rejected assertion counts toward the server's per-email lockout, so
  /// nothing here retries, and the ceremony never starts against options this
  /// device cannot use ([PasskeyReadiness.allowsCeremony]).
  Future<bool> submitPasskey() async {
    if (busy || !passkeyEnabled) return false;
    _clearErrors();
    final baseUrl = _checkedBaseUrl();
    if (baseUrl == null) {
      _notify();
      return false;
    }
    final readiness = passkeyReadiness!;
    final secretHeader = (isHosted || secret.isEmpty) ? null : secret;
    _busyAction = LoginAction.passkey;
    _notify();
    PasskeyLoginOptions? options;
    try {
      options = await auth.passkeyLoginOptions(
        baseUrl: baseUrl,
        isHosted: isHosted,
        email: email,
        secret: secretHeader,
      );
      if (_disposed) return false;
      if (!await readiness.allowsCeremony(
        apiBaseUrl: baseUrl,
        isHosted: isHosted,
        options: options,
      )) {
        _setError(key: 'passkey_unavailable');
        // It would refuse again: hide the button rather than offer it.
        _passkeyReady = false;
        return false;
      }
      final credential = await passkeyAuthenticator.authenticate(
        options.publicKey,
      );
      if (_disposed) return false;
      await auth.loginWithPasskey(
        baseUrl: baseUrl,
        isHosted: isHosted,
        email: email,
        challengeToken: options.challengeToken,
        credential: credential,
        secret: secretHeader,
      );
      return true;
    } on PasskeyException catch (e) {
      switch (e.failure) {
        case PasskeyFailure.cancelled:
          break;
        case PasskeyFailure.notAssociated:
          readiness.noteNotAssociated(apiBaseUrl: baseUrl);
          _passkeyReady = false;
          _setError(key: 'passkey_unavailable');
        case PasskeyFailure.noCredentials:
        case PasskeyFailure.unsupported:
        case PasskeyFailure.alreadyRegistered:
          _setError(key: 'passkey_unavailable');
        case PasskeyFailure.failed:
          // The platform's text is for the log: on Windows it is an HRESULT.
          _passkeyLog.warning('Passkey sign-in failed: ${e.message}');
          _setError(key: 'an_error_occurred_try_again');
      }
      return false;
    } on NetworkException catch (e) {
      // Before `ApiException`, which it extends.
      _onNetworkError(e, baseUrl: baseUrl);
      return false;
    } on ServerException catch (e) {
      if (options == null && e.statusCode == 400) {
        // The email has no passkeys — or no account; the server answers both
        // alike. The password is the way in.
        _setError(key: 'no_passkeys_registered');
      } else if (options == null &&
          (e.statusCode == 404 || e.statusCode == 405)) {
        // A server from before passkeys. Only Windows and web can get here
        // (nothing proves server support there before the options), and the
        // button goes for the rest of the session: it cannot start working.
        _setError(key: 'passkeys_not_supported_by_server');
        _passkeyReady = false;
      } else {
        _setError(message: e.message);
      }
      return false;
    } on ApiException catch (e) {
      _setError(message: e.message);
      return false;
    } on Object catch (e) {
      // Same catch-all as [submit]: never end on a silent spinner.
      _setError(message: formatNotifyError(e));
      return false;
    } finally {
      _busyAction = null;
      _notify();
    }
  }

  /// Sign in with Apple. Returns false on cancellation without setting an
  /// error message (the user just dismissed the sheet, nothing to surface).
  Future<bool> submitApple() => _submitSocial(
    LoginAction.apple,
    (baseUrl) =>
        signInWithApple(auth: auth, baseUrl: baseUrl, isHosted: isHosted),
  );

  /// Sign in with Google. Returns false on cancellation without setting an
  /// error (the user dismissed the chooser — nothing to surface), mirroring
  /// [submitApple]. Rides the access-token path: [GoogleOAuth.signIn] yields
  /// an access token (no id_token) which the server exchanges via
  /// `harvestUser` — see `google_oauth.dart` for why.
  Future<bool> submitGoogle() => _submitSocial(
    LoginAction.google,
    (baseUrl) =>
        signInWithGoogle(auth: auth, baseUrl: baseUrl, isHosted: isHosted),
  );

  /// Sign in with Microsoft (web only). Same contract as [submitGoogle].
  Future<bool> submitMicrosoft() => _submitSocial(
    LoginAction.microsoft,
    (baseUrl) =>
        signInWithMicrosoft(auth: auth, baseUrl: baseUrl, isHosted: isHosted),
  );

  /// Busy / error bookkeeping around one social sign-in. `false` without an
  /// error means the user dismissed the provider's sheet.
  Future<bool> _submitSocial(
    LoginAction action,
    Future<bool> Function(String baseUrl) signIn,
  ) async {
    if (busy) return false;
    _clearErrors();
    final baseUrl = _checkedBaseUrl();
    if (baseUrl == null) {
      _notify();
      return false;
    }
    _busyAction = action;
    _notify();
    try {
      return await signIn(baseUrl);
    } on SocialSignInFailure catch (f) {
      _setError(key: f.key, params: f.params, message: f.message);
      _errorDetailKey = f.detailKey;
      return false;
    } finally {
      _busyAction = null;
      _notify();
    }
  }

  /// "Forgot your password?" — emails a reset link to the address on step 2.
  Future<bool> recover() async {
    if (busy) return false;
    _clearErrors();
    if (email.isEmpty) {
      _setError(key: 'enter_email_first');
      _notify();
      return false;
    }
    final baseUrl = _checkedBaseUrl();
    if (baseUrl == null) {
      _notify();
      return false;
    }
    _busyAction = LoginAction.recover;
    _notify();
    try {
      await auth.recoverPassword(
        baseUrl: baseUrl,
        isHosted: isHosted,
        email: email,
        secret: (isHosted || secret.isEmpty) ? null : secret,
      );
      return true;
    } on NetworkException catch (e) {
      _onNetworkError(e, baseUrl: baseUrl);
      return false;
    } on ApiException catch (e) {
      _setError(message: e.message);
      return false;
    } on Object catch (e) {
      // Same catch-all as [submit]: never end on a silent spinner.
      _setError(message: formatNotifyError(e));
      return false;
    } finally {
      _busyAction = null;
      _notify();
    }
  }

  // ── Lost-authenticator reset (hosted) ──────────────────────────────
  // React's `Disable2faModal`: text a code to the phone on file, then verify
  // it, which turns 2FA off. The dialogs own their busy state; these only
  // make the calls and translate failures.

  /// Text a reset code to the phone on file for [targetEmail].
  Future<TwoFactorResetResult> sendTwoFactorResetCode(String targetEmail) =>
      _twoFactorReset(
        (baseUrl) => auth.sendTwoFactorResetCode(
          baseUrl: baseUrl,
          isHosted: isHosted,
          email: targetEmail,
        ),
      );

  /// Verify [code] for [targetEmail], disabling 2FA on that account. When it
  /// is the account on this form, the OTP field goes away with it — but only
  /// then: resetting some other address must not hide this one's field.
  ///
  /// When the call couldn't be completed (offline, timed out) the server may
  /// or may not have disabled 2FA already, so the cached "this account has
  /// TOTP" answer is dropped to *unknown*: the code field turns optional and
  /// [submit] stops requiring it, rather than blocking a login that may no
  /// longer need a code.
  Future<TwoFactorResetResult> confirmTwoFactorReset(
    String targetEmail,
    String code,
  ) async {
    final result = await _twoFactorReset(
      (baseUrl) => auth.confirmTwoFactorReset(
        baseUrl: baseUrl,
        isHosted: isHosted,
        email: targetEmail,
        code: code,
      ),
    );
    // The server looks the address up case-insensitively.
    final sameAccount = targetEmail.trim().toLowerCase() == email.toLowerCase();
    if (!sameAccount || _precheck == null) return result;
    if (result.ok) {
      // The code field goes away; drop what it held so `submit()` (which
      // sends any non-empty code) matches the screen.
      _precheck = _precheck!.withoutOtp();
      oneTimePassword = '';
    } else if (result.unreachable) {
      // The field stays, now optional, still showing what was typed — so
      // keep sending it. A code is ignored by an account with 2FA off.
      _invalidatePrecheck();
    } else {
      return result;
    }
    _otpErrorKey = null;
    _fieldErrors = Map.of(_fieldErrors)..remove('one_time_password');
    _notify();
    return result;
  }

  Future<TwoFactorResetResult> _twoFactorReset(
    Future<void> Function(String baseUrl) call,
  ) async {
    TwoFactorResetResult failure({
      String? key,
      Map<String, String> params = const {},
      String? message,
      Map<String, List<String>> fieldErrors = const {},
      bool unreachable = false,
    }) => (
      ok: false,
      errorKey: key,
      errorParams: params,
      errorMessage: message,
      fieldErrors: fieldErrors,
      unreachable: unreachable,
    );

    final resolved = _resolveBaseUrl();
    final baseUrl = resolved.url;
    if (baseUrl == null) return failure(key: resolved.errorKey);
    try {
      await call(baseUrl);
      return (
        ok: true,
        errorKey: null,
        errorParams: const <String, String>{},
        errorMessage: null,
        fieldErrors: const <String, List<String>>{},
        unreachable: false,
      );
    } on UntrustedCertificateException catch (e) {
      // Hosted-only flow, and a refused handshake provably sent nothing — so
      // the cached TOTP answer still stands (not `unreachable`).
      return failure(
        key: 'untrusted_certificate_hosted',
        params: {'host': e.host},
      );
    } on NetworkException catch (e) {
      return failure(
        key: 'network_error_with_message',
        params: {'message': e.message},
        unreachable: true,
      );
    } on ValidationException catch (e) {
      // 422 (an unknown address) — the reason is in `errors.email`; the
      // top-level message is Laravel's generic one.
      return failure(message: e.message, fieldErrors: e.fieldErrors);
    } on ApiException catch (e) {
      // 400 (no phone on file, code not approved), 429 (daily-verify
      // throttle), 5xx (Twilio throwing on an expired code).
      return failure(message: e.message);
    } on Object catch (e) {
      return failure(message: formatNotifyError(e));
    }
  }
}

/// Normalizes and validates a user-entered self-hosted base URL.
///
/// Returns a record: `url` is the resolved base URL on success (scheme
/// preserved / normalized), or `null` with an `errorKey` localization key on
/// failure. Extracted from [LoginViewModel] as a pure function so the release
/// policy is unit-testable — `kDebugMode` is always true under `flutter test`,
/// so [allowInsecureHttpAnywhere] stands in for it.
///
/// Policy:
///  * a bare host (no scheme) is assumed `https://`;
///  * a page copied from the browser is cut back to the server's base
///    ([serverBaseFromPageUrl]): `/login`, `/#/login`, `/client/…`, a
///    trailing `/api/v1` (the API address the legacy app showed), a query;
///  * `https://` is always allowed;
///  * `http://` is allowed to any host, as the legacy app allowed: a
///    self-hosted server without TLS is the admin's choice to make
///    ([allowInsecureHttpAnywhere] is kept for the callers but no longer
///    narrows anything);
///  * everything else is rejected.
({String? url, String? errorKey}) resolveSelfHostedBaseUrl(
  String input, {
  required bool allowInsecureHttpAnywhere,
}) {
  var raw = input.trim();
  // Let users type a bare host like `demo.invoiceninja.com`: prepend https://
  // when no scheme is present. A schemeless string parses with an empty host
  // and would otherwise be rejected below. Explicit schemes are left as typed.
  if (raw.isNotEmpty) {
    final lower = raw.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      raw = 'https://$raw';
    }
  }
  final parsed = raw.isEmpty ? null : Uri.tryParse(raw);
  if (parsed == null || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
    return (url: null, errorKey: 'invalid_url');
  }
  final uri = serverBaseFromPageUrl(parsed);
  // Untouched input is returned as typed; only a URL something was cut from
  // is rebuilt.
  if (uri != parsed) raw = uri.toString();
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'https') return (url: raw, errorKey: null);
  if (scheme == 'http') return (url: raw, errorKey: null);
  return (url: null, errorKey: 'invalid_url');
}

/// The server's base URL inside [url], an address copied from a browser.
///
/// Users paste what their address bar shows: the sign-in page
/// (`https://host/login`, `https://host/#/login`), the client portal
/// (`https://host/client/login`), the API address the legacy app showed
/// (`https://host/api/v1`), or a page of the React app. Every route is
/// appended to the base (`apiUri`), so a kept page asked for
/// `https://host/login/api/v1/login`; the server's web fallback is GET-only,
/// so it answered "Method not supported for this route", which read as a
/// redirect.
///
/// Dropped: the query and fragment (no API root has either; hash routing
/// keeps the page in the fragment), everything from an `api/v1`, `client` or
/// `vendor` segment on (the API and the two portals), `password/reset…`, and
/// trailing page names in [_serverPageSegments]. A sub-path install
/// (`https://host/ninja/login` → `https://host/ninja`) keeps its path. A page
/// of the React app (`/clients/…`, `/invoices`) is not guessed at here, since
/// an install may legitimately live under `/invoices`: the login screen finds
/// those by asking the paths above it ([serverBaseCandidates]).
///
/// Returns [url] itself when nothing is dropped.
Uri serverBaseFromPageUrl(Uri url) {
  final segments = [...url.pathSegments];
  var changed = url.hasQuery || url.hasFragment;
  void cutAt(int i) {
    if (i < 0 || i >= segments.length) return;
    segments.removeRange(i, segments.length);
    changed = true;
  }

  String at(int i) => segments[i].toLowerCase();
  for (var i = 0; i < segments.length; i++) {
    final s = at(i);
    if ((s == 'api' && i + 1 < segments.length && at(i + 1) == 'v1') ||
        s == 'client' ||
        s == 'vendor' ||
        (s == 'password' && i + 1 < segments.length && at(i + 1) == 'reset')) {
      cutAt(i);
      break;
    }
  }
  while (segments.isNotEmpty &&
      (segments.last.isEmpty ||
          _serverPageSegments.contains(segments.last.toLowerCase()))) {
    segments.removeLast();
    changed = true;
  }
  if (!changed) return url;
  return Uri(
    scheme: url.scheme,
    host: url.host,
    port: url.hasPort ? url.port : null,
    pathSegments: segments.isEmpty ? null : segments,
  );
}

/// The last path segments a browser shows on an Invoice Ninja page that are
/// never part of an install's own path: the server's web routes (`setup`,
/// `update`), its entry points, and the sign-in pages of the React app.
const Set<String> _serverPageSegments = {
  'login',
  'logout',
  'register',
  'signup',
  'setup',
  'update',
  'dashboard',
  'index.php',
  'index.html',
};

/// Base URLs above [baseUrl]'s path, nearest first, ending at the bare
/// origin: `https://host/a/b` gives `https://host/a`, then `https://host`.
/// Empty when [baseUrl] has no path. At most [limit] of them, the ones
/// nearest the origin kept, so a long pasted page path can't fan out.
List<String> serverBaseCandidates(String baseUrl, {int limit = 4}) {
  final uri = Uri.tryParse(baseUrl);
  if (uri == null || uri.host.isEmpty) return const [];
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final out = <String>[];
  for (var n = segments.length - 1; n >= 0; n--) {
    out.add(
      Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        pathSegments: n == 0 ? null : segments.sublist(0, n),
      ).toString(),
    );
  }
  return out.length <= limit ? out : out.sublist(out.length - limit);
}

/// A wrong-server answer, as said under the URL field: the message key and
/// its params, the address to offer instead (with a button), and the raw
/// answer to offer as Copy details.
typedef _WrongServer = ({
  String key,
  Map<String, String> params,
  String? suggestion,
  String? detail,
});

/// Base URLs on [baseUrl]'s own host that a sign-in redirect to [location]
/// points at, asked before saying the sign-in was redirected — all under the
/// redirect's scheme and port, since that is where the server sends
/// everything: the typed path (an `http://` → `https://` rule that drops
/// the path, `return 301 https://$host;`), the redirect's own path (a server
/// moved into a folder), then the paths above the typed one (a pasted page
/// of the web app, [serverBaseCandidates]).
///
/// Empty for a redirect to another host (a login gate, or a name the user
/// did not type) and for one from `https://` down to `http://`: the probe
/// carries the email, and an answer would be offered as the server, so the
/// password would follow in cleartext. Never [baseUrl] itself, and no
/// address twice.
List<String> redirectBaseCandidates(
  String baseUrl,
  Uri? request,
  String? location,
) {
  final typed = Uri.tryParse(baseUrl);
  final target = _redirectTarget(request, location);
  if (typed == null || target == null) return const [];
  if (target.host.toLowerCase() != typed.host.toLowerCase()) return const [];
  if (typed.scheme.toLowerCase() == 'https' &&
      target.scheme.toLowerCase() != 'https') {
    return const [];
  }
  String base(String path) {
    var p = path;
    while (p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return Uri(
      scheme: target.scheme,
      host: target.host,
      port: target.hasPort ? target.port : null,
      path: p,
    ).toString();
  }

  final out = <String>{};
  for (final candidate in [
    base(typed.path),
    base(target.path),
    for (final above in serverBaseCandidates(baseUrl))
      base(Uri.parse(above).path),
  ]) {
    if (candidate != baseUrl) out.add(candidate);
  }
  return out.toList();
}

/// The message under the URL field for a sign-in redirected somewhere that
/// is not the same route under another address, by where it went:
///
///  * nowhere readable (no `Location`) → `server_url_redirected`;
///  * back to the same URL (a login gate setting a cookie a browser would
///    send next time) → `server_url_redirected_self`;
///  * another host — a login gate in front of the server, or a `www.` name —
///    → `server_url_redirected_host` with `:host`;
///  * this host under another path, scheme or port (`/`, `/login`) →
///    `server_url_redirected_path` with `:url`.
///
/// Never names the query or the fragment: a gate's return URL and state ride
/// there.
({String key, Map<String, String> params}) explainSignInRedirect(
  Uri request,
  String? location,
) {
  final target = _redirectTarget(request, location);
  if (target == null) return (key: 'server_url_redirected', params: const {});
  if (target.host.toLowerCase() != request.host.toLowerCase()) {
    return (
      key: 'server_url_redirected_host',
      params: {'host': _authority(target)},
    );
  }
  final sameScheme =
      target.scheme.toLowerCase() == request.scheme.toLowerCase();
  if (sameScheme &&
      target.port == request.port &&
      target.path == request.path) {
    return (key: 'server_url_redirected_self', params: const {});
  }
  final path = _shortenMiddle(_redactedPath(target.path), 40);
  return (
    key: 'server_url_redirected_path',
    params: {
      'url':
          '${sameScheme ? '' : '${target.scheme}://'}'
          '${_authority(target)}$path',
    },
  );
}

/// One untranslated line saying exactly what the server answered — for a
/// support post, or the issue tracker of the proxy in front of the server.
/// Query parameter names are kept when they look like names (they name the
/// gate: `rd`, `state`, `client_id`) and every value is replaced, since a
/// gate can put a token there. A part with no `=` has no name — it is the
/// value — so it is replaced whole, and so is a long opaque path segment
/// ([_redactedPath]); a fragment and any user info are dropped.
String signInRedirectDetail(Uri request, int statusCode, String? location) {
  final target = _redirectTarget(request, location);
  final String where;
  if (target != null) {
    final parts = [
      for (final pair in target.query.split('&'))
        if (pair.isNotEmpty)
          switch (pair.indexOf('=')) {
            final at
                when at > 0 && _queryName.hasMatch(pair.substring(0, at)) =>
              '${pair.substring(0, at)}=…',
            _ => '…',
          },
    ];
    final query = parts.isEmpty ? '' : '?${parts.join('&')}';
    final path = _redactedPath(target.path);
    where = 'Location: ${target.scheme}://${_authority(target)}$path$query';
  } else if ((location ?? '').trim().isEmpty) {
    where = 'no Location header';
  } else {
    where = 'Location not a web address';
  }
  final asked = Uri(
    scheme: request.scheme,
    host: request.host,
    port: request.hasPort ? request.port : null,
    path: request.path,
  );
  return 'POST $asked → $statusCode, $where';
}

/// [location] resolved against [request], or null when there is none, it
/// does not parse, or it is not a web address.
Uri? _redirectTarget(Uri? request, String? location) {
  final raw = location?.trim() ?? '';
  if (raw.isEmpty) return null;
  try {
    final target = request == null ? Uri.parse(raw) : request.resolve(raw);
    final scheme = target.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (target.host.isEmpty) return null;
    return target;
  } on FormatException {
    return null;
  }
}

/// Host, and the port when it is not the scheme's default. Never user info.
String _authority(Uri uri) =>
    uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;

/// A query key that reads as a parameter name rather than a bare token.
final _queryName = RegExp(r'^[A-Za-z][A-Za-z0-9_.\-\[\]]{0,31}$');

/// [path] with every segment longer than a word (a token, a session id, a
/// signed state) replaced by `…`; `/` for an empty path.
String _redactedPath(String path) {
  if (path.isEmpty) return '/';
  return path
      .split('/')
      .map((segment) => segment.length > 24 ? '…' : segment)
      .join('/');
}

/// [s] cut in the middle to at most [max] characters, keeping both ends.
String _shortenMiddle(String s, int max) {
  if (s.length <= max) return s;
  final head = (max - 1) ~/ 2;
  return '${s.substring(0, head)}…${s.substring(s.length - (max - 1 - head))}';
}

/// Whether [host] is this machine, which a browser lets an https page reach
/// over `http://` (a "potentially trustworthy" origin, so no mixed content).
bool _isLoopbackHost(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      h.endsWith('.localhost') ||
      h == '::1' ||
      h == '[::1]' ||
      RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(h);
}
