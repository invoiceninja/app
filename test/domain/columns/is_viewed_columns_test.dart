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
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/columns/column_cells.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/columns/credit_columns.dart';
import 'package:admin/domain/columns/invoice_columns.dart';
import 'package:admin/domain/columns/purchase_order_columns.dart';
import 'package:admin/domain/columns/quote_columns.dart';
import 'package:admin/ui/core/widgets/cell_copy_hover.dart';
import 'package:admin/ui/core/widgets/formatter_scope.dart';
import 'package:admin/utils/formatting.dart';

/// The Is Viewed column on the four emailed billing lists — `is_viewed`, the
/// id React and admin-portal store, so a saved layout carries over.
///
/// As React's cell: the date a contact opened the document, in the company's
/// date format, else "No". The date is the one React's `resourceViewedAt`
/// picks — the last viewed invitation in the order the server lists them, not
/// the newest — whatever the status: an invoice opened and then paid still
/// shows the date although its pill reads Paid. Purchase orders have no React
/// column and read the same.

/// The company's date format. Not a US or ISO pattern, so a cell that skipped
/// the `Formatter` (a raw ISO, the locale's `MMM d, yyyy`) fails.
final _formatter = Formatter(
  settings: CompanyFormatSettings.fallback, // date_format_id '5'
  currencies: const {},
  countries: const {},
  dateFormats: const {'5': DatetimeFormat(id: '5', format: 'dd/MM/yyyy')},
);

/// The wire JSON of a document whose invitations carry [viewed] as their
/// `viewed_date`s, in that order.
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
  _Case(this.label, this.column, this.cell, {required this.shows});

  final String label;
  final ColumnDefinition<Object?> column;
  final Widget Function(BuildContext context) cell;

  /// The cell's text: a formatted date, or the `no` key (no Localization in
  /// scope, so `tr` returns the key).
  final String shows;
}

_Case _caseFor<T>(
  String label,
  List<ColumnDefinition<T>> registry,
  T entity, {
  required String shows,
}) {
  final matches = registry.where((c) => c.id == 'is_viewed').toList();
  expect(matches, hasLength(1), reason: '$label has no is_viewed column');
  final column = matches.single;
  return _Case(
    label,
    column,
    (context) => column.cellBuilder(entity, context),
    shows: shows,
  );
}

List<_Case> _cases() {
  const seen = '2026-11-02 10:15:00';
  const shown = '02/11/2026';
  return [
    _caseFor(
      'invoice, never opened',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(_doc(id: 'i1', statusId: '2', viewed: ['', ''])),
      ),
      shows: 'no',
    ),
    _caseFor(
      'invoice, one of two contacts opened it',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(_doc(id: 'i2', statusId: '2', viewed: ['', seen])),
      ),
      shows: shown,
    ),
    // React keeps the last viewed invitation in list order: the second
    // contact's earlier view wins over the first's newer one, and a third
    // who never opened it changes nothing.
    _caseFor(
      'invoice, two contacts opened it',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(
          _doc(
            id: 'i3',
            statusId: '2',
            viewed: ['2026-11-20 09:00:00', seen, ''],
          ),
        ),
      ),
      shows: shown,
    ),
    // The pill reads Paid; the column still says when the client opened it.
    _caseFor(
      'invoice, opened then paid',
      kAllInvoiceColumns,
      Invoice.fromApi(
        InvoiceApi.fromJson(_doc(id: 'i4', statusId: '4', viewed: [seen])),
      ),
      shows: shown,
    ),
    _caseFor(
      'quote, never opened',
      kAllQuoteColumns,
      Quote.fromApi(QuoteApi.fromJson(_doc(id: 'q1', statusId: '2'))),
      shows: 'no',
    ),
    // Approved, so the pill no longer reads Viewed.
    _caseFor(
      'quote, opened then approved',
      kAllQuoteColumns,
      Quote.fromApi(
        QuoteApi.fromJson(_doc(id: 'q2', statusId: '3', viewed: [seen])),
      ),
      shows: shown,
    ),
    _caseFor(
      'quote, two contacts opened it',
      kAllQuoteColumns,
      Quote.fromApi(
        QuoteApi.fromJson(
          _doc(id: 'q3', statusId: '2', viewed: ['2026-11-20 09:00:00', seen]),
        ),
      ),
      shows: shown,
    ),
    _caseFor(
      'credit, never opened',
      kAllCreditColumns,
      Credit.fromApi(CreditApi.fromJson(_doc(id: 'c1', statusId: '2'))),
      shows: 'no',
    ),
    _caseFor(
      'credit, opened then applied',
      kAllCreditColumns,
      Credit.fromApi(
        CreditApi.fromJson(_doc(id: 'c2', statusId: '4', viewed: [seen])),
      ),
      shows: shown,
    ),
    _caseFor(
      'purchase order, never opened',
      kAllPurchaseOrderColumns,
      PurchaseOrder.fromApi(
        PurchaseOrderApi.fromJson(_doc(id: 'p1', statusId: '2')),
      ),
      shows: 'no',
    ),
    _caseFor(
      'purchase order, opened then accepted',
      kAllPurchaseOrderColumns,
      PurchaseOrder.fromApi(
        PurchaseOrderApi.fromJson(
          _doc(id: 'p2', statusId: '3', viewed: [seen]),
        ),
      ),
      shows: shown,
    ),
  ];
}

void main() {
  testWidgets(
    'Is Viewed shows the date React picks, in the company format, or No',
    (tester) async {
      final cases = _cases();
      expect(cases, hasLength(11));

      for (final c in cases) {
        expect(c.column.labelKey, 'is_viewed', reason: c.label);
        // Derived from the invitations in the payload: no Drift column to
        // order by, so the header must not be a sort control.
        expect(c.column.sortable, isFalse, reason: c.label);
        // The copy icon copies what the cell shows, not the raw wire value.
        expect(c.column.copiesCellName, isTrue, reason: c.label);

        final copied = CellCopyName();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildInTheme(InTheme.light),
            home: Scaffold(
              body: FormatterScope(
                formatter: _formatter,
                child: CellCopyNameScope(
                  name: copied,
                  child: Builder(builder: c.cell),
                ),
              ),
            ),
          ),
        );
        expect(
          tester.widget<CellText>(find.byType(CellText)).value,
          c.shows,
          reason: c.label,
        );
        // The shown date is the copy value; "No" offers nothing, as on every
        // Yes / No column.
        expect(
          copied.value,
          c.shows == 'no' ? isNull : c.shows,
          reason: c.label,
        );
      }
    },
  );
}
