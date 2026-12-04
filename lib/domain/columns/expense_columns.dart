import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/router.dart';
import 'package:admin/data/db/dao/expense_dao.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/columns/column_cells.dart';
import 'package:admin/domain/columns/column_factories.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/columns/custom_field_columns.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/category_name_label.dart';
import 'package:admin/ui/core/widgets/client_name_label.dart';
import 'package:admin/ui/core/widgets/invoice_name_label.dart';
import 'package:admin/ui/core/widgets/vendor_name_label.dart';
import 'package:admin/ui/features/expenses/widgets/expense_status_pill.dart';
import 'package:admin/ui/features/projects/widgets/project_name_label.dart';

typedef ExpenseColumn = ColumnDefinition<Expense>;

/// Default visible columns for the Expense list. Mirrors the React admin
/// client's default column registry: status, number, vendor, client, date,
/// amount, public notes.
const List<String> kDefaultExpenseColumns = <String>[
  ExpenseFieldIds.status,
  ExpenseFieldIds.number,
  ExpenseFieldIds.vendorId,
  ExpenseFieldIds.clientId,
  ExpenseFieldIds.date,
  ExpenseFieldIds.amount,
  ExpenseFieldIds.publicNotes,
];

final List<ExpenseColumn> kAllExpenseColumns = <ExpenseColumn>[
  // Display-only column. `calculated_status_id` is a domain getter, not a
  // denormalized Drift column — do not add it to the list screen's
  // `sortOptions` or `ExpenseDao._sortExpression` will throw.
  ExpenseColumn(
    id: ExpenseFieldIds.status,
    labelKey: 'status',
    sortable: false,
    width: 110,
    cellBuilder: (e, _) => ExpenseStatusPill(statusId: e.calculatedStatusId),
    valueBuilder: (e) => e.calculatedStatusId,
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.number,
    labelKey: 'number',
    width: 120,
    cellBuilder: (e, ctx) => cellLink(
      ctx,
      e.number,
      bold: true,
      onTap: () => goEntityFullDetail(ctx, '/expenses', e.id),
    ),
    valueBuilder: (e) => cellNonZeroString(e.number),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.vendorId,
    labelKey: 'vendor',
    width: 180,
    cellBuilder: (e, _) => e.vendorId.isEmpty
        ? cellEmpty()
        : VendorNameLabel(vendorId: e.vendorId, link: true),
    valueBuilder: (e) => cellNonZeroString(e.vendorId),
    copiesCellName: true,
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.clientId,
    labelKey: 'client',
    width: 180,
    cellBuilder: (e, _) => e.clientId.isEmpty
        ? cellEmpty()
        : ClientNameLabel(clientId: e.clientId, link: true),
    valueBuilder: (e) => cellNonZeroString(e.clientId),
    copiesCellName: true,
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.projectId,
    labelKey: 'project',
    width: 160,
    cellBuilder: (e, _) => e.projectId.isEmpty
        ? cellEmpty()
        : ProjectNameLabel(projectId: e.projectId, link: true),
    valueBuilder: (e) => cellNonZeroString(e.projectId),
    copiesCellName: true,
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.categoryId,
    labelKey: 'category',
    width: 160,
    cellBuilder: (e, _) => e.categoryId.isEmpty
        ? cellEmpty()
        : CategoryNameLabel(categoryId: e.categoryId, link: true),
    valueBuilder: (e) => cellNonZeroString(e.categoryId),
    copiesCellName: true,
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.date,
    labelKey: 'date',
    width: 120,
    cellBuilder: (e, ctx) =>
        e.date == null ? cellEmpty() : cellDate(e.date!.toDateTime(), ctx),
    valueBuilder: (e) => e.date?.toIso(),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.paymentDate,
    labelKey: 'payment_date',
    width: 130,
    cellBuilder: (e, ctx) => e.paymentDate == null
        ? cellEmpty()
        : cellDate(e.paymentDate!.toDateTime(), ctx),
    valueBuilder: (e) => e.paymentDate?.toIso(),
  ),
  // The type's name, through the company's own names for types
  // (`paymentTypeLabel`), as the payment list's Type column shows it.
  ExpenseColumn(
    id: ExpenseFieldIds.paymentType,
    labelKey: 'payment_type',
    width: 140,
    cellBuilder: (e, ctx) => cellPaymentType(ctx, e.paymentTypeId),
    valueBuilder: (e) => cellNonZeroString(e.paymentTypeId),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.transactionReference,
    labelKey: 'transaction_reference',
    width: 180,
    cellBuilder: (e, _) => cellText(e.transactionReference),
    valueBuilder: (e) => cellNonZeroString(e.transactionReference),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.amount,
    labelKey: 'amount',
    width: 130,
    align: ColumnAlign.end,
    cellBuilder: (e, context) =>
        cellMoney(e.grossAmount, context, currencyId: e.currencyId),
    valueBuilder: (e) => cellMoneyValue(e.grossAmount),
  ),
  // Before tax: React's `calculateExpenseExclusiveAmount`.
  ExpenseColumn(
    id: ExpenseFieldIds.netAmount,
    labelKey: 'net_amount',
    width: 130,
    align: ColumnAlign.end,
    cellBuilder: (e, context) =>
        cellMoney(e.netAmount, context, currencyId: e.currencyId),
    valueBuilder: (e) => cellMoneyValue(e.netAmount),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.invoiceId,
    labelKey: 'invoice',
    width: 130,
    cellBuilder: (e, _) => e.invoiceId.isEmpty
        ? cellEmpty()
        : InvoiceNameLabel(invoiceId: e.invoiceId, link: true),
    valueBuilder: (e) => cellNonZeroString(e.invoiceId),
    copiesCellName: true,
  ),
  // Link to the source bank transaction. Display-only (not a Drift column /
  // sort option) — renders a "View" link, matching the React admin client.
  ExpenseColumn(
    id: ExpenseFieldIds.transactionId,
    labelKey: 'transaction',
    sortable: false,
    width: 110,
    cellBuilder: (e, ctx) => e.transactionId.isEmpty
        ? cellEmpty()
        : cellLink(
            ctx,
            ctx.tr('view'),
            onTap: () =>
                goEntityFullDetail(ctx, '/transactions', e.transactionId),
          ),
    valueBuilder: (e) => cellNonZeroString(e.transactionId),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.currencyId,
    labelKey: 'currency',
    width: 100,
    cellBuilder: (e, ctx) => cellCurrency(ctx, e.currencyId),
    valueBuilder: (e) => cellNonZeroString(e.currencyId),
  ),
  // Zero is the legacy "no conversion" value, so it reads as nothing.
  ExpenseColumn(
    id: ExpenseFieldIds.exchangeRate,
    labelKey: 'exchange_rate',
    width: 120,
    align: ColumnAlign.end,
    cellBuilder: (e, _) => _decCell(e.exchangeRate),
    valueBuilder: (e) => _decValue(e.exchangeRate),
  ),
  colFlag<Expense>(
    ExpenseFieldIds.shouldBeInvoiced,
    (e) => e.shouldBeInvoiced,
    labelKey: 'should_be_invoiced',
    width: 150,
  ),
  ..._taxColumns,
  // Display-only columns. `public_notes` / `private_notes` live only in the
  // `payload` JSON — they aren't denormalized Drift columns. Adding them to
  // the list screen's `sortOptions` would make `ExpenseDao._sortExpression`
  // throw. Lift them into `expenses_table.dart` first if sorting is needed.
  ExpenseColumn(
    id: ExpenseFieldIds.publicNotes,
    labelKey: 'public_notes',
    sortable: false,
    width: 240,
    cellBuilder: (e, _) =>
        e.publicNotes.isEmpty ? cellEmpty() : cellText(e.publicNotes),
    valueBuilder: (e) => cellNonZeroString(e.publicNotes),
  ),
  ExpenseColumn(
    id: ExpenseFieldIds.privateNotes,
    labelKey: 'private_notes',
    sortable: false,
    width: 240,
    cellBuilder: (e, _) =>
        e.privateNotes.isEmpty ? cellEmpty() : cellText(e.privateNotes),
    valueBuilder: (e) => cellNonZeroString(e.privateNotes),
  ),
  colUpdatedAt<Expense>(ExpenseFieldIds.updatedAt, (e) => e.updatedAt),
  // The company's own labels ('Region'), type-aware values and the
  // hiding of unconfigured slots are applied by
  // `decorateCustomFieldColumns` — see `custom_field_columns.dart`.
  ...customFieldColumns<Expense>(
    prefix: 'expense',
    ids: const [
      ExpenseFieldIds.customValue1,
      ExpenseFieldIds.customValue2,
      ExpenseFieldIds.customValue3,
      ExpenseFieldIds.customValue4,
    ],
    values: [
      (e) => e.customValue1,
      (e) => e.customValue2,
      (e) => e.customValue3,
      (e) => e.customValue4,
    ],
  ),
  // ── Standard record metadata ──────────────────────────────────────────
  // Shared across every entity list; see `column_factories.dart`. Created /
  // archived / deleted are real Drift columns and sort; state, documents and
  // the two user columns are derived or payload-only and don't.
  colUserName<Expense>(
    ExpenseFieldIds.assignedUserId,
    (e) => e.assignedUserId,
    labelKey: 'assigned_user',
    sortable: false,
  ),
  colCreatedAt<Expense>(ExpenseFieldIds.createdAt, (e) => e.createdAt),
  colArchivedAt<Expense>(ExpenseFieldIds.archivedAt, (e) => e.archivedAt),
  colEntityState<Expense>(
    ExpenseFieldIds.entityState,
    archivedAt: (e) => e.archivedAt,
    isDeleted: (e) => e.isDeleted,
  ),
  colFlag<Expense>(
    ExpenseFieldIds.isDeleted,
    (e) => e.isDeleted,
    labelKey: 'is_deleted',
  ),
  colDocumentsCount<Expense>(
    ExpenseFieldIds.documents,
    (e) => e.documents.length,
  ),
  // Created by. `labelKey: 'user'` — NOT `created_by`, which is
  // "Created by :name" and would leak the raw placeholder.
  colUserName<Expense>(
    ExpenseFieldIds.userId,
    (e) => e.userId,
    labelKey: 'user',
  ),
  // Attached tags. Display-only (not a sortable Drift column).
  colTags<Expense>(ExpenseFieldIds.tagIds, 'expense', (e) => e.tagIds),
];

