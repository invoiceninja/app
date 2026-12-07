import 'dart:convert';
import 'dart:typed_data';

import 'package:admin/data/services/upload_source.dart';

/// The e-invoice files the server's importer reads: an XML, or a PDF carrying
/// one (ZUGFeRD / Factur-X).
const kEInvoiceFileExtensions = <String>['xml', 'pdf'];

/// How much of an XML is read to find its root element. The root follows the
/// declaration and any comments, so it is in the first few kilobytes.
const _kRootScanBytes = 64 * 1024;

/// The documents the server's importer can turn into an expense, by the name
/// of their root element: `FacturXXmlExtractor` takes a CII invoice, and
/// `UblEDocument` a UBL invoice or credit note, either on its own or inside a
/// Peppol envelope.
const _kRoots = <String>{
  'CrossIndustryInvoice',
  'Invoice',
  'CreditNote',
  'StandardBusinessDocument',
};

final _rootElement = RegExp(r'<(?:[A-Za-z_][\w.\-]*:)?([A-Za-z_][\w.\-]*)');
final _notElements = RegExp(r'<!--.*?-->|<\?.*?\?>', dotAll: true);

/// Whether [source] could be an e-invoice.
///
/// Worth asking first: the server queues the file, answers "Processing" and
/// tells nobody when the import then fails, so a wrong file would be reported
/// as a success. A PDF is taken at its word. Its XML sits in a stream that may
/// be compressed, and a server with receipt reading can import one with none.
Future<bool> looksLikeEInvoice(UploadSource source) async {
  final name = source.fileName.toLowerCase();
  final length = await source.length();
  if (length == 0) return false;
  if (name.endsWith('.pdf')) return true;
  if (!name.endsWith('.xml')) return false;
  final head = await source.readRange(
    0,
    length < _kRootScanBytes ? length : _kRootScanBytes,
  );
  return _kRoots.contains(xmlRootName(head));
}

/// The local name of the root element of the XML starting with [head], or
/// null when there is none. Reads any ASCII-compatible encoding, and UTF-16.
String? xmlRootName(Uint8List head) {
  // Latin-1 never throws and leaves markup alone; UTF-16's markup is the same
  // characters between zero bytes.
  final text = latin1
      .decode(head)
      .replaceAll('\u0000', '')
      .replaceAll(_notElements, '');
  return _rootElement.firstMatch(text)?.group(1);
}
