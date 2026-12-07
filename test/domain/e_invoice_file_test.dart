import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/e_invoice_file.dart';

UploadSource _file(String name, String text) =>
    BytesUploadSource(Uint8List.fromList(utf8.encode(text)), name);

void main() {
  group('looksLikeEInvoice', () {
    test('a UBL invoice, a CII invoice and a Peppol envelope are', () async {
      for (final xml in [
        '<?xml version="1.0"?><Invoice xmlns="urn:x"/>',
        '<cn:CreditNote xmlns:cn="urn:x"/>',
        '<?xml version="1.0" encoding="UTF-8"?>\n<!-- <p>a note</p> -->\n'
            '<rsm:CrossIndustryInvoice xmlns:rsm="urn:x">',
        '<sh:StandardBusinessDocument xmlns:sh="urn:x">',
      ]) {
        expect(
          await looksLikeEInvoice(_file('a.XML', xml)),
          isTrue,
          reason: xml,
        );
      }
    });

    test('an unrelated XML, an empty file and another type are not', () async {
      expect(await looksLikeEInvoice(_file('a.xml', '<rss/>')), isFalse);
      // Named inside the document, but not what the document is.
      expect(
        await looksLikeEInvoice(_file('a.xml', '<list><Invoice/></list>')),
        isFalse,
      );
      expect(await looksLikeEInvoice(_file('a.xml', 'hello')), isFalse);
      expect(await looksLikeEInvoice(_file('a.xml', '')), isFalse);
      expect(await looksLikeEInvoice(_file('a.pdf', '')), isFalse);
      expect(await looksLikeEInvoice(_file('a.csv', '<Invoice/>')), isFalse);
    });

    test('a PDF is taken at its word', () async {
      expect(await looksLikeEInvoice(_file('a.pdf', '%PDF-1.7')), isTrue);
    });
  });

  test('the root of a UTF-16 XML is found', () {
    const xml = '<?xml version="1.0" encoding="UTF-16"?><Invoice/>';
    final bytes = <int>[0xFF, 0xFE];
    for (final unit in xml.codeUnits) {
      bytes.addAll([unit & 0xFF, unit >> 8]);
    }
    expect(xmlRootName(Uint8List.fromList(bytes)), 'Invoice');
  });
}
