import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/utils/url_safety.dart';

/// One official preview image from the gallery's media host, top-aligned and
/// cropped to its box: a card shows the top of the page, the detail screen
/// the whole page.
///
/// On the web the image is fetched with CORS first and, if the media host
/// doesn't allow that, drawn as a plain `<img>` (`WebHtmlElementStrategy
/// .fallback`) — a preview is only ever looked at, never read back.
class GalleryPreviewImage extends StatelessWidget {
  const GalleryPreviewImage({
    super.key,
    required this.preview,
    this.fit = BoxFit.cover,
    this.semanticLabel,
  });

  final GalleryPreview? preview;
  final BoxFit fit;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final url = preview?.url;
    final placeholder = ColoredBox(color: t.surfaceAlt);
    if (url == null || !galleryImageUrlAllowed(url)) {
      return Stack(
        fit: StackFit.expand,
        children: [
          placeholder,
          Center(
            child: Icon(Icons.image_not_supported_outlined, color: t.ink4),
          ),
        ],
      );
    }
    return Image.network(
      url,
      fit: fit,
      alignment: Alignment.topCenter,
      semanticLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
      gaplessPlayback: true,
      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
      frameBuilder: (context, child, frame, sync) =>
          sync || frame != null ? child : placeholder,
      errorBuilder: (context, _, _) => Stack(
        fit: StackFit.expand,
        children: [
          placeholder,
          Center(child: Icon(Icons.broken_image_outlined, color: t.ink4)),
        ],
      ),
    );
  }
}

/// A preview may come over https from anywhere the gallery says, or over
/// plain http only from the gallery's own host (a local User Portal).
bool galleryImageUrlAllowed(String url) {
  if (!isSafeWebUrl(url)) return false;
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  if (uri.scheme == 'https') return true;
  return uri.host == Uri.tryParse(kGalleryApiUrl)?.host;
}
