// Account Management → Overview's Web App card: a self-hosted owner or admin
// makes the server open Invoice Ninja Web (React) at its web address, or this
// app again (`PUT /api/v1/accounts/{id}` with `set_react_as_default_ap`).
//
// Who sees the card is `webAppDefaultSectionShown` (test/domain/
// web_app_default_test.dart). Pinned here: the confirmation in front of an
// account-wide change, the exact request, what success says on native and on
// the web (where it offers the reload), that a failure changes nothing, and
// that a flag already on is stated and offers Switch back.
//
// The card alone, not the Overview screen, for the reason
// `new_company_section_test.dart` gives: the screen's `watchCompany` stream
// leaves a Drift close timer that the fake clock never fires.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/web_app_section.dart';

import '../../../../shell/_shell_test_helpers.dart';

const _help =
    "Your server's web address opens this app. You can make it open Invoice "
    'Ninja Web instead, for everyone who uses the server.';
const _isReact =
    "Your server's web address opens Invoice Ninja Web, for everyone who uses "
    'the server.';
const _confirm =
    "Your server's web address will open Invoice Ninja Web instead of this "
    'app, for everyone who uses the server. Invoice Ninja Web has no setting '
    'to switch back; you can switch back here, in the desktop or mobile app.';
const _switchBackConfirm =
    "Your server's web address will open this app again, for everyone who "
    'uses the server.';
const _switchedBackNative = "Your server's web address opens this app again.";
const _switchedBackWeb =
    "Your server's web address opens this app again. Reload the page to open "
    'it.';
const _switchedNative =
    "Your server's web address now opens Invoice Ninja Web. This app works as "
    'before.';
const _switchedWeb =
    "Your server's web address now opens Invoice Ninja Web. Reload the page "
    'to open it.';

