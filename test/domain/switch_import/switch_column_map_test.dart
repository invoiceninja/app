import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/switch_import/switch_column_map.dart';
import 'package:admin/domain/switch_import/switch_import.dart';

import '_switch_fixtures.dart';

SwitchFileReading read(String name, String text) => readSwitchFile(
  fileName: name,
  bytes: Uint8List.fromList(utf8.encode(text)),
);

List<String> header(String csv) => csv.split('\n').first.split(',');

// The server's field lists (`app/Import/Definitions/*Map.php`
// `importable()`), as preimport answers them in `available`.
const clientFields = [
  'client.name', 'client.user_id', 'client.balance', 'client.paid_to_date', //
  'client.currency_id', 'client.website', 'client.private_notes',
  'client.industry_id', 'client.size_id', 'client.address1',
  'client.address2', 'client.city', 'client.state', 'client.postal_code',
  'client.country_id', 'client.custom_value1', 'client.custom_value2',
  'client.custom_value3', 'client.custom_value4', 'client.shipping_address1',
  'client.shipping_address2', 'client.shipping_city', 'client.shipping_state',
  'client.shipping_postal_code', 'client.shipping_country_id',
  'client.payment_terms', 'client.vat_number', 'client.id_number',
  'client.public_notes', 'client.phone', 'contact.first_name',
  'contact.last_name', 'contact.email', 'contact.phone',
  'contact.custom_value1', 'contact.custom_value2', 'contact.custom_value3',
  'contact.custom_value4', 'client.is_tax_exempt', 'client.classification',
];

const invoiceFields = [
  'invoice.number', 'invoice.user_id', 'invoice.amount', 'invoice.balance', //
  'client.name', 'invoice.discount', 'invoice.po_number', 'invoice.date',
  'invoice.due_date', 'invoice.terms', 'invoice.status',
  'invoice.public_notes', 'invoice.is_sent', 'invoice.private_notes',
  'invoice.uses_inclusive_taxes', 'invoice.tax_name1', 'invoice.tax_rate1',
  'invoice.tax_name2', 'invoice.tax_rate2', 'invoice.tax_name3',
  'invoice.tax_rate3', 'invoice.is_amount_discount', 'invoice.footer',
  'invoice.partial', 'invoice.partial_due_date', 'invoice.custom_value1',
  'invoice.custom_value2', 'invoice.custom_value3', 'invoice.custom_value4',
  'invoice.custom_surcharge1', 'invoice.custom_surcharge2',
  'invoice.custom_surcharge3', 'invoice.custom_surcharge4',
  'invoice.exchange_rate', 'payment.date', 'payment.amount',
  'payment.transaction_reference', 'item.quantity', 'item.cost',
  'item.product_key', 'item.notes', 'item.discount', 'item.is_amount_discount',
  'item.tax_name1', 'item.tax_rate1', 'item.tax_name2', 'item.tax_rate2',
  'item.tax_name3', 'item.tax_rate3', 'item.custom_value1',
  'item.custom_value2', 'item.custom_value3', 'item.custom_value4',
  'item.type_id', 'client.email', 'item.tax_id', 'item.product_cost',
];

const productFields = [
  'product.product_key', 'product.notes', 'product.cost', 'product.price', //
  'product.quantity', 'product.tax_name1', 'product.tax_rate1',
  'product.tax_name2', 'product.tax_rate2', 'product.tax_name3',
  'product.tax_rate3', 'product.custom_value1', 'product.custom_value2',
  'product.custom_value3', 'product.custom_value4', 'product.image_url',
  'product.in_stock_quantity', 'product.tax_category', 'product.max_quantity',
  'product.stock_notification', 'product.stock_notification_threshold',
];

const expenseFields = [
  'expense.vendor', 'expense.client', 'expense.project', 'expense.category', //
  'expense.amount', 'expense.currency', 'expense.date', 'expense.payment_type',
  'expense.payment_date', 'expense.transaction_reference',
  'expense.public_notes', 'expense.private_notes', 'expense.tax_name1',
  'expense.tax_rate1', 'expense.tax_name2', 'expense.tax_rate2',
  'expense.tax_name3', 'expense.tax_rate3', 'expense.uses_inclusive_taxes',
  'expense.payment_date', 'expense.custom_value1', 'expense.custom_value2',
  'expense.custom_value3', 'expense.custom_value4', 'expense.tax_amount1',
  'expense.tax_amount2', 'expense.tax_amount3', 'expense.exchange_rate',
  'expense.foreign_amount', 'expense.should_be_invoiced',
];

