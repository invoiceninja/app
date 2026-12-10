import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/domain/gallery/gallery_presentation.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_preview_image.dart';

/// The card subtitle: what [item] is for ("Statement · also invoices").
String galleryKindText(BuildContext context, GalleryItem item) =>
    galleryKindKeys(item).map(context.tr).join(' · ');

/// The page-shaped thumbnail every gallery card opens with.
class GalleryThumb extends StatelessWidget {
  const GalleryThumb({super.key, required this.child, this.footer});

  final Widget child;

  /// Chips over the bottom-start corner.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return AspectRatio(
      aspectRatio: 0.78,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.surfaceAlt,
          border: Border.all(color: t.border),
          borderRadius: BorderRadius.circular(InRadii.r2),
          boxShadow: t.shadow1,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(InRadii.r2 - 1),
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              if (footer != null)
                PositionedDirectional(
                  start: 8,
                  bottom: 8,
                  end: 8,
                  child: footer!,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small rounded label on a card or the detail header.
class GalleryChip extends StatelessWidget {
  const GalleryChip({
    super.key,
    required this.label,
    this.icon,
    this.tone = GalleryChipTone.neutral,
  });

  final String label;
  final IconData? icon;
  final GalleryChipTone tone;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final (bg, fg) = switch (tone) {
      GalleryChipTone.neutral => (t.surface, t.ink2),
      GalleryChipTone.accent => (t.accentSoft, t.accentInk),
      GalleryChipTone.warning => (t.warningSoft, t.warning),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(InRadii.r1),
        border: tone == GalleryChipTone.neutral
            ? Border.all(color: t.border)
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum GalleryChipTone { neutral, accent, warning }

/// "Invoice Ninja ✓ · 1,240+ adds".
class GalleryCreatorLine extends StatelessWidget {
  const GalleryCreatorLine({
    super.key,
    required this.creator,
    this.addedLabel,
    this.prefix,
    this.style,
  });

  final GalleryCreator creator;
  final String? addedLabel;

  /// Leads the line ("5 templates  ·  Invoice Ninja ✓").
  final String? prefix;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final s = style ?? TextStyle(fontSize: 12, color: t.ink3);
    return Row(
      children: [
        if (prefix != null)
          Flexible(
            child: Text(
              '${prefix!}  ·  ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: s,
            ),
          ),
        Flexible(
          child: Text(
            creator.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: s,
          ),
        ),
        if (creator.official) ...[
          const SizedBox(width: 4),
          Tooltip(
            message: context.tr('gallery_official'),
            child: Icon(
              Icons.verified_outlined,
              size: (s.fontSize ?? 12) + 2,
              color: t.accent,
              semanticLabel: context.tr('gallery_official'),
            ),
          ),
        ],
        if (addedLabel != null)
          Flexible(
            child: Text(
              '  ·  ${context.tr('gallery_added_count', {'count': addedLabel!})}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: s,
            ),
          ),
      ],
    );
  }
}

/// A tappable card with a thumbnail and up to three lines under it.
class GalleryTile extends StatelessWidget {
  const GalleryTile({
    super.key,
    required this.thumb,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.semanticsLabel,
    this.footer,
    this.overline,
    this.titleTrailing,
  });

  /// Beside the title, at its end (the official badge).
  final Widget? titleTrailing;

  /// A small uppercase line above the title (what the item is, in a set).
  final String? overline;
  final Widget thumb;
  final String title;
  final String subtitle;
  final Widget? footer;
  final VoidCallback onTap;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(InRadii.r2),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                thumb,
                const SizedBox(height: 10),
                if (overline != null) ...[
                  Text(
                    overline!.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                      color: t.ink3,
                    ),
                  ),
                  const SizedBox(height: 3),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: t.ink,
                        ),
                      ),
                    ),
                    if (titleTrailing != null) ...[
                      const SizedBox(width: 8),
                      titleTrailing!,
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: t.ink3),
                ),
                if (footer != null) ...[const SizedBox(height: 3), footer!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One item in a grid.
class GalleryItemCard extends StatelessWidget {
  const GalleryItemCard({
    super.key,
    required this.item,
    required this.onTap,
    this.inSet = false,
  });

  final GalleryItem item;
  final VoidCallback onTap;

  /// On a set's page: what it is above the name and what it works for under
  /// it, with no creator line (the set names its creator once).
  final bool inSet;

  @override
  Widget build(BuildContext context) {
    final requires = galleryRequiresVersion(item);
    final kind = galleryKindText(context, item);
    final chips = [
      if (item.adaptsTo.visualDesigner)
        GalleryChip(
          label: context.tr('visual_designer'),
          icon: Icons.dashboard_customize_outlined,
          tone: GalleryChipTone.accent,
        ),
      if (requires != null)
        GalleryChip(
          label: context.tr('gallery_requires_short', {'version': requires}),
          tone: GalleryChipTone.warning,
        ),
    ];
    return GalleryTile(
      onTap: onTap,
      semanticsLabel: [
        item.name,
        kind,
        item.creator.name,
        if (requires != null)
          context.tr('gallery_requires', {'version': requires}),
      ].join(', '),
      thumb: GalleryThumb(
        footer: chips.isEmpty
            ? null
            : Wrap(spacing: 6, runSpacing: 6, children: chips),
        child: GalleryPreviewImage(
          preview: item.previews.isEmpty ? null : item.previews.first,
        ),
      ),
      overline: inSet ? kind : null,
      title: item.name,
      titleTrailing: !inSet && item.creator.official
          ? Tooltip(
              message: context.tr('gallery_official'),
              child: Icon(
                Icons.verified,
                size: 16,
                color: context.inTheme.accent,
                semanticLabel: context.tr('gallery_official'),
              ),
            )
          : null,
      subtitle: inSet
          ? [
              for (final row in galleryWorksFor(item))
                for (final label in row.label) context.tr(label),
            ].join(', ')
          : [
              kind,
              item.creator.name,
              if (item.addedLabel != null)
                context.tr('gallery_added_count', {'count': item.addedLabel!}),
            ].join(' · '),
    );
  }
}

/// One set in the Sets category: up to three of its items' previews side by
/// side.
class GallerySetCard extends StatelessWidget {
  const GallerySetCard({super.key, required this.set, required this.onTap});

  final GallerySetSummary set;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final previews = set.previews.take(3).toList();
    final name = context.tr('gallery_set_name', {'name': set.name});
    return GalleryTile(
      onTap: onTap,
      semanticsLabel: [
        name,
        set.description ?? '',
        set.creator.name,
      ].where((s) => s.isNotEmpty).join(', '),
      thumb: AspectRatio(
        aspectRatio: 1.6,
        child: Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                flex: i == 0 ? 5 : 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.surfaceAlt,
                    border: Border.all(color: t.border),
                    borderRadius: BorderRadius.circular(InRadii.r1),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(InRadii.r1 - 1),
                    child: SizedBox.expand(
                      child: GalleryPreviewImage(
                        preview: i < previews.length ? previews[i] : null,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      title: name,
      subtitle: set.description ?? '',
      footer: GalleryCreatorLine(
        creator: set.creator,
        prefix: set.itemCount > 0
            ? context.tr('gallery_template_count', {
                'count': '${set.itemCount}',
              })
            : null,
      ),
    );
  }
}
