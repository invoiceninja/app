import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/sync/mutation.dart';

/// What queued transaction changes have spoken for
/// (docs/expense-review-inbox.md § A queued link is a claim, not a
/// projection).
void main() {
  BankLinkClaimRow row(
    MutationKind kind,
    String entityId,
    Map<String, dynamic> payload,
  ) => (
    mutationKind: kind.wireName,
    entityId: entityId,
    payload: jsonEncode(payload),
  );

  test('a link claims its transaction and every expense it names', () {
    final claims = bankLinkClaimsOf([
      row(MutationKind.linkToExpense, 'tx_1', {
        kCheckLinkFirstPayloadKey: true,
        'transactions': [
          {'id': 'tx_1', 'expense_id': 'e_1,e_2'},
        ],
      }),
    ]);
    expect(claims.transactionIds, {'tx_1'});
    expect(claims.expenseIds, {'e_1', 'e_2'});
  });

  test('a bulk convert or unlink claims each transaction it lists, never '
      'its synthetic id', () {
    final claims = bankLinkClaimsOf([
      row(MutationKind.convertMatched, kBulkTransactionEntityId, {
        'ids': ['tx_1', 'tx_2'],
      }),
      row(MutationKind.unlinkTransaction, 'tx_3', {
        'ids': ['tx_3'],
      }),
      row(MutationKind.archive, 'tx_4', {}),
    ]);
    expect(claims.transactionIds, {'tx_1', 'tx_2', 'tx_3', 'tx_4'});
    expect(claims.expenseIds, isEmpty);
  });

  test('only the kinds asked for count, and an unreadable payload still '
      'claims its own transaction', () {
    final rows = [
      row(MutationKind.unlinkTransaction, 'tx_1', {
        'ids': ['tx_1'],
      }),
      (
        mutationKind: MutationKind.matchToExpense.wireName,
        entityId: 'tx_2',
        payload: '{not json',
      ),
      row(MutationKind.update, 'tx_3', {'id': 'tx_3'}),
    ];
    expect(bankLinkClaimsOf(rows).transactionIds, {'tx_1', 'tx_2'});
    expect(
      bankLinkClaimsOf(rows, kinds: kTransactionConversionKinds).transactionIds,
      {'tx_2'},
    );
    expect(bankLinkClaimsOf(const []), BankLinkClaims.none);
  });
}
