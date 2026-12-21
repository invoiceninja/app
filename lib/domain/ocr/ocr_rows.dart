/// Recognised text put back into printed rows — shared by receipt OCR
/// (`docs/receipt-ocr.md`) and business card OCR
/// (`docs/business-card-ocr.md`).
///
/// A leaf: no engine, no Flutter. The engines (Vision, ML Kit,
/// Windows.Media.Ocr) hand over text fragments with boxes; [rebuildRows]
/// puts them back into printed rows, because no engine returns a label and
/// its value together — ML Kit groups text by column, Vision by observation.
library;

import 'dart:math' as math;

import 'package:admin/utils/search_fold.dart';

/// One piece of recognised text and where it sits on the page, in
/// normalised top-left coordinates (0–1 on both axes). Engines that report
/// pixels or a bottom-left origin are converted before they get here.
class OcrFragment {
  const OcrFragment(this.text, this.left, this.top, this.width, this.height);

  /// An engine-shaped map (`text`, `x`, `y`, `w`, `h`) — the channel's wire
  /// format. Null for an entry without text.
  static OcrFragment? fromMap(Object? m) {
    if (m is! Map) return null;
    final text = m['text'];
    if (text is! String || text.trim().isEmpty) return null;
    double n(Object? v) => v is num ? v.toDouble() : 0;
    return OcrFragment(text, n(m['x']), n(m['y']), n(m['w']), n(m['h']));
  }

  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  double get bottom => top + height;
  double get centerY => top + height / 2;
}

/// A printed row: the fragments that share a horizontal band, left to right.
class OcrRow {
  OcrRow(this.fragments);

  final List<OcrFragment> fragments;

  late final String text = fragments.map((f) => f.text.trim()).join(' ');
  late final String folded = foldSearchText(text);
  double get top => fragments.map((f) => f.top).reduce(math.min);
}

/// [fragments] grouped into printed rows, top to bottom, each left to right.
/// A fragment joins a row when its vertical centre falls inside the row's
/// band — so a label and an amount printed on the same line meet again even
/// when the engine returned them in different blocks.
List<OcrRow> rebuildRows(Iterable<OcrFragment> fragments) {
  final sorted = fragments.where((f) => f.text.trim().isNotEmpty).toList()
    ..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <List<OcrFragment>>[];
  final bands = <(double, double)>[];
  for (final f in sorted) {
    var placed = false;
    for (var i = rows.length - 1; i >= 0 && i >= rows.length - 3; i--) {
      final (top, bottom) = bands[i];
      if (f.centerY >= top && f.centerY <= bottom) {
        rows[i].add(f);
        // The band grows to hold the row's fragments; a fragment joins only
        // by its centre, so a tall one can't pull in the rows around it.
        bands[i] = (math.min(top, f.top), math.max(bottom, f.bottom));
        placed = true;
        break;
      }
    }
    if (!placed) {
      rows.add([f]);
      bands.add((f.top, f.bottom));
    }
  }
  return [
    for (final r in rows) OcrRow(r..sort((a, b) => a.left.compareTo(b.left))),
  ];
}
