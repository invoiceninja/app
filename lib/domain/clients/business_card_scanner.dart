import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:admin/data/services/receipt_text_recognizer.dart';
import 'package:admin/data/services/shared_intake_files.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/ocr/ocr_rows.dart';
import 'package:admin/utils/file_type.dart';
import 'package:admin/utils/search_fold.dart';

/// A client the card may already be (`docs/business-card-ocr.md`): its
/// email is one of the client's contacts', its company is a client's name, or
/// one client alone has contacts at its domain. [email] is set for the first
/// only. Found in the local cache only; nothing is sent.
typedef CardExistingClient = ({String id, String name, String? email});

/// The client a card may already be, surest first: the [email] itself, the
/// company's [name], then the business's own domain ([cardCompanyDomain])
/// when the contacts at it are all one client's. [emailsAt] is
/// `ClientRepository.contactEmailsAtDomains`, which matches a domain's start
/// (`acme.co` also finds `acme.com`), so each address is checked again.
Future<CardExistingClient?> findCardClient({
  required String email,
  required String name,
  required String website,
  required List<({String id, String name})> names,
  required Future<Map<String, List<String>>> Function(List<String> domains)
  emailsAt,
}) async {
  String nameOf(String id) => names
      .firstWhere((n) => n.id == id, orElse: () => (id: id, name: ''))
      .name;
  final wanted = email.trim().toLowerCase();
  final at = wanted.lastIndexOf('@');
  if (at > 0) {
    final found = await emailsAt([wanted.substring(at + 1)]);
    for (final MapEntry(:key, :value) in found.entries) {
      if (value.contains(wanted)) {
        return (id: key, name: nameOf(key), email: email.trim());
      }
    }
  }
  final folded = foldSearchText(name.trim());
  if (folded.isNotEmpty) {
    for (final n in names) {
      if (foldSearchText(n.name.trim()) == folded) {
        return (id: n.id, name: n.name, email: null);
      }
    }
  }
  final domain = cardCompanyDomain(website: website, email: wanted);
  if (domain == null) return null;
  final atDomain = await emailsAt([domain]);
  final ids = [
    for (final MapEntry(:key, :value) in atDomain.entries)
      if (value.any((e) => e.toLowerCase().endsWith('@$domain'))) key,
  ];
  if (ids.length != 1 || nameOf(ids.single).isEmpty) return null;
  return (id: ids.single, name: nameOf(ids.single), email: null);
}

/// Reads a photo or PDF of a business card into client fields, on the
/// device, with the engine receipts use ([ReceiptTextRecognizer], one
/// channel for both). Provided at the root as a nullable
/// `BusinessCardScanner?`, so screens and their tests work without one.
class BusinessCardScanner {
  BusinessCardScanner({
    required ReceiptTextRecognizer recognizer,
    required Future<BusinessCardParseContext> Function() contextFor,
    required Future<List<Uint8List>> Function(Uint8List pdf) rasterizePdf,
    Future<CardExistingClient?> Function(
      String companyId, {
      required String email,
      required String name,
      required String website,
    })?
    findExisting,
    this.timeout = const Duration(seconds: 15),
  }) : _recognizer = recognizer,
       _contextFor = contextFor,
       _rasterizePdf = rasterizePdf,
       _findExisting = findExisting;

  final ReceiptTextRecognizer _recognizer;
  final Future<BusinessCardParseContext> Function() _contextFor;
  final Future<List<Uint8List>> Function(Uint8List pdf) _rasterizePdf;
  final Future<CardExistingClient?> Function(
    String companyId, {
    required String email,
    required String name,
    required String website,
  })?
  _findExisting;
  final Duration timeout;

  /// Whether this device reads cards at all: the engine answers. Never on
  /// web, Linux or the F-Droid build, where nothing does.
  Future<bool> isSupported() => _recognizer.isSupported();

  /// [source] read as a business card. An empty scan when the engine found
  /// no text; null when it couldn't read the file — not an image or PDF,
  /// the engine gave up, or it took longer than [timeout]. Never throws,
  /// and logs nothing: a card is someone's personal data.
  Future<BusinessCardScan?> scan(UploadSource source) async {
    try {
      return await _scan(source).timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  Future<BusinessCardScan?> _scan(UploadSource source) async {
    if (!await _recognizer.isSupported()) return null;
    final head = await _head(source);
    List<OcrFragment>? fragments;
    if (isPdf(head)) {
      // An e-card or a printed vCard: its first page only.
      final bytes = await source.readRange(0, await source.length());
      final pages = await _rasterizePdf(bytes);
      if (pages.isEmpty) return null;
      fragments = await _recognizer.recognize(bytes: pages.first);
    } else if (imageExtensionOf(head) != null || isHeic(head)) {
      // A file the native side can open itself: no copy over the channel.
      final path = kIsWeb ? null : SharedIntakeFiles.localPathOf(source);
      fragments = path != null
          ? await _recognizer.recognize(path: path)
          : await _recognizer.recognize(
              bytes: await source.readRange(0, await source.length()),
            );
    } else {
      return null;
    }
    if (fragments == null) return null;
    return parseBusinessCard(fragments, await _contextFor());
  }

  /// A client [scan] may already be, or null. Never throws.
  Future<CardExistingClient?> findExisting(
    String companyId,
    BusinessCardScan scan,
  ) async {
    final find = _findExisting;
    if (find == null) return null;
    try {
      return await find(
        companyId,
        email: scan.values[CardField.email]?.text ?? '',
        name: scan.values[CardField.name]?.text ?? '',
        website: scan.values[CardField.website]?.text ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List> _head(UploadSource source) async {
    try {
      final length = await source.length();
      return await source.readRange(0, math.min(12, length));
    } catch (_) {
      return Uint8List(0);
    }
  }
}
