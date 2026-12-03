/// Adding a gallery item by hand: the code to copy and the steps to paste it,
/// for a server that can't add from the gallery itself (PLAN 3c item 5, 5a
/// "server too old").
///
/// The code is what this app's own boxes already accept — so the steps work
/// on any server: a design or template as the Custom Designs export
/// (`Design.toApiJson`'s shape, which Import Design reads), an email style
/// as its HTML, a portal style as its CSS.
library;

import 'dart:convert';

import 'package:admin/data/models/gallery/gallery_models.dart';

/// What to copy for [item], or null when its content isn't there (a list
/// row, a withdrawn item) or its kind is one this app doesn't know.
String? galleryByHandCode(GalleryItem item) {
  final content = item.content;
  if (content == null) return null;
  switch (item.kind) {
    case GalleryKind.design:
    case GalleryKind.template:
      final design = content['design'];
      if (design is! Map) return null;
      final blocks = content['blocks'];
      final template = item.kind == GalleryKind.template;
      return const JsonEncoder.withIndent('  ').convert({
        'name': galleryCopyName(item),
        'is_template': template,
        'entities': template
            ? (content['entities'] is String ? content['entities'] : '')
            : '',
        'design': {
          ...design.map((k, v) => MapEntry('$k', v)),
          // A block design keeps its blocks: Import Design opens it in the
          // visual designer.
          if (blocks is List && blocks.isNotEmpty) 'blocks': blocks,
        },
      });
    case GalleryKind.emailStyle:
      final html = content['email_style_custom'];
      return html is String && html.isNotEmpty ? html : null;
    case GalleryKind.portalStyle:
      final css = content['portal_custom_css'];
      return css is String && css.isNotEmpty ? css : null;
    case GalleryKind.unknown:
      return null;
  }
}

/// The name a copy is saved under: "Color statement (Invoice Ninja)"
/// (PLAN 3h's dialog copy line).
String galleryCopyName(GalleryItem item) => item.creator.name.isEmpty
    ? item.name
    : '${item.name} (${item.creator.name})';

/// The by-hand steps for [item], as translation keys in order.
List<String> galleryByHandStepKeys(GalleryItem item) => switch (item.kind) {
  GalleryKind.emailStyle => const [
    'gallery_by_hand_copy_email',
    'gallery_by_hand_open_email',
    'gallery_by_hand_paste_email',
  ],
  GalleryKind.portalStyle => const [
    'gallery_by_hand_copy_portal',
    'gallery_by_hand_open_portal',
    'gallery_by_hand_paste_portal',
  ],
  _ => const [
    'gallery_by_hand_copy_design',
    'gallery_by_hand_open_designs',
    'gallery_by_hand_paste_design',
  ],
};
