import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/domain/gallery/gallery_presentation.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_browse_view_model.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_dialog.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_preview_image.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_scaffold.dart';

/// The pane width from which the previews and the details sit side by side.
const double kGalleryItemTwoColumnMinWidth = 860;

/// One gallery item: its previews, what it works for, how it adapts, and Add
/// (docs/template-gallery.md). `/gallery/<id>`.
class GalleryItemScreen extends StatefulWidget {
  const GalleryItemScreen({super.key, required this.id});

  final String id;

  @override
  State<GalleryItemScreen> createState() => _GalleryItemScreenState();
}

class _GalleryItemScreenState extends State<GalleryItemScreen> {
  late final GalleryDetailViewModel<GalleryItem> _vm;

  @override
  void initState() {
    super.initState();
    final repo = context.read<GalleryRepository>();
    _vm = GalleryDetailViewModel<GalleryItem>(
      ({bool refresh = false}) => repo.item(widget.id, refresh: refresh),
    );
    unawaited(_vm.load());
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        final item = _vm.value;
        return GalleryScaffold(
          title: item?.name ?? context.tr('templates'),
          siteUrl: item?.url,
          actions: [
            if (item != null && item.url.isNotEmpty)
              IconButton(
                tooltip: context.tr('copy_link'),
                icon: const Icon(Icons.link),
                onPressed: () =>
                    copyToClipboard(context, item.url, label: item.name),
              ),
          ],
          body: _body(context, item),
        );
      },
    );
  }

  Widget _body(BuildContext context, GalleryItem? item) {
    if (item != null) return _GalleryItemBody(item: item);
    if (_vm.loading || _vm.errorCode == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return GalleryErrorState(
      code: _vm.errorCode!,
      id: widget.id,
      withdrawnReason: _vm.withdrawnItem?.withdrawnReason,
      onRetry: () => _vm.load(refresh: true),
    );
  }
}

/// Not found, withdrawn, offline: what a gallery page says when it has no
/// item or set to show.
class GalleryErrorState extends StatelessWidget {
  const GalleryErrorState({
    super.key,
    required this.code,
    required this.id,
    required this.onRetry,
    this.withdrawnReason,
  });

  final String code;
  final String id;
  final String? withdrawnReason;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final browse = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
      onPressed: () => context.go(kGalleryRoute),
      child: Text(context.tr('gallery_browse')),
    );
    return switch (code) {
      GalleryException.notFound => EmptyState(
        icon: Icons.search_off,
        title: context.tr('gallery_not_found', {'id': id}),
        subtitle: context.tr('gallery_not_found_hint'),
        action: browse,
      ),
      GalleryException.withdrawn => EmptyState(
        icon: Icons.block,
        title: context.tr('gallery_withdrawn'),
        subtitle: withdrawnReason,
        action: browse,
      ),
      _ => EmptyState(
        icon: code == GalleryException.network
            ? Icons.cloud_off_outlined
            : Icons.error_outline,
        title: context.tr(switch (code) {
          GalleryException.network => 'gallery_offline_title',
          'rate_limited' => 'gallery_rate_limited',
          _ => 'gallery_error_title',
        }),
        subtitle: code == 'rate_limited'
            ? null
            : context.tr('gallery_offline_body'),
        action: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: Text(context.tr('retry')),
        ),
      ),
    };
  }
}

class _GalleryItemBody extends StatelessWidget {
  const _GalleryItemBody({required this.item});

