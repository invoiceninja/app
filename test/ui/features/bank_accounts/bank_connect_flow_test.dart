import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/bank_feed_provider.dart';
import 'package:admin/ui/core/utils/pending_browser_tab.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/bank_accounts/widgets/bank_connect.dart';
import 'package:admin/ui/features/bank_accounts/widgets/bank_connect_return_watch.dart';

import '../../../_localization_helper.dart';
import '../shell/_shell_test_helpers.dart';

/// A web tab that records what happened to it.
class _FakeTab implements PendingBrowserTab {
  bool closedByUser = false;
  bool closed = false;
  final List<String> navigated = [];

  @override
  bool get isClosed => closedByUser || closed;

  @override
  void navigate(String url) => navigated.add(url);

  @override
  void close() => closed = true;
}

/// The connect flow over the real `Services` graph, the token endpoint
/// played by [_server].
class _Flow {
  _Flow(this.tester);

  final WidgetTester tester;
  late ShellFixture fixture;
  final List<Map<String, dynamic>> tokenBodies = [];
  bool failToken = false;
  int tabsOpened = 0;

  /// What `GET /bank_integrations` returns.
  List<Map<String, dynamic>> serverAccounts = const [];

  Services get services => fixture.services;

  List<String> get toasts =>
      services.toasts.toasts.map((t) => t.message).toList();

  late final http.Client _server = MockClient((req) async {
    if (req.url.path.endsWith('/bank_integrations')) {
      return http.Response(
        jsonEncode({'data': serverAccounts}),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }
    if (req.url.path.endsWith('/one_time_token')) {
      tokenBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
      if (failToken) {
        return http.Response(
          jsonEncode({'message': 'Token refused'}),
          403,
          headers: const {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode({
          'data': {'hash': 'H'},
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }
    return http.Response(
      jsonEncode({'data': <Object>[]}),
      200,
      headers: const {'content-type': 'application/json'},
    );
  });

  Future<void> pump({
    required bool isHosted,
    bool? nordigenEnabled,
    bool? enableBankingEnabled,
    PendingBrowserTab? tab,
    BankFeedProvider? provider,
  }) async {
    await tester.runAsync(() async {
      fixture = await buildFixture(
        companies: const [FakeCompany(id: 'co1', name: 'Co')],
        isHosted: isHosted,
        nordigenEnabled: nordigenEnabled,
        enableBankingEnabled: enableBankingEnabled,
        httpClient: _server,
        online: true,
        closeStreamsSynchronously: true,
      );
    });
    addTearDown(() async {
      BankConnectReturnWatch.reset();
      resetBankConnectForTest();
      services.toasts.clearAll();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(fixture.dispose);
    });
    await tester.pumpWidget(
      Provider<Services>.value(
        value: fixture.services,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => startBankConnect(
                  context,
                  provider: provider,
                  isWeb: true,
                  openTab: () {
                    tabsOpened++;
                    return tab;
                  },
                ),
                child: const Text('Connect'),
              ),
            ),
          ),
        ),
      ),
    );
    // The fixture's own start-up reads finish before the test acts, so none
    // is still in flight when tear-down closes the database.
    await settle();
  }

  /// Taps Connect, then lets the token round-trip and the store read land.
  Future<void> tap() async {
    await tester.tap(find.text('Connect'));
    await settle();
  }

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  testWidgets('one provider: no choice — its page opens in the tab opened '
      'from the tap, and the return is watched', (tester) async {
    final tab = _FakeTab();
    final flow = _Flow(tester);
    await flow.pump(
      isHosted: false,
      nordigenEnabled: false,
      enableBankingEnabled: true,
      tab: tab,
    );
    await flow.tap();

    expect(find.byType(BankProviderChoiceDialog), findsNothing);
    expect(flow.tokenBodies, [
      {'context': 'enablebanking'},
    ]);
    expect(flow.tabsOpened, 1);
    expect(tab.navigated, ['https://example.com/enablebanking/connect/H']);
    expect(tab.closed, isFalse);
    expect(flow.toasts, [
      'Finish connecting in your browser, then come back here. Your accounts '
          'will appear automatically.',
    ]);
    expect(BankConnectReturnWatch.current, isNotNull);
  });

  testWidgets('two providers: a choice by name and region, with a pointer '
      'to the other service', (tester) async {
    final tab = _FakeTab();
    final flow = _Flow(tester);
    await flow.pump(
      isHosted: false,
      nordigenEnabled: true,
      enableBankingEnabled: true,
      tab: tab,
    );
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(BankProviderChoiceDialog), findsOneWidget);
    expect(find.text('GoCardless'), findsOneWidget);
    expect(find.text('Regions: Europe & UK'), findsOneWidget);
    expect(find.text('Enable Banking'), findsOneWidget);
    expect(find.text('Regions: Europe & Global'), findsOneWidget);
    expect(find.text('Yodlee'), findsNothing);
    expect(
      find.text("Can't find your bank? Try the other service."),
      findsOneWidget,
    );
    expect(flow.tabsOpened, 0, reason: 'no tab before the choice');

    await tester.tap(find.text('Enable Banking'));
    await flow.settle();
    expect(flow.tokenBodies.single['context'], 'enablebanking');
    expect(flow.tabsOpened, 1);
    expect(tab.navigated.single, endsWith('/enablebanking/connect/H'));
  });

  testWidgets('hosted: Yodlee and GoCardless, never Enable Banking', (
    tester,
  ) async {
    final flow = _Flow(tester);
    await flow.pump(isHosted: true, enableBankingEnabled: true);
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Yodlee'), findsOneWidget);
    expect(find.text('GoCardless'), findsOneWidget);
    expect(find.text('Enable Banking'), findsNothing);
    expect(
      find.text("Can't find your bank? Try the other service."),
      findsNothing,
    );
  });

  testWidgets('no provider configured: an explanation, and nothing minted', (
    tester,
  ) async {
    final flow = _Flow(tester);
    await flow.pump(
      isHosted: false,
      nordigenEnabled: false,
      enableBankingEnabled: false,
      tab: _FakeTab(),
    );
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('No bank account provider is configured'), findsOneWidget);
    expect(find.textContaining('EnableBanking API key'), findsOneWidget);
    expect(find.textContaining('GoCardless/Nordigen API key'), findsOneWidget);
    expect(flow.tokenBodies, isEmpty);
    expect(flow.tabsOpened, 0);
  });

