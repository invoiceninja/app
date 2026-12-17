import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/shell/widgets/verify_phone_footer.dart';

import '../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueNotifier<AuthSession?> _session;
  int resends = 0;

  @override
  ValueListenable<AuthSession?> get session => _session;

  @override
  Future<void> resendEmailConfirmation() async => resends++;

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.auth);

  @override
  final AuthRepository auth;

  @override
  final ToastController toasts = ToastController();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

AuthSession _session({bool? emailVerified, bool? smsVerified}) => AuthSession(
  baseUrl: 'https://invoicing.co',
  isHosted: true,
  accountId: 'acct',
  userId: 'user_x',
  companies: const [],
  currentCompanyId: '',
  userEmailVerified: emailVerified,
  accountSmsVerified: smsVerified,
);

/// The sidebar's notice for an account that can't send email yet, one step at
/// a time as React's banners: confirm the email (`VerifyEmail`), then verify
/// the phone (`VerifyPhone`, which React shows only once
/// `email_verified_at` is set — the server refuses to text a code before).
void main() {
  Future<(_FakeServices, ValueNotifier<AuthSession?>)> pump(
    WidgetTester tester,
    AuthSession session, {
    TextDirection direction = TextDirection.ltr,
  }) async {
    final notifier = ValueNotifier<AuthSession?>(session);
    final services = _FakeServices(_FakeAuth(notifier));
    addTearDown(services.toasts.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          builder: (context, child) =>
              Directionality(textDirection: direction, child: child!),
          home: const Scaffold(body: VerifyPhoneFooter()),
        ),
      ),
    );
    return (services, notifier);
  }

  testWidgets('an unconfirmed email is asked for first, never the phone', (
    tester,
  ) async {
    final (services, session) = await pump(
      tester,
      _session(emailVerified: false, smsVerified: false),
    );
    expect(find.text('Please confirm your email address'), findsOneWidget);
    expect(find.text('Resend Email'), findsOneWidget);
    expect(find.text('Verify Phone Number'), findsNothing);

    await tester.tap(find.text('Resend Email'));
    await tester.pumpAndSettle();
    expect((services.auth as _FakeAuth).resends, 1);
    expect(
      services.toasts.toasts.single.message,
      'The confirmation email was resent',
    );
    services.toasts.clearAll();

    // The user clicked the link; the next /refresh says so.
    session.value = _session(emailVerified: true, smsVerified: false);
    await tester.pump();
    expect(find.text('Please confirm your email address'), findsNothing);
    expect(
      find.text('Please verify your phone number to send emails'),
      findsOneWidget,
    );

    await tester.tap(find.text('Verify Phone Number'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('verify-phone-number')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    session.value = _session(emailVerified: true, smsVerified: true);
    await tester.pump();
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('the action is a button to a screen reader, and lays out from '
      'the start edge in a right-to-left language', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      _session(emailVerified: true, smsVerified: false),
      direction: TextDirection.rtl,
    );
    expect(
      tester.getSemantics(find.text('Verify Phone Number')),
      isSemantics(
        label: 'Verify Phone Number',
        isButton: true,
        hasTapAction: true,
      ),
    );
    final card = tester.getRect(
      find.byKey(const ValueKey('verify-account-footer-phone')),
    );
    final action = tester.getRect(find.text('Verify Phone Number'));
    expect(card.right - action.right, lessThan(card.width / 2));
    handle.dispose();
  });
}
