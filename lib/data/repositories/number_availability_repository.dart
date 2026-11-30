import 'dart:async';

import 'package:logging/logging.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/number_lookup.dart';

final _log = Logger('NumberAvailabilityRepository');

/// Whether a number the user typed is already another record's — the check
/// an edit form runs before a save the server would refuse with "The number
/// has already been taken" (docs/form-fields.md § A number the server holds
/// unique is checked before the save).
///
/// The server's rule is `Rule::unique('<table>')->where('company_id', …)
/// ->ignore($id)` (the `Store*Request` / `Update*Request` of each entity
/// below): every record of the company counts, archived and soft-deleted
/// included, except the one being saved. So both halves look at every state:
///
/// - **Drift**, at once: any stored record of the company holding exactly the
///   value ([BaseEntityDao.anotherRecordHolds]).
/// - **The server**, when online: `GET /api/v1/invoices?number=INV-1
///   &status=active,archived,deleted&per_page=2` (and its twin for each
///   entity). Every entity's `number`
///   filter (and the client `id_number` one) is an exact
///   `where('<field>', $value)` (`app/Filters/*Filters.php`), and the
///   `status` list covers all three states (`QueryFilters::status`); two rows,
///   so the record being saved can't hide another.
///
/// Only a definite answer blocks a save: a lookup that can't reach the server
/// (offline, a timeout, an error) and finds nothing locally is
/// [NumberLookup.unknown], and the outbox's 422 stays the backstop.
class NumberAvailabilityRepository {
  NumberAvailabilityRepository({
    required this.db,
    required this.api,
    required this.connectivity,
    this.serverTimeout = const Duration(seconds: 4),
  });

  final AppDatabase db;
  final ApiClient api;
  final ConnectivityWatcher connectivity;
  final Duration serverTimeout;

  /// The collection path of each entity whose save the server refuses on a
  /// taken number, keyed by the outbox / edit-screen entity type name.
  static const Map<String, String> kCheckedPaths = {
    'invoice': '/api/v1/invoices',
    'quote': '/api/v1/quotes',
    'credit': '/api/v1/credits',
    'purchase_order': '/api/v1/purchase_orders',
    'recurring_invoice': '/api/v1/recurring_invoices',
    'payment': '/api/v1/payments',
    'client': '/api/v1/clients',
    'vendor': '/api/v1/vendors',
    'expense': '/api/v1/expenses',
    'recurring_expense': '/api/v1/recurring_expenses',
    'project': '/api/v1/projects',
    'task': '/api/v1/tasks',
  };

  /// Whether [entityType] has a unique number to check.
  static bool checks(String entityType) =>
      kCheckedPaths.containsKey(entityType);

  BaseEntityDao<dynamic, dynamic>? _daoFor(String entityType) =>
      switch (entityType) {
        'invoice' => db.invoiceDao,
        'quote' => db.quoteDao,
        'credit' => db.creditDao,
        'purchase_order' => db.purchaseOrderDao,
        'recurring_invoice' => db.recurringInvoiceDao,
        'payment' => db.paymentDao,
        'client' => db.clientDao,
        'vendor' => db.vendorDao,
        'expense' => db.expenseDao,
        'recurring_expense' => db.recurringExpenseDao,
        'project' => db.projectDao,
        'task' => db.taskDao,
        _ => null,
      };

  /// Whether [value] in [field] (`number`, or a client's `id_number`) is free
  /// for the record [recordId] of [entityType] — null for a new record. A
  /// `tmp_` id also excludes the real id its create landed under, and the
  /// reverse, so a record never collides with itself.
  Future<NumberLookup> lookup({
    required String companyId,
    required String entityType,
    required String field,
    required String value,
    String? recordId,
  }) async {
    final path = kCheckedPaths[entityType];
    final trimmed = value.trim();
    if (path == null || trimmed.isEmpty) return NumberLookup.free;
    final exclude = await _selfIds(recordId);
    final dao = _daoFor(entityType);
    if (dao != null &&
        await dao.anotherRecordHolds(
          companyId: companyId,
          column: field,
          value: trimmed,
          excludeIds: exclude,
        )) {
      return NumberLookup.taken;
    }
    if (!await connectivity.isOnline) return NumberLookup.unknown;
    try {
      final raw = await RequestScope(companyId)
          .run(
            () => api.getOneWithQuery(
              path,
              query: {
                field: trimmed,
                'status': 'active,archived,deleted',
                'page': '1',
                'per_page': '2',
              },
            ),
          )
          .timeout(serverTimeout);
      final data = raw is Map ? raw['data'] : null;
      if (data is! List) return NumberLookup.unknown;
      final others = data.whereType<Map<Object?, Object?>>().where(
        (row) => !exclude.contains('${row['id']}'),
      );
      return others.isEmpty ? NumberLookup.free : NumberLookup.taken;
    } catch (e) {
      // Offline after all, a timeout, a refusal: not an answer.
      _log.fine('Number check for $entityType $field skipped: $e');
      return NumberLookup.unknown;
    }
  }

  Future<Set<String>> _selfIds(String? recordId) async {
    if (recordId == null || recordId.isEmpty) return const {};
    final ids = {recordId};
    if (recordId.startsWith('tmp_')) {
      final real = await db.idRemapDao.resolveAnyType(recordId);
      if (real != null) ids.add(real);
    }
    return ids;
  }
}