  testWidgets('a browser that blocks even the tap\'s tab gets the page on a '
      'button that stays until used', (tester) async {
    final flow = _Flow(tester);
    await flow.pump(isHosted: false, tab: null);
    await flow.tap();

    final toast = flow.services.toasts.toasts.single;
    expect(toast.message, 'Your bank connection page is ready.');
    expect(toast.action?.label, 'Open');
    expect(toast.untilDismissed, isTrue);
    expect(
      BankConnectReturnWatch.current,
      isNull,
      reason: 'nothing opened yet, so nothing to come back from',
    );
  });

  testWidgets('a tab the user closed while the token was on its way is left '
      'alone, and nothing is watched or said', (tester) async {
    final tab = _FakeTab()..closedByUser = true;
    final flow = _Flow(tester);
    await flow.pump(isHosted: false, tab: tab);
    await flow.tap();

    expect(flow.tokenBodies, hasLength(1));
    expect(tab.navigated, isEmpty);
    expect(flow.toasts, isEmpty);
    expect(BankConnectReturnWatch.current, isNull);
  });

  testWidgets('a refused token closes the tab and says why', (tester) async {
    final tab = _FakeTab();
    final flow = _Flow(tester)..failToken = true;
    await flow.pump(isHosted: false, tab: tab);
    await flow.tap();

    expect(tab.navigated, isEmpty);
    expect(tab.closed, isTrue);
    expect(flow.services.toasts.toasts.single.variant, NotifyVariant.error);
    expect(BankConnectReturnWatch.current, isNull);
  });

  testWidgets('an account the store had not fetched yet is not "new" on '
      'return: the baseline is read after the same server re-read', (
    tester,
  ) async {
    final flow = _Flow(tester)
      ..serverAccounts = [
        {
          'id': 'other-device',
          'bank_account_name': 'Linked elsewhere',
          'integration_type': 'NORDIGEN',
        },
      ];
    await flow.pump(isHosted: false, tab: _FakeTab());
    await flow.tap();
    await tester.runAsync(BankConnectReturnWatch.current!.check);
    await flow.settle();

    expect(
      flow.toasts,
      isNot(contains('Bank accounts connected successfully')),
    );
    expect(BankConnectReturnWatch.current, isNotNull);
  });

  // `enablebanking_enabled` absent: the server has no Enable Banking
  // (5.14.1 and v5-develop have none), so no key can make it work and the
  // dialog asks only for GoCardless's.
  testWidgets('a server without Enable Banking is not asked for its key', (
    tester,
  ) async {
    final flow = _Flow(tester);
    await flow.pump(isHosted: false, nordigenEnabled: false, tab: _FakeTab());
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('No bank account provider is configured'), findsOneWidget);
    expect(find.textContaining('GoCardless/Nordigen API key'), findsOneWidget);
    expect(find.textContaining('EnableBanking'), findsNothing);
    expect(flow.tokenBodies, isEmpty);
  });

  testWidgets('a reconnect through a provider the server no longer has '
      'explains instead of minting', (tester) async {
    final flow = _Flow(tester);
    await flow.pump(
      isHosted: false,
      enableBankingEnabled: false,
      provider: BankFeedProvider.enableBanking,
      tab: _FakeTab(),
    );
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('No bank account provider is configured'), findsOneWidget);
    expect(flow.tokenBodies, isEmpty);
    expect(flow.tabsOpened, 0);
  });

  testWidgets('a second tap while the first is in flight mints nothing', (
    tester,
  ) async {
    final flow = _Flow(tester);
    await flow.pump(isHosted: false, tab: _FakeTab());
    await tester.tap(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await flow.settle();

    expect(flow.tokenBodies, hasLength(1));
    expect(flow.tabsOpened, 1);
  });
}
