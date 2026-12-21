import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/switch_import/switch_import.dart';

import '_switch_fixtures.dart';

SwitchFileReading read(String name, String text, {int? size}) => readSwitchFile(
  fileName: name,
  bytes: Uint8List.fromList(utf8.encode(text)),
  size: size,
);

void main() {
  group('FreshBooks', () {
    test('a clients export: clients grouped by Organization', () {
      final r = read('clients.csv', freshbooksClients);
      expect(r.kind, SwitchFileKind.freshbooksClients);
      expect(r.rows, 4);
      // Marge Simpson, X-Men (two contacts), and the one with no organization.
      expect(r.clients, 3);
      expect(r.kind!.slot, 'client');
    });

    test('an invoices export: invoices by number, lines and paid', () {
      final r = read('invoices.csv', freshbooksInvoices);
      expect(r.kind, SwitchFileKind.freshbooksInvoices);
      expect(r.invoices, 2);
      expect(r.lines, 3);
      expect(r.paid, 1);
      expect(r.kind!.slot, 'invoice');
    });

    test('a byte-order mark and CRLF line ends read the same', () {
      final r = read(
        'clients.csv',
        '﻿${freshbooksClients.replaceAll('\n', '\r\n')}',
      );
      expect(r.kind, SwitchFileKind.freshbooksClients);
      expect(r.clients, 3);
    });
  });

  group('Wave', () {
    test('a customers export: one client a row', () {
      final r = read('customers.csv', waveCustomers);
      expect(r.kind, SwitchFileKind.waveCustomers);
      expect(r.clients, 2);
      expect(r.kind!.slot, 'client');
    });

    test('the accounting file: invoices, their income lines, expenses', () {
      final r = read('accounting.csv', waveAccounting);
      expect(r.kind, SwitchFileKind.waveAccounting);
      expect(r.invoices, 2);
      expect(r.lines, 3);
      expect(r.expenses, 1);
      // Sent as files[invoice], React's `accounting` group.
      expect(r.kind!.slot, 'invoice');
    });

    test('a vendors export is Wave\'s, but not a file the importer takes', () {
      final r = read(
        'vendors.csv',
        'vendor_name,email,contact_first_name,contact_last_name\n'
            'Vendor Name,vendor@gmail.com,first,last\n',
      );
      expect(r.kind, SwitchFileKind.waveVendors);
      expect(r.kind!.isUsedBy(SwitchSource.wave), isFalse);
    });
  });

  group('wrong and unknown files', () {
    test('another product\'s export is named as that product\'s', () {
      final r = read('clients.csv', freshbooksClients);
      expect(r.kind!.source, SwitchSource.freshbooks);
      expect(r.kind!.isUsedBy(SwitchSource.wave), isFalse);
      final zoho = read(
        'contacts.csv',
        'Created Time,Display Name,Company Name,Customer ID,Contact Type\n'
            '2021-01-28,Avengers,Avengers,252,customer\n',
      );
      expect(zoho.kind, SwitchFileKind.zohoContacts);
      expect(zoho.kind!.source, SwitchSource.other);
    });

    test('a CSV with headers no importer reads is unknown', () {
      final r = read('export.csv', 'Name,Amount\nA,1\n');
      expect(r.kind, isNull);
      expect(r.problem, SwitchFileProblem.unknownCsv);
    });

    test('a file that is not a CSV is said to be one', () {
      expect(
        read('Statement.pdf', '%PDF-1.4').problem,
        SwitchFileProblem.notCsv,
      );
      final binary = readSwitchFile(
        fileName: 'clients.csv',
        bytes: Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 0x00, 0x00]),
      );
      expect(binary.problem, SwitchFileProblem.notCsv);
    });

    test('an empty file is unreadable', () {
      expect(read('clients.csv', '').problem, SwitchFileProblem.unreadable);
      expect(read('clients.csv', '\n\n').problem, SwitchFileProblem.unreadable);
    });

    test('a file over 20 MB is too large, unread', () {
      final r = read(
        'clients.csv',
        freshbooksClients,
        size: kSwitchMaxFileBytes + 1,
      );
      expect(r.problem, SwitchFileProblem.tooLarge);
    });
  });

  group('encodings and delimiters, as the server reads them', () {
    test('a semicolon-separated export (Excel in a comma-decimal locale)', () {
      final r = read('clients.csv', freshbooksClients.replaceAll(',', ';'));
      expect(r.kind, SwitchFileKind.freshbooksClients);
      expect(r.clients, 3);
    });

    test('UTF-16 with its byte-order mark', () {
      final units = freshbooksClients.codeUnits;
      final bytes = Uint8List.fromList([
        0xFF, 0xFE, //
        for (final u in units) ...[u & 0xFF, u >> 8],
      ]);
      final r = readSwitchFile(fileName: 'clients.csv', bytes: bytes);
      expect(r.kind, SwitchFileKind.freshbooksClients);
      expect(r.clients, 3);
    });

    test('Windows-1252 (not valid UTF-8)', () {
      final text = freshbooksClients.replaceFirst('Marge Simpson', 'Caf\u00e9');
      final bytes = Uint8List.fromList(latin1.encode(text));
      expect(() => utf8.decode(bytes), throwsFormatException);
      final r = readSwitchFile(fileName: 'clients.csv', bytes: bytes);
      expect(r.kind, SwitchFileKind.freshbooksClients);
      expect(decodeSwitchCsv(bytes), contains('Caf\u00e9'));
      expect(decodeSwitchCsv(Uint8List.fromList([0x80, 0x41])), '\u20acA');
    });

    test('the server\'s delimiter order: comma first', () {
      expect(switchCsvDelimiter('a,b;c\n1'), ',');
      expect(switchCsvDelimiter('a;b;c\n1,5'), ';');
    });
  });

  test('Wave\'s invoices export fills the invoice slot, one line each', () {
    final r = read(
      'invoices.csv',
      'Invoice Number,Customer Name,Invoice Date,Due Date,Invoice Total,'
          'Invoice Tax Total,Invoice Paid,Last Payment Date\n'
          '7,Homer,2021-01-28,2021-02-28,110.00,10.00,110.00,2021-02-01\n'
          '8,Marge,2021-01-29,2021-02-28,50.00,0,0,\n',
    );
    expect(r.kind, SwitchFileKind.waveInvoices);
    expect(r.kind!.slot, 'invoice');
    expect(r.kind!.isUsedBy(SwitchSource.wave), isTrue);
    expect(r.invoices, 2);
    expect(r.lines, 2);
    expect(r.paid, 1);
  });

  test('each upload source needs a client and an invoice file', () {
    expect(
      [for (final k in SwitchSource.freshbooks.requiredKinds) k.slot],
      ['client', 'invoice'],
    );
    expect(
      [for (final k in SwitchSource.wave.requiredKinds) k.slot],
      ['client', 'invoice'],
    );
    expect(SwitchSource.freshbooks.importType, 'freshbooks');
    expect(SwitchSource.wave.importType, 'waveaccounting');
    // Xero uploads too, through the generic CSV only.
    expect(SwitchSource.xero.isUpload, isTrue);
    expect(SwitchSource.xero.importType, isNull);
    expect(SwitchSource.quickbooks.isUpload, isFalse);
  });
}
