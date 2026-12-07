/// How the gallery and Invoice Ninja each hold a design (gallery-api.md,
/// "Content, by kind").
///
/// Invoice Ninja keeps a visual design's blocks and their settings inside
/// `design`; the gallery keeps them beside it. One place knows which fields
/// move, so sharing, adding by hand and importing can't disagree.
library;

/// What a visual design stores with its blocks: page size, margins, fonts, its
/// own CSS. The gallery refuses one without blocks, and any other field.
const List<String> kGalleryBlockSettings = [
  'documentSettings',
  'pageSettings',
  'customCss',
  'templateId',
  'builderGridVersion',
  'layout',
];

/// A gallery item's [content] as the `design` Invoice Ninja stores, or null
/// when it holds no design. Blocks (and their settings) only for a design, and
/// only when there are any: a [template] has none (they would send it to the
/// visual designer, which saves a plain design), and an empty list would make
/// the server ignore the HTML.
Map<String, Object?>? designFromGalleryContent(
  Map<String, Object?> content, {
  required bool template,
}) {
  final design = content['design'];
  if (design is! Map) return null;
  final blocks = content['blocks'];
  final visual = !template && blocks is List && blocks.isNotEmpty;
  return {
    ...design.map((k, v) => MapEntry('$k', v)),
    if (visual) ...{'blocks': blocks, ...galleryBlockSettings(content)},
  };
}

/// The block settings [from] carries, without the empty ones.
Map<String, Object?> galleryBlockSettings(Map<String, Object?> from) => {
  for (final key in kGalleryBlockSettings)
    if (from[key] case final Object value when value != '') key: value,
};
