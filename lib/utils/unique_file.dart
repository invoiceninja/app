import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Writes [bytes] as [fileName] into [folder], never over a file that is
/// there: a name already taken gets ` (1)`, ` (2)`… Each candidate is created
/// with `exclusive: true`, so two quick writes can't both take the same name.
///
/// Returns the file written, or null when it could not be written (the folder
/// refused it, or a thousand names were taken). A file left half-written is
/// deleted. [fileName] must already be safe (`sanitizeFileName`).
///
/// Shared by a desktop download (`saveToDownloadsFolder`,
/// docs/file-downloads.md) and the after-emailing save
/// (docs/after-emailing.md).
Future<File?> writeUniqueFile({
  required String folder,
  required String fileName,
  required Uint8List bytes,
}) async {
  final stem = p.basenameWithoutExtension(fileName);
  final ext = p.extension(fileName);
  for (var n = 0; n < 1000; n++) {
    final name = n == 0 ? fileName : '$stem ($n)$ext';
    final file = File(p.join(folder, name));
    try {
      await file.create(exclusive: true);
    } on FileSystemException {
      if (file.existsSync()) continue; // Taken — try the next number.
      return null;
    }
    try {
      await file.writeAsBytes(bytes, flush: true);
    } on FileSystemException {
      try {
        await file.delete();
      } catch (_) {
        // Leaving an empty file behind is the lesser problem.
      }
      return null;
    }
    return file;
  }
  return null;
}
