import 'package:flutter/foundation.dart';

import 'package:admin/app/serving_server.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/apple_sign_in.dart';
import 'package:admin/data/services/google_oauth.dart';
import 'package:admin/data/services/web_sign_in.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/ui/core/widgets/notify.dart' show formatNotifyError;
import 'package:admin/ui/features/auth/view_models/social_sign_in.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check.dart';

/// Which of the signup screen's requests is running, so only its own button
/// spins.
enum SignupAction { email, google, microsoft, apple }

/// The shortest password taken. The server's floor is 6; this is the app's
/// own, as in Change Password.
const int kSignupPasswordMinLength = 8;

/// State machine for the in-app signup screen.
///
/// Hosted-only by construction: the base URL is [Env.hostedApiUrl], or the
/// hosted server that served this web page ([served]; a staging or demo page
/// must not create its accounts in production). Self-hosted in-app signup is
/// not a validated path — the login screen offers its signup link only when
/// "Hosted" is selected, like React, and the router blocks it on a self-hosted
/// page. Mirrors [LoginViewModel]'s busy / error /
/// fieldErrors machinery so the screen surfaces server validation inline.
class SignupViewModel extends ChangeNotifier {
  SignupViewModel({
    required this.auth,
    this.passwordCache,
    this.served,
    this.turnstile,
  });

  /// Cloudflare's check, whose token an email signup carries; null where the
  /// device has no way to show it (Linux: email signup goes to the browser)
  /// and in tests that don't need it (docs/signup-turnstile.md).
  final TurnstileController? turnstile;

  final AuthRepository auth;

  /// The server that served this web page, if one did (docs/web-deploy.md).
  /// Its URL replaces [Env.hostedApiUrl], and its referral code (`?rc=`)
  /// goes with the signup.
  final ServingServer? served;

  String get _baseUrl => served?.apiUrl ?? Env.hostedApiUrl;

  /// Primed with the password just chosen, so the setup wizard can save the
  /// user's name: `PUT /users/{id}` is password-protected, and asking for a
  /// password typed seconds earlier would be the first thing a new user is
  /// asked twice (docs/first-run-welcome.md).
  final PasswordCache? passwordCache;

  /// Set in [dispose]: leaving the screen while a sign-up is on the wire
  /// disposes this, and the request's `finally` then notified a dead notifier
  /// (an assertion in debug). Same guard as `LoginViewModel`.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Offer "Sign up with Apple" / "Sign up with Google" — the login screen's
  /// gates, so the two screens show the same providers.
  bool get appleEnabled => AppleSignIn.isSupported;
  bool get googleEnabled => GoogleOAuth.isEnabled;
  bool get microsoftEnabled => WebSignIn.microsoftEnabled;

  String email = '';
  String password = '';

  /// The request running now, or null.
  SignupAction? _action;
  SignupAction? get busyAction => _action;
  bool get busy => _action != null;

  /// What's wrong with a field before anything is sent, as localization keys.
  /// Shown under it, like [fieldErrors], and never toasted.
  String? _emailErrorKey;
  String? get emailErrorKey => _emailErrorKey;
  String? _passwordErrorKey;
  String? get passwordErrorKey => _passwordErrorKey;

  bool get hasFieldError =>
      _emailErrorKey != null ||
      _passwordErrorKey != null ||
      _fieldErrors.containsKey('email') ||
      _fieldErrors.containsKey('password');

  String? _errorKey;
  String? get errorKey => _errorKey;
  Map<String, String> _errorParams = const {};
  Map<String, String> get errorParams => _errorParams;
  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  /// A second line for the toast, as a localization key.
  String? _errorDetailKey;
  String? get errorDetailKey => _errorDetailKey;

  void _setError({String? key, Map<String, String>? params, String? message}) {
    _errorKey = key;
    _errorParams = params ?? const {};
    _errorMessage = message;
  }

  void _clearError() {
    _errorKey = null;
    _errorParams = const {};
    _errorMessage = null;
    _errorDetailKey = null;
    _emailErrorKey = null;
    _passwordErrorKey = null;
  }

  Map<String, List<String>> _fieldErrors = const {};
  Map<String, List<String>> get fieldErrors => _fieldErrors;

  void setEmail(String value) {
    email = value.trim();
    if (_emailErrorKey == null && !_fieldErrors.containsKey('email')) return;
    _emailErrorKey = null;
    _fieldErrors = Map.of(_fieldErrors)..remove('email');
    notifyListeners();
  }

