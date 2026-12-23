import 'dart:convert';
import 'dart:typed_data';

import 'package:admin/domain/reports/report_document.dart' show parseCsvRecords;

/// "Switch to Invoice Ninja": which product a user is coming from, which
/// files its server importer takes, and what an uploaded file is.
///
/// The device only RECOGNISES files (by their header row) and COUNTS what is
/// in them, for display. It never transforms a row: the server's own
/// importers (`import_type=freshbooks` / `waveaccounting`, the same call
/// React's `Import.tsx` makes) do the import, and the server's generic CSV
/// import (`preimport`, then `import` with a `column_map`, as React's
/// `UploadImport.tsx`) takes Xero's exports and FreshBooks' items and
/// expenses, with a column map the device only PROPOSES
/// (`switch_column_map.dart`). See docs/switching-from-another-app.md.

/// A header as it is matched here: trimmed, with an import template's
/// leading `*` (Xero marks its required columns `*ContactName`, and a Xero
/// export may keep it) dropped.
String switchHeaderKey(String header) {
  final h = header.trim();
  return h.startsWith('*') ? h.substring(1).trim() : h;
}

/// The largest CSV the server's `PreImportRequest` takes (`max:20000`, in
/// units of 1,024 bytes).
const int kSwitchMaxFileBytes = 20000 * 1024;

/// The most files the server's `ImportRequest` takes in one import.
const int kSwitchMaxFiles = 6;

/// Where the user is coming from: the tiles on the first screen.
enum SwitchSource {
  quickbooks,
  freshbooks,
  xero,
  wave,
  other;

  /// The product's own name, never translated.
  String get brandName => switch (this) {
    SwitchSource.quickbooks => 'QuickBooks Online',
    SwitchSource.freshbooks => 'FreshBooks',
    SwitchSource.xero => 'Xero',
    SwitchSource.wave => 'Wave',
    SwitchSource.other => '',
  };

  /// The route segment under `/settings/import_export/switch/`.
  String get slug => name;

  /// The server's `import_type` for an upload source, as React sends it.
  String? get importType => switch (this) {
    SwitchSource.freshbooks => 'freshbooks',
    SwitchSource.wave => 'waveaccounting',
    _ => null,
  };

  /// Whether this source is imported through this flow's own upload steps:
  /// FreshBooks and Wave through their importers, Xero through the generic
  /// CSV only.
  bool get isUpload => importType != null || this == SwitchSource.xero;

  /// The files its importer needs, in the order they are asked for: the
  /// export asked for in each slot (another kind may fill the slot, as Wave's
  /// invoices export fills Wave's `invoice`). React's `IMPORTS` requires every
  /// slot before Import is enabled.
  List<SwitchFileKind> get requiredKinds => switch (this) {
    SwitchSource.freshbooks => const [
      SwitchFileKind.freshbooksClients,
      SwitchFileKind.freshbooksInvoices,
    ],
    SwitchSource.wave => const [
      SwitchFileKind.waveCustomers,
      SwitchFileKind.waveAccounting,
    ],
    _ => const [],
  };

  /// The exports this source may add, each through the server's generic CSV
  /// import: none is needed, but at least one file must be ready for a
  /// source with no [requiredKinds] (Xero).
  List<SwitchFileKind> get optionalKinds => switch (this) {
    SwitchSource.freshbooks => const [
      SwitchFileKind.freshbooksItems,
      SwitchFileKind.freshbooksExpenses,
    ],
    SwitchSource.xero => const [
      SwitchFileKind.xeroContacts,
      SwitchFileKind.xeroInvoices,
      SwitchFileKind.xeroItems,
    ],
    _ => const [],
  };

  /// The `files[<slot>]` keys its importer needs, in order.
  List<String> get requiredSlots => [for (final k in requiredKinds) k.slot!];

  static SwitchSource? fromSlug(String? slug) {
    for (final s in SwitchSource.values) {
      if (s.slug == slug) return s;
    }
    return null;
  }
}

/// What the app recognised a file as. [slot] is the multipart
/// `files[<slot>]` key the server's importer reads it from (React's
/// `FILE_KEY`); null for a file this flow does not send. For a [generic]
/// kind it is the entity of the generic CSV import instead: preimport's
/// `files[<entity>]` and `import_type`, and the `column_map` key.
enum SwitchFileKind {
  freshbooksClients(SwitchSource.freshbooks, 'client'),
  freshbooksInvoices(SwitchSource.freshbooks, 'invoice'),