  final GalleryItem item;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth >= kGalleryItemTwoColumnMinWidth) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: GalleryPreviewPane(item: item)),
                    const SizedBox(width: 32),
                    SizedBox(width: 380, child: _Details(item: item)),
                  ],
                ),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GalleryPreviewPane(item: item, compact: true),
              Padding(
                padding: const EdgeInsets.all(16),
                child: _Details(item: item),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The official previews: one page large, the others as thumbnails (wide)
/// or swiped (compact), and the caption.
class GalleryPreviewPane extends StatefulWidget {
  const GalleryPreviewPane({
    super.key,
    required this.item,
    this.compact = false,
  });

  final GalleryItem item;
  final bool compact;

  @override
  State<GalleryPreviewPane> createState() => _GalleryPreviewPaneState();
}

class _GalleryPreviewPaneState extends State<GalleryPreviewPane> {
  int _page = 0;
  late final PageController _pages = PageController();

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  String? _labelOf(GalleryPreview p) {
    final key = galleryPreviewLabelKey(p.label);
    return key == null ? null : context.tr(key);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final previews = widget.item.previews;
    final caption = _caption(context);
    final page = previews.isEmpty
        ? null
        : previews[_page.clamp(0, previews.length - 1)];
    Widget sheet(GalleryPreview? p) => DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white, // paper — white in dark mode too
        boxShadow: t.shadow2,
        borderRadius: BorderRadius.circular(2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: AspectRatio(
          aspectRatio: p?.aspectRatio ?? 1 / 1.294,
          child: GalleryPreviewImage(
            preview: p,
            fit: BoxFit.contain,
            semanticLabel: context.tr('gallery_preview_of', {
              'name': widget.item.name,
            }),
          ),
        ),
      ),
    );

    if (widget.compact) {
      final ratio = page?.aspectRatio ?? 1 / 1.294;
      return ColoredBox(
        color: t.surfaceAlt,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(40, 16, 40, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, c) => SizedBox(
                  height: (c.maxWidth / ratio).clamp(160.0, 520.0),
                  // A narrow desktop window gets this layout too, and a mouse
                  // doesn't drag a page by default.
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                    child: PageView.builder(
                      controller: _pages,
                      itemCount: previews.isEmpty ? 1 : previews.length,
                      onPageChanged: (i) => setState(() => _page = i),
                      itemBuilder: (context, i) => Center(
                        child: sheet(previews.isEmpty ? null : previews[i]),
                      ),
                    ),
                  ),
                ),
              ),
              if (previews.length > 1) ...[
                const SizedBox(height: 10),
                _Dots(
                  count: previews.length,
                  index: _page,
                  onTap: (i) {
                    final motion = InMotion.of(context)(InMotion.base);
                    if (motion == Duration.zero) {
                      _pages.jumpToPage(i);
                    } else {
                      unawaited(
                        _pages.animateToPage(
                          i,
                          duration: motion,
                          curve: InMotion.move,
                        ),
                      );
                    }
                  },
                ),
              ],
              if (page != null && _labelOf(page) != null) ...[
                const SizedBox(height: 6),
                Text(
                  _labelOf(page)!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: t.ink2),
                ),
              ],
              const SizedBox(height: 10),
              caption,
            ],
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: sheet(page),
              ),
            ),
            if (previews.length > 1) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < previews.length; i++)
                    _PageThumb(
                      preview: previews[i],
                      selected: i == _page,
                      label:
                          _labelOf(previews[i]) ??
                          context.tr('gallery_page_n', {'n': '${i + 1}'}),
                      onTap: () => setState(() => _page = i),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            caption,
          ],
        ),
      ),
    );
  }

  Widget _caption(BuildContext context) {
    final t = context.inTheme;
    final item = widget.item;
    final paper = item.adaptsTo.paper
        .map((p) => p == 'a4' ? 'A4' : (p == 'letter' ? 'Letter' : p))
        .toList();
    final text = [
      context.tr('gallery_caption'),
      if (paper.isNotEmpty)
        context.tr('gallery_checked_on', {'sizes': paper.join(' · ')}),
    ].join(' ');
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          text,
          style: TextStyle(fontSize: 12.5, color: t.ink3, height: 1.45),
        ),
        if (item.samplePdfUrl != null)
          TextButton(
            style: TextButton.styleFrom(
              textStyle: const TextStyle(fontSize: 12.5),
            ),
            onPressed: () => openExternalUrl(context, item.samplePdfUrl!),
            child: Text(context.tr('gallery_view_sample_pdf')),
          ),
      ],
    );
  }
}

