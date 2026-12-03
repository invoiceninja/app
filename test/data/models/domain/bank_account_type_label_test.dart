import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/bank_account_api_model.dart';
import 'package:admin/data/models/domain/bank_account.dart';

import '../../../_localization_helper.dart';

void main() {
  final l = bundledLocalization();
  String label(String wire) => l.lookup(labelKeyForAccountType(wire));

  test('Yodlee containers render as words, never camelCase', () {
    expect(label('creditCard'), 'Credit Card');
    expect(label('CREDITCARD'), 'Credit Card');
    expect(label('bank'), 'Bank');
    expect(label('investment'), 'Investment');
    expect(label('insurance'), 'Insurance');
    expect(label('loan'), 'Loan');
    expect(label('reward'), 'Rewards');
    expect(label('bill'), 'Bill');
    expect(label('realEstate'), 'Real Estate');
    expect(label('otherAssets'), 'Other assets');
    expect(label('otherLiabilities'), 'Other liabilities');
  });

  test('an unknown type is shown as sent', () {
    expect(label('brokerage'), 'brokerage');
  });

  test('Enable Banking cash account types (ISO 20022) render as words', () {
    expect(label('CACC'), 'Checking');
    expect(label('SVGS'), 'Savings');
    expect(label('CARD'), 'Credit Card');
    expect(label('CASH'), 'Cash');
    expect(label('LOAN'), 'Loan');
    expect(label('OTHR'), 'Other');
    expect(label('TRAN'), 'Checking');
    // Any other four-capital ISO code reads Other, never the code.
    expect(label('SLRY'), 'Other');
    expect(label('MOMA'), 'Other');
  });

  group('labelKeyForProvider', () {
    String provider(String wire) => l.lookup(labelKeyForProvider(wire));

    test('each provider by name, whatever the spelling', () {
      expect(provider('YODLEE'), 'Yodlee');
      expect(provider('NORDIGEN'), 'GoCardless');
      expect(provider('ENABLEBANKING'), 'Enable Banking');
      // The server's fallback `provider_name` for Enable Banking.
      expect(provider('EnableBanking'), 'Enable Banking');
    });

    test('blank is Manual; anything else is shown as sent', () {
      expect(provider(''), 'Manual');
      expect(provider('ING NL'), 'ING NL');
    });
  });

  group('labelKeyForBankStatus', () {
    BankAccount account({
      String status = '',
      String integrationType = kBankIntegrationEnableBanking,
      bool disabledUpstream = false,
    }) => BankAccount.fromApi(
      BankAccountApi(
        bankAccountStatus: status,
        integrationType: integrationType,
        disabledUpstream: disabledUpstream,
      ),
    );
    String? status(BankAccount a) {
      final key = labelKeyForBankStatus(a);
      return key == null ? null : l.lookup(key);
    }

    test('provider statuses render as words', () {
      expect(status(account(status: 'READY')), 'Active');
      expect(status(account(status: 'EXPIRED')), 'Expired');
      expect(status(account(status: 'CLOSED')), 'Closed');
      expect(status(account(status: 'CANCELLED')), 'Cancelled');
      expect(status(account(status: 'REVOKED')), 'Revoked');
      expect(status(account(status: 'INVALID')), 'Invalid');
      expect(
        status(account(status: 'ACTIVE', integrationType: 'YODLEE')),
        'Active',
      );
    });

    test('an unknown status is shown as sent', () {
      expect(
        status(account(status: 'SUSPENDED', integrationType: 'NORDIGEN')),
        'SUSPENDED',
      );
    });

    test('a connected Enable Banking account with no status yet is waiting '
        'for its first sync', () {
      expect(status(account()), 'Waiting for first sync');
    });

    test('a blank status says nothing anywhere else', () {
      expect(status(account(integrationType: 'NORDIGEN')), isNull);
      expect(status(account(integrationType: '')), isNull);
      expect(status(account(disabledUpstream: true)), isNull);
    });
  });
}