  /// FreshBooks' items export: products, through the generic CSV. Never
  /// recognised by its header (FreshBooks' export columns could not be
  /// verified): the user says a file is one ([SwitchFileKind.assignable]).
  freshbooksItems(SwitchSource.freshbooks, 'product', generic: true),

  /// FreshBooks' expenses export, through the generic CSV, picked by the
  /// user as [freshbooksItems] is.
  freshbooksExpenses(SwitchSource.freshbooks, 'expense', generic: true),

  /// Xero's contacts export: clients, through the generic CSV. Suppliers are
  /// in the same file, and the import can't tell them apart.
  xeroContacts(SwitchSource.xero, 'client', generic: true),

  /// Xero's sales invoices export, one row per line, through the generic
  /// CSV (grouped by invoice number on the server).
  xeroInvoices(SwitchSource.xero, 'invoice', generic: true),

  /// Xero's products and services export, through the generic CSV.
  xeroItems(SwitchSource.xero, 'product', generic: true),
  waveCustomers(SwitchSource.wave, 'client'),

  /// Wave's accounting transactions export: invoices, their payments, and
  /// expenses with their vendors, all in one file (`files[invoice]`, React's
  /// `accounting` group).
  waveAccounting(SwitchSource.wave, 'invoice'),

  /// Wave's invoices list (one row per invoice, `Invoice Total` /
  /// `Invoice Paid`): the server's Wave `InvoiceTransformer` takes it in the
  /// same slot, one line per invoice and a payment for what was paid.
  waveInvoices(SwitchSource.wave, 'invoice'),

  /// Wave's vendor list: the importer takes vendors from the accounting
  /// file, so this one is not needed.
  waveVendors(SwitchSource.wave, null),
  zohoContacts(SwitchSource.other, null),
  zohoInvoices(SwitchSource.other, null),
  invoice2goInvoices(SwitchSource.other, null);

  const SwitchFileKind(this.source, this.slot, {this.generic = false});

  final SwitchSource source;
  final String? slot;

  /// Sent through the server's generic CSV import (`preimport`, then
  /// `import` with a `column_map`), every such file in one request, rather
  /// than in the source's own importer call.
  final bool generic;

  /// Whether [this] is one of the files [s]'s importer takes.
  bool isUsedBy(SwitchSource s) => source == s && slot != null;

  /// The kinds a user may give a CSV file the app could not recognise, for
  /// [s]: FreshBooks' items and expenses exports, whose columns could not be
  /// verified.
  static List<SwitchFileKind> assignable(SwitchSource s) => switch (s) {
    SwitchSource.freshbooks => const [
      SwitchFileKind.freshbooksItems,
      SwitchFileKind.freshbooksExpenses,
    ],
    _ => const [],
  };
}

/// Why a file can't be used, when it can't.
enum SwitchFileProblem {
  /// Not a `.csv` / `.txt` name, or bytes that are not text.
  notCsv,

  /// Empty, or text with no header row to read.
  unreadable,

  /// Over [kSwitchMaxFileBytes].
  tooLarge,

  /// A CSV whose header row matches no export this flow knows.
  unknownCsv,
}

/// What one file holds: its kind and its counts, or its [problem].
class SwitchFileReading {
  const SwitchFileReading({
    this.kind,
    this.problem,
    this.rows = 0,
    this.clients = 0,
    this.invoices = 0,
    this.lines = 0,
    this.paid = 0,
    this.expenses = 0,
    this.products = 0,
    this.creditNotes = 0,
    this.voided = 0,
    this.taxed = 0,
  }) : assert((kind == null) != (problem == null));

  const SwitchFileReading.problem(SwitchFileProblem this.problem)
    : kind = null,
      rows = 0,
      clients = 0,
      invoices = 0,
      lines = 0,
      paid = 0,
      expenses = 0,
      products = 0,
      creditNotes = 0,
      voided = 0,
      taxed = 0;

  final SwitchFileKind? kind;
  final SwitchFileProblem? problem;

  /// Data rows, header left out and blank rows skipped.
  final int rows;

  /// Clients the importer would see: rows grouped as the server groups them.
  final int clients;

