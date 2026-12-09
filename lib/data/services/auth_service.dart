import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:admin/data/services/api_uri.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/models/api/login_response_api_model.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/tls/certificate_trust_seam.dart';
import 'package:admin/data/services/tls/certificate_trust_store.dart';
import 'package:admin/domain/signup_attribution.dart';

/// Auth endpoints don't fit through [ApiClient] because they're called before
/// we have a token. This service speaks to `/api/v1/login` and
/// `/api/v1/reset_password` directly, with the standard non-token headers.
///
/// Mirrors `admin-portal/lib/redux/auth/auth_middleware.dart:102-120` for the
/// login response envelope and the headers we send.
class AuthService {
  AuthService({
    http.Client? httpClient,
    CertificateTrustStore? certificateTrust,
    SignupAttribution attribution = SignupAttribution.none,
    Future<String> Function()? installChannel,
  }) : _http = httpClient ?? http.Client(),
       _trust = certificateTrust,
       _attribution = attribution,
       _installChannel = installChannel;

  final http.Client _http;

  /// The web page's referral code and campaign tags, read once at boot
  /// (`main.dart`); [SignupAttribution.none] on native. Sent with a sign-up
  /// only (docs/signup-attribution.md).
  final SignupAttribution _attribution;

  /// This copy's install channel (`resolveInstallChannel`), sent with a
  /// hosted sign-up as `signup_channel`. Null in tests that don't need it.
  final Future<String> Function()? _installChannel;

  /// The `signup_channel` for a hosted sign-up, or null. Awaited only inside a
  /// sign-up request, after any sign-in window has already opened — never
  /// move it ahead of one: a browser blocks a popup that isn't opened from the
  /// tap itself. A failed lookup sends no channel; it never fails a sign-up.
  Future<String?> _signupChannel({required bool isHosted}) async {
    final lookup = _installChannel;
    if (!isHosted || lookup == null) return null;
    try {
      final channel = await lookup();
      return channel.isEmpty ? null : channel;
    } catch (_) {
      return null;
    }
  }

  /// Names a refused server certificate when a handshake fails — see
  /// `untrustedCertificateFrom`. Null in tests that don't need it.
  final CertificateTrustStore? _trust;

  /// One transport seam for every auth POST. A connection failure (no
  /// network, DNS lookup on a typo'd self-hosted URL, refused socket) throws
  /// `http.ClientException` — and a stalled request `TimeoutException` —
  /// neither of which is an [ApiException], so without this mapping they
  /// escape every `on …Exception` catch in the login / signup / recover
  /// ViewModels and the user gets a spinner that just stops with no error
  /// at all. Mirrors `ApiClient`'s identical mapping for post-login calls.
  ///
  /// [timeout] bounds the request. It is applied *inside* the `try` so a stall
  /// surfaces as the same [NetworkException]; chaining `.timeout()` at a call
  /// site would let a raw [TimeoutException] escape. Production hands this
  /// service a plain `http.Client()` with no connect timeout of its own, so an
  /// unanswered self-hosted URL would otherwise spin for the OS timeout
  /// (~75 s on Apple platforms).
  Future<http.Response> _post(
    Uri url, {
    required Map<String, String> headers,
    Object? body,
    Duration? timeout,
  }) async {
    final ticket = _trust?.rejectionSerial ?? 0;
    final http.Response response;
    try {
      // `_http.post`, but never following a redirect: a password must not
      // travel on to an address the user did not type, and `dart:io` follows
      // a POST only through a 303, as a GET the server then refuses ("Method
      // not supported for this route"). A browser follows one regardless.
      final request = http.Request('POST', url)
        ..followRedirects = false
        ..headers.addAll(headers);
      if (body is String) {
        request.body = body;
      } else if (body is Map) {
        request.bodyFields = body.cast<String, String>();
      } else if (body != null) {
        throw ArgumentError('Invalid request body "$body".');
      }
      final pending = _http.send(request).then(http.Response.fromStream);
      response = await (timeout == null ? pending : pending.timeout(timeout));
      _trust?.noteReached(url.host, url.port);
    } on TimeoutException {
      // Not `e.message`: `Future.timeout` always sets it to "Future not
      // completed", which would reach the user verbatim.
      throw NetworkException(
        timeout == null
            ? 'Request timed out'
            : 'Request timed out after ${timeout.inSeconds}s',
      );
    } on http.ClientException catch (e) {
      throw NetworkException(e.message);
    } on RequestNotSentException {
      // Cloudflare's "Verify you are human" (`CloudflareClearanceClient`):
      // the login screen opens the check and signs in again. Or its tunnel
      // page did not load: not sent either.
      rethrow;
    } catch (e) {
      // Everything else `post` can throw is transport too: `IOClient` wraps
      // only `SocketException` / `HttpException`, so a TLS
      // `HandshakeException` (a self-hosted certificate the device doesn't
      // trust) would otherwise escape every `on ApiException` catch. Mirrors
      // `ApiClient`'s catch-all — including naming a refused certificate, so
      // the login screen can explain it instead of toasting the raw
      // `HandshakeException`.
      throw untrustedCertificateFrom(
            e,
            uri: url,
            trust: _trust,
            ticket: ticket,
          ) ??
          NetworkException(e.toString());
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      final location = response.headers['location'];
      throw ServerRedirectException(
        response.statusCode,
        request: url,
        location: location,
        suggestedBaseUrl: baseUrlFromRedirect(url, location),
      );
    }
    return response;
  }

