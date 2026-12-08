import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pasteboard/pasteboard.dart';

import 'package:admin/data/services/upload_source.dart';
import 'package:admin/utils/file_type.dart';

final _log = Logger('ClipboardFiles');

/// The clipboard's copied files, as paths; none on the web. A test swaps in
/// its own, so no platform channel is needed.
@visibleForTesting
Future<List<String>> Function() clipboardFilePaths = Pasteboard.files;

/// The clipboard's image, as the platform encodes it.
@visibleForTesting
Future<Uint8List?> Function() clipboardImageBytes = () => Pasteboard.image;

/// What is on the clipboard to attach: the files copied in Finder or
/// Explorer, else an image (a screenshot, a picture copied from a page).
/// Empty for text, for nothing, and when the clipboard can't be read (a
/// browser the user refused).
///
/// Files first: copying one puts its icon on the clipboard as an image too.
Future<List<UploadSource>> clipboardUploadSources({DateTime? now}) async {
  try {
    final paths = kIsWeb ? const <String>[] : await clipboardFilePaths();
    if (paths.isNotEmpty) return [for (final p in paths) fileUploadSource(p)];
    final image = await _pngOrKnown(await clipboardImageBytes());
    if (image == null) return const [];
    final name = pastedImageName(now ?? DateTime.now(), image.extension);
    return [BytesUploadSource(image.bytes, name)];
  } catch (e) {
    _log.info('clipboard unavailable: $e');
    return const [];
  }
}

/// [bytes] in a format the server takes, made a PNG when it isn't (Windows
/// hands over a BMP); null when it is no image.
Future<({Uint8List bytes, String extension})?> _pngOrKnown(
  Uint8List? bytes,
) async {
  if (bytes == null || bytes.isEmpty) return null;
  final known = imageExtensionOf(bytes);
  if (known != null) return (bytes: bytes, extension: known);
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return png == null
        ? null
        : (bytes: png.buffer.asUint8List(), extension: 'png');
  } finally {
    codec.dispose();
  }
}

/// `Pasted_20261208_143012.png`: the camera's convention for a photo's name.
@visibleForTesting
String pastedImageName(DateTime t, String extension) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Pasted_${t.year}${two(t.month)}${two(t.day)}_'
      '${two(t.hour)}${two(t.minute)}${two(t.second)}.$extension';
}
