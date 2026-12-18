import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/columns/bank_transaction_columns.dart';
import 'package:admin/domain/columns/client_columns.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/columns/credit_columns.dart';
import 'package:admin/domain/columns/expense_columns.dart';
import 'package:admin/domain/columns/invoice_columns.dart';
import 'package:admin/domain/columns/payment_columns.dart';
import 'package:admin/domain/columns/product_columns.dart';
import 'package:admin/domain/columns/project_columns.dart';
import 'package:admin/domain/columns/purchase_order_columns.dart';
import 'package:admin/domain/columns/quote_columns.dart';
import 'package:admin/domain/columns/recurring_expense_columns.dart';
import 'package:admin/domain/columns/recurring_invoice_columns.dart';
import 'package:admin/domain/columns/task_columns.dart';
import 'package:admin/domain/columns/vendor_columns.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/server_list_sort.dart';

void main() {
  test('an expense list sorted oldest first pages by date ascending', () {
    // ExpenseFilters orders nothing by id, so there is no tie-break.
    expect(serverSortParams(EntityType.expense, 'date', ascending: true), {
      'sort[0]': 'date|asc',
    });
  });

  test(
    'where the server orders by id, it breaks ties so no row is skipped',
    () {
      expect(serverSortParams(EntityType.invoice, 'amount', ascending: false), {
        'sort[0]': 'amount|desc',
        'sort[1]': 'id|desc',
      });
    },
  );

  test('clients, vendors and projects page by name, then id', () {
    for (final type in [
      EntityType.client,
      EntityType.vendor,
      EntityType.project,
    ]) {
      expect(serverSortParams(type, 'name', ascending: true), {
        'sort[0]': 'name|asc',
        'sort[1]': 'id|asc',
      }, reason: type.name);
    }
  });

  test("archived is the server's soft-delete column", () {
    expect(
      serverSortParams(EntityType.quote, 'archived_at', ascending: true),
      containsPair('sort[0]', 'deleted_at|asc'),
    );
  });

  test('a client sorted by country or classification pages in that order', () {
    expect(
      serverSortParams(EntityType.client, 'country', ascending: true),
      containsPair('sort[0]', 'country_id|asc'),
    );
    expect(
      serverSortParams(EntityType.client, 'classification', ascending: false),
      containsPair('sort[0]', 'classification|desc'),
    );
  });

  test('a column the server orders differently stays local', () {
    for (final (type, column) in [
      // The server sorts by name, the device by id.
      (EntityType.expense, 'vendor_id'),
      // The device computes the status the list shows.
      (EntityType.invoice, 'status_id'),
      // The server orders the digits alone, the device the text.
      (EntityType.invoice, 'number'),
      (EntityType.expense, 'number'),
      // Blanks last both ways on the server, first ascending here.
      (EntityType.expense, 'payment_date'),
      // Not on ExpenseFilters' list: the server would fall back to id DESC.
      (EntityType.expense, 'created_at'),
      (EntityType.expense, 'tax_rate1'),
      (EntityType.recurringExpense, 'amount'),
      // Payload-only.
      (EntityType.expense, 'public_notes'),
      // The device orders a client's group by name, the server by id.
      (EntityType.client, 'group'),
    ]) {
      expect(
        serverSortParams(type, column, ascending: true),
        isEmpty,
        reason: '${type.name}.$column',
      );
    }
  });

  test('every mapped id is a sortable column of that list', () {
    final registries = <EntityType, Map<String, ColumnDefinition<Object?>>>{
      EntityType.invoice: invoiceColumnsById.cast(),
      EntityType.quote: quoteColumnsById.cast(),
      EntityType.credit: creditColumnsById.cast(),
      EntityType.purchaseOrder: purchaseOrderColumnsById.cast(),
      EntityType.recurringInvoice: recurringInvoiceColumnsById.cast(),
      EntityType.payment: paymentColumnsById.cast(),
      EntityType.expense: expenseColumnsById.cast(),
      EntityType.recurringExpense: recurringExpenseColumnsById.cast(),
      EntityType.client: clientColumnsById.cast(),
      EntityType.vendor: vendorColumnsById.cast(),
      EntityType.product: productColumnsById.cast(),
      EntityType.task: taskColumnsById.cast(),
      EntityType.project: projectColumnsById.cast(),
      EntityType.transaction: bankTransactionColumnsById.cast(),
    };
    final wrong = <String>[];
    for (final type in serverSortedEntities) {
      final columns = registries[type];
      expect(columns, isNotNull, reason: 'no registry for $type');
      for (final id in serverSortableColumnIds(type)) {
        final column = columns![id];
        if (column == null || !column.sortable) wrong.add('${type.name}.$id');
      }
    }
    expect(wrong, isEmpty);
  });
}