  /// Whether a sign-in POST reached the server as a GET: Invoice Ninja
  /// answers a route it has under another method with a 404 "Method not
  /// supported for this route" (`Handler`, `MethodNotAllowedHttpException`).
  /// Every route this service posts to exists only as a POST, so that answer
  /// means a redirect turned the POST into a GET on the way (a browser
  /// follows a 301 / 302 that way; `dart:io` a 303).
  static bool isPostArrivedAsGet(int statusCode, String? message) =>
      statusCode == 404 &&
      (message ?? '').toLowerCase().contains('method not supported');

  /// The JSON object a successful sign-in answers with. Anything else (a web
  /// page, an empty body) is [UnexpectedResponseException]: the URL is not an
  /// Invoice Ninja server, and the login screen says so rather than showing a
  /// `FormatException`.
  static Map<String, dynamic> _jsonObject(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Below.
    }
    throw UnexpectedResponseException(response.statusCode);
  }

  /// POST `/api/v1/login`. The request body matches the existing app:
  ///   { email, password, one_time_password? }
  ///
  /// Returns the parsed [LoginResponseApi]. Throws an [ApiException] subtype
  /// on non-2xx so the UI can surface the right error path.
  Future<LoginResponseApi> login({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String? oneTimePassword,
    String? secret,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/login'),
      headers: _headers(
        isHosted: isHosted,
        contentTypeJson: true,
        secret: secret,
      ),
      body: jsonEncode({
        'email': email,
        'password': password,
        if (oneTimePassword != null && oneTimePassword.isNotEmpty)
          'one_time_password': oneTimePassword,
      }),
    );
    _raiseIfError(response);
    final json = _jsonObject(response);
    // Every response this service parses is a full snapshot (the server sends
    // each company's whole dataset on a sign-in), so none of them types the
    // browsable entity arrays — see [LoginResponseApi.fromFullSnapshot].
    return LoginResponseApi.fromFullSnapshot(json);
  }

  /// POST `/api/v1/passkeys/login/options` — the WebAuthn request options for
  /// signing [email] in with a passkey (docs/passkeys.md).
  ///
  /// Throws [ServerException] 400 when the email has no passkeys — the server
  /// answers an unknown email the same way — and 404 / 405 on a server that
  /// predates passkeys. The route sits behind `api_secret_check`, so the
  /// self-hosted [secret] travels with it, as it does with [login].
  Future<PasskeyLoginOptions> passkeyLoginOptions({
    required String baseUrl,
    required bool isHosted,
    required String email,
    String? secret,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/passkeys/login/options'),
      headers: _headers(
        isHosted: isHosted,
        contentTypeJson: true,
        secret: secret,
      ),
      body: jsonEncode({'email': email}),
      timeout: interactiveTimeout,
    );
    _raiseIfError(response);
    return PasskeyLoginOptions.parse(response);
  }

  /// POST `/api/v1/login` with a passkey assertion instead of a password:
  /// `{email, passkey_challenge_token, passkey_authentication}`, the last being
  /// the `PublicKeyCredential` flattened as React sends it. The server skips
  /// TOTP for a passkey, and treats any request carrying a password as a
  /// password login — so none is sent.
  ///
  /// A rejected assertion is a 400 `invalid_credentials`, which also counts
  /// toward the server's per-email lockout: callers must never retry it.
  Future<LoginResponseApi> loginWithPasskey({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String challengeToken,
    required Map<String, dynamic> credential,
    String? secret,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/login'),
      headers: _headers(
        isHosted: isHosted,
        contentTypeJson: true,
        secret: secret,
      ),
      body: jsonEncode({
        'email': email,
        'passkey_challenge_token': challengeToken,
        'passkey_authentication': flattenPasskeyCredential(credential),
      }),
    );
    _raiseIfError(response);
    final json = _jsonObject(response);
    return LoginResponseApi.fromFullSnapshot(json);
  }

  /// Bound on the interactive pre-auth calls the login screen waits on with
  /// its controls locked — Continue ([precheck]), "Forgot your password?"
  /// ([recoverPassword]) and the SMS-reset dialogs — so a server that never
  /// answers fails with a [NetworkException] instead of spinning. `login`
  /// itself is deliberately unbounded, as it always was.
  static const Duration interactiveTimeout = Duration(seconds: 15);

  /// POST `/api/v1/login/precheck` — asks the server which credentials this
  /// email actually needs, so the login form's second step shows only the
  /// fields that apply.
  ///
  /// Body `{email}`; response `{methods: ['password'|'totp', …],
  /// secret_required: bool}`. The server pads the response to a constant time
  /// floor and returns a uniform payload for unknown accounts, so this leaks
  /// no account-existence signal.
  ///
  /// **Fails open, except for answers that mean "fix step 1 first":**
  ///  * the server can't be reached (offline, a typo'd self-hosted URL, or no
  ///    answer within [interactiveTimeout]) → throws [NetworkException];
  ///  * the server rejects the address (422) → throws [ValidationException];
  ///  * the request was redirected (an `http://` address on a server that
  ///    sends everything to `https://`, a moved server) → throws
  ///    [ServerRedirectException], or, where the redirect was followed as a
  ///    GET, a [ServerException] that [isPostArrivedAsGet] recognizes. A login
  ///    would be redirected the same way, so this is no unanswered precheck;
  ///  * a self-hosted answer that is neither an answer nor from Invoice Ninja
  ///    (no `X-APP-VERSION` header, below 500) → throws
  ///    [UnexpectedResponseException]: the URL is some other website.
  ///
  /// Every other failure — an older server that 404s / 405s the route, a rate
  /// limit, a 5xx, a malformed body, a body without a `methods` list —
  /// returns null, and the caller falls back to showing every optional field.
  /// Self-hosted servers run any version, so an unanswerable precheck must
  /// never be able to block a login.
  ///
  /// Takes no API secret: the route sits outside `api_secret_check`.
  Future<LoginPrecheck?> precheck({
    required String baseUrl,
    required bool isHosted,
    required String email,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/login/precheck'),
      headers: _headers(isHosted: isHosted, contentTypeJson: true),
      body: jsonEncode({'email': email}),
      timeout: interactiveTimeout,
    );
    if (response.statusCode == 422) _raiseIfError(response);
    // The route exists, but the POST arrived as a GET: something in front
    // of the server redirected it (a browser follows a 301 / 302 as a GET).
    // A login would arrive the same way, so this is not "no answer".
    if (isPostArrivedAsGet(response.statusCode, _messageOf(response))) {
      _raiseIfError(response);
    }
    final answer = _precheckAnswer(response);
    if (answer != null) return answer;
    // No answer, and nothing says Invoice Ninja sent it: every response the
    // server makes, an older server's 404 for this route included, carries
    // `X-APP-VERSION` (its global `Cors` middleware). A company website, a
    // typo'd domain that resolves or a wrong path does not, and would be
    // handed the password next. A 5xx is let through: a server in
    // maintenance mode answers before that middleware runs.
    if (!isHosted &&
        response.statusCode < 500 &&
        !response.headers.containsKey('x-app-version')) {
      throw UnexpectedResponseException(response.statusCode);
    }
    return null;
  }

  static LoginPrecheck? _precheckAnswer(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    try {
      final json = jsonDecode(response.body);
      if (json is! Map<String, dynamic>) return null;
      final methods = json['methods'];
      // No list = no answer. Reading it as "no methods" would hide the OTP
      // field for an account that has TOTP, and the answer is cached per
      // (server, email), so there would be no way back to the field.
      if (methods is! List) return null;
      return LoginPrecheck(
        methods: <String>{
          for (final m in methods)
            if (m is String) m,
        },
        secretRequired: json['secret_required'] == true,
      );
    } catch (_) {
      // A non-JSON body (an HTML error page from a proxy) is "no answer".
      return null;
    }
  }

  /// POST `/api/v1/sms_reset` — texts a 2FA reset code to the phone on file
  /// for [email]. Pre-auth (no token, no `api_secret_check` on the server),
  /// throttled `daily-verify`. Returns the server's message.
  ///
  /// This is the lost-authenticator path offered from the login screen; the
  /// settings screen's phone verification uses the same endpoint through the
  /// authenticated `TwoFactorApi` instead.
  Future<String?> sendTwoFactorResetCode({
    required String baseUrl,
    required bool isHosted,
    required String email,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/sms_reset'),
      headers: _headers(isHosted: isHosted, contentTypeJson: true),
      body: jsonEncode({'email': email}),
      timeout: interactiveTimeout,
    );
    _raiseIfError(response);
    return _messageOf(response);
  }

  /// POST `/api/v1/sms_reset/confirm` — verifies the texted code and, because
  /// no `validate_only` query is sent, **disables 2FA** on the account
  /// (`TwilioController::confirm2faResetCode` nulls `google_2fa_secret`).
  /// Returns the server's message.
  Future<String?> confirmTwoFactorReset({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String code,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/sms_reset/confirm'),
      headers: _headers(isHosted: isHosted, contentTypeJson: true),
      body: jsonEncode({'email': email, 'code': code}),
      timeout: interactiveTimeout,
    );
    _raiseIfError(response);
    return _messageOf(response);
  }

  String? _messageOf(http.Response response) {
    try {
      final json = jsonDecode(response.body);
      if (json is Map<String, dynamic>) return json['message']?.toString();
    } catch (_) {
      /* non-JSON body */
    }
    return null;
  }

  /// POST `/api/v1/refresh` authenticated by an explicit API token rather
  /// than an active session. Used by demo builds to bootstrap a session from
  /// a baked-in token (see `Env.demoApiToken`). The server echoes the
  /// supplied token back in `data[N].token`, so feeding the result through
  /// `AuthRepository._persistAndActivate` persists that token unchanged.
  Future<LoginResponseApi> refreshWithToken({
    required String baseUrl,
    required bool isHosted,
    required String token,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/refresh?first_load=true&include_static=true'),
      headers: {
        ..._headers(isHosted: isHosted, contentTypeJson: true),
        'X-API-Token': token,
      },
    );
    _raiseIfError(response);
    final json = _jsonObject(response);
    return LoginResponseApi.fromFullSnapshot(json);
  }

  /// POST `/api/v1/oauth_login`. Used by third-party OAuth flows (Sign in
  /// with Apple, etc.). The request body mirrors admin-portal's:
  ///   { provider, access_token, email, auth_code, id_token }
  ///
  /// Returns the same [LoginResponseApi] envelope as a regular login, so the
  /// caller can drop it into [AuthRepository] alongside `login()` with no
  /// extra plumbing.
  Future<LoginResponseApi> oauthLogin({
    required String baseUrl,
    required String provider,
    required bool isHosted,
    String? idToken,
    String? authCode,
    String? accessToken,
    String? email,
    String? firstName,
    String? lastName,
    bool create = false,
  }) async {
    // `?create=true` is the sign-up: the server's Google branch creates an
    // account ONLY with it (unknown account otherwise → "User not found"),
    // and the terms consent + token name ride along exactly as `signup()`
    // sends them. Mirrors admin-portal's `AuthRepository.oauthSignUp`.
    //
    // Apple creates an account on a plain sign-in too
    // (`LoginController::loginOrCreateFromSocialite` has no `create` check),
    // so an Apple call always carries the sign-up's attribution: the referral
    // code, the page's campaign tags and the platform. Plain Google and
    // Microsoft sign-ins never create, so they carry none of it.
    final mayCreate = create || provider == 'apple';
    final signupChannel = mayCreate
        ? await _signupChannel(isHosted: isHosted)
        : null;
    final query = {
      if (create) 'create': 'true',
      if (mayCreate) ..._attribution.queryParameters,
    };
    final path = Uri(
      path: '/api/v1/oauth_login',
      // Null, not `{}`: an empty map still writes a bare `?`.
      queryParameters: query.isEmpty ? null : query,
    ).toString();
    final response = await _post(
      apiUri(baseUrl, path),
      headers: _headers(isHosted: isHosted, contentTypeJson: true),
      body: jsonEncode({
        'provider': provider,
        if (accessToken != null) 'access_token': accessToken,
        if (email != null) 'email': email,
        if (authCode != null) 'auth_code': authCode,
        // Send id_token only when populated. The server's Laravel
        // `request()->has('id_token')` returns true for an empty string too,
        // so an absent key is the only way to route the Google flow (which
        // carries access_token, no id_token) through the access-token branch
        // instead of the JWT branch. Mirrors admin-portal's auth_repository.
        if (idToken != null && idToken.isNotEmpty) 'id_token': idToken,
        // Read for Apple only (`LoginController::loginOrCreateFromSocialite`),
        // which hands the name over on the first authorization and never
        // again.
        if (firstName != null && firstName.isNotEmpty) 'first_name': firstName,
        if (lastName != null && lastName.isNotEmpty) 'last_name': lastName,
        if (create) ...{
          'terms_of_service': true,
          'privacy_policy': true,
          'token_name': '${Env.clientPlatform}_client',
        },
        if (mayCreate) 'platform': Env.clientPlatform,
        'signup_channel': ?signupChannel,
      }),
    );
    _raiseIfError(response);
    final json = _jsonObject(response);
    return LoginResponseApi.fromFullSnapshot(json);
  }

  /// POST `/api/v1/signup`. Native account creation. Mirrors admin-portal's
  /// `AuthRepository.signUp`, plus Cloudflare's Turnstile token
  /// ([turnstileToken]) under both names: `cf-turnstile-response`, the one the
  /// server checks, and `cf-turnstile`, the one React sends
  /// (docs/signup-turnstile.md). Returns the same [LoginResponseApi]
  /// envelope as `login()`, so the caller drops it into [AuthRepository]
  /// alongside `login()` with no extra plumbing.
  Future<LoginResponseApi> signup({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String referralCode = '',
    String? turnstileToken,
  }) async {
    final signupChannel = await _signupChannel(isHosted: isHosted);
    // `rc` is always sent, empty or not, as before; the page's campaign tags
    // follow it, as React sends them (`Register.tsx`). The server reads both
    // from the query string.
    final path = Uri(
      path: '/api/v1/signup',
      queryParameters: {'rc': referralCode, ..._attribution.utm},
    ).toString();
    final response = await _post(
      apiUri(baseUrl, path),
      headers: _headers(isHosted: isHosted, contentTypeJson: true),
      body: jsonEncode({
        'email': email,
        'password': password,
        'terms_of_service': true,
        'privacy_policy': true,
        'token_name': '${Env.clientPlatform}_client',
        'platform': Env.clientPlatform,
        'signup_channel': ?signupChannel,
        'cf-turnstile-response': ?turnstileToken,
        'cf-turnstile': ?turnstileToken,
      }),
    );
    _raiseIfError(response);
    final json = _jsonObject(response);
    return LoginResponseApi.fromFullSnapshot(json);
  }

  /// POST `/api/v1/reset_password`. The server mails the user a reset link;
  /// the client only needs to know if the request was accepted.
  Future<void> recoverPassword({
    required String baseUrl,
    required bool isHosted,
    required String email,
    String? secret,
  }) async {
    final response = await _post(
      apiUri(baseUrl, '/api/v1/reset_password'),
      headers: _headers(
        isHosted: isHosted,
        contentTypeJson: true,
        secret: secret,
      ),
      body: jsonEncode({'email': email}),
      // The login screen's "Forgot your password?" link waits on this with
      // every other control disabled — bound it like the other interactive
      // pre-auth calls.
      timeout: interactiveTimeout,
    );
    _raiseIfError(response);
  }

  Map<String, String> _headers({
    required bool isHosted,
    bool contentTypeJson = false,
    String? secret,
  }) {
    // Hosted builds carry the build-time constant; self-hosted carries the
    // user-entered secret from the login form ([secret], empty unless the
    // server has API_SECRET set). The server's `api_secret_check` middleware
    // enforces X-API-SECRET only on the pre-auth routes (/login, /oauth_login,
    // /signup, /reset_password) and only for self-hosted servers with
    // API_SECRET configured — post-login calls authenticate by token instead,
    // so the secret is never persisted.
    final effectiveSecret = isHosted ? Env.hostedApiSecret : (secret ?? '');
    return {
      'Accept': 'application/json',
      if (contentTypeJson) 'Content-Type': 'application/json; charset=UTF-8',
      'X-CLIENT-PLATFORM': Env.clientPlatform,
      'X-CLIENT-VERSION': AppVersion.kClientVersion,
      'X-Requested-With': 'com.invoiceninja.admin',
      if (effectiveSecret.isNotEmpty) 'X-API-SECRET': effectiveSecret,
    };
  }

  void _raiseIfError(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {
      /* non-JSON body */
    }
    final message =
        json?['message']?.toString() ??
        response.reasonPhrase ??
        'HTTP ${response.statusCode}';
    switch (response.statusCode) {
      case 401:
      case 403:
        throw UnauthorizedException(message);
      case 422:
        final raw = json?['errors'];
        final fieldErrors = <String, List<String>>{};
        if (raw is Map<String, dynamic>) {
          for (final entry in raw.entries) {
            final v = entry.value;
            if (v is List) {
              fieldErrors[entry.key] = v.map((e) => e.toString()).toList();
            }
          }
        }
        throw ValidationException(message, fieldErrors);
      default:
        throw ServerException(response.statusCode, message);
    }
  }
}