/// [columns] → the server's hint for each, as `setImportHints` would give
/// them for these headers: [byHeader] header → field, -1 for the rest.
List<int> hintsFor(
  List<String> columns,
  List<String> available,
  Map<String, String> byHeader,
) => [
  for (final c in columns)
    byHeader[c] == null ? -1 : available.indexOf(byHeader[c]!),
];

Map<String, String> named(List<String> columns, Map<int, String> map) => {
  for (final e in map.entries)
    if (e.value.isNotEmpty) columns[e.key]: e.value,
};

void main() {
  group('recognising Xero exports', () {
    test('contacts (its leading * dropped): a client a contact name', () {
      final r = read('Contacts.csv', xeroContacts);
      expect(r.kind, SwitchFileKind.xeroContacts);
      expect(r.kind!.generic, isTrue);
      expect(r.kind!.slot, 'client');
      expect(r.clients, 3);
    });

    test('invoices: one row a line; paid, credit notes, voided and taxed '
        'counted', () {
      final r = read('SalesInvoices.csv', xeroInvoices);
      expect(r.kind, SwitchFileKind.xeroInvoices);
      expect(r.kind!.slot, 'invoice');
      expect(r.invoices, 4);
      expect(r.lines, 5);
      expect(r.paid, 1);
      expect(r.creditNotes, 1);
      expect(r.voided, 1);
      expect(r.taxed, 1);
    });

    test('products and services', () {
      final r = read('InventoryItems.csv', xeroItems);
      expect(r.kind, SwitchFileKind.xeroItems);
      expect(r.kind!.slot, 'product');
      expect(r.products, 2);
    });

    test('Xero sends contacts, invoices and items through the generic CSV, '
        'none of them required', () {
      expect(SwitchSource.xero.isUpload, isTrue);
      expect(SwitchSource.xero.importType, isNull);
      expect(SwitchSource.xero.requiredKinds, isEmpty);
      expect(SwitchSource.xero.optionalKinds, [
        SwitchFileKind.xeroContacts,
        SwitchFileKind.xeroInvoices,
        SwitchFileKind.xeroItems,
      ]);
    });
  });

  group('FreshBooks items and expenses are never recognised by columns', () {
    test('a file like them is an unknown CSV with its rows counted', () {
      for (final csv in [freshbooksItemsLike, freshbooksExpensesLike]) {
        final r = read('export.csv', csv);
        expect(r.kind, isNull);
        expect(r.problem, SwitchFileProblem.unknownCsv);
        expect(r.rows, greaterThan(0));
      }
    });

    test('the user may say which, and its rows are then the records', () {
      expect(SwitchFileKind.assignable(SwitchSource.freshbooks), [
        SwitchFileKind.freshbooksItems,
        SwitchFileKind.freshbooksExpenses,
      ]);
      expect(SwitchFileKind.assignable(SwitchSource.wave), isEmpty);
      final items = read(
        'items.csv',
        freshbooksItemsLike,
      ).as(SwitchFileKind.freshbooksItems);
      expect(items.kind, SwitchFileKind.freshbooksItems);
      expect(items.problem, isNull);
      expect(items.products, 2);
      final expenses = read(
        'expenses.csv',
        freshbooksExpensesLike,
      ).as(SwitchFileKind.freshbooksExpenses);
      expect(expenses.expenses, 1);
    });
  });

  group('the proposed map', () {
    test('Xero contacts: every known column to its client field', () {
      final columns = header(xeroContactsHeader.trim());
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.xeroContacts,
        columns: columns,
        available: clientFields,
        hints: const [],
      );
      expect(map.length, columns.length);
      expect(named(columns, map), {
        '*ContactName': 'client.name',
        'AccountNumber': 'client.id_number',
        'EmailAddress': 'contact.email',
        'FirstName': 'contact.first_name',
        'LastName': 'contact.last_name',
        'POAddressLine1': 'client.address1',
        'POAddressLine2': 'client.address2',
        'POCity': 'client.city',
        'PORegion': 'client.state',
        'POPostalCode': 'client.postal_code',
        'POCountry': 'client.country_id',
        'SAAddressLine1': 'client.shipping_address1',
        'SAAddressLine2': 'client.shipping_address2',
        'SACity': 'client.shipping_city',
        'SARegion': 'client.shipping_state',
        'SAPostalCode': 'client.shipping_postal_code',
        'SACountry': 'client.shipping_country_id',
        'PhoneNumber': 'client.phone',
        'MobileNumber': 'contact.phone',
        'Website': 'client.website',
        'TaxNumber': 'client.vat_number',
      });
      expect(switchMatchedColumns(map), 21);
      expect(switchUnmatchedRequired('client', map), isEmpty);
    });

    test('Xero invoices: grouped by number, a client, lines, what was '
        'paid', () {
      final columns = header(xeroInvoicesHeader.trim());
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.xeroInvoices,
        columns: columns,
        available: invoiceFields,
        hints: const [],
      );
      expect(named(columns, map), {
        'ContactName': 'client.name',
        'EmailAddress': 'client.email',
        'InvoiceNumber': 'invoice.number',
        'Reference': 'invoice.po_number',
        'InvoiceDate': 'invoice.date',
        'DueDate': 'invoice.due_date',
        'Total': 'invoice.amount',
        'InvoiceAmountPaid': 'payment.amount',
        'InventoryItemCode': 'item.product_key',
        'Description': 'item.notes',
        'Quantity': 'item.quantity',
        'UnitAmount': 'item.cost',
        'Discount': 'item.discount',
        'Status': 'invoice.status',
      });
      expect(switchUnmatchedRequired('invoice', map), isEmpty);
    });

    test('Xero items, and a field the server does not offer is never '
        'proposed', () {
      final columns = header(xeroItems);
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.xeroItems,
        columns: columns,
        available: [
          for (final f in productFields)
            if (f != 'product.cost') f,
        ],
        hints: const [],
      );
      expect(named(columns, map), {
        'ItemCode': 'product.product_key',
        'Quantity': 'product.in_stock_quantity',
        'SalesDescription': 'product.notes',
        'SalesUnitPrice': 'product.price',
      });
    });

    test('Xero items: Quantity is stock, never the default line quantity the '
        'server hints', () {
      final columns = header(xeroItems);
      final available = {...productFields, 'product.quantity'}.toList();
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.xeroItems,
        columns: columns,
        available: available,
        hints: [
          for (final c in columns)
            c == 'Quantity' ? available.indexOf('product.quantity') : -1,
        ],
      );
      expect(named(columns, map)['Quantity'], 'product.in_stock_quantity');
      expect(map.values, isNot(contains('product.quantity')));
    });

    test('FreshBooks expenses: the client is never proposed, though the '
        'server hints it', () {
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.freshbooksExpenses,
        columns: const ['Client', 'Amount'],
        available: const ['expense.client', 'expense.amount'],
        hints: const [0, 1],
      );
      expect(map, {0: '', 1: 'expense.amount'});
    });

    test('FreshBooks items: its import\'s column names', () {
      final columns = header(freshbooksItemsLike);
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.freshbooksItems,
        columns: columns,
        available: productFields,
        hints: const [],
      );
      expect(named(columns, map), {
        'Name': 'product.product_key',
        'Description': 'product.notes',
        'Rate': 'product.price',
      });
      expect(switchUnmatchedRequired('product', map), isEmpty);
    });

    test('FreshBooks expenses: the server\'s hints, as React starts from '
        'them', () {
      final columns = header(freshbooksExpensesLike);
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.freshbooksExpenses,
        columns: columns,
        available: expenseFields,
        hints: hintsFor(columns, expenseFields, const {
          'Date': 'expense.date',
          'Category': 'expense.category',
          'Amount': 'expense.amount',
        }),
      );
      expect(named(columns, map), {
        'Date': 'expense.date',
        'Category': 'expense.category',
        'Amount': 'expense.amount',
      });
      expect(switchUnmatchedRequired('expense', map), isEmpty);
    });

    test('an unmatched required field is named (and blocks Import)', () {
      final columns = header(freshbooksExpensesLike);
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.freshbooksExpenses,
        columns: columns,
        available: expenseFields,
        hints: const [],
      );
      expect(switchMatchedColumns(map), 0);
      expect(switchUnmatchedRequired('expense', map), [
        ['expense.amount'],
      ]);
      // An invoice needs its number and a client by name or email.
      expect(switchUnmatchedRequired('invoice', {0: 'invoice.number'}), [
        ['client.name', 'client.email'],
      ]);
      expect(
        switchUnmatchedRequired('invoice', {
          0: 'invoice.number',
          1: 'client.email',
        }),
        isEmpty,
      );
    });

    test('a field goes to one column only: a hint for a field already '
        'proposed is dropped', () {
      final columns = ['ItemCode', 'Code'];
      final map = proposeSwitchColumnMap(
        kind: SwitchFileKind.xeroItems,
        columns: columns,
        available: productFields,
        hints: [-1, productFields.indexOf('product.product_key')],
      );
      expect(map, {0: 'product.product_key', 1: ''});
    });
  });
}