class _PageThumb extends StatelessWidget {
  const _PageThumb({
    required this.preview,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final GalleryPreview preview;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(InRadii.r1),
            child: Container(
              width: 56,
              height: 72,
              decoration: BoxDecoration(
                color: Colors.white, // the paper
                borderRadius: BorderRadius.circular(InRadii.r1),
                border: Border.all(
                  color: selected ? t.accent : t.border,
                  width: selected ? 2 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(InRadii.r1 - 1),
                child: GalleryPreviewImage(preview: preview),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index, required this.onTap});

  final int count;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Semantics(
      label: context.tr('gallery_page_of', {
        'n': '${index + 1}',
        'count': '$count',
      }),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // The row is announced as one ("Page 2 of 3").
              excludeFromSemantics: true,
              onTap: () => onTap(i),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 8,
                  ),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == index ? t.accent : t.ink4,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Name, Add, and the answers: works for, adapts to you, about, set.
class _Details extends StatelessWidget {
  const _Details({required this.item});

  final GalleryItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final requires = galleryRequiresVersion(item);
    final works = galleryWorksFor(item);
    final fieldsKey = galleryFieldsKey(item.fields);
    final site =
        context.read<GalleryRepository?>()?.websiteUrl ?? galleryWebsiteUrl();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          galleryKindText(context, item).toUpperCase(),
          style: galleryOverline(t),
        ),
        const SizedBox(height: 6),
        SelectableText(
          item.name,
          style: TextStyle(
            fontSize: 26,
            height: 1.15,
            fontWeight: FontWeight.w700,
            color: t.ink,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 8),
        GalleryByLine(
          creator: item.creator,
          trailing: [
            context.tr('gallery_version_n', {'version': '${item.version}'}),
          ],
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: item.kind == GalleryKind.unknown
              ? null
              : () => startGalleryAdd(context, items: [item]),
          icon: const Icon(Icons.add),
          label: Text(
            context.tr(item.isPdf ? 'gallery_add_to_designs' : 'add'),
          ),
        ),
        const SizedBox(height: 10),
        GalleryIdRow(
          labelKey: 'gallery_template_id',
          tooltipKey: 'gallery_copy_id',
          id: item.id,
        ),
        const SizedBox(height: 10),
        const GallerySafetyLine(),
        if (requires != null)
          _Section(
            title: context.tr('gallery_before_you_add'),
            children: [
              _Line(
                icon: Icons.info_outline,
                tone: _Tone.muted,
                text: context.tr('gallery_requires', {'version': requires}),
              ),
            ],
          ),
        if (works.isNotEmpty)
          _Section(
            title: context.tr('gallery_works_for'),
            children: [
              for (var i = 0; i < works.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                _WorksFor(row: works[i]),
              ],
            ],
          ),
        if (item.isPdf ||
            item.kind == GalleryKind.emailStyle ||
            fieldsKey != null)
          _Section(
            title: context.tr('gallery_adapts_to_you'),
            children: [
              _Line.yesNo(
                item.adaptsTo.logo,
                context.tr('gallery_uses_logo'),
                context.tr('gallery_no_logo'),
              ),
              _Line.yesNo(
                item.adaptsTo.colours,
                context.tr('gallery_uses_colours'),
                context.tr('gallery_own_colours'),
              ),
              if (item.kind != GalleryKind.portalStyle)
                _Line.yesNo(
                  item.adaptsTo.language,
                  context.tr('gallery_translates'),
                  context.tr('gallery_english_only'),
                ),
              if (fieldsKey != null)
                _Line.yesNo(
                  item.fields == GalleryFields.usesSettings,
                  context.tr(fieldsKey),
                  context.tr(fieldsKey),
                ),
              if (item.adaptsTo.visualDesigner)
                _Line.yesNo(true, context.tr('gallery_visual_designer'), ''),
            ],
          ),
        if (item.description != null)
          _Section(
            title: context.tr('about'),
            children: [
              SelectableText(
                item.description!,
                style: TextStyle(color: t.ink2, height: 1.5),
              ),
            ],
          ),
        if (item.sets.isNotEmpty)
          _Section(
            title: context.tr('gallery_part_of_set'),
            children: [
              for (var i = 0; i < item.sets.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _SetCard(ref: item.sets[i], fallback: item),
              ],
            ],
          ),
        _Section(
          children: [
            Wrap(
              // Full width, so Report a problem sits at the end.
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 4,
              children: [
                if (item.url.isNotEmpty)
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: t.ink2),
                    onPressed: () => openExternalUrl(context, item.url),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    iconAlignment: IconAlignment.end,
                    label: Text(context.tr('gallery_open_website')),
                  ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: t.ink3),
                  onPressed: () =>
                      openExternalUrl(context, '$site/report/${item.id}'),
                  child: Text(context.tr('gallery_report_problem')),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// The small uppercase line over a title or a section.
TextStyle galleryOverline(InTheme t) => TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.7,
  color: t.ink3,
);

/// A template's or set's ID, which Import Design takes, with its Copy
/// button.
class GalleryIdRow extends StatelessWidget {
  const GalleryIdRow({
    super.key,
    required this.labelKey,
    required this.tooltipKey,
    required this.id,
  });

  final String labelKey;
  final String tooltipKey;
  final String id;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Row(
        children: [
          Text(
            context.tr(labelKey),
            style: TextStyle(fontSize: 13, color: t.ink3),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: LtrText(
              id,
              style: TextStyle(
                fontFamily: kMonoFontFamily,
                fontSize: 14,
                color: t.ink,
              ),
            ),
          ),
          Tooltip(
            message: context.tr(tooltipKey),
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: t.ink2,
                backgroundColor: t.surfaceAlt,
                minimumSize: const Size(64, 36),
              ),
              onPressed: () => copyToClipboard(context, id),
              icon: const Icon(Icons.content_copy, size: 16),
              label: Text(context.tr('copy')),
            ),
          ),
        ],
      ),
    );
  }
}

/// What it works for, as chips, and where to choose it.
class _WorksFor extends StatelessWidget {
  const _WorksFor({required this.row});

  final GalleryWorksForRow row;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final params = {
      for (final e in row.whereParams.entries) e.key: context.tr(e.value),
    };
    final path = row.where.map((k) => context.tr(k, params)).join(' › ');
    final hint = context.tr(
      row.settings.length > 1
          ? 'gallery_choose_under_each'
          : 'gallery_choose_under',
      {'where': path},
    );
    final at = hint.indexOf(path);
    final note = row.noteKey == null ? null : context.tr(row.noteKey!);
    final muted = TextStyle(fontSize: 13, color: t.ink3, height: 1.45);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final label in row.label)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: t.surface,
                  border: Border.all(color: t.border),
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                child: Text(
                  context.tr(label),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: t.ink,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text.rich(
          at < 0
              ? TextSpan(text: hint)
              : TextSpan(
                  children: [
                    TextSpan(text: hint.substring(0, at)),
                    TextSpan(
                      text: path,
                      style: TextStyle(
                        color: t.ink2,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    TextSpan(text: hint.substring(at + path.length)),
                  ],
                ),
          style: muted,
        ),
        if (note != null) Text(note, style: muted),
      ],
    );
  }
}

/// A set this item is part of: its first page, name and description.
class _SetCard extends StatefulWidget {
  const _SetCard({required this.ref, required this.fallback});

