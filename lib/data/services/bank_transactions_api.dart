import 'package:admin/data/models/api/bank_transaction_api_model.dart';
import 'package:admin/data/services/base_entity_api.dart';

/// Concrete API for `/api/v1/bank_transactions`. Adds the four `match`
/// variants and the two non-standard bulk actions
/// (`convert_matched`, `unlink`) on top of the base CRUD.
class BankTransactionsApi
    extends BaseEntityApi<BankTransactionListApi, BankTransactionItemApi> {
  BankTransactionsApi(super.client);

  @override
  String get basePath => '/api/v1/bank_transactions';

  @override
  BankTransactionListApi parseList(Object json) =>
      BankTransactionListApi.fromJson(json as Map<String, dynamic>);

  @override
  BankTransactionItemApi parseItem(Object json) =>
      BankTransactionItemApi.fromJson(json as Map<String, dynamic>);

  /// What the transaction was turned into. The match and unlink routes own
  /// these; the edit form never changes them.
  static const _linkKeys = {'expense_id', 'vendor_id', 'ninja_category_id'};

  /// An edit leaves the link out: the server fills whatever is sent, so a
  /// copy older than the link would blank it, and `expense_id` is stored
  /// decoded, which no reader understands
  /// (docs/expense-review-inbox.md § A transaction save never sends its
  /// link). Done here, not when the row is queued, so an edit queued by an
  /// older version is covered too.
  @override
  Future<BankTransactionItemApi> update({
    required String id,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
    bool requiresPassword = false,
    Map<String, String>? query,
  }) => super.update(
    id: id,
    payload: {
      for (final MapEntry(:key, :value) in payload.entries)
        if (!_linkKeys.contains(key)) key: value,
    },
    idempotencyKey: idempotencyKey,
    requiresPassword: requiresPassword,
    query: query,
  );

  /// `POST /api/v1/bank_transactions/match` — match-action endpoint shared
  /// by four UI flows. The payload differs by direction + action:
  ///
  ///   * CREDIT, create payment from invoices: `{transactions: [{id,
  ///     invoice_ids: "id1,id2"}]}`
  ///   * CREDIT, link existing payment:        `{transactions: [{id,
  ///     payment_id}]}`
  ///   * DEBIT, create expense:                `{transactions: [{id,
  ///     vendor_id, ninja_category_id}]}`
  ///   * DEBIT, link existing expense:         `{transactions: [{id,
  ///     expense_id}]}`
  ///
  /// Returns the list envelope of updated transactions.
  Future<BankTransactionListApi> match({
    required List<Map<String, dynamic>> transactions,
    required String idempotencyKey,
  }) async {
    final raw = await client.mutate(
      method: 'POST',
      path: '$basePath/match',
      idempotencyKey: idempotencyKey,
      body: {'transactions': transactions},
    );
    return parseList(raw as Object);
  }

  /// `POST /api/v1/bank_transactions/bulk` — non-standard bulk actions.
  /// `action` is one of `convert_matched` or `unlink` (the standard
  /// archive/restore/delete go through the registry's bulk plumbing).
  Future<BankTransactionListApi> bulkAction({
    required String action,
    required List<String> ids,
    required String idempotencyKey,
  }) async {
    final raw = await client.mutate(
      method: 'POST',
      path: '$basePath/bulk',
      idempotencyKey: idempotencyKey,
      body: {'action': action, 'ids': ids},
    );
    return parseList(raw as Object);
  }
}
