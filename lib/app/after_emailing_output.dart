import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import 'package:admin/app/after_emailing_runner.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/after_emailing.dart';
import 'package:admin/utils/unique_file.dart';

// The real printer and folder behind `AfterEmailingRunner`
// (docs/after-emailing.md). Tests use fakes of the two interfaces; nothing
// here runs under `flutter test`.

/// The PDF of an invoice just emailed: read from Drift (the email handler's
/// reply is already applied), then fetched the way Download PDF fetches it —
/// the stored render the client got — under the sending company's token
/// (`RequestScope`), so a company switch can never send it with another's.
SentDocumentPdfSource sentInvoicePdfSource(InvoiceRepository invoices) =>
    ({required companyId, required entityType, required id}) async {
      final invoice = await invoices.watch(companyId: companyId, id: id).first;
      if (invoice == null) {
        throw const SentDocumentPdfUnavailable(number: '', cause: 'not local');
      }
      try {
        final bytes = await RequestScope(companyId).run(
          () => invoices.api.downloadPdf(
            entityJson: invoice.toApiJson(),
            designId: invoice.designId.isEmpty ? null : invoice.designId,
            storedPdfKey: invoice.storedPdfInvitationKey,
          ),
        );
        return SentDocumentPdf(
          bytes: bytes,
          number: invoice.number,
          fallbackBase: 'invoice_${invoice.id}',
        );
      } catch (e) {
        throw SentDocumentPdfUnavailable(number: invoice.number, cause: e);
      }
    };

/// `printing` 5.15: every desktop lists its printers and prints to one by
/// name with no dialog (`PrintingInfo.directPrint`) — macOS through
/// `NSPrintOperation` with the panel hidden, Windows through the spooler,
/// Linux through GTK's print backends (CUPS). Where `info()` says otherwise,
/// the runner opens the print dialog instead.
class PrintingAfterEmailingPrinter implements AfterEmailingPrinter {
  const PrintingAfterEmailingPrinter();

  @override
  Future<bool> canPrintDirect() async {
    final info = await Printing.info();
    return info.directPrint && info.canListPrinters;
  }

  @override
  Future<List<ChosenPrinter>> availablePrinters() async => [
    for (final p in await Printing.listPrinters())
      if (p.isAvailable) ChosenPrinter(url: p.url, name: p.name),
  ];

  @override
  Future<bool> printDirect(
    ChosenPrinter printer,
    Uint8List pdf,
    String name,
  ) async => Printing.directPrintPdf(
    printer: Printer(url: printer.url, name: printer.name),
    onLayout: (_) async => pdf,
    name: name,
    // Windows: the printer's own paper and tray, not an A4 page forced on
    // it (the PDF keeps its own page size either way).
    usePrinterSettings: true,
  );

  @override
  Future<bool> printWithDialog(Uint8List pdf, String name) =>
      Printing.layoutPdf(onLayout: (_) async => pdf, name: name);
}

/// Whether a picked folder needs a security-scoped bookmark to stay writable
/// across launches: the sandboxed macOS app.
bool afterEmailingNeedsBookmark() =>
    Env.isDesktop && defaultTargetPlatform == TargetPlatform.macOS;

/// The macOS runner's `invoice_ninja/folder_access` channel
/// (`macos/Runner/NinjaFolderAccess.swift`): a folder the user picked in the
/// sandboxed app is writable only for that launch, unless the app keeps a
/// security-scoped bookmark of it (the
/// `com.apple.security.files.bookmarks.app-scope` entitlement).
class MacFolderAccess {
  const MacFolderAccess();

  static const _channel = MethodChannel('invoice_ninja/folder_access');

  /// A bookmark of [path], made while the open panel's grant still holds —
  /// right after the pick.
  Future<String> bookmark(String path) async {
    final result = await _channel.invokeMethod<String>('bookmark', {
      'path': path,
    });
    if (result == null || result.isEmpty) {
      throw PlatformException(code: 'no_bookmark');
    }
    return result;
  }

  /// Starts access to the folder [bookmark] names. Returns its path now, and
  /// a fresh bookmark when the old one was stale (moved or renamed). Throws
  /// [AfterEmailingFolderMissing] when it no longer resolves.
  Future<({String path, String? refreshed})> start(
    String bookmark,
    String folder,
  ) async {
    final Map<Object?, Object?>? result;
    try {
      result = await _channel.invokeMapMethod<Object?, Object?>('start', {
        'bookmark': bookmark,
      });
    } on PlatformException {
      throw AfterEmailingFolderMissing(folder);
    }
    final path = result?['path'];
    if (path is! String || path.isEmpty) {
      throw AfterEmailingFolderMissing(folder);
    }
    final refreshed = result?['bookmark'];
    return (path: path, refreshed: refreshed is String ? refreshed : null);
  }

  Future<void> stop(String path) async {
    try {
      await _channel.invokeMethod<void>('stop', {'path': path});
    } on PlatformException {
      // Access ends with the process anyway.
    }
  }
}

/// Writes into the chosen folder with `dart:io`; on macOS inside the access
/// its bookmark grants.
class IoAfterEmailingFolder implements AfterEmailingFolder {
  const IoAfterEmailingFolder({this.mac = const MacFolderAccess()});

  final MacFolderAccess mac;

  @override
  Future<AfterEmailingSaved?> write({
    required String folder,
    required String bookmark,
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (afterEmailingNeedsBookmark() && bookmark.isNotEmpty) {
      final access = await mac.start(bookmark, folder);
      try {
        final file = await _writeInto(access.path, folder, fileName, bytes);
        return file == null
            ? null
            : (path: file.path, refreshedBookmark: access.refreshed);
      } finally {
        await mac.stop(access.path);
      }
    }
    final file = await _writeInto(folder, folder, fileName, bytes);
    return file == null ? null : (path: file.path, refreshedBookmark: null);
  }

  Future<File?> _writeInto(
    String path,
    String shown,
    String fileName,
    Uint8List bytes,
  ) async {
    if (!await Directory(path).exists()) {
      throw AfterEmailingFolderMissing(shown);
    }
    return writeUniqueFile(folder: path, fileName: fileName, bytes: bytes);
  }
}