void main() {
  late List<http.Request> requests;

  /// The account PUT answers [status] (on 200 the account with the value it
  /// was sent, as `AccountController::update` returns it); anything else is
  /// offline.
  http.Client serverAnswering(int status) => MockClient((req) async {
    if (req.method == 'PUT' && req.url.path.startsWith('/api/v1/accounts/')) {
      requests.add(req);
      if (status == 200) {
        return http.Response(
          jsonEncode({
            'data': {
              'id': 'acct1',
              'set_react_as_default_ap':
                  (jsonDecode(req.body) as Map)['set_react_as_default_ap'],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode({'message': 'This action is unauthorized.'}),
        status,
        headers: {'content-type': 'application/json'},
      );
    }
    throw http.ClientException('offline (test)');
  });

  Future<ShellFixture> pumpCard(
    WidgetTester tester, {
    int status = 200,
    bool reactIsDefault = false,
    bool isWeb = false,
    VoidCallback? onReload,
  }) async {
    requests = [];
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
      currentCompanyId: 'c1',
      plan: '',
      isHosted: false,
      reactIsDefaultWebApp: reactIsDefault,
      httpClient: serverAnswering(status),
    );
    addTearDown(() => tester.runAsync(fixture.dispose));
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // Fed from the session, as the Overview screen feeds it, so a success
    // re-renders the card in its new state.
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        SingleChildScrollView(
          child: ValueListenableBuilder<AuthSession?>(
            valueListenable: fixture.services.auth.session,
            builder: (context, session, _) => WebAppSection(
              session: session!,
              isWeb: isWeb,
              onReload: onReload ?? () {},
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return fixture;
  }

  Finder useButton() =>
      find.widgetWithText(FilledButton, 'Use Invoice Ninja Web');

  Finder switchBackButton() => find.widgetWithText(FilledButton, 'Switch back');

  Future<void> confirm(WidgetTester tester, {Finder? button}) async {
    await tester.tap(button ?? useButton());
    await settle(tester);
    // The dialog's title restates the verb; the primary is the button.
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(PrimaryDialogAction),
      ),
    );
    await settle(tester);
  }

  testWidgets('offers the switch, saying it is for everyone on the server', (
    tester,
  ) async {
    await pumpCard(tester);

    expect(find.text('Web App'), findsOneWidget);
    expect(find.text(_help), findsOneWidget);
    expect(useButton(), findsOneWidget);
    expect(find.text(_isReact), findsNothing);
    await drainToasts(tester);
  });

  testWidgets('a flag already on is stated, with Switch back', (tester) async {
    // Also proves the restore reads `set_react_as_default_ap` back from the
    // stored account envelope.
    await pumpCard(tester, reactIsDefault: true);

    expect(find.text(_isReact), findsOneWidget);
    expect(switchBackButton(), findsOneWidget);
    expect(useButton(), findsNothing);
    expect(find.text(_help), findsNothing);
    await drainToasts(tester);
  });

  testWidgets('Switch back asks first, Cancel focused, and Cancel sends '
      'nothing', (tester) async {
    await pumpCard(tester, reactIsDefault: true);

    await tester.tap(switchBackButton());
    await settle(tester);

    expect(find.text(_switchBackConfirm), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cancel'))
          .autofocus,
      isTrue,
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await settle(tester);

    expect(requests, isEmpty);
    expect(switchBackButton(), findsOneWidget);
    await drainToasts(tester);
  });

  testWidgets('Switch back confirmed: PUTs false, and the card offers Invoice '
      'Ninja Web again', (tester) async {
    final fixture = await pumpCard(tester, reactIsDefault: true);

    await confirm(tester, button: switchBackButton());

    expect(requests, hasLength(1));
    expect(requests.single.url.path, '/api/v1/accounts/acct1');
    expect(jsonDecode(requests.single.body), {
      'set_react_as_default_ap': false,
    });
    expect(find.text(_switchedBackNative), findsOneWidget);
    expect(useButton(), findsOneWidget);
    expect(find.text(_help), findsOneWidget);
    expect(find.text(_isReact), findsNothing);
    expect(fixture.services.auth.session.value!.reactIsDefaultWebApp, isFalse);
    final rows = await tester.runAsync(
      () => fixture.db.companiesDao.allAccounts(),
    );
    final stored = jsonDecode(rows!.single.featuresJson!) as Map;
    expect(stored['set_react_as_default_ap'], isFalse);
    await drainToasts(tester);
  });

  testWidgets('Switch back on the web offers the reload too', (tester) async {
    var reloads = 0;
    await pumpCard(
      tester,
      reactIsDefault: true,
      isWeb: true,
      onReload: () => reloads++,
    );

    await confirm(tester, button: switchBackButton());

    expect(find.text(_switchedBackWeb), findsOneWidget);
    expect(find.text(_switchedBackNative), findsNothing);
    await tester.tap(find.text('Reload now'));
    await settle(tester);
    expect(reloads, 1);
    await drainToasts(tester);
  });

  testWidgets('asks first, Cancel focused, and Cancel sends nothing', (
    tester,
  ) async {
    await pumpCard(tester);

    await tester.tap(useButton());
    await settle(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(_confirm), findsOneWidget);
    final cancel = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Cancel'),
    );
    expect(cancel.autofocus, isTrue);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(requests, isEmpty);
    expect(useButton(), findsOneWidget);
    await drainToasts(tester);
  });

  testWidgets('confirmed: PUTs the one field to the account, then the card '
      'shows the new state and a native app hears it is unaffected', (
    tester,
  ) async {
    final fixture = await pumpCard(tester);

    await confirm(tester);

    expect(requests, hasLength(1));
    final req = requests.single;
    expect(req.method, 'PUT');
    expect(req.url.path, '/api/v1/accounts/acct1');
    // `UpdateAccountRequest` keeps only this key; send nothing else.
    expect(jsonDecode(req.body), {'set_react_as_default_ap': true});

    expect(find.text(_switchedNative), findsOneWidget);
    expect(find.text(_isReact), findsOneWidget);
    expect(useButton(), findsNothing);
    expect(switchBackButton(), findsOneWidget);
    expect(fixture.services.auth.session.value!.reactIsDefaultWebApp, isTrue);

    // Written to the stored envelope too, so a cold start reads it before
    // the next /refresh.
    final row = await tester.runAsync(
      () => fixture.db.companiesDao.allAccounts(),
    );
    final stored = jsonDecode(row!.single.featuresJson!) as Map;
    expect(stored['set_react_as_default_ap'], isTrue);
    await drainToasts(tester);
  });

  testWidgets('on the web, success offers to reload into Invoice Ninja Web', (
    tester,
  ) async {
    var reloads = 0;
    await pumpCard(tester, isWeb: true, onReload: () => reloads++);

    await confirm(tester);

    expect(find.text(_switchedWeb), findsOneWidget);
    expect(find.text(_switchedNative), findsNothing);
    await tester.tap(find.text('Reload now'));
    await settle(tester);
    expect(reloads, 1);
    await drainToasts(tester);
  });

  testWidgets('on the web, Not now stays on the page', (tester) async {
    var reloads = 0;
    await pumpCard(tester, isWeb: true, onReload: () => reloads++);

    await confirm(tester);
    await tester.tap(find.text('Not now'));
    await settle(tester);

    expect(reloads, 0);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(_isReact), findsOneWidget);
    await drainToasts(tester);
  });

  testWidgets('a refusal changes nothing and the button comes back', (
    tester,
  ) async {
    final fixture = await pumpCard(tester, status: 403);

    await confirm(tester);

    expect(requests, hasLength(1));
    expect(find.text(_switchedNative), findsNothing);
    expect(find.text(_isReact), findsNothing);
    expect(fixture.services.auth.session.value!.reactIsDefaultWebApp, isFalse);
    expect(tester.widget<FilledButton>(useButton()).onPressed, isNotNull);
    final row = await tester.runAsync(
      () => fixture.db.companiesDao.allAccounts(),
    );
    final stored = jsonDecode(row!.single.featuresJson!) as Map;
    expect(stored['set_react_as_default_ap'], isNull);
    await drainToasts(tester);
  });
}

/// Not pumpAndSettle: the fixture owns live Drift watch streams.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Lets any toast's dismiss timer run out before the test body ends.
Future<void> drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 30));
  await tester.pump(const Duration(seconds: 1));
}
