import 'package:drift/drift.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/domain/system_search/system_search_item.dart';

/// The one read behind the device's search index (docs/system-search.md
/// § How it works): one company's newest rows of one type, a page at a time,
/// and only the columns an item is built from. Never an amount, a note, an
/// email field, a phone number or an address: they are not even selected.
///
/// Every query is bound to one `company_id` (and the joined party's too), and
/// leaves out deleted rows.
class SystemSearchReads {
  SystemSearchReads(this._db);

  final AppDatabase _db;

  /// The Drift tables a pass reads, for its `tableUpdates` trigger.
  List<TableInfo<Table, Object?>> get tables => [
    _db.clients,
    _db.vendors,
    _db.invoices,
    _db.quotes,
    _db.credits,
    _db.purchaseOrders,
    _db.projects,
  ];

  Future<List<SystemSearchRow>> page(
    SystemSearchKind kind,
    String companyId, {
    required int limit,
    required int offset,
  }) async {
    final rows = await _db
        .customSelect(
          '${_sql(kind)} ORDER BY t.updated_at DESC, t.id LIMIT ? OFFSET ?',
          variables: [
            Variable.withString(companyId),
            Variable.withInt(limit),
            Variable.withInt(offset),
          ],
          readsFrom: {...tables},
        )
        .get();
    return [for (final r in rows) _row(kind, companyId, r)];
  }

  static String _sql(SystemSearchKind kind) => switch (kind) {
    SystemSearchKind.client =>
      'SELECT t.id, t.name, t.display_name, t.number, t.updated_at, '
          't.archived_at FROM clients t '
          'WHERE t.company_id = ? AND t.is_deleted = 0',
    SystemSearchKind.vendor =>
      'SELECT t.id, t.name, t.display_name, t.number, t.updated_at, '
          't.archived_at FROM vendors t '
          'WHERE t.company_id = ? AND t.is_deleted = 0',
    SystemSearchKind.invoice => _billing('invoices', 'clients', 'client_id'),
    SystemSearchKind.quote => _billing('quotes', 'clients', 'client_id'),
    SystemSearchKind.credit => _billing('credits', 'clients', 'client_id'),
    SystemSearchKind.purchaseOrder => _billing(
      'purchase_orders',
      'vendors',
      'vendor_id',
    ),
    SystemSearchKind.project =>
      'SELECT t.id, t.name, t.number, t.updated_at, t.archived_at, '
          'p.name AS party_name, p.display_name AS party_display_name, '
          'p.number AS party_number FROM projects t '
          'LEFT JOIN clients p ON p.id = t.client_id '
          'AND p.company_id = t.company_id '
          'WHERE t.company_id = ? AND t.is_deleted = 0',
  };

  static String _billing(String table, String party, String partyColumn) =>
      'SELECT t.id, t.number, t.date, t.po_number, t.updated_at, '
      't.archived_at, p.name AS party_name, '
      'p.display_name AS party_display_name, p.number AS party_number '
      'FROM $table t '
      'LEFT JOIN $party p ON p.id = t.$partyColumn '
      'AND p.company_id = t.company_id '
      'WHERE t.company_id = ? AND t.is_deleted = 0';

  static SystemSearchRow _row(
    SystemSearchKind kind,
    String companyId,
    QueryRow r,
  ) {
    String text(String column) =>
        r.data.containsKey(column) ? (r.data[column] as String? ?? '') : '';
    return SystemSearchRow(
      kind: kind,
      companyId: companyId,
      id: r.read<String>('id'),
      name: text('name'),
      displayName: text('display_name'),
      number: text('number'),
      partyName: text('party_name'),
      partyDisplayName: text('party_display_name'),
      partyNumber: text('party_number'),
      date: text('date'),
      poNumber: text('po_number'),
      archived: r.data['archived_at'] != null,
      updatedAt: r.read<int>('updated_at'),
    );
  }
}
