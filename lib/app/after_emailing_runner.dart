import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/domain/after_emailing.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/mutation.dart';

final _log = Logger('AfterEmailing');

/// A sent document's PDF, fetched after the send.
class SentDocumentPdf {
  const SentDocumentPdf({
    required this.bytes,
    required this.number,
    required this.fallbackBase,
  });

  final Uint8List bytes;

  /// The document's number; empty when it has none.
  final String number;

  /// The file name base to use when it has no number.
  final String fallbackBase;
}

/// Thrown by a [SentDocumentPdfSource] that found the document but not its
/// PDF, so the notice can name it.
class SentDocumentPdfUnavailable implements Exception {
  const SentDocumentPdfUnavailable({required this.number, this.cause});
  final String number;
  final Object? cause;

  @override
  String toString() => 'SentDocumentPdfUnavailable($number, $cause)';
}

/// Fetches the server's PDF of a document that was just emailed — the same
/// path the app's Download PDF takes, bound to [companyId]'s token.
typedef SentDocumentPdfSource =
    Future<SentDocumentPdf> Function({
      required String companyId,
      required String entityType,
      required String id,
    });

/// The printer half, behind an interface so tests never print.
abstract interface class AfterEmailingPrinter {
  /// Whether this platform prints to a named printer with no dialog.
  Future<bool> canPrintDirect();

  /// The printers that can take a job now.
  Future<List<ChosenPrinter>> availablePrinters();

  /// Prints with no dialog; false when the printer refused the job.
  Future<bool> printDirect(ChosenPrinter printer, Uint8List pdf, String name);

  /// Opens the system print dialog; false when the user cancelled it.
  Future<bool> printWithDialog(Uint8List pdf, String name);
}

/// The folder the PDF can't be written to is gone, or no longer reachable
/// (macOS: its bookmark no longer resolves).
class AfterEmailingFolderMissing implements Exception {
  const AfterEmailingFolderMissing(this.folder);
  final String folder;

  @override
  String toString() => 'AfterEmailingFolderMissing($folder)';
}

/// What a folder write did.
typedef AfterEmailingSaved = ({String path, String? refreshedBookmark});

/// The folder half, behind an interface so tests never touch a real folder.
abstract interface class AfterEmailingFolder {
  /// Writes [bytes] as [fileName] into [folder], never over an existing file.
  /// Throws [AfterEmailingFolderMissing] when the folder is gone; returns null
  /// when it is there but the write failed.
  Future<AfterEmailingSaved?> write({
    required String folder,
    required String bookmark,
    required String fileName,
    required Uint8List bytes,
  });
}

/// What went wrong, for the one toast that says so (`AfterEmailingHost`).
enum AfterEmailingProblem {
  /// The PDF could not be fetched, so nothing was printed or saved.
  pdfUnavailable,

  /// The chosen printer is gone; the print dialog opened instead.
  printerMissing,

  /// The printer refused the job, or printing threw.
  printFailed,

  /// Save is on with no folder chosen.
  noFolder,

  /// The chosen folder is gone or unreachable.
  folderMissing,

  /// The folder is there but the file could not be written.
  saveFailed,
}

@immutable
class AfterEmailingNotice {
  const AfterEmailingNotice(this.problem, {this.number = '', this.detail = ''});

  final AfterEmailingProblem problem;

  /// The document's number (or its file name when it has none).
  final String number;

  /// The printer's name or the folder's path, where the problem has one.
  final String detail;

  @override
  bool operator ==(Object other) =>
      other is AfterEmailingNotice &&
      other.problem == problem &&
      other.number == number &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(problem, number, detail);

  @override
  String toString() => 'AfterEmailingNotice($problem, $number, $detail)';
}

/// Prints and / or saves a document once the server has emailed it
/// (docs/after-emailing.md).
///
/// It listens to `SyncRepository.landed`, which carries only the rows the
/// server confirmed — an `email_entity` row queued offline fires when it is
/// finally sent, a failed one never — and only this device's outbox, so
/// only the device that sent it acts. The work runs after the row is gone,
/// one document at a time, and never holds the outbox: the next row is sent
/// while a PDF downloads. Nothing is retried; a failure is one notice.
class AfterEmailingRunner {
  AfterEmailingRunner({
    required Stream<LandedMutation> landed,
    required AfterEmailingPrefs Function() prefs,
    required this.supported,
    required SentDocumentPdfSource pdfSource,
    required AfterEmailingPrinter printer,
    required AfterEmailingFolder folder,
    Future<void> Function(String bookmark)? onBookmarkRefreshed,
  }) : _prefs = prefs,
       _pdfSource = pdfSource,
       _printer = printer,
       _folder = folder,
       _onBookmarkRefreshed = onBookmarkRefreshed {
    if (supported) _sub = landed.listen(_onLanded);
  }

  /// A desktop, natively. Elsewhere the runner never subscribes.
  final bool supported;

