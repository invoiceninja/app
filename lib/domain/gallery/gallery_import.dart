/// What Custom Designs' Import Design does with what was pasted: a gallery ID
/// or link opens that item in the in-app gallery; a gallery envelope ("Copy
/// design code" on invoiceninja.org) imports its design; anything else is
/// today's design JSON (PLAN 3c item 2, gallery-api.md, "The envelope").
///
/// A pasted URL is parsed for its ID and never fetched.
library;

import 'dart:convert';

import 'package:admin/domain/gallery/gallery_links.dart';

sealed class DesignImport {
  const DesignImport();
}

/// Open the gallery item or set [ref] names.
final class OpenGalleryImport extends DesignImport {
  const OpenGalleryImport(this.ref);

  final GalleryRef ref;
}

/// The website's code for an email or portal style, pasted where a design
/// goes, while no gallery page can say where it belongs.
final class NotADesignImport extends DesignImport {
  const NotADesignImport();
}

/// Import [json] as a design, the way Import Design always has.
final class DesignJsonImport extends DesignImport {
  const DesignJsonImport(this.json);

  final String json;
}

/// Decides what [pasted] is. [galleryLive] gates the gallery paths: before
/// the gallery is live an ID or link is just text that isn't JSON, as it
/// always was.
DesignImport resolveDesignImport(String pasted, {required bool galleryLive}) {
  final text = pasted.trim();
  final envelope = _envelope(text);
  if (envelope != null) {
    final design = _envelopeDesignJson(envelope);
    if (design != null) return DesignJsonImport(design);
    // An email or portal style's code pasted into a design box: its page
    // says where it goes.
    final id = (envelope['gallery'] as Map)['id'];
    if (galleryLive && id is String && isGalleryItemId(id.toLowerCase())) {
      return OpenGalleryImport(GalleryItemRef(id.toLowerCase()));
    }
    // Imported as JSON it would open a blank, unnamed design.
    return const NotADesignImport();
  }
  if (galleryLive && !_looksLikeHashid(text)) {
    final ref = parseGalleryReference(text);
    if (ref != null) return OpenGalleryImport(ref);
  }
  return DesignJsonImport(pasted);
}

/// An Invoice Ninja id (`Wpmbk5ezJn`) fits the item-ID pattern too. Gallery
/// IDs are shown in lowercase and docs codes in capitals (`TS2`); a hashid
/// mixes the two, so a bare word that does is not taken for a gallery ID.
bool _looksLikeHashid(String text) =>
    !text.contains('/') &&
    RegExp('[a-z]').hasMatch(text) &&
    RegExp('[A-Z]').hasMatch(text);

/// The website's design code ("Copy design code") as the Custom Designs export
/// Import Design reads, or null when [pasted] is no design envelope — for an
/// import box that takes JSON only (the visual designer's).
String? designJsonFromEnvelope(String pasted) {
  final envelope = _envelope(pasted.trim());
  return envelope == null ? null : _envelopeDesignJson(envelope);
}

/// The envelope `{"gallery": {...}, "kind": …, "content": {...}}`, or null.
Map<String, Object?>? _envelope(String text) {
  if (!text.startsWith('{')) return null;
  final Object? parsed;
  try {
    parsed = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (parsed is! Map) return null;
  final map = parsed.map((k, v) => MapEntry('$k', v));
  if (map['gallery'] is! Map || map['content'] is! Map) return null;
  return map;
}

/// A design or template envelope as the Custom Designs export Import Design
/// reads (`is_template` and `entities` kept, a block design's `blocks`
/// inside `design`), or null for another kind.
String? _envelopeDesignJson(Map<String, Object?> envelope) {
  final kind = envelope['kind'];
  if (kind != 'design' && kind != 'template') return null;
  final content = (envelope['content'] as Map).map((k, v) => MapEntry('$k', v));
  final design = content['design'];
  if (design is! Map) return null;
  final blocks = content['blocks'];
  final template = kind == 'template';
  return jsonEncode({
    'is_template': template,
    'entities': template && content['entities'] is String
        ? content['entities']
        : '',
    'design': {
      ...design.map((k, v) => MapEntry('$k', v)),
      // Blocks only for a design: a template has none (gallery-api.md, its
      // content shapes), and blocks would send it to the visual designer,
      // which saves a plain design.
      if (!template && blocks is List && blocks.isNotEmpty) 'blocks': blocks,
    },
  });
}
