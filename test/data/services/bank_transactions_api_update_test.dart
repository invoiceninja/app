import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/bank_transactions_api.dart';
import 'package:admin/data/services/password_cache.dart';

/// `docs/expense-review-inbox.md` § A transaction save never sends its link.
void main() {
  const links = ['expense_id', 'vendor_id', 'ninja_category_id'];
  late List<http.Request> sent;
  late BankTransactionsApi api;

  final linked = const BankTransactionApi(
    id: 'tx_1',
    description: 'Coffee',
    amount: '12.5',
    date: '2026-12-20',
    baseType: kTransactionTypeDebit,
    statusId: kTransactionStatusConverted,
    bankIntegrationId: 'bank_1',
    expenseId: 'exp_x,exp_y',
    vendorId: 'ven_x',
    ninjaCategoryId: 'cat_x',
    updatedAt: 1700000000,
  );

  setUp(() {
    sent = [];
    api = BankTransactionsApi(
      ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          const ApiCredentials(baseUrl: 'https://test', token: 't'),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: MockClient((req) async {
          sent.add(req);
          final many = req.url.path.endsWith('/match');
          return http.Response(
            jsonEncode({
              'data': many ? [linked.toJson()] : linked.toJson(),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
  });

  Map<String, dynamic> body() =>
      jsonDecode(sent.single.body) as Map<String, dynamic>;

  test('an edit leaves the link out, whatever its queued row holds: one queued '
      'by an older version has it in its body', () async {
    final payload = BankTransaction.fromApi(
      linked,
    ).toApiJson(preserveTempId: true);
    expect(payload.keys, containsAll(links));
    final before = Map.of(payload);

    final item = await api.update(
      id: 'tx_1',
      payload: payload,
      idempotencyKey: 'k',
    );

    expect(sent.single.method, 'PUT');
    for (final key in links) {
      expect(body(), isNot(contains(key)));
    }
    expect(body(), {
      for (final MapEntry(:key, :value) in before.entries)
        if (!links.contains(key)) key: value,
    });
    // The row's own payload is not changed, and the answer keeps the link.
    expect(payload, before);
    expect(item.data.expenseId, 'exp_x,exp_y');
  });

  test('a create sends its body whole', () async {
    final payload = BankTransaction.fromApi(linked).toApiJson();
    await api.create(payload: payload, idempotencyKey: 'k');
    expect(sent.single.method, 'POST');
    expect(body(), payload);
  });

  test('linking on purpose still names the expense', () async {
    await api.match(
      transactions: [
        {'id': 'tx_1', 'expense_id': 'exp_x'},
      ],
      idempotencyKey: 'k',
    );
    expect(sent.single.url.path, '/api/v1/bank_transactions/match');
    expect(body(), {
      'transactions': [
        {'id': 'tx_1', 'expense_id': 'exp_x'},
      ],
    });
  });
}