  final GallerySetMembership ref;
  final GalleryItem fallback;

  @override
  State<_SetCard> createState() => _SetCardState();
}

class _SetCardState extends State<_SetCard> {
  GallerySet? _set;

  @override
  void initState() {
    super.initState();
    final repo = context.read<GalleryRepository>();
    unawaited(
      repo.set(widget.ref.id).then((s) {
        if (mounted) setState(() => _set = s);
      }, onError: (Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final set = _set;
    final firstItem = set?.items.firstOrNull ?? widget.fallback;
    final preview = firstItem.previews.firstOrNull;
    final subtitle =
        set?.description ??
        (set == null
            ? null
            : context.tr('gallery_template_count', {
                'count': '${set.items.length}',
              }));
    final radius = BorderRadius.circular(InRadii.r2);
    return Material(
      color: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: t.border),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: () => context.go(GallerySetRef(widget.ref.id).route),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 52,
                decoration: BoxDecoration(
                  color: Colors.white, // the paper
                  border: Border.all(color: t.border),
                  borderRadius: BorderRadius.circular(InRadii.r1),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(InRadii.r1 - 1),
                  child: GalleryPreviewImage(preview: preview),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('gallery_set_name', {'name': widget.ref.name}),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: t.ink,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: t.ink3),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, color: t.ink3),
            ],
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.only(top: 20),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: t.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Semantics(
              header: true,
              headingLevel: 2,
              child: Text(title!.toUpperCase(), style: galleryOverline(t)),
            ),
            const SizedBox(height: 10),
          ],
          ...children,
        ],
      ),
    );
  }
}

