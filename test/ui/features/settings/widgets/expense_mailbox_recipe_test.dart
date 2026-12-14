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

  group('mailboxForwardVerdict mirrors the server sender check', () {
    MailboxForwardVerdict verdict({
      bool company = false,
      bool unknown = false,
      String allow = '',
      String banned = '',
      String email = 'me@acme.co',
    }) => mailboxForwardVerdict(
      allowCompanyUsers: company,
      allowUnknown: unknown,
      allowList: allow,
      bannedList: banned,
      userEmail: email,
    );

    test('nothing lets the user in', () {
      expect(verdict(allow: ' '), MailboxForwardVerdict.notLetIn);
    });

    test('a senders switch lets the user in', () {
      expect(verdict(company: true), MailboxForwardVerdict.accepted);
      expect(verdict(unknown: true), MailboxForwardVerdict.accepted);
    });

    test('an allow list without the user still drops their mail', () {
      expect(verdict(allow: 'supplier.com'), MailboxForwardVerdict.notLetIn);
      expect(
        verdict(allow: 'supplier.com,me@acme.co'),
        MailboxForwardVerdict.accepted,
      );
      expect(verdict(allow: 'acme.co'), MailboxForwardVerdict.accepted);
      // The server splits on the comma and matches entries as typed.
      expect(
        verdict(allow: 'supplier.com, acme.co'),
        MailboxForwardVerdict.notLetIn,
      );
    });

    test('the banned list is checked before the switches', () {
      expect(
        verdict(company: true, unknown: true, banned: 'acme.co'),
        MailboxForwardVerdict.banned,
      );
      expect(
        verdict(allow: 'me@acme.co', banned: 'acme.co'),
        MailboxForwardVerdict.accepted,
      );
    });

    test('the lists match letter case exactly, as the server does', () {
      // in_array() is case-sensitive: an allow list entry in other capitals
      // lets nothing in, and a banned one bans nothing.
      expect(verdict(allow: 'Me@Acme.co'), MailboxForwardVerdict.notLetIn);
      expect(verdict(allow: 'ACME.CO'), MailboxForwardVerdict.notLetIn);
      expect(
        verdict(company: true, banned: 'ME@ACME.CO'),
        MailboxForwardVerdict.accepted,
      );
    });

    test('without the user address an allow list is trusted', () {
      expect(
        verdict(allow: 'x.com', email: ''),
        MailboxForwardVerdict.accepted,
      );
      expect(verdict(email: ''), MailboxForwardVerdict.notLetIn);
    });
  });
}