  /// Distinct invoice numbers.
  final int invoices;

  /// Invoice line rows.
  final int lines;

  /// Invoices with a paid date (FreshBooks: the server records a payment
  /// for each).
  final int paid;

  /// Wave expense transactions, or rows of an expenses export.
  final int expenses;

  /// Rows of an items export.
  final int products;

  /// Xero credit notes (`Type` "Sales credit note") among the invoice
  /// numbers: the generic import would make invoices of them.
  final int creditNotes;

  /// Xero invoices whose `Status` is Voided: the server takes any status but
  /// paid or draft as sent, so they would arrive unpaid, and be reminded.
  final int voided;

  /// Xero invoices with a line whose `TaxAmount` is not zero: the export has
  /// no tax rate, so they arrive without their tax.
  final int taxed;

  /// This reading as [kind], a kind the user gave a file the app could not
  /// recognise ([SwitchFileKind.assignable]): its data rows are the records.
  SwitchFileReading as(SwitchFileKind kind) => SwitchFileReading(
    kind: kind,
    rows: rows,
    products: kind.slot == 'product' ? rows : 0,
    expenses: kind.slot == 'expense' ? rows : 0,
  );
}

/// Reads [bytes] (the whole file) named [fileName], of [size] bytes when it
/// was not read for being too large. Pure: the screen runs it in an isolate.
SwitchFileReading readSwitchFile({
  required String fileName,
  required Uint8List bytes,
  int? size,
}) {
  if ((size ?? bytes.length) > kSwitchMaxFileBytes) {
    return const SwitchFileReading.problem(SwitchFileProblem.tooLarge);
  }
  final lower = fileName.toLowerCase();
  final csvName = lower.endsWith('.csv') || lower.endsWith('.txt');
  if (!csvName) {
    return const SwitchFileReading.problem(SwitchFileProblem.notCsv);
  }
  if (bytes.isEmpty) {
    return const SwitchFileReading.problem(SwitchFileProblem.unreadable);
  }
  final text = decodeSwitchCsv(bytes);
  if (text == null) {
    return const SwitchFileReading.problem(SwitchFileProblem.notCsv);
  }
  final records = parseCsvRecords(text, delimiter: switchCsvDelimiter(text));
  if (records.isEmpty) {
    return const SwitchFileReading.problem(SwitchFileProblem.unreadable);
  }
  // Trimmed, and an import template's leading `*` dropped (a Xero export
  // may carry `*ContactName`).
  final header = [for (final h in records.first) switchHeaderKey(h)];
  if (header.every((h) => h.isEmpty)) {
    return const SwitchFileReading.problem(SwitchFileProblem.unreadable);
  }
  final rows = [
    for (final r in records.skip(1))
      if (r.any((c) => c.trim().isNotEmpty)) r,
  ];
  final kind = _kindOf(header.toSet());
  if (kind == null) {
    // Its rows are counted for a kind the user may give it.
    return SwitchFileReading(
      problem: SwitchFileProblem.unknownCsv,
      rows: rows.length,
    );
  }
  String cell(List<String> row, String column) {
    final i = header.indexOf(column);
    return i < 0 || i >= row.length ? '' : row[i].trim();
  }

  switch (kind) {
    case SwitchFileKind.freshbooksClients:
      // The server groups contacts by Organization (`groupClients`); a row
      // with none is a client of its own.
      final named = <String>{};
      var unnamed = 0;
      for (final r in rows) {
        final org = cell(r, 'Organization');
        if (org.isEmpty) {
          unnamed++;
        } else {
          named.add(org);
        }
      }
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        clients: named.length + unnamed,
      );
    case SwitchFileKind.freshbooksInvoices:
      // One row per line item, grouped by "Invoice #" (`ingestInvoices`).
      final numbers = <String>{};
      final paid = <String>{};
      for (final r in rows) {
        final n = cell(r, 'Invoice #');
        numbers.add(n);
        if (cell(r, 'Date Paid').isNotEmpty) paid.add(n);
      }
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        invoices: numbers.length,
        lines: rows.length,
        paid: paid.length,
      );
    case SwitchFileKind.waveCustomers:
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        clients: rows.length,
      );
    case SwitchFileKind.waveAccounting:
      // Invoices: rows with an "Invoice Number" (the server drops the rest),
      // their Income rows the lines. Expenses: transactions with an Expense
      // row (`groupExpenses`).
      final numbers = <String>{};
      var lines = 0;
      final expenses = <String>{};
      for (final r in rows) {
        final n = cell(r, 'Invoice Number');
        if (n.isNotEmpty) {
          numbers.add(n);
          if (cell(r, 'Account Type') == 'Income') lines++;
        }
        if (cell(r, 'Account Group') == 'Expense') {
          expenses.add(cell(r, 'Transaction ID'));
        }
      }
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        invoices: numbers.length,
        lines: lines,
        expenses: expenses.length,
      );
    case SwitchFileKind.waveInvoices:
      // One line per invoice (grouped by "Invoice Number"); a payment for
      // an "Invoice Paid" above zero.
      final numbers = <String>{};
      final paid = <String>{};
      for (final r in rows) {
        final n = cell(r, 'Invoice Number');
        if (n.isEmpty) continue;
        numbers.add(n);
        if ((double.tryParse(cell(r, 'Invoice Paid')) ?? 0) > 0) paid.add(n);
      }
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        invoices: numbers.length,
        lines: numbers.length,
        paid: paid.length,
      );
    case SwitchFileKind.xeroContacts:
      // The generic import groups rows by the column mapped to client.name
      // (`groupClients`): ContactName, as proposed.
      final named = <String>{};
      var unnamed = 0;
      for (final r in rows) {
        final name = cell(r, 'ContactName');
        if (name.isEmpty) {
          unnamed++;
        } else {
          named.add(name);
        }
      }
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        clients: named.length + unnamed,
      );
    case SwitchFileKind.xeroInvoices:
      // One row per line, grouped by invoice.number (`groupInvoices`):
      // InvoiceNumber, as proposed. Paid: InvoiceAmountPaid above zero.
      final numbers = <String>{};
      final paid = <String>{};
      final credit = <String>{};
      final voided = <String>{};
      final taxed = <String>{};
      for (final r in rows) {
        final n = cell(r, 'InvoiceNumber');
        numbers.add(n);
        if ((double.tryParse(cell(r, 'InvoiceAmountPaid')) ?? 0) > 0) {
          paid.add(n);
        }
        if (cell(r, 'Type').toLowerCase().contains('credit')) credit.add(n);
        if (cell(r, 'Status').toLowerCase() == 'voided') voided.add(n);
        final tax = double.tryParse(cell(r, 'TaxAmount').replaceAll(',', ''));
        if (tax != null && tax != 0) taxed.add(n);
      }
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        invoices: numbers.length,
        lines: rows.length,
        paid: paid.length,
        creditNotes: credit.length,
        voided: voided.length,
        taxed: taxed.length,
      );
    case SwitchFileKind.xeroItems:
    case SwitchFileKind.freshbooksItems:
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        products: rows.length,
      );
    case SwitchFileKind.freshbooksExpenses:
      return SwitchFileReading(
        kind: kind,
        rows: rows.length,
        expenses: rows.length,
      );
    case SwitchFileKind.waveVendors:
    case SwitchFileKind.zohoContacts:
    case SwitchFileKind.zohoInvoices:
    case SwitchFileKind.invoice2goInvoices:
      return SwitchFileReading(kind: kind, rows: rows.length);
  }
}