enum _Tone { yes, no, muted }

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.tone, required this.text});

  factory _Line.yesNo(bool yes, String whenYes, String whenNo) => _Line(
    icon: yes ? Icons.check : Icons.remove,
    tone: yes ? _Tone.yes : _Tone.no,
    text: yes ? whenYes : whenNo,
  );

  final IconData icon;
  final _Tone tone;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final color = switch (tone) {
      _Tone.yes => t.paid,
      _Tone.no => t.ink4,
      _Tone.muted => t.ink3,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(color: t.ink, height: 1.35)),
          ),
        ],
      ),
    );
  }
}

/// "Safety-checked by Invoice Ninja", with what that means on hover.
class GallerySafetyLine extends StatelessWidget {
  const GallerySafetyLine({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Tooltip(
      message: context.tr('gallery_safety_tooltip'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.verified_user_outlined, size: 16, color: t.paid),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              context.tr('gallery_safety_checked'),
              style: TextStyle(fontSize: 13, color: t.ink3),
            ),
          ),
        ],
      ),
    );
  }
}

/// "by **Invoice Ninja**" with the official badge, after any [leading] parts.
class GalleryByLine extends StatelessWidget {
  const GalleryByLine({
    super.key,
    required this.creator,
    this.leading = const [],
    this.trailing = const [],
  });

  final GalleryCreator creator;
  final List<String> leading;
  final List<String> trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final by = context.tr('gallery_by', {'name': creator.name});
    final at = by.indexOf(creator.name);
    final meta = TextStyle(fontSize: 14, color: t.ink2);
    Widget dot() => Text('·', style: TextStyle(color: t.ink4));
    return Wrap(
      spacing: 6,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final l in leading) ...[Text(l, style: meta), dot()],
        Text.rich(
          at < 0
              ? TextSpan(text: by)
              : TextSpan(
                  children: [
                    TextSpan(text: by.substring(0, at)),
                    TextSpan(
                      text: creator.name,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: t.ink,
                      ),
                    ),
                    TextSpan(text: by.substring(at + creator.name.length)),
                  ],
                ),
          style: meta,
        ),
        if (creator.official)
          Icon(
            Icons.verified,
            size: 16,
            color: t.accent,
            semanticLabel: context.tr('gallery_official'),
          ),
        for (final l in trailing) ...[dot(), Text(l, style: meta)],
      ],
    );
  }
}
