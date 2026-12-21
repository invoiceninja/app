import 'package:admin/domain/switch_import/switch_import.dart';

/// "Switch to Invoice Ninja": the column map the device PROPOSES for an
/// export that goes through the server's generic CSV import (Xero's exports,
/// FreshBooks' items and expenses), as React's mapping screen offers one from
/// the server's hints. The user reviews it, and may change any of it, before
/// Import. Nothing here touches a row: the server reads the file it was sent
/// and maps its columns as the map says. See
/// docs/switching-from-another-app.md.

/// The server field each known export column goes to, by kind: columns
/// checked against the product's own export (Xero: real exports, and its
/// contacts template, which Xero says the export matches; see the doc). A field must also be in the server's `available`
/// list from preimport to be proposed.
const Map<SwitchFileKind, Map<String, String>> kSwitchKnownColumns = {
  SwitchFileKind.xeroContacts: {
    'ContactName': 'client.name',
    'AccountNumber': 'client.id_number',
    'EmailAddress': 'contact.email',
    'FirstName': 'contact.first_name',
    'LastName': 'contact.last_name',
    'POAddressLine1': 'client.address1',
    'POAddressLine2': 'client.address2',
    'POCity': 'client.city',
    'PORegion': 'client.state',
    'POPostalCode': 'client.postal_code',
    'POZipCode': 'client.postal_code',
    'POCountry': 'client.country_id',
    'SAAddressLine1': 'client.shipping_address1',
    'SAAddressLine2': 'client.shipping_address2',
    'SACity': 'client.shipping_city',
    'SARegion': 'client.shipping_state',
    'SAPostalCode': 'client.shipping_postal_code',
    'SAZipCode': 'client.shipping_postal_code',
    'SACountry': 'client.shipping_country_id',
    'PhoneNumber': 'client.phone',
    'MobileNumber': 'contact.phone',
    'Website': 'client.website',
    'TaxNumber': 'client.vat_number',
  },
  SwitchFileKind.xeroInvoices: {
    'ContactName': 'client.name',
    'EmailAddress': 'client.email',
    'InvoiceNumber': 'invoice.number',
    'Reference': 'invoice.po_number',
    'InvoiceDate': 'invoice.date',
    'DueDate': 'invoice.due_date',
    'Total': 'invoice.amount',
    // "Paid" / "Awaiting Payment": the server reads `paid` as paid, and the
    // rest as sent.
    'Status': 'invoice.status',
    // A payment of what was paid (`payment.amount`, one per invoice).
    'InvoiceAmountPaid': 'payment.amount',
    'InventoryItemCode': 'item.product_key',
    'Description': 'item.notes',
    'Quantity': 'item.quantity',
    'UnitAmount': 'item.cost',
    'Discount': 'item.discount',
  },
  SwitchFileKind.xeroItems: {
    'ItemCode': 'product.product_key',
    // Stock on hand: `product.quantity`, the server's hint for it, is the
    // default quantity of an invoice line.
    'Quantity': 'product.in_stock_quantity',
    'SalesDescription': 'product.notes',
    'SalesUnitPrice': 'product.price',
    'PurchasesUnitPrice': 'product.cost',
  },
  // FreshBooks' items export columns could not be checked; these are the
  // columns its own items import names (Name, Description, Rate), proposed
  // for the user to review. Its expenses export has none here: the server's
  // hints alone.
  SwitchFileKind.freshbooksItems: {
    'Name': 'product.product_key',
    'Description': 'product.notes',
    'Rate': 'product.price',
  },
};

/// Fields the server's hints never propose for a kind; the user may still
/// choose one. A FreshBooks expense's client: the server makes a client it
/// doesn't find, and this file goes as a job of its own after FreshBooks' own
/// import, so on a server running several workers it could make a bare client
/// first, and FreshBooks' row for it, with its contacts, would then be refused
/// as a duplicate. A client also marks the expense to be invoiced, one
/// FreshBooks already billed included (`ExpenseTransformer`).
const Map<SwitchFileKind, Set<String>> kSwitchNeverHinted = {
  SwitchFileKind.freshbooksExpenses: {'expense.client'},
};

/// The fields an entity's import can't do without, each a set of
/// alternatives (any one will do). Without them the server makes nothing
/// useful of a row: a client with no name, an invoice it can't group into
/// its lines or give a client, a product with no key, an expense with no
/// amount (`app/Import/Providers/Csv.php` and its transformers).
const Map<String, List<List<String>>> kSwitchRequiredFields = {
  'client': [
    ['client.name'],
  ],
  'invoice': [
    ['invoice.number'],
    ['client.name', 'client.email'],
  ],
  'product': [
    ['product.product_key'],
  ],
  'expense': [
    ['expense.amount'],
  ],
};

/// The map proposed for a file of [kind] with these [columns], given the
/// server's field list ([available]) and its own guesses ([hints]: an index
/// into [available] per column, -1 for none), as preimport returns them.
///
/// A known column of the export goes to its field; any other column takes
/// the server's hint, as React's mapping screen starts from them. A field
/// is never proposed for two columns (React's picker won't offer a field
/// another column has). Every column has an entry, `''` for none.
Map<int, String> proposeSwitchColumnMap({
  required SwitchFileKind kind,
  required List<String> columns,
  required List<String> available,
  required List<int> hints,
}) {
  final known = kSwitchKnownColumns[kind] ?? const <String, String>{};
  final offered = available.toSet();
  final map = <int, String>{for (var i = 0; i < columns.length; i++) i: ''};
  final used = <String>{};
  for (var i = 0; i < columns.length; i++) {
    final field = known[switchHeaderKey(columns[i])];
    if (field != null && offered.contains(field) && used.add(field)) {
      map[i] = field;
    }
  }
  for (var i = 0; i < columns.length; i++) {
    if (map[i]!.isNotEmpty) continue;
    final hint = i < hints.length ? hints[i] : -1;
    if (hint < 0 || hint >= available.length) continue;
    final field = available[hint];
    if (kSwitchNeverHinted[kind]?.contains(field) ?? false) continue;
    if (used.add(field)) map[i] = field;
  }
  return map;
}

/// How many columns [map] sends somewhere.
int switchMatchedColumns(Map<int, String> map) =>
    map.values.where((f) => f.isNotEmpty).length;

/// The required field groups of [entity] that [map] leaves unmatched, in
/// order. Import stays off while any is.
List<List<String>> switchUnmatchedRequired(
  String entity,
  Map<int, String> map,
) {
  final mapped = map.values.toSet();
  return [
    for (final group in kSwitchRequiredFields[entity] ?? const <List<String>>[])
      if (!group.any(mapped.contains)) group,
  ];
}
