import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/domain/gallery/gallery_share.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_gate.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_share_sheet.dart';

/// "Find more" under a setting the gallery has choices for: opens the
/// in-app gallery on [category]. Draws nothing until the gallery is live.
class GalleryFindMoreLink extends StatelessWidget {
  const GalleryFindMoreLink({
    super.key,
    required this.category,
    this.labelKey = 'gallery_find_more',
  });

  final String category;
  final String labelKey;

  @override
  Widget build(BuildContext context) {
    return GalleryAvailable(
      builder: (context) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton.icon(
          style: TextButton.styleFrom(textStyle: const TextStyle(fontSize: 13)),
          onPressed: () => context.go(galleryCategoryRoute(category)),
          icon: const Icon(Icons.auto_awesome_mosaic_outlined, size: 16),
          label: Text(context.tr(labelKey)),
        ),
      ),
    );
  }
}

/// "Browse templates" as an outlined button, for an intro row.
class GalleryBrowseButton extends StatelessWidget {
  const GalleryBrowseButton({super.key, this.category});

  final String? category;

  @override
  Widget build(BuildContext context) {
    return GalleryAvailable(
      builder: (context) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: () => context.go(
          category == null ? kGalleryRoute : galleryCategoryRoute(category!),
        ),
        icon: const Icon(Icons.auto_awesome_mosaic_outlined, size: 18),
        label: Text(context.tr('gallery_browse')),
      ),
    );
  }
}

/// "Share this email style" / "Share this portal style": opens the share
/// sheet on what [draft] builds. Draws nothing until the gallery is live,
/// for anyone who may not share (admins only), or while [draft] has nothing
/// to share.
class GalleryShareLink extends StatelessWidget {
  const GalleryShareLink({
    super.key,
    required this.labelKey,
    required this.draft,
  });

  final String labelKey;

  /// Built at tap time from the field as it is now; null while it's empty.
  final GalleryShareDraft? Function() draft;

  @override
  Widget build(BuildContext context) {
    return GalleryAvailable(
      builder: (context) {
        if (!mayShareToGallery(context) || draft() == null) {
          return const SizedBox.shrink();
        }
        return TextButton.icon(
          style: TextButton.styleFrom(textStyle: const TextStyle(fontSize: 13)),
          onPressed: () {
            final d = draft();
            if (d != null) {
              unawaited(showGalleryShareSheet(context, draft: d));
            }
          },
          icon: const Icon(Icons.ios_share, size: 16),
          label: Text(context.tr(labelKey)),
        );
      },
    );
  }
}