/// [bytes] as text, decoded as the server's `readFileWithProperEncoding`
/// does: a UTF-32 or UTF-16 byte-order mark says the encoding; otherwise
/// UTF-8 (its mark dropped) when valid, else Windows-1252. Null for a binary
/// file (a NUL in the first 4 KB with no UTF-16 / UTF-32 mark: a spreadsheet
/// saved with a .csv name, a zip).
String? decodeSwitchCsv(Uint8List bytes) {
  bool starts(List<int> bom) {
    if (bytes.length < bom.length) return false;
    for (var i = 0; i < bom.length; i++) {
      if (bytes[i] != bom[i]) return false;
    }
    return true;
  }

  if (starts(const [0x00, 0x00, 0xFE, 0xFF])) return _utf32(bytes, 4, true);
  if (starts(const [0xFF, 0xFE, 0x00, 0x00])) return _utf32(bytes, 4, false);
  if (starts(const [0xFE, 0xFF])) return _utf16(bytes, 2, true);
  if (starts(const [0xFF, 0xFE])) return _utf16(bytes, 2, false);
  final head = bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes;
  if (head.contains(0)) return null;
  final body = starts(const [0xEF, 0xBB, 0xBF]) ? bytes.sublist(3) : bytes;
  try {
    return utf8.decode(body);
  } on FormatException {
    return _windows1252(body);
  }
}