  void setPassword(String value) {
    password = value;
    if (_passwordErrorKey == null && !_fieldErrors.containsKey('password')) {
      return;
    }
    _passwordErrorKey = null;
    _fieldErrors = Map.of(_fieldErrors)..remove('password');
    notifyListeners();
  }

  /// Create the account. Local validation gates the network call (so we
  /// never POST an obviously-bad signup); server-side validation comes back
  /// as 422 [ValidationException] → [fieldErrors] surfaced inline, exactly
  /// like the login form.
  Future<bool> submit() async {
    if (busy) return false;
    _clearError();
    _fieldErrors = const {};
    if (!_looksLikeEmail(email)) _emailErrorKey = 'email_is_invalid';
    if (password.length < kSignupPasswordMinLength) {
      _passwordErrorKey = password.isEmpty
          ? 'please_enter_a_value'
          : 'password_is_too_short';
    }
    if (hasFieldError) {
      notifyListeners();
      return false;
    }
    _action = SignupAction.email;
    notifyListeners();
    String? token;
    try {
      // The server is the gate: a check that could not run sends no token
      // and leaves the decision to it, so a Cloudflare setting or outage never
      // stops signups here (docs/signup-turnstile.md).
      token = await turnstile?.waitForToken();
      await auth.signup(
        baseUrl: _baseUrl,
        isHosted: true,
        email: email,
        password: password,
        referralCode: served?.referralCode ?? '',
        turnstileToken: token,
      );
      passwordCache?.set(password);
      return true;
    } on ValidationException catch (e) {
      _fieldErrors = e.fieldErrors;
      _setError(message: e.message);
      return false;
    } on UnauthorizedException catch (e) {
      _setError(message: e.message);
      return false;
    } on UntrustedCertificateException catch (e) {
      // Signup is hosted-only: an intercepting network or a wrong clock,
      // never a certificate to trust.
      _setError(key: 'untrusted_certificate_hosted', params: {'host': e.host});
      _errorDetailKey = 'untrusted_certificate_hosted_detail';
      return false;
    } on NetworkException catch (e) {
      _setError(
        key: 'network_error_with_message',
        params: {'message': e.message},
      );
      return false;
    } on ApiException catch (e) {
      _setError(message: e.message);
      return false;
    } on Object catch (e) {
      // See `LoginViewModel.submit` — without this, anything that isn't an
      // `ApiException` subtype leaves the button un-spun and silent.
      _setError(message: formatNotifyError(e));
      return false;
    } finally {
      // A token is good for one signup: a refused one needs another.
      if (!_disposed) turnstile?.reset();
      _action = null;
      notifyListeners();
    }
  }

  static bool _looksLikeEmail(String value) =>
      RegExp(r'^[^\s@]+@[^\s@]+$').hasMatch(value);

  /// Create the account with Apple (`/oauth_login?create=true`). `false` with
  /// no error means the Apple sheet was dismissed.
  Future<bool> submitApple() => _submitSocial(
    SignupAction.apple,
    () => signInWithApple(
      auth: auth,
      baseUrl: _baseUrl,
      isHosted: true,
      create: true,
    ),
  );

  /// Create the account with Google. The server creates a Google account only
  /// through this `create=true` path — the login screen's Google button signs
  /// in an existing one.
  Future<bool> submitGoogle() => _submitSocial(
    SignupAction.google,
    () => signInWithGoogle(
      auth: auth,
      baseUrl: _baseUrl,
      isHosted: true,
      create: true,
    ),
  );

  /// Create the account with Microsoft (web only), as [submitGoogle].
  Future<bool> submitMicrosoft() => _submitSocial(
    SignupAction.microsoft,
    () => signInWithMicrosoft(
      auth: auth,
      baseUrl: _baseUrl,
      isHosted: true,
      create: true,
    ),
  );

  Future<bool> _submitSocial(
    SignupAction action,
    Future<bool> Function() signUp,
  ) async {
    if (busy) return false;
    _clearError();
    _fieldErrors = const {};
    _action = action;
    notifyListeners();
    try {
      return await signUp();
    } on SocialSignInFailure catch (f) {
      _setError(key: f.key, params: f.params, message: f.message);
      _errorDetailKey = f.detailKey;
      return false;
    } finally {
      _action = null;
      notifyListeners();
    }
  }
}
