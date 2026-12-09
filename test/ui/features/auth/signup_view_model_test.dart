import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/login_response_api_model.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/auth_service.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/ui/features/auth/view_models/signup_view_model.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Local validation gates the network call: an obviously-bad signup must
/// never reach the wire. If `signup` is hit, validation let something
/// through that shouldn't have.
class _GuardAuthService implements AuthService {
  /// Recorded rather than `fail()`ed: `SignupViewModel.submit` now has a
  /// catch-all (so an unexpected failure can't leave the button silently
  /// un-spun), which would swallow a `TestFailure` thrown from here and turn
  /// "the service was reached" into an indistinguishable `false`. Counting the
  /// calls asserts the same thing without depending on an exception escaping.
  int calls = 0;
  String? token;

  @override
  Future<LoginResponseApi> signup({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String referralCode = '',
    String? turnstileToken,
  }) async {
    calls++;
    token = turnstileToken;
    throw const NetworkException('offline');
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Stands in for a keychain write, a platform channel, or a cast on an
/// unexpected response shape — none of which are `ApiException`s.
class _ThrowingAuthService implements AuthService {
  @override
  Future<LoginResponseApi> signup({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String referralCode = '',
    String? turnstileToken,
  }) async => throw StateError('keychain unavailable');

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late AuthRepository auth;
  late SignupViewModel vm;
  late _GuardAuthService service;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    service = _GuardAuthService();
    auth = AuthRepository(
      db: db,
      authService: service,
      tokenStorage: InMemoryTokenStorage(),
      passwordCache: PasswordCache(),
    );
    vm = SignupViewModel(auth: auth);
  });
  tearDown(() async {
    await db.close();
  });

  group('SignupViewModel local validation (no network)', () {
    test('a missing or malformed email is said under it', () async {
      vm.setPassword('pw123456');
      for (final email in ['', 'not-an-email']) {
        vm.setEmail(email);
        expect(await vm.submit(), isFalse);
        expect(vm.emailErrorKey, 'email_is_invalid');
        expect(vm.passwordErrorKey, isNull);
        expect(vm.errorKey, isNull, reason: 'never also toasted');
      }
      vm.setEmail('a@b.test');
      expect(vm.hasFieldError, isFalse, reason: 'cleared by typing');
      expect(service.calls, 0);
    });

    test('a missing or short password is said under it', () async {
      vm.setEmail('a@b.test');
      expect(await vm.submit(), isFalse);
      expect(vm.passwordErrorKey, 'please_enter_a_value');
      vm.setPassword('pw12345');
      expect(vm.hasFieldError, isFalse, reason: 'cleared by typing');
      expect(await vm.submit(), isFalse);
      expect(vm.passwordErrorKey, 'password_is_too_short');
      expect(service.calls, 0);
    });

    test('valid input passes local gates and reaches the service', () async {
      vm.setEmail('a@b.test');
      vm.setPassword('pw123456');

      expect(await vm.submit(), isFalse, reason: 'the fake service is offline');
      expect(service.calls, 1, reason: 'no local gate rejected it early');
      expect(vm.errorKey, 'network_error_with_message');
    });

    test(
      'an unexpected (non-ApiException) failure still surfaces a message',
      () async {
        // Regression: the auth VMs caught only `ApiException` subtypes, so a
        // keychain / platform-channel / TypeError failure escaped, `finally`
        // cleared `busy`, and the view — which has no try/catch either — turned
        // it into an unhandled zone error. The user saw the button un-spin and
        // nothing else, forever.
        final throwing = _ThrowingAuthService();
        final vm2 = SignupViewModel(
          auth: AuthRepository(
            db: db,
            authService: throwing,
            tokenStorage: InMemoryTokenStorage(),
            passwordCache: PasswordCache(),
          ),
        );
        vm2.setEmail('a@b.test');
        vm2.setPassword('pw123456');

        expect(await vm2.submit(), isFalse);
        expect(vm2.busy, isFalse);
        expect(
          vm2.errorMessage ?? vm2.errorKey,
          isNotNull,
          reason: 'the user must be told something',
        );
      },
    );
  });

  group('SignupViewModel social sign-up', () {
    test('Apple is offered only on iOS and macOS, like the login screen', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      for (final p in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = p;
        expect(
          vm.appleEnabled,
          p == TargetPlatform.iOS || p == TargetPlatform.macOS,
          reason: '$p',
        );
      }
    });

    test(
      'Google stays hidden in a build with no client ID for the platform',
      () {
        // Tests pass no IN_GOOGLE_* dart-define, which is exactly the shipped
        // state until the IDs are configured.
        expect(vm.googleEnabled, isFalse);
      },
    );
  });

  group('Cloudflare Turnstile (docs/signup-turnstile.md)', () {
    SignupViewModel withCheck(TurnstileController check) =>
        SignupViewModel(auth: auth, turnstile: check)
          ..setEmail('a@b.test')
          ..setPassword('pw123456');

    test('waits for the token, sends it, then asks for a fresh one', () async {
      final check = TurnstileController();
      final vm = withCheck(check);
      final attempt = vm.submit();
      await Future<void>.delayed(Duration.zero);
      expect(service.calls, 0, reason: 'nothing is sent before the token');
      check.handle('token:abc');
      expect(await attempt, isFalse, reason: 'the fake service is offline');
      expect(service.calls, 1);
      expect(service.token, 'abc');
      expect(check.token, isNull, reason: 'a token goes with one signup');
      expect(check.state, TurnstileState.checking);
    });

    test('a check that could not run leaves it to the server', () async {
      final check = TurnstileController()..handle('error:110200');
      final vm = withCheck(check);
      expect(await vm.submit(), isFalse, reason: 'the fake service is offline');
      expect(service.calls, 1);
      expect(service.token, isNull);
      expect(check.state, TurnstileState.checking, reason: 'tries again');
    });

    test('while Cloudflare asks, it waits past the timeout', () async {
      final check = TurnstileController()..handle('interactive');
      final wait = check.waitForToken(
        timeout: const Duration(milliseconds: 10),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      check.handle('token:late');
      expect(await wait, 'late');
    });

    test('no token in time is null', () async {
      final check = TurnstileController();
      expect(
        await check.waitForToken(timeout: const Duration(milliseconds: 10)),
        isNull,
      );
    });
  });
}