/// Result of [AuthService.precheck] — what the server says this email needs.
///
/// A null result (never an instance with everything false) means the precheck
/// could not be answered; callers must treat that as "show everything", not
/// as "nothing required". See the fail-open contract on [AuthService.precheck].
class LoginPrecheck {
  const LoginPrecheck({required this.methods, required this.secretRequired});

  /// Auth methods the account supports, e.g. `{'password'}` or
  /// `{'password', 'totp'}`.
  final Set<String> methods;

  /// True when the server is configured with an `API_SECRET`, so the
  /// self-hosted `X-API-SECRET` field is mandatory rather than optional.
  final bool secretRequired;

  /// Whether the account has TOTP two-factor enabled.
  bool get requiresOtp => methods.contains('totp');

  /// The same answer with TOTP removed — after the login screen's SMS reset
  /// has disabled 2FA on the account.
  LoginPrecheck withoutOtp() => LoginPrecheck(
    methods: methods.difference(const {'totp'}),
    secretRequired: secretRequired,
  );
}

/// What `/api/v1/passkeys/login/options` and
/// `/api/v1/settings/passkeys/options` return: the WebAuthn options under
/// `data.publicKey`, the single-use token naming the challenge the server
/// cached for five minutes, and the Android app origins the server accepts.
class PasskeyLoginOptions {
  const PasskeyLoginOptions({
    required this.publicKey,
    required this.challengeToken,
    this.androidOrigins = const [],
    this.relatedOrigins = const [],
  });

