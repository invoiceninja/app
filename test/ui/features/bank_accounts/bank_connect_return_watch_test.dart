import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/bank_account_api_model.dart';
import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/bank_accounts/widgets/bank_connect_return_watch.dart';

BankAccount _account(
  String id, {
  String integrationType = '',
  bool disabledUpstream = false,
}) => BankAccount.fromApi(
  BankAccountApi(
    id: id,
    integrationType: integrationType,
    disabledUpstream: disabledUpstream,
  ),
);

AuthSession _session({String company = 'co1', String user = 'u1'}) =>
    AuthSession(
      baseUrl: 'https://example.test',
      isHosted: false,
      accountId: 'acc1',
      companies: const [],
      currentCompanyId: company,
      userId: user,
    );

const _strings = BankConnectReturnStrings(
  connected: 'Connected',
  renewed: 'Renewed',
  firstSyncHint: 'Within the hour',
  view: 'View',
);

/// One watch over a fake store: [accounts] is what the server holds after
/// the round-trip; [refreshes] counts the `GET /bank_integrations`.
class _Harness {
  _Harness(List<BankAccount> before) : accounts = List.of(before) {
    baseline = BankConnectBaseline.of(before);
    // Registered inside the test body, so it runs before the binding's own
    // pending-timer check: the watch's window and the toasts' timers go.
    addTearDown(() {
      BankConnectReturnWatch.reset();
      toasts.dispose();
    });
  }

  late final BankConnectBaseline baseline;
  List<BankAccount> accounts;
  int refreshes = 0;
  int views = 0;
  bool failRefresh = false;
  final session = ValueNotifier<AuthSession?>(_session());
  final locked = ValueNotifier<bool>(false);
  final toasts = ToastController();

  void start({Duration window = const Duration(minutes: 30)}) =>
      BankConnectReturnWatch.start(
        companyId: 'co1',
        userId: 'u1',
        baseline: baseline,
        strings: _strings,
        refresh: () async {
          refreshes++;
          if (failRefresh) throw Exception('offline');
        },
        readAccounts: () async => accounts,
        session: session,
        appLocked: locked,
        toasts: toasts,
        leaveMessage: 'Finish in your browser',
        onView: () => views++,
        window: window,
      );

  List<String> get messages => toasts.toasts.map((t) => t.message).toList();
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
}

void main() {
  testWidgets('a return with no change refreshes and keeps watching', (
    tester,
  ) async {
    final h = _Harness([_account('a1')])..start();
    await _resume(tester);
    expect(h.refreshes, 1);
    expect(h.messages, ['Finish in your browser']);
    expect(BankConnectReturnWatch.current, isNotNull);
  });

  testWidgets('a new linked account toasts "connected" once, with View, '
      'even across a burst of resumes', (tester) async {
    final h = _Harness([_account('a1')])..start();
    h.accounts = [
      _account('a1'),
      _account('b1', integrationType: kBankIntegrationEnableBanking),
    ];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await _resume(tester);

    expect(h.refreshes, 1, reason: 'single-flight, then ended');
    expect(h.messages, ['Connected'], reason: 'the leave toast went with it');
    final toast = h.toasts.toasts.single;
    expect(toast.variant, NotifyVariant.success);
    expect(toast.detail, 'Within the hour');
    toast.action!.onPressed();
    expect(h.views, 1);
    expect(BankConnectReturnWatch.current, isNull);
  });

  testWidgets('a renewed Yodlee account says so, without the hour hint', (
    tester,
  ) async {
    final h = _Harness([
      _account(
        'y1',
        integrationType: kBankIntegrationYodlee,
        disabledUpstream: true,
      ),
    ])..start();
    h.accounts = [_account('y1', integrationType: kBankIntegrationYodlee)];
    await _resume(tester);
    expect(h.messages, ['Renewed']);
    expect(h.toasts.toasts.single.detail, isNull);
  });

  testWidgets('a renewed GoCardless account carries the hour hint', (
    tester,
  ) async {
    final h = _Harness([
      _account(
        'n1',
        integrationType: kBankIntegrationNordigen,
        disabledUpstream: true,
      ),
    ])..start();
    h.accounts = [_account('n1', integrationType: kBankIntegrationNordigen)];
    await _resume(tester);
    expect(h.messages, ['Renewed']);
    expect(h.toasts.toasts.single.detail, 'Within the hour');
  });

  testWidgets('a failed refresh still compares — the resume delta may have '
      'landed it', (tester) async {
    final h = _Harness(const [])
      ..failRefresh = true
      ..start();
    h.accounts = [_account('b1', integrationType: kBankIntegrationNordigen)];
    await _resume(tester);
    expect(h.messages, ['Connected']);
  });

  testWidgets('the result waits while the app is locked, then shows', (
    tester,
  ) async {
    final h = _Harness(const [])..start();
    h.locked.value = true;
    h.accounts = [_account('b1', integrationType: kBankIntegrationNordigen)];
    await _resume(tester);
    expect(h.messages, isEmpty);
    h.locked.value = false;
    expect(h.messages, ['Connected']);
  });

  testWidgets('a sign-out from the lock screen drops the waiting result', (
    tester,
  ) async {
    final h = _Harness(const [])..start();
    h.locked.value = true;
    h.accounts = [_account('b1', integrationType: kBankIntegrationNordigen)];
    await _resume(tester);
    h.session.value = null;
    h.locked.value = false;
    expect(h.messages, isEmpty);
  });

  testWidgets('a sign-out while away ends the watch, and signing back in '
      'does not revive it', (tester) async {
    final h = _Harness(const [])..start();
    h.session.value = null;
    expect(BankConnectReturnWatch.current, isNull);
    h.session.value = _session();
    h.accounts = [_account('b1', integrationType: kBankIntegrationNordigen)];
    await _resume(tester);
    expect(h.refreshes, 0);
    expect(h.messages, isEmpty, reason: 'the leave toast went too');
  });

  testWidgets('a company switch while away ends the watch', (tester) async {
    final h = _Harness(const [])..start();
    h.session.value = _session(company: 'co2');
    await _resume(tester);
    expect(h.refreshes, 0);
    expect(BankConnectReturnWatch.current, isNull);
  });

  testWidgets('the window closes the watch', (tester) async {
    final h = _Harness(const [])..start(window: const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 31));
    expect(BankConnectReturnWatch.current, isNull);
    await _resume(tester);
    expect(h.refreshes, 0);
    expect(h.messages, isEmpty);
  });

  testWidgets('a second connect keeps its own leave toast — the queue dedups '
      'the identical one, which ending the first watch must not take', (
    tester,
  ) async {
    final h = _Harness(const [])..start();
    h.start();
    expect(h.messages, ['Finish in your browser']);
  });

  testWidgets('a second connect replaces the running watch', (tester) async {
    final first = _Harness(const [])..start();
    final second = _Harness(const [])..start();
    expect(first.messages, isEmpty, reason: "the first's leave toast went");
    await _resume(tester);
    expect(first.refreshes, 0);
    expect(second.refreshes, 1);
  });
}
