// Expense Settings → Expense Mailbox: the auto-forward recipe under the
// address (docs/expense-mailbox.md).

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/settings/widgets/expense_mailbox_recipe.dart';

import '../../../../_localization_helper.dart';

void main() {
  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: const Scaffold(
        body: SingleChildScrollView(
          child: ExpenseMailboxRecipe(address: 'acme@expense.example.com'),
        ),
      ),
    ),
  );

  testWidgets('opens on the Outlook steps, with the address to forward to', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Forward receipts to it automatically'), findsOneWidget);
    expect(find.textContaining('Add new rule'), findsOneWidget);
    expect(find.text('acme@expense.example.com'), findsOneWidget);
    expect(find.textContaining('keep Allow Company Senders on'), findsOne);
    expect(find.text('Microsoft: forward with rules'), findsOneWidget);
  });

  testWidgets('Gmail says why it cannot be set up, and what to do instead', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Gmail'));
    await tester.pump();
    expect(find.textContaining("can't forward here automatically"), findsOne);
    expect(find.textContaining('Add new rule'), findsNothing);
    expect(find.text('Google: forwarding'), findsOneWidget);
  });

  testWidgets('Other names the address; the header folds it away', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Other'));
    await tester.pump();
    expect(find.text('acme@expense.example.com'), findsOneWidget);

    await tester.tap(find.text('Forward receipts to it automatically'));
    await tester.pump();
    expect(find.text('acme@expense.example.com'), findsNothing);
    expect(find.text('Gmail'), findsNothing);
  });

  test('the recipe is for the saved address only', () {
    expect(mailboxRecipeAddress(saved: 'a@x.co', typed: ' a@x.co '), 'a@x.co');
    expect(mailboxRecipeAddress(saved: 'a@x.co', typed: 'a@x.c'), isNull);
    expect(mailboxRecipeAddress(saved: '', typed: ''), isNull);
  });

  test('forwarded mail is dropped only when nothing lets the user in', () {
    expect(
      mailboxDropsForwardedMail(
        allowCompanyUsers: false,
        allowUnknown: false,
        allowList: ' ',
      ),
      isTrue,
    );
    for (final (c, u, l) in [
      (true, false, ''),
      (false, true, ''),
      (false, false, 'me@x.co'),
    ]) {
      expect(
        mailboxDropsForwardedMail(
          allowCompanyUsers: c,
          allowUnknown: u,
          allowList: l,
        ),
        isFalse,
      );
    }
  });
}