  /// Reads a response body `{data: {...}}` — see [PasskeyLoginOptions.fromData].
  factory PasskeyLoginOptions.parse(http.Response response) {
    Object? data;
    try {
      final json = jsonDecode(response.body);
      if (json is Map<String, dynamic>) data = json['data'];
    } catch (_) {
      /* non-JSON body */
    }
    return PasskeyLoginOptions.fromData(data, statusCode: response.statusCode);
  }

  /// Reads `{publicKey: {...}, challenge_token: '...', android_origins: [...],
  /// related_origins: [...]}`.
  /// Anything without the first two is a [ServerException]: a ceremony started
  /// on half an answer could only fail later, inside the OS sheet.
  factory PasskeyLoginOptions.fromData(Object? data, {int statusCode = 200}) {
    final publicKey = data is Map<String, dynamic> ? data['publicKey'] : null;
    final token = data is Map<String, dynamic> ? data['challenge_token'] : null;
    if (publicKey is! Map<String, dynamic> ||
        token is! String ||
        token.isEmpty) {
      throw ServerException(statusCode, 'Malformed passkey options');
    }
    List<String> strings(String key) {
      final list = data is Map<String, dynamic> ? data[key] : null;
      return [
        if (list is List)
          for (final item in list)
            if (item is String) item,
      ];
    }

    return PasskeyLoginOptions(
      publicKey: publicKey,
      challengeToken: token,
      androidOrigins: strings('android_origins'),
      relatedOrigins: strings('related_origins'),
    );
  }

