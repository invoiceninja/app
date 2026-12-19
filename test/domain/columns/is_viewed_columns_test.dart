import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/credit_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/purchase_order_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/purchase_order.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/domain/columns/column_cells.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/columns/credit_columns.dart';
import 'package:admin/domain/columns/invoice_columns.dart';
import 'package:admin/domain/columns/purchase_order_columns.dart';
import 'package:admin/domain/columns/quote_columns.dart';

/// The Is Viewed column on the four emailed billing lists — `is_viewed`, the
/// id React and admin-portal store, so a saved layout carries over.
///
/// "Viewed" is any invitation carrying a `viewed_date` (React's
/// `resourceViewedAt`, admin-portal's `isViewed`), whatever the status: an
/// invoice opened and then paid stays viewed although its pill reads Paid.

/// The wire JSON of a document whose invitations carry [viewed] as their
/// `viewed_date`s.
Map<String, dynamic> _doc({
  required String id,
  required String statusId,
  List<String> viewed = const [],
}) => {
  'id': id,
  'status_id': statusId,
  'invitations': [
    for (var n = 0; n < viewed.length; n++)
      {'id': '$id-inv$n', 'viewed_date': viewed[n]},
  ],
};

class _Case {
  _Case(this.label, this.column, this.cell, this.value, {required this.viewed});

  final String label;
  final ColumnDefinition<Object?> column;
  final Widget Function(BuildContext context) cell;
  final String? value;
  final bool viewed;
}

_Case _caseFor<T>(
  String label,
  List<ColumnDefinition<T>> registry,
  T entity, {
  required bool viewed,
}) {
  final matches = registry.where((c) => c.id == 'is_viewed').toList();
  expect(matches, hasLength(1), reason: '$label has no is_viewed column');
  final column = matches.single;
  return _Case(
    label,
    column,
    (context) => column.cellBuilder(entity, context),
    column.valueBuilder?.call(entity),
    viewed: viewed,
  );
}

List<_Case> _cases() {
  const seen = '2026-11-02 10:15:00';
  return [
    _caseFor(
      'invoice, never opened',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(_doc(id: 'i1', statusId: '2', viewed: ['', ''])),
      ),
      viewed: false,
    ),
    _caseFor(
      'invoice, one of two contacts opened it',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(_doc(id: 'i2', statusId: '2', viewed: ['', seen])),
      ),
      viewed: true,
    ),
    // The pill reads Paid; the column still says the client opened it.
    _caseFor(
      'invoice, opened then paid',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(_doc(id: 'i3', statusId: '4', viewed: [seen])),
      ),
      viewed: true,
    ),
    _caseFor(
      'quote, never opened',
      kAllQuoteColumns,
      Quote.fromApi(QuoteApi.fromJson(_doc(id: 'q1', statusId: '2'))),
      viewed: false,
    ),
    // Approved, so the pill no longer reads Viewed.
    _caseFor(
      'quote, opened then approved',
      kAllQuoteColumns,
      Quote.fromApi(
        QuoteApi.fromJson(_doc(id: 'q2', statusId: '3', viewed: [seen])),
      ),
      viewed: true,
    ),
    _caseFor(
      'credit, never opened',
      kAllCreditColumns,
      Credit.fromApi(CreditApi.fromJson(_doc(id: 'c1', statusId: '2'))),
      viewed: false,
    ),
    _caseFor(
      'credit, opened then applied',
      kAllCreditColumns,
      Credit.fromApi(
        CreditApi.fromJson(_doc(id: 'c2', statusId: '4', viewed: [seen])),
      ),
      viewed: true,
    ),
    _caseFor(
      'purchase order, never opened',
      kAllPurchaseOrderColumns,
      PurchaseOrder.fromApi(
        PurchaseOrderApi.fromJson(_doc(id: 'p1', statusId: '2')),
      ),
      viewed: false,
    ),
    _caseFor(
      'purchase order, opened then accepted',
      kAllPurchaseOrderColumns,
      PurchaseOrder.fromApi(
        PurchaseOrderApi.fromJson(
          _doc(id: 'p2', statusId: '3', viewed: [seen]),
        ),
      ),
      viewed: true,
    ),
  ];
}

void main() {
  testWidgets('Is Viewed reads Yes once any contact opened the document', (
    tester,
  ) async {
    final cases = _cases();
    expect(cases, hasLength(9));

    for (final c in cases) {
      expect(c.column.labelKey, 'is_viewed', reason: c.label);
      // Derived from the invitations in the payload: no Drift column to
      // order by, so the header must not be a sort control.
      expect(c.column.sortable, isFalse, reason: c.label);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          home: Scaffold(body: Builder(builder: c.cell)),
        ),
      );
      // No Localization in scope, so `tr` returns the key.
      expect(
        tester.widget<CellText>(find.byType(CellText)).value,
        c.viewed ? 'yes' : 'no',
        reason: c.label,
      );
      // Only a viewed row offers a copy value, as every `colFlag` column.
      expect(c.value, c.viewed ? 'true' : isNull, reason: c.label);
    }
  });
}