  final AfterEmailingPrefs Function() _prefs;
  final SentDocumentPdfSource _pdfSource;
  final AfterEmailingPrinter _printer;
  final AfterEmailingFolder _folder;
  final Future<void> Function(String bookmark)? _onBookmarkRefreshed;
  StreamSubscription<LandedMutation>? _sub;

  final StreamController<AfterEmailingNotice> _notices =
      StreamController<AfterEmailingNotice>.broadcast();

  /// One per failure, for the toast.
  Stream<AfterEmailingNotice> get notices => _notices.stream;

  /// The documents waiting their turn or being done, so a document handed
  /// over again before it is done is printed and saved once.
  final Set<String> _waiting = {};
  Future<void> _tail = Future.value();

  /// Completes once every document handed over so far is done (tests).
  @visibleForTesting
  Future<void> get idle => _tail;

  void _onLanded(LandedMutation m) {
    if (m.kind != MutationKind.emailEntity) return;
    if (!kAfterEmailingEntityTypes.contains(m.entityType)) return;
    if (m.entityId.isEmpty || m.entityId.startsWith('tmp_')) return;
    if (!_prefs().any) return;
    final key = '${m.companyId}|${m.entityType}|${m.entityId}';
    if (!_waiting.add(key)) return;
    _tail = _tail.then((_) async {
      try {
        await _run(m.companyId, m.entityType, m.entityId);
      } catch (e, st) {
        // Nothing here may reach the outbox or crash the app.
        _log.warning('After emailing ${m.entityType} ${m.entityId}', e, st);
      } finally {
        _waiting.remove(key);
      }
    });
  }

  Future<void> _run(String companyId, String entityType, String id) async {
    // Read again: the setting may have changed while this waited its turn.
    final prefs = _prefs();
    if (!prefs.any) return;

    final SentDocumentPdf pdf;
    try {
      pdf = await _pdfSource(
        companyId: companyId,
        entityType: entityType,
        id: id,
      );
    } catch (e, st) {
      _log.warning('No PDF of $entityType $id after emailing it', e, st);
      _notify(
        AfterEmailingProblem.pdfUnavailable,
        number: e is SentDocumentPdfUnavailable ? e.number : '',
      );
      return;
    }
    final fileName = afterEmailingFileName(
      number: pdf.number,
      fallbackBase: pdf.fallbackBase,
    );
    final label = pdf.number.isEmpty ? fileName : pdf.number;

    if (prefs.print) await _print(prefs, pdf.bytes, fileName, label);
    if (prefs.save) await _save(prefs, pdf.bytes, fileName, label);
  }

  Future<void> _print(
    AfterEmailingPrefs prefs,
    Uint8List bytes,
    String fileName,
    String label,
  ) async {
    try {
      final chosen = prefs.printer;
      if (chosen != null && await _printer.canPrintDirect()) {
        final printers = await _printer.availablePrinters();
        final match = printers.where((p) => p.url == chosen.url).firstOrNull;
        if (match != null) {
          if (!await _printer.printDirect(match, bytes, fileName)) {
            _notify(AfterEmailingProblem.printFailed, number: label);
          }
          return;
        }
        _notify(
          AfterEmailingProblem.printerMissing,
          number: label,
          detail: chosen.name,
        );
      }
      // No printer chosen, the chosen one is gone, or this desktop can't
      // print without asking: the print dialog, as Print PDF opens it. A
      // cancelled dialog is the user's answer, not a failure.
      await _printer.printWithDialog(bytes, fileName);
    } catch (e, st) {
      _log.warning('Printing $label after emailing it failed', e, st);
      _notify(AfterEmailingProblem.printFailed, number: label);
    }
  }

  Future<void> _save(
    AfterEmailingPrefs prefs,
    Uint8List bytes,
    String fileName,
    String label,
  ) async {
    if (prefs.folder.isEmpty) {
      _notify(AfterEmailingProblem.noFolder, number: label);
      return;
    }
    try {
      final saved = await _folder.write(
        folder: prefs.folder,
        bookmark: prefs.folderBookmark,
        fileName: fileName,
        bytes: bytes,
      );
      if (saved == null) {
        _notify(
          AfterEmailingProblem.saveFailed,
          number: label,
          detail: prefs.folder,
        );
        return;
      }
      final refreshed = saved.refreshedBookmark;
      if (refreshed != null && refreshed.isNotEmpty) {
        await _onBookmarkRefreshed?.call(refreshed);
      }
    } on AfterEmailingFolderMissing {
      _notify(
        AfterEmailingProblem.folderMissing,
        number: label,
        detail: prefs.folder,
      );
    } catch (e, st) {
      _log.warning('Saving $label after emailing it failed', e, st);
      _notify(
        AfterEmailingProblem.saveFailed,
        number: label,
        detail: prefs.folder,
      );
    }
  }

  void _notify(
    AfterEmailingProblem problem, {
    required String number,
    String detail = '',
  }) {
    if (_notices.isClosed) return;
    _notices.add(AfterEmailingNotice(problem, number: number, detail: detail));
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    // Not awaited: a close completes only once every listener has been told,
    // and a listener's zone may never run again.
    unawaited(_notices.close());
  }
}