  /// The `PublicKeyCredentialRequestOptions` (or `…CreationOptions`) JSON.
  final Map<String, dynamic> publicKey;

  final String challengeToken;

  /// The `android:apk-key-hash:…` origins the server will verify. Empty on a
  /// server that predates native Android passkeys, where an Android ceremony
  /// must not be started (docs/passkeys.md).
  final List<String> androidOrigins;

  /// The web origins other than the relying party's own whose assertions the
  /// server will verify (WebAuthn Related Origin Requests). Empty on a server
  /// that doesn't accept any, where a ceremony from such a page must not be
  /// started: the browser would sign, and the server reject it.
  final List<String> relatedOrigins;

  /// The relying party these options are for: `rpId` on a sign-in, `rp.id`
  /// on a registration. Empty when the server named none.
  String get relyingPartyId {
    final rpId = publicKey['rpId'];
    if (rpId is String) return rpId;
    final rp = publicKey['rp'];
    if (rp is Map && rp['id'] is String) return rp['id'] as String;
    return '';
  }
}

/// A `PublicKeyCredential` in WebAuthn JSON flattened the way the server's
/// passkey routes read it: `{id, rawId, type, clientDataJSON, …}` with the
/// `response` fields at the top, as React sends it.
Map<String, dynamic> flattenPasskeyCredential(Map<String, dynamic> credential) {
  final response = credential['response'];
  return {
    'id': credential['id'],
    'rawId': credential['rawId'] ?? credential['id'],
    'type': credential['type'] ?? 'public-key',
    if (response is Map) ...response.cast<String, dynamic>(),
  };
}
