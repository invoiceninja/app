import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// No photo leaves the app with its location (docs/photo-location.md).
///
/// Structural, because an upload that skips the check works perfectly: what it
/// gives away is in the file, and nobody looks. A file part is made only by
/// [UploadSource.toMultipartFile], which takes the location out; the few
/// places that make one another way are listed, each with its reason.
void main() {
  const madeElsewhere = {
    // Where it is taken out.
    'lib/data/services/upload_source.dart',
    'lib/data/services/upload_source_seam_io.dart',
    // The chunked upload, which calls photoBytesToSend itself.
    'lib/data/services/api_client.dart',
    // Wraps a part toMultipartFile made, to rename it.
    'lib/data/services/docuninja/docuninja_client.dart',
    // CSV imports.
    'lib/data/services/import_api.dart',
  };

  String codeOf(String path) => File(
    path,
  ).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');

  final lib = {
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart'))
        f.path.replaceAll(r'\', '/'): codeOf(f.path),
  };

  test('a file part is made by UploadSource', () {
    final makes = RegExp(r'MultipartFile(\.\w+)?\(\s*\S');
    final found = {
      for (final MapEntry(:key, :value) in lib.entries)
        if (makes
            .allMatches(value)
            .any((m) => !value.substring(0, m.start).endsWith('to')))
          key,
    };
    expect(
      found,
      madeElsewhere,
      reason:
          'Send a file with UploadSource.toMultipartFile (BytesUploadSource '
          'for bytes), so that a photo loses its location.',
    );
  });

  test('both kinds of UploadSource, and the chunked upload, take it out', () {
    for (final (path, body) in [
      ('lib/data/services/upload_source.dart', 'toMultipartFile'),
      ('lib/data/services/upload_source_seam_io.dart', 'toMultipartFile'),
      ('lib/data/services/api_client.dart', 'uploadMultipartChunked'),
    ]) {
      final code = lib[path]!;
      final at = code.lastIndexOf('$body(');
      expect(at, greaterThan(0));
      expect(
        code.substring(at).contains('photoBytesToSend('),
        isTrue,
        reason: '$path: $body must send photoBytesToSend',
      );
    }
  });

  test('an image put in a design as text is cleaned first', () {
    // A picked image saved as a data URL, outside any file upload.
    final found = {
      for (final MapEntry(:key, :value) in lib.entries)
        if (value.contains(r';base64,${base64Encode(')) key,
    };
    expect(found, {
      'lib/ui/features/settings/views/advanced/invoice_design/wysiwyg/'
          'property_panel/property_editors/image_block_properties.dart',
      // A signature, drawn again from its pixels.
      'lib/domain/docuninja/docuninja_signature.dart',
    });
    expect(
      lib[found.firstWhere((p) => p.contains('image_block'))],
      contains('photoBytesToSend('),
    );
  });
}