String _utf16(Uint8List b, int from, bool bigEndian) {
  final units = <int>[
    for (var i = from; i + 1 < b.length; i += 2)
      bigEndian ? (b[i] << 8) | b[i + 1] : (b[i + 1] << 8) | b[i],
  ];
  return String.fromCharCodes(units);
}

String _utf32(Uint8List b, int from, bool bigEndian) {
  final runes = <int>[
    for (var i = from; i + 3 < b.length; i += 4)
      bigEndian
          ? (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3]
          : (b[i + 3] << 24) | (b[i + 2] << 16) | (b[i + 1] << 8) | b[i],
  ];
  return String.fromCharCodes(runes);
}

/// Windows-1252: Latin-1 but for 0x80-0x9F, which hold € ‚ ƒ „ and the rest.
String _windows1252(Uint8List b) {
  const high = <int>[
    0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
    0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F, //
    0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
    0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178, //
  ];
  return String.fromCharCodes([
    for (final c in b) c >= 0x80 && c <= 0x9F ? high[c - 0x80] : c,
  ]);
}

/// The delimiter the server's `BaseImport::detectDelimiter` picks: the first
/// of `,` `.` `;` `|` found in the header line (`|` when none is). A tab is
/// not one of them, so a tab-separated file would not import there either.
String switchCsvDelimiter(String text) {
  final start = text.startsWith('\uFEFF') ? 1 : 0;
  final end = text.indexOf('\n', start);
  final line = text.substring(start, end < 0 ? text.length : end);
  for (final d in const [',', '.', ';']) {
    if (line.contains(d)) return d;
  }
  return '|';
}

/// The export a header row belongs to, by the columns its importer reads.
SwitchFileKind? _kindOf(Set<String> h) {
  bool all(List<String> columns) => columns.every(h.contains);
  // Wave's accounting transactions (also carries "Invoice Number").
  if (all(['Transaction ID', 'Account Type', 'Account Group'])) {
    return SwitchFileKind.waveAccounting;
  }
  // Wave's invoices list: the server's Wave transformer reads `Customer Name`
  // (or `Customer`), `Invoice Date`, `Invoice Total` and `Invoice Paid`.
  if (all(['Invoice Number', 'Invoice Total']) &&
      (h.contains('Customer Name') || h.contains('Customer'))) {
    return SwitchFileKind.waveInvoices;
  }
  if (all(['customer_name', 'contact_first_name'])) {
    return SwitchFileKind.waveCustomers;
  }
  if (all(['vendor_name', 'contact_first_name'])) {
    return SwitchFileKind.waveVendors;
  }
  // Xero's sales invoices export (no `*` in it; a template's is dropped).
  if (all(['ContactName', 'InvoiceNumber', 'InvoiceDate', 'UnitAmount'])) {
    return SwitchFileKind.xeroInvoices;
  }
  // Xero's contacts export, the same layout as its contacts template.
  if (all(['ContactName', 'FirstName', 'LastName', 'POAddressLine1'])) {
    return SwitchFileKind.xeroContacts;
  }
  // Xero's products and services export.
  if (all(['ItemCode', 'ItemName', 'SalesUnitPrice'])) {
    return SwitchFileKind.xeroItems;
  }
  if (all(['Invoice #', 'Client Name', 'Date Issued'])) {
    return SwitchFileKind.freshbooksInvoices;
  }
  if (all(['Organization', 'First Name', 'Last Name'])) {
    return SwitchFileKind.freshbooksClients;
  }
  if (all(['Invoice ID', 'Invoice Number', 'Customer Name', 'Item Name'])) {
    return SwitchFileKind.zohoInvoices;
  }
  if (all(['Display Name', 'Customer ID', 'Contact Type'])) {
    return SwitchFileKind.zohoContacts;
  }
  if (all(['DocumentNumber', 'AccountId', 'DocumentStatus'])) {
    return SwitchFileKind.invoice2goInvoices;
  }
  return null;
}
