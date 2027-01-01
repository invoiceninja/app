import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/contact_api_model.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/contact.dart';
import 'package:admin/ui/core/detail/profile_card_width.dart';
import 'package:admin/ui/core/widgets/detail_info_row.dart';
import 'package:admin/ui/core/widgets/phone_number_value.dart';
import 'package:admin/ui/core/widgets/party_contact_row.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/link_text.dart';
import 'package:admin/ui/features/clients/widgets/detail/client_detail_contacts_card.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';

import '../../../_localization_helper.dart';
import '../../../_support/phone_actions_test_services.dart';

/// The Call / Message pair on a contact row reads the tap-to-call preference,
/// and the row that builds it is NOT the widget that owns the listener — so
/// "does it restyle in place" is the assertion that matters here. The number
/// itself carries its own `PhoneActionsScope`; the buttons are built one level
/// up, which is exactly where a stale read hides.
void main() {
  late PhoneActionsTestServices services;

  Contact contact({
    String id = 'ct1',
    String firstName = 'Jane',
    String lastName = 'Smith',
    String email = 'jane@acme.example.com',
    String phone = '+1 415 555 2672',
    String link = '',
    String customValue1 = '',
    bool isPrimary = false,
  }) => Contact.fromApi(
    ContactApi(
      id: id,
      firstName: firstName,
      lastName: lastName,
      email: email,
      phone: phone,
      link: link,
      customValue1: customValue1,
      isPrimary: isPrimary,
    ),
  );

  /// The all-blank row the server creates for every client.
  ///
  /// [email] defaults to a **single space**, which is what
  /// `ClientContactRepository::save` actually writes (`$new_contact->email =
  /// ' ';`) — nothing between the wire and `Contact` trims it, so this is the
  /// shape production sends and the reason `isBlank` trims.
  Contact blank({
    String id = 'blank',
    String email = ' ',
    String link = '',
    String customValue1 = '',
  }) => contact(
    id: id,
    firstName: '',
    lastName: '',
    email: email,
    phone: '',
    link: link,
    customValue1: customValue1,
    isPrimary: true,
  );

  /// A contact whose ONLY content is the address the **server** minted when it
  /// first reached the portal (`Str::random(15) . '@example.com'`) — blanked by
  /// `Contact.fromApi`, so this row carries no user content at all
  /// (invoiceninja/app#116).
  Contact placeholderOnly({
    String id = 'minted',
    String email = 'dq9GHaI6Dncm0Zd@example.com',
  }) => contact(
    id: id,
    firstName: '',
    lastName: '',
    email: email,
    phone: '',
    isPrimary: true,
  );

  /// [n] real contacts, named `Person 1`… so "+N more" can be counted.
  List<Contact> people(int n) => [
    for (var i = 1; i <= n; i++)
      contact(id: 'ct$i', firstName: 'Person', lastName: '$i'),
  ];

  Future<void> pump(
    WidgetTester tester,
    List<Contact> contacts, {
    String countryId = '',
    VoidCallback? onAdd,
  }) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ClientDetailContactsCard(
                contacts: contacts,
                clientId: 'c1',
                countryId: countryId,
                onAdd: onAdd,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  setUp(() => services = PhoneActionsTestServices());

  // The row's actions are icon buttons now — the first two that apply get one
  // each, the rest sit behind `⋮` — where they used to be four text buttons
  // in a `Wrap`. Found by tooltip, which is the button's accessible name.
  final callButton = find.byTooltip('Call');
  final emailButton = find.byTooltip('Email');
  final moreButton = find.byTooltip('More');

  Future<void> openMore(WidgetTester tester) async {
    await tester.tap(moreButton);
    await tester.pumpAndSettle();
  }

  testWidgets('a contact with a phone gets Call, with Message behind ⋮', (
    tester,
  ) async {
    await services.phoneActions.setTapToCall(true);
    await pump(tester, [contact()]);

    expect(callButton, findsOneWidget);
    expect(emailButton, findsOneWidget);
    expect(find.byType(LinkText), findsOneWidget, reason: 'the number too');
    await openMore(tester);
    expect(find.text('Send SMS'), findsOneWidget);
  });

  testWidgets('the actions show without a portal link', (tester) async {
    // The action `Wrap` used to be gated on `contact.link.isNotEmpty`, back
    // when the only things in it were the two portal buttons. A contact with
    // no portal link must still get Call / Message.
    await services.phoneActions.setTapToCall(true);
    await pump(tester, [contact(link: '')]);

    expect(callButton, findsOneWidget);
    await openMore(tester);
    expect(find.text('View Portal'), findsNothing);
    expect(find.text('Send SMS'), findsOneWidget);
  });

  testWidgets('a portal link adds Copy link and View portal', (tester) async {
    await services.phoneActions.setTapToCall(true);
    await pump(tester, [contact(link: 'https://portal.example.com/abc')]);

    await openMore(tester);
    // Named for the portal: the record's own menu has a "Copy Link" too.
    expect(find.text('Share Portal Link'), findsOneWidget);
    expect(find.text('View Portal'), findsOneWidget);
  });

  testWidgets('the shared portal link is the contact\'s own — never the '
      'admin\'s silent form, whose client_hash signs its holder in', (
    tester,
  ) async {
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    String? shared;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      shared = (call.arguments as Map)['uri'] as String?;
      return 'com.example.someapp';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(shareChannel, null));
    await services.phoneActions.setTapToCall(false);
    await pump(tester, [contact(link: 'https://portal.example.com/abc')]);

    await tester.tap(find.byTooltip('Share Portal Link'));
    await tester.pump();
    await tester.pump();

    expect(shared, 'https://portal.example.com/abc');
  });

  testWidgets('with calling off, a desktop gets Email and the portal copy', (
    tester,
  ) async {
    // The first two actions that apply get a button. Without Call that is
    // Email and Copy portal link — what a desktop user does with a contact —
    // and with only View Portal left there is still a `⋮` for it.
    await services.phoneActions.setTapToCall(false);
    await pump(tester, [contact(link: 'https://portal.example.com/abc')]);

    expect(callButton, findsNothing);
    expect(emailButton, findsOneWidget);
    expect(find.byTooltip('Share Portal Link'), findsOneWidget);
    await openMore(tester);
    expect(find.text('View Portal'), findsOneWidget);
    expect(find.text('Send SMS'), findsNothing);
  });

  testWidgets('a contact with no phone gets neither', (tester) async {
    await services.phoneActions.setTapToCall(true);
    await pump(tester, [contact(phone: '')]);

    expect(callButton, findsNothing);
    // Email is the only action left, so there is nothing to put behind `⋮`.
    expect(emailButton, findsOneWidget);
    expect(moreButton, findsNothing);
  });

  testWidgets('an undialable number gets neither', (tester) async {
    await services.phoneActions.setTapToCall(true);
    await pump(tester, [contact(phone: 'call the office')]);

    expect(callButton, findsNothing);
    expect(find.byType(LinkText), findsNothing);
  });

  testWidgets('tap-to-call off hides Call and Message', (tester) async {
    await services.phoneActions.setTapToCall(false);
    await pump(tester, [contact()]);

    expect(callButton, findsNothing);
    expect(moreButton, findsNothing, reason: 'Message was all it held');
  });

  testWidgets('an address that is not one address gets no Email action', (
    tester,
  ) async {
    // A `mailto:` built from this would carry a second recipient. The row
    // offers no way to send it; the text is still there to copy.
    await services.phoneActions.setTapToCall(false);
    await pump(tester, [contact(email: 'jane@acme.example.com?bcc=x@evil.io')]);

    expect(emailButton, findsNothing);
    expect(find.text('jane@acme.example.com?bcc=x@evil.io'), findsOneWidget);
  });

  testWidgets(
    'flipping the preference removes the actions from a mounted card',
    (tester) async {
      // The regression: the actions are built in the row, one level above the
      // `PhoneActionsScope` that the number carries. A detail screen stays
      // mounted behind `/settings/**` while the switch is flipped, so a bare
      // read left a live Call button beside a number that had already
      // reverted to plain text — and tapping it still placed the call.
      await services.phoneActions.setTapToCall(true);
      await pump(tester, [contact()]);
      expect(callButton, findsOneWidget);

      await services.phoneActions.setTapToCall(false);
      await tester.pump();

      expect(find.byType(LinkText), findsNothing, reason: 'number went inert');
      expect(
        callButton,
        findsNothing,
        reason: 'the button must go inert with it',
      );
    },
  );

  testWidgets('the primary contact and the exceptions are named', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, [
      Contact.fromApi(
        const ContactApi(
          id: 'ct1',
          firstName: 'Jane',
          lastName: 'Smith',
          isPrimary: true,
          isLocked: true,
          ccOnly: true,
        ),
      ),
      Contact.fromApi(
        const ContactApi(id: 'ct2', firstName: 'Sam', lastName: 'Lee'),
      ),
    ]);
    // A word, not a star: a star said nothing to a screen reader and little
    // to anyone; a bare red icon said nothing to anyone.
    expect(find.text('Primary'), findsOneWidget);
    expect(find.bySemanticsLabel('Primary Contact'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsNothing);
    expect(find.text('Unsubscribed'), findsOneWidget);
    expect(find.text('CC Only'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a lone contact is not labelled Primary — beside nobody the '
      'word answers nothing', (tester) async {
    await pump(tester, [
      Contact.fromApi(
        const ContactApi(
          id: 'ct1',
          firstName: 'Jane',
          lastName: 'Smith',
          isPrimary: true,
        ),
      ),
      // The server's seeded blank contact is not a second contact.
      Contact.fromApi(const ContactApi(id: 'ct0')),
    ]);
    expect(find.text('Jane Smith'), findsOneWidget);
    expect(find.text('Primary'), findsNothing);
  });

  testWidgets('an expanded list can be collapsed again', (tester) async {
    // Inline expansion (a window 600 px or wider — the harness default) used
    // to be one-way: thirty contacts stayed thirty rows tall.
    await pump(tester, people(5));
    await tester.tap(find.textContaining('more'));
    await tester.pump();
    expect(find.text('Person 5'), findsOneWidget);

    await tester.tap(find.text('Show less'));
    await tester.pump();
    expect(find.text('Person 5'), findsNothing);
    expect(find.textContaining('more'), findsOneWidget);
  });

  // ─────────── invoiceninja/app#115: blank contacts ───────────
  //
  // The API enforces at least one contact per client, so `contacts.isEmpty` is
  // never the question — the seeded all-blank row rendered as `(no name)`.

  group('hasContent', () {
    test('no contacts at all', () {
      expect(ClientDetailContactsCard.hasContent(const []), isFalse);
    });

    test('only the seeded blank contact', () {
      expect(ClientDetailContactsCard.hasContent([blank()]), isFalse);
    });

    test('a whitespace-only email does not count as content', () {
      // The server writes a literal space, so `''` would pass a predicate that
      // this shape fails. Kept as its own case since the fixture default could
      // drift back to `''`.
      expect(ClientDetailContactsCard.hasContent([blank(email: ' ')]), isFalse);
      expect(ClientDetailContactsCard.hasContent([blank(email: '')]), isFalse);
    });

    test('a real contact beside the blank one', () {
      expect(ClientDetailContactsCard.hasContent([blank(), contact()]), isTrue);
    });

    test('a server-minted portal placeholder is not content', () {
      expect(ClientDetailContactsCard.hasContent([placeholderOnly()]), isFalse);
    });

    test('a REAL example.com address is still content', () {
      // Every contact in the seeded demo dataset lives at example.com; a
      // blanket rule would empty this card across the public demo build.
      expect(
        ClientDetailContactsCard.hasContent([
          placeholderOnly(email: 'cboyle@example.com'),
        ]),
        isTrue,
        reason: 'real contact in the demo dataset',
      );
    });
  });

  testWidgets('a client whose only contact is blank shows no card', (
    tester,
  ) async {
    await pump(tester, [blank()]);

    expect(find.text('(no name)'), findsNothing);
    expect(find.text('Contacts'), findsNothing);
    expect(find.byType(DashboardCardShell), findsNothing);
  });

  testWidgets("the server's space-only email still shows no card", (
    tester,
  ) async {
    // Pre-fix this rendered a row whose title was the space itself — an
    // invisible heading beside the primary star, rather than the `(no name)`
    // a vendor got.
    await pump(tester, [blank(email: ' ')]);

    expect(find.byType(DashboardCardShell), findsNothing);
  });

  testWidgets(
    'a named contact keeps its name but never shows the minted email',
    (tester) async {
      // The issue's screenshot: "Jimmy" over `dq9GHaI6Dncm0Zd@example.com`,
      // an address the user never typed.
      await pump(tester, [
        contact(
          firstName: 'Jimmy',
          lastName: '',
          email: 'dq9GHaI6Dncm0Zd@example.com',
        ),
      ]);

      expect(find.text('Jimmy'), findsOneWidget);
      expect(find.textContaining('@example.com'), findsNothing);
    },
  );

  testWidgets('a real example.com address is still rendered', (tester) async {
    // The over-match guard, at the widget layer: the demo dataset's contacts
    // all live at example.com and must keep their addresses.
    await pump(tester, [
      contact(
        firstName: 'Luigi',
        lastName: 'Collier',
        email: 'cboyle@example.com',
      ),
    ]);

    expect(find.text('cboyle@example.com'), findsOneWidget);
  });

  testWidgets('a contact whose only email was minted shows no card', (
    tester,
  ) async {
    await pump(tester, [placeholderOnly()]);

    expect(find.byType(DashboardCardShell), findsNothing);
    expect(find.text('(no name)'), findsNothing);
  });

  testWidgets('a blank contact is dropped, the real one is kept', (
    tester,
  ) async {
    await pump(tester, [blank(), contact()]);

    expect(find.text('Jane Smith'), findsOneWidget);
    expect(find.text('(no name)'), findsNothing);
    // One surviving row ⇒ `DetailRowStack` emits no divider.
    expect(find.byType(DetailRowDivider), findsNothing);
  });

  testWidgets('a portal link alone does not keep a blank contact', (
    tester,
  ) async {
    // Regression lock: the server mints a link for the seeded contact too, so
    // counting `link` would make this card filter nothing at all. The portal
    // stays reachable from `ClientAction.clientPortal`.
    await pump(tester, [blank(link: 'https://portal.example.com/abc')]);

    expect(find.byType(DashboardCardShell), findsNothing);
    expect(find.byTooltip('Share Portal Link'), findsNothing);
  });

  testWidgets('a custom value with no label for it does not keep a blank '
      'contact', (tester) async {
    // Nothing would be printed for it — the row shows a custom field only
    // under the label the company gave it — so the row would be `(no name)`
    // and nothing else.
    await pump(tester, [blank(customValue1: 'VIP')]);

    expect(find.byType(DashboardCardShell), findsNothing);
  });

  test('a custom value the company has labelled is content', () {
    // The row prints contact custom fields now, so a contact whose only entry
    // is one has a line to show. `Contact.isBlank` leaves custom values out
    // on purpose and says a card that renders them must widen its own test —
    // this is that. React's row makes the same call.
    final company = Company(
      id: 'co1',
      name: 'Co',
      customFields: const {'contact1': 'Department'},
    );
    // Labels a *different* slot from the one the contact filled.
    final elsewhere = Company(
      id: 'co1',
      name: 'Co',
      customFields: const {'contact2': 'Other'},
    );
    final onlyCustom = blank(customValue1: 'Accounts');

    expect(visibleClientContacts([onlyCustom]), isEmpty, reason: 'no labels');
    expect(visibleClientContacts([onlyCustom], company: company), [onlyCustom]);
    expect(
      visibleClientContacts([onlyCustom], company: elsewhere),
      isEmpty,
      reason: 'slot 1 has no label there, so nothing would print',
    );
    expect(primaryClientContact([onlyCustom], company: company), onlyCustom);
  });

  testWidgets('"+N more" counts the filtered list, not the raw one', (
    tester,
  ) async {
    // 4 contacts, one of them blank → 3 real ones → exactly the inline limit,
    // so there is nothing to overflow. Before the fix this offered "+1 more"
    // and revealed a row that paints nothing.
    await pump(tester, [blank(), ...people(3)]);

    expect(find.textContaining('more'), findsNothing);
    expect(find.text('Person 3'), findsOneWidget);
  });

  testWidgets('"+N more" still fires, and its sheet is filtered too', (
    tester,
  ) async {
    // 5 contacts, one blank → 4 real → on a phone 1 inline + "Show 3 more".
    //
    // The card picks its overflow presentation from `MediaQuery.sizeOf` (it
    // has to — the grid above it uses `IntrinsicHeight`, which `LayoutBuilder`
    // can't answer). `setSurfaceSize` does NOT move that: `MediaQuery.fromView`
    // reads `view.physicalSize / devicePixelRatio`, which stays at the harness
    // default of 800. Drive the view itself to reach the narrow (bottom-sheet)
    // branch — `_openSheet` re-filters independently of `build`, so this is
    // the only assertion that covers it.
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pump(tester, [blank(), ...people(4)]);
    expect(find.textContaining('more'), findsOneWidget);

    await tester.tap(find.textContaining('more'));
    await tester.pumpAndSettle();

    // The sheet re-renders the title, so two "Contacts" prove it opened. Don't
    // scope by `BottomSheet` — `showModalBottomSheet` doesn't put one in the
    // tree here. Person 4 exists only in the sheet.
    expect(find.text('Contacts'), findsNWidgets(2));
    expect(
      find.text('Person 4'),
      findsOneWidget,
      reason: 'the sheet lists every real contact',
    );
    expect(find.text('(no name)'), findsNothing, reason: 'card or sheet');
  });

  group('on a phone', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('three or more: the primary alone, then "Show N more"', (
      tester,
    ) async {
      phone(tester);
      await pump(tester, [
        ...people(2),
        contact(id: 'p', firstName: 'Main', lastName: 'One', isPrimary: true),
      ]);
      expect(find.text('Main One'), findsOneWidget);
      expect(find.text('Person 1'), findsNothing);
      expect(find.text('Show 2 more'), findsOneWidget);
    });

    testWidgets('two both show', (tester) async {
      phone(tester);
      await pump(tester, people(2));
      expect(find.text('Person 1'), findsOneWidget);
      expect(find.text('Person 2'), findsOneWidget);
      expect(find.textContaining('more'), findsNothing);
    });
  });

  // ─────────── the redesigned card: header, time, Add, phones ───────────

  /// The header's count, as `PartyContactsCard` draws it.
  Finder headerCount(String n) => find.descendant(
    of: find.byType(DashboardCardShell),
    matching: find.text(n),
  );

  testWidgets('the header counts the contacts worth showing — never the '
      'blank or the deleted one', (tester) async {
    final deleted = Contact.fromApi(
      const ContactApi(id: 'gone', firstName: 'Gone', isDeleted: true),
    );
    await pump(tester, [blank(), deleted, ...people(2)]);
    expect(headerCount('2'), findsOneWidget);
    expect(headerCount('4'), findsNothing);
    expect(headerCount('3'), findsNothing);

    // One contact worth showing: "1" beside one row says nothing.
    await pump(tester, [blank(), deleted, ...people(1)]);
    expect(headerCount('1'), findsNothing);
  });

  testWidgets('the local time is said once, in the header, never per row', (
    tester,
  ) async {
    await pump(tester, [
      for (var i = 1; i <= 3; i++)
        contact(id: 'ct$i', firstName: 'Person', lastName: '$i'),
    ]);
    await tester.pump();
    expect(find.byType(ContactLocalTime), findsOneWidget);
    expect(find.textContaining(' local'), findsOneWidget);
    // Not inside any row.
    expect(
      find.descendant(
        of: find.byType(PartyContactRow),
        matching: find.byType(ContactLocalTime),
      ),
      findsNothing,
    );
  });

  testWidgets('the header time tells a screen reader where it is', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, [contact()]);
    await tester.pump();
    final label = tester.getSemantics(find.textContaining(' local')).label;
    // `contact_local_time`: ":time in :timezone".
    expect(label, contains(' in Test/Zone'));
    expect(label, isNot(contains('local')));
    handle.dispose();
  });

  testWidgets('"+ Add" shows only when the profile hands the card onAdd', (
    tester,
  ) async {
    await pump(tester, [contact()]);
    expect(find.text('Add'), findsNothing);

    var added = 0;
    await pump(tester, [contact()], onAdd: () => added++);
    expect(find.text('Add'), findsOneWidget);
    // 44 px on touch, the `flutter test` default.
    expect(
      tester.getSize(find.widgetWithText(TextButton, 'Add')).height,
      greaterThanOrEqualTo(44),
    );
    await tester.tap(find.text('Add'));
    expect(added, 1);
  });

  testWidgets('a number is shown nationally in the client\'s country, '
      'internationally from another', (tester) async {
    await services.phoneActions.setTapToCall(false);
    await pump(tester, [
      contact(id: 'us', phone: '412.612.9667'),
      contact(id: 'uk', firstName: 'Ann', phone: '+44 20 7946 0958'),
      contact(id: 'ext', firstName: 'Ext', phone: '412 612 9667 x 22'),
    ], countryId: '840');
    expect(find.text('(412) 612-9667'), findsOneWidget);
    expect(find.text('+44 20 7946 0958'), findsOneWidget);
    // An extension keeps the stored text (garbage too: phone_display_test).
    expect(find.text('412 612 9667 x 22'), findsOneWidget);
  });

  testWidgets('a reformatted number still copies and dials as stored', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await services.phoneActions.setTapToCall(false);
    await pump(tester, [contact(phone: '412.612.9667')], countryId: '840');
    // On touch a tap on an undialable-by-preference number copies it.
    await tester.tap(find.text('(412) 612-9667'));
    await tester.pump();
    expect(copied, ['412.612.9667']);
    // The copy's toast.
    await tester.pump(const Duration(seconds: 7));

    // And the Call action's target is the stored text, untouched.
    await services.phoneActions.setTapToCall(true);
    await tester.pump();
    final link = tester.widget<LinkText>(find.byType(LinkText));
    expect(link.label, '(412) 612-9667');
    expect(
      find.descendant(
        of: find.byType(CopyableValue),
        matching: find.byType(LinkText),
      ),
      findsOneWidget,
    );
    final value = tester.widget<CopyableValue>(
      find.ancestor(
        of: find.byType(LinkText),
        matching: find.byType(CopyableValue),
      ),
    );
    expect(value.value, '412.612.9667');
  });

  testWidgets('"Show N more" is a full-width footer', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pump(tester, people(5));
    final card = tester.getRect(find.byType(DashboardCardShell));
    final footer = tester.getRect(
      find.ancestor(
        of: find.text('Show 2 more'),
        matching: find.byType(TextButton),
      ),
    );
    // Inside the 1 px border, edge to edge.
    expect(footer.width, closeTo(card.width - 2, 0.5));
    expect(footer.height, greaterThanOrEqualTo(44));
  });

  group('a narrow card at large text', () {
    // Real metrics, not the test font (a square per glyph): whether the
    // count, "5:38 AM local" and "+ Add" fit beside the title is a question
    // of how wide Inter Tight really draws them. Last in the file — a loaded
    // family stays loaded for every test after it.
    setUpAll(() async {
      await (FontLoader(kSansFontFamily)..addFont(
            Future.value(
              File(
                'assets/fonts/InterTight.ttf',
              ).readAsBytesSync().buffer.asByteData(),
            ),
          ))
          .load();
    });

    /// The card told it is [card] wide (`ProfileCardWidthScope`), as the
    /// record layout tells it, inside a phone's 12 px gutters.
    Future<int Function()> pumpAt(
      WidgetTester tester, {
      required double card,
      required double scale,
    }) async {
      tester.view.physicalSize = Size(card + 24, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var added = 0;
      await tester.pumpWidget(
        Provider<Services>.value(
          value: services,
          child: MaterialApp(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: Scaffold(
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: ProfileCardWidthScope(
                      width: card,
                      child: ClientDetailContactsCard(
                        // Two, so the header carries its count too.
                        contacts: people(2),
                        clientId: 'c1',
                        countryId: '',
                        onAdd: () => added++,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      // The local time resolves its zone a frame late.
      await tester.pump();
      await tester.pump();
      return () => added;
    }

    final addButton = find.byTooltip('Add contact');
    final localTime = find.textContaining(' local');

    for (final scale in const [1.0, 2.0]) {
      for (final card in const [240.0, 280.0, 296.0, 400.0]) {
        testWidgets('${card.toInt()} px at ${scale}x: nothing overflows and '
            'Add stays reachable', (tester) async {
          final added = await pumpAt(tester, card: card, scale: scale);
          expect(tester.takeException(), isNull);
          expect(addButton.hitTestable(), findsOneWidget);
          final target = tester.getSize(addButton);
          expect(target.width, greaterThanOrEqualTo(44));
          expect(target.height, greaterThanOrEqualTo(44));
          await tester.tap(addButton);
          expect(added(), 1);
          // Where there is room the clock is said: at 1x on any phone's
          // card. (240 px at 1x is 2 px short for "12:58 PM local", and the
          // card budgets for the widest hour, not the current one.)
          if (scale == 1.0 && card >= 280) {
            expect(localTime, findsOneWidget);
            expect(find.text('Add'), findsOneWidget);
          }
        });
      }
    }

    testWidgets('the time goes before "+ Add" loses its label', (tester) async {
      // 296 px at 2x: the clock is dropped, the labelled Add kept.
      await pumpAt(tester, card: 296, scale: 2);
      expect(tester.takeException(), isNull);
      expect(localTime, findsNothing);
      expect(find.text('Add'), findsOneWidget);
    });

    testWidgets('at 2x a wide card still says the time', (tester) async {
      await pumpAt(tester, card: 480, scale: 2);
      expect(tester.takeException(), isNull);
      expect(localTime, findsOneWidget);
      expect(find.text('Add'), findsOneWidget);
    });

    testWidgets('a card too narrow for even that keeps Add as an icon', (
      tester,
    ) async {
      await pumpAt(tester, card: 200, scale: 2);
      expect(tester.takeException(), isNull);
      expect(localTime, findsNothing);
      expect(find.text('Add'), findsNothing);
      expect(addButton.hitTestable(), findsOneWidget);
    });
  });
}