final Map<String, ExpenseColumn> expenseColumnsById = {
  for (final c in kAllExpenseColumns) c.id: c,
};

/// Tax Name / Rate 1-3, as the product list shows them.
final List<ExpenseColumn> _taxColumns = [
  for (final (n, nameId, rateId, name, rate)
      in <
        (
          int,
          String,
          String,
          String Function(Expense),
          Decimal Function(Expense),
        )
      >[
        (
          1,
          ExpenseFieldIds.taxName1,
          ExpenseFieldIds.taxRate1,
          (e) => e.taxName1,
          (e) => e.taxRate1,
        ),
        (
          2,
          ExpenseFieldIds.taxName2,
          ExpenseFieldIds.taxRate2,
          (e) => e.taxName2,
          (e) => e.taxRate2,
        ),
        (
          3,
          ExpenseFieldIds.taxName3,
          ExpenseFieldIds.taxRate3,
          (e) => e.taxName3,
          (e) => e.taxRate3,
        ),
      ]) ...[
    ExpenseColumn(
      id: nameId,
      labelKey: 'tax_name$n',
      width: 130,
      cellBuilder: (e, _) => cellText(name(e)),
      valueBuilder: (e) => cellNonZeroString(name(e)),
    ),
    ExpenseColumn(
      id: rateId,
      labelKey: 'tax_rate$n',
      width: 90,
      align: ColumnAlign.end,
      cellBuilder: (e, _) =>
          rate(e) == Decimal.zero ? cellEmpty() : cellText('${rate(e)}%'),
      valueBuilder: (e) => _decValue(rate(e)),
    ),
  ],
];

Widget _decCell(Decimal v) =>
    v == Decimal.zero ? cellEmpty() : cellText(v.toString());

String? _decValue(Decimal v) => v == Decimal.zero ? null : v.toString();
