import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/bank_feed_provider.dart';

void main() {
  test('the wire constants are the server\'s integration types', () {
    expect(kBankIntegrationYodlee, 'YODLEE');
    expect(kBankIntegrationNordigen, 'NORDIGEN');
    expect(kBankIntegrationEnableBanking, 'ENABLEBANKING');
    expect(BankFeedProvider.values.map((p) => p.integrationType), [
      kBankIntegrationYodlee,
      kBankIntegrationNordigen,
      kBankIntegrationEnableBanking,
    ]);
  });

  test('each provider mints its own token context', () {
    expect(BankFeedProvider.values.map((p) => p.tokenContext), [
      'yodlee',
      'nordigen',
      'enablebanking',
    ]);
  });

  group('fromWire', () {
    test('an integration type, in any case', () {
      expect(BankFeedProvider.fromWire('YODLEE'), BankFeedProvider.yodlee);
      expect(BankFeedProvider.fromWire('nordigen'), BankFeedProvider.nordigen);
      expect(
        BankFeedProvider.fromWire('ENABLEBANKING'),
        BankFeedProvider.enableBanking,
      );
    });

    test("the server's fallback provider name, separators ignored", () {
      expect(
        BankFeedProvider.fromWire('EnableBanking'),
        BankFeedProvider.enableBanking,
      );
      expect(
        BankFeedProvider.fromWire('Enable Banking'),
        BankFeedProvider.enableBanking,
      );
    });

    test('blank, a bank\'s own name, or an unknown provider is null', () {
      expect(BankFeedProvider.fromWire(''), isNull);
      expect(BankFeedProvider.fromWire('  '), isNull);
      expect(BankFeedProvider.fromWire('ING NL'), isNull);
      expect(BankFeedProvider.fromWire('GOCARDLESS'), isNull);
    });
  });

  test('connectUrl names each provider\'s own page', () {
    expect(
      BankFeedProvider.values.map(
        (p) => p.connectUrl('H', 'https://co.example.com/api/v1'),
      ),
      [
        'https://co.example.com/yodlee/onboard/H',
        'https://co.example.com/nordigen/connect/H',
        'https://co.example.com/enablebanking/connect/H',
      ],
    );
  });
}
