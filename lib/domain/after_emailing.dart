import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:admin/utils/file_names.dart';

// What a desktop does with a document once the server has emailed it: print
// it, save its PDF to a folder, or both (docs/after-emailing.md). Invoices
// only for now; a quote or credit is another entry in
// [kAfterEmailingEntityTypes] and its PDF source in `Services`.

/// The outbox wire names whose landed `email_entity` row sets the actions
/// off. Invoices only, for now.
const Set<String> kAfterEmailingEntityTypes = {'invoice'};

/// A printer the user chose, as `printing` names it: [url] is what it is
/// found by again, [name] what the card and a toast say.
@immutable
class ChosenPrinter {
  const ChosenPrinter({required this.url, required this.name});

  final String url;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is ChosenPrinter && other.url == url && other.name == name;

  @override
  int get hashCode => Object.hash(url, name);
}

/// The device preference behind Device Settings → Forms → After Emailing an
/// Invoice (`DevicePrefKeys.afterEmailing`), as one JSON blob.
@immutable
class AfterEmailingPrefs {
  const AfterEmailingPrefs({
    this.print = false,
    this.printer,
    this.save = false,
    this.folder = '',
    this.folderBookmark = '',
  });

  /// Print the sent document.
  final bool print;

  /// The printer to print to with no dialog; null opens the print dialog.
  final ChosenPrinter? printer;

  /// Save the sent document's PDF into [folder].
  final bool save;

  /// The folder the user picked; empty when none is.
  final String folder;

  /// macOS only: the security-scoped bookmark that keeps [folder] writable
  /// across launches of the sandboxed app (base64). Empty elsewhere.
  final String folderBookmark;

  static const off = AfterEmailingPrefs();

  /// Whether anything happens after an email.
  bool get any => print || save;

  AfterEmailingPrefs copyWith({
    bool? print,
    ChosenPrinter? printer,
    bool clearPrinter = false,
    bool? save,
    String? folder,
    String? folderBookmark,
  }) => AfterEmailingPrefs(
    print: print ?? this.print,
    printer: clearPrinter ? null : (printer ?? this.printer),
    save: save ?? this.save,
    folder: folder ?? this.folder,
    folderBookmark: folderBookmark ?? this.folderBookmark,
  );

  /// Unreadable or missing reads as everything off.
  static AfterEmailingPrefs decode(String? raw) {
    if (raw == null || raw.isEmpty) return off;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return off;
      final url = json['printer_url'];
      final name = json['printer_name'];
      return AfterEmailingPrefs(
        print: json['print'] == true,
        printer: url is String && url.isNotEmpty
            ? ChosenPrinter(url: url, name: name is String ? name : url)
            : null,
        save: json['save'] == true,
        folder: json['folder'] is String ? json['folder'] as String : '',
        folderBookmark: json['folder_bookmark'] is String
            ? json['folder_bookmark'] as String
            : '',
      );
    } on FormatException {
      return off;
    }
  }

  String encode() => jsonEncode({
    'print': print,
    if (printer != null) 'printer_url': printer!.url,
    if (printer != null) 'printer_name': printer!.name,
    'save': save,
    if (folder.isNotEmpty) 'folder': folder,
    if (folderBookmark.isNotEmpty) 'folder_bookmark': folderBookmark,
  });

  @override
  bool operator ==(Object other) =>
      other is AfterEmailingPrefs &&
      other.print == print &&
      other.printer == printer &&
      other.save == save &&
      other.folder == folder &&
      other.folderBookmark == folderBookmark;

  @override
  int get hashCode => Object.hash(print, printer, save, folder, folderBookmark);
}

/// The name a sent document's PDF is saved under: its number, `.pdf`
/// (`0042.pdf`), made safe for every desktop's file system. A document with
/// no number (the server numbers one when it is sent, so this is rare) falls
/// back to [fallbackBase], the name a download would use.
String afterEmailingFileName({
  required String number,
  required String fallbackBase,
}) {
  final base = number.trim().isEmpty ? fallbackBase : number.trim();
  return '${sanitizeFileName(base, fallback: 'invoice')}.pdf';
}
