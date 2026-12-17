import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/bank_feed_provider.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/bank_feed_providers.dart';

void main() {
  const yodlee = BankFeedProvider.yodlee;
  const nordigen = BankFeedProvider.nordigen;
  const enableBanking = BankFeedProvider.enableBanking;

  group('hosted', () {
    test('Yodlee and GoCardless, whatever the flags say (React parity)', () {
      for (final n in [null, true, false]) {
        for (final e in [true, false, null]) {
          expect(
            availableBankFeedProviders(
              isHosted: true,
              nordigenEnabled: n,
              enableBankingEnabled: e,
            ),
            [yodlee, nordigen],
            reason: 'nordigen_enabled=$n enablebanking_enabled=$e',
          );
        }
      }
    });
  });

  group('self-hosted', () {
    List<BankFeedProvider> selfHosted(bool? n, bool? e) =>
        availableBankFeedProviders(
          isHosted: false,
          nordigenEnabled: n,
          enableBankingEnabled: e,
        );

    test('a server too old to send nordigen_enabled keeps GoCardless', () {
      expect(selfHosted(null, false), [nordigen]);
    });

    test('what the server has credentials for, GoCardless first', () {
      expect(selfHosted(true, false), [nordigen]);
      expect(selfHosted(false, true), [enableBanking]);
      expect(selfHosted(true, true), [nordigen, enableBanking]);
      expect(selfHosted(null, true), [nordigen, enableBanking]);
    });

    test('never Yodlee, and nothing when nothing is configured', () {
      expect(selfHosted(false, false), isEmpty);
    });
  });

  test('no session offers nothing', () {
    expect(bankFeedProvidersFor(null), isEmpty);
  });

  // GoCardless's connect page and the nightly sync want
  // `isEnterprisePaidClient()` (`NordigenController`, `BankTransactionSync`),
  // and a hosted trial is a Pro trial: a trial's connect was refused and
  // nothing it linked synced. React checks `enterprisePlan()`.
  group('canConnectBankFeeds', () {
    AuthSession session({
      bool isHosted = true,
      String plan = '',
      int trialDaysLeft = -1,
    }) => AuthSession(
      baseUrl: 'https://invoicing.co',
      isHosted: isHosted,
      accountId: 'acct',
      companies: const [],
      currentCompanyId: 'co',
      plan: plan,
      trialDaysLeft: trialDaysLeft,
    );

    test('a paid Enterprise plan or a self-hosted server can', () {
      expect(canConnectBankFeeds(session(plan: 'enterprise')), isTrue);
      expect(canConnectBankFeeds(session(isHosted: false)), isTrue);
    });

    test('free, Pro and a hosted trial cannot', () {
      expect(canConnectBankFeeds(session()), isFalse);
      expect(canConnectBankFeeds(session(plan: 'pro')), isFalse);
      final trial = session(plan: 'pro', trialDaysLeft: 5);
      expect(trial.hasEnterpriseAccess, isTrue);
      expect(canConnectBankFeeds(trial), isFalse);
    });

    test('no session cannot', () {
      expect(canConnectBankFeeds(null), isFalse);
    });
  });
}
