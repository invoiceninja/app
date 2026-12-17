import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/ui/features/shell/widgets/verify_phone_dialog.dart';

import '../../../_localization_helper.dart';

/// A new hosted account can't send email until its phone is verified
/// (`account_sms_verified`), and only `POST /verify` + `/verify/confirm` set
/// it. The dialog takes the number, then the texted code.
void main() {
  test('the number goes to the server as + and digits', () {
    expect(verificationPhoneNumber('+1 (555) 234-3334'), '+15552343334');
    expect(verificationPhoneNumber(' +44 20.7946.0958 '), '+442079460958');
  });

  Future<bool?> open(
    WidgetTester tester, {
    required Future<void> Function(String) sendCode,
    required Future<void> Function(String) confirm,
    TextDirection direction = TextDirection.ltr,
  }) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        builder: (context, child) =>
            Directionality(textDirection: direction, child: child!),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showVerifyPhoneDialog(
                  context,
                  sendCode: sendCode,
                  confirm: confirm,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('sends the number, then confirms the code', (tester) async {
    final sent = <String>[];
    final confirmed = <String>[];
    await open(
      tester,
      sendCode: (p) async => sent.add(p),
      confirm: (c) async => confirmed.add(c),
    );
    expect(find.text('Verify Phone Number'), findsWidgets);

    await tester.enterText(
      find.byKey(const ValueKey('verify-phone-number')),
      '+1 555 234 3334',
    );
    await tester.pump();
    await tester.tap(find.text('Send Code'));
    await tester.pumpAndSettle();
    expect(sent, ['+15552343334']);

    await tester.enterText(
      find.byKey(const ValueKey('verify-phone-code')),
      '123456',
    );
    await tester.pump();
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(confirmed, ['123456']);
    expect(find.byKey(const ValueKey('verify-phone-code')), findsNothing);
  });

  testWidgets('a number without its country code is not sent', (tester) async {
    final sent = <String>[];
    await open(
      tester,
      sendCode: (p) async => sent.add(p),
      confirm: (_) async {},
    );
    await tester.enterText(
      find.byKey(const ValueKey('verify-phone-number')),
      '5552343334',
    );
    await tester.pump();
    await tester.tap(find.text('Send Code'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.text('Invalid phone number'), findsOneWidget);
  });

  testWidgets("the server's refusal is shown under the field", (tester) async {
    await open(
      tester,
      sendCode: (_) async => throw const ServerException(
        400,
        'This phone number is not supported',
      ),
      confirm: (_) async {},
    );
    await tester.enterText(
      find.byKey(const ValueKey('verify-phone-number')),
      '+15552343334',
    );
    await tester.pump();
    await tester.tap(find.text('Send Code'));
    await tester.pumpAndSettle();
    expect(find.text('This phone number is not supported'), findsOneWidget);
    expect(find.byKey(const ValueKey('verify-phone-code')), findsNothing);
  });

  // The number and the code are values: `+` and digits read left to right in
  // an Arabic, Persian or Hebrew layout too (docs/right-to-left-layout.md).
  testWidgets('both fields read left to right in a right-to-left layout', (
    tester,
  ) async {
    await open(
      tester,
      sendCode: (_) async {},
      confirm: (_) async {},
      direction: TextDirection.rtl,
    );
    TextField field(String key) =>
        tester.widget<TextField>(find.byKey(ValueKey(key)));
    expect(field('verify-phone-number').textDirection, TextDirection.ltr);

    await tester.enterText(
      find.byKey(const ValueKey('verify-phone-number')),
      '+15552343334',
    );
    await tester.pump();
    await tester.tap(find.text('Send Code'));
    await tester.pumpAndSettle();
    expect(field('verify-phone-code').textDirection, TextDirection.ltr);
  });
}
