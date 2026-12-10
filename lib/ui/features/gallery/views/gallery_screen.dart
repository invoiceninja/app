import 'dart:async';

import 'package:flutter/rendering.dart';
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
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_browse_view_model.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_scaffold.dart';

/// The pane width from which the intro line shows and the sort is a labelled
/// button rather than an icon.
const double kGalleryWideMinWidth = 720;

/// The template gallery: browse by document, search, sort
/// (docs/template-gallery.md). Opened from Settings and from a
/// `/gallery?category=` link; read online from invoiceninja.org.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key, this.initialCategory, this.initialQuery});

  final String? initialCategory;
  final String? initialQuery;

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  late final GalleryBrowseViewModel _vm = GalleryBrowseViewModel(
    repository: context.read<GalleryRepository>(),
    initialCategory: widget.initialCategory,
    initialQuery: widget.initialQuery,
  );
  late final TextEditingController _search = TextEditingController(
    text: widget.initialQuery ?? '',
  );
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_vm.load());
  }

  /// The last link this page was opened with, or moved to.
  late (String?, String?) _link = (widget.initialCategory, widget.initialQuery);

  /// Off screen: another branch is showing, or an item page is on top.
  bool _hidden = false;

  /// The branch stays mounted and go_router keys the page on its path, so a
  /// second link (`/gallery?category=statements` after `…=invoices`) lands
  /// here rather than on a fresh screen.
  ///
  /// **A link that names nothing changes nothing.** An item page's URL has no
  /// `?category=`, and go_router hands a parent route the whole URL: taken as a
  /// link to All, opening a template reset the category and the search under
  /// it. The same goes for the item page's way up, a bare `/gallery`.
  @override
  void didUpdateWidget(GalleryScreen old) {
    super.didUpdateWidget(old);
    final link = (widget.initialCategory, widget.initialQuery);
    if (link == (null, null) || link == _link) return;
    _follow(link);
  }

  /// The same link followed again ("Find more" under the same picker, after
  /// the user moved to another tab) leaves the widget as it was, so it is seen
  /// as the page coming back on screen.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hidden = !TickerMode.valuesOf(context).enabled;
    final back = _hidden && !hidden;
    _hidden = hidden;
    final link = (widget.initialCategory, widget.initialQuery);
    if (back &&
        link != (null, null) &&
        link != (_vm.category, _vm.query.isEmpty ? null : _vm.query)) {
      _follow(link);
    }
  }

  void _follow((String?, String?) link) {
    _link = link;
    _search.text = link.$2 ?? '';
    _vm.applyLink(category: link.$1, query: link.$2);
  }

  void _onScroll() {
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 600) unawaited(_vm.loadMore());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    _vm.dispose();
    super.dispose();
  }

  void _open(String route) => context.go(route);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= kGalleryWideMinWidth;
        return GalleryScaffold(
          title: context.tr('templates'),
          isRoot: true,
          showSiteLinkLabel: wide,
          body: ListenableBuilder(
            listenable: _vm,
            builder: (context, _) => _body(context, wide: wide),
          ),
        );
      },
    );
  }

  /// A first page that fits the screen gives nothing to scroll, so the next
  /// one is asked for here rather than by the scroll listener.
  void _fillScreen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_vm.hasMore &&
          !_vm.loading &&
          !_vm.loadingMore &&
          !_vm.moreFailed &&
          _scroll.position.maxScrollExtent <= 0) {
        unawaited(_vm.loadMore());
      }
    });
  }

  Widget _body(BuildContext context, {required bool wide}) {
    _fillScreen();
    final t = context.inTheme;
    final pad = EdgeInsetsDirectional.fromSTEB(
      wide ? 24 : 16,
      wide ? 20 : 12,
      wide ? 24 : 16,
      0,
    );
    final offline =
        _vm.errorCode != null && _vm.categories.isEmpty && !_vm.loading;
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: pad,
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              // The same children at every width and in every state, so the
              // search field never changes its place in the tree and a resize
              // mid-typing keeps its focus (docs/form-fields.md).
              children: [
                Padding(
                  padding: EdgeInsets.only(bottom: wide ? 16 : 0),
                  child: wide
                      ? ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: Text(
                            context.tr('gallery_intro'),
                            style: TextStyle(
                              fontSize: 15,
                              color: t.ink2,
                              height: 1.55,
                            ),
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                Visibility(
                  visible: !offline,
                  maintainState: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SearchRow(
                        controller: _search,
                        vm: _vm,
                        labelledSort: wide,
                      ),
                      const SizedBox(height: 12),
                      _CategoryStrip(vm: _vm, wrap: wide),
                      const SizedBox(height: 18),
                      Divider(height: 1, color: t.border),
                      _ResultLine(vm: _vm),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        ..._results(context, wide: wide, pad: pad),
      ],
    );
  }

  List<Widget> _results(
    BuildContext context, {
    required bool wide,
    required EdgeInsetsDirectional pad,
  }) {
    final gridPad = EdgeInsetsDirectional.fromSTEB(
      pad.start - 4,
      8,
      pad.end - 4,
      32,
    );
    final error = _vm.errorCode;
    if (error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          // Already inside a scroll view: the body, not EmptyState's own
          // scroll host (docs: EmptyStateBody).
          child: _CentredState(
            icon: error == GalleryException.network
                ? Icons.cloud_off_outlined
                : Icons.error_outline,
            title: context.tr(switch (error) {
              GalleryException.network => 'gallery_offline_title',
              'rate_limited' => 'gallery_rate_limited',
              _ => 'gallery_error_title',
            }),
            subtitle: error == 'rate_limited'
                ? null
                : context.tr('gallery_offline_body'),
            action: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: _vm.retry,
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('retry')),
            ),
          ),
        ),
      ];
    }
    if (_vm.loading) {
      return [
        SliverPadding(
          padding: gridPad,
          sliver: SliverGrid.builder(
            gridDelegate: _gridDelegate(wide, sets: _vm.showingSets),
            itemCount: wide ? 10 : 4,
            itemBuilder: (_, _) =>
                _SkeletonCard(aspectRatio: _vm.showingSets ? 1.6 : 0.78),
          ),
        ),
      ];
    }
    if (_vm.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          // Already inside a scroll view: the body, not EmptyState's own
          // scroll host (docs: EmptyStateBody).
          child: _CentredState(
            icon: Icons.search_off,
            title: _vm.query.isEmpty
                ? context.tr('gallery_empty_category')
                : context.tr('gallery_no_match', {'query': _vm.query}),
            subtitle: _vm.query.isEmpty
                ? null
                : context.tr('gallery_no_match_hint'),
            action: _vm.query.isEmpty && _vm.category.isEmpty
                ? null
                : OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 40),
                    ),
                    onPressed: () {
                      _search.clear();
                      _vm.setQuery('');
                      _vm.selectCategory('');
                    },
                    child: Text(context.tr('clear_filters')),
                  ),
          ),
        ),
      ];
    }
    if (_vm.showingSets) {
      return [
        SliverPadding(
          padding: gridPad,
          sliver: SliverGrid.builder(
            gridDelegate: _gridDelegate(wide, sets: true),
            itemCount: _vm.sets.length,
            itemBuilder: (context, i) {
              final s = _vm.sets[i];
              return GallerySetCard(
                set: s,
                onTap: () => _open(GallerySetRef(s.id).route),
              );
            },
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: gridPad,
        sliver: SliverGrid.builder(
          gridDelegate: _gridDelegate(wide, sets: false),
          itemCount: _vm.items.length,
          itemBuilder: (context, i) {
            final item = _vm.items[i];
            return GalleryItemCard(
              item: item,
              onTap: () => _open(GalleryItemRef(item.id).route),
            );
          },
        ),
      ),
      if (_vm.loadingMore)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(bottom: 32),
            child: Center(child: CircularProgressIndicator()),
          ),
        )
      else if (_vm.moreFailed)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 32),
            child: Center(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: () => unawaited(_vm.loadMore()),
                icon: const Icon(Icons.refresh),
                label: Text(context.tr('retry')),
              ),
            ),
          ),
        ),
    ];
  }

  SliverGridDelegate _gridDelegate(bool wide, {required bool sets}) {
    // A card is a thumbnail plus three text lines; the text's height doesn't
    // scale with the card's width, so the extent is computed, not a ratio.
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final textHeight = sets
        ? 10 + 3 * 19 * textScale + 14
        : 12 + 21 * textScale + 18 * textScale + 10;
    return _CardGridDelegate(
      maxCrossAxisExtent: sets ? 340 : (wide ? 230 : 200),
      thumbAspect: sets ? 1.6 : 0.78,
      textHeight: textHeight,
      spacing: wide ? 20 : 8,
      runSpacing: wide ? 28 : 16,
    );
  }
}

/// A grid of cards [maxCrossAxisExtent] wide at most, each as tall as its
/// thumbnail at that width plus the text under it.
class _CardGridDelegate extends SliverGridDelegate {
  const _CardGridDelegate({
    required this.maxCrossAxisExtent,
    required this.thumbAspect,
    required this.textHeight,
    required this.spacing,
    required this.runSpacing,
  });

  final double maxCrossAxisExtent;
  final double thumbAspect;
  final double textHeight;
  final double spacing;
  final double runSpacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final count = ((width + spacing) / (maxCrossAxisExtent + spacing))
        .ceil()
        .clamp(2, 8);
    final cell = (width - spacing * (count - 1)) / count;
    // The tile pads its contents by 4 on every side.
    final height = (cell - 8) / thumbAspect + textHeight + 8;
    return SliverGridRegularTileLayout(
      crossAxisCount: count,
      mainAxisStride: height + runSpacing,
      crossAxisStride: cell + spacing,
      childMainAxisExtent: height,
      childCrossAxisExtent: cell,
      // Mirrors in a right-to-left language, as Flutter's own delegates do.
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(_CardGridDelegate old) =>
      old.maxCrossAxisExtent != maxCrossAxisExtent ||
      old.thumbAspect != thumbAspect ||
      old.textHeight != textHeight ||
      old.spacing != spacing ||
      old.runSpacing != runSpacing;
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.controller,
    required this.vm,
    required this.labelledSort,
  });

  final TextEditingController controller;
  final GalleryBrowseViewModel vm;
  final bool labelledSort;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final field = TextField(
      controller: controller,
      onChanged: vm.setQuery,
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.search,
      autocorrect: false,
      maxLength: 100,
      decoration: InputDecoration(
        hintText: context.tr('gallery_search_hint'),
        prefixIcon: const Icon(Icons.search),
        counterText: '',
        isDense: true,
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: context.tr('clear'),
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    controller.clear();
                    vm.setQuery('');
                  },
                ),
        ),
      ),
    );
    final sortLabel = context.tr(
      vm.sort == GallerySort.popular
          ? 'gallery_sort_popular'
          : 'gallery_sort_newest',
    );
    final sort = PopupMenuButton<GallerySort>(
      tooltip: context.tr('sort'),
      initialValue: vm.sort,
      onSelected: vm.setSort,
      itemBuilder: (context) => [
        for (final s in GallerySort.values)
          CheckedPopupMenuItem(
            value: s,
            checked: s == vm.sort,
            child: Text(
              context.tr(
                s == GallerySort.popular
                    ? 'gallery_sort_popular'
                    : 'gallery_sort_newest',
              ),
            ),
          ),
      ],
      child: Container(
        height: 44,
        padding: EdgeInsetsDirectional.only(
          start: labelledSort ? 12 : 0,
          end: labelledSort ? 6 : 0,
        ),
        width: labelledSort ? null : 44,
        decoration: BoxDecoration(
          color: t.surface,
          border: Border.all(color: t.borderStrong),
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        child: labelledSort
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr('sort'),
                    style: TextStyle(fontSize: 12, color: t.ink3),
                  ),
                  const SizedBox(width: 6),
                  Text(sortLabel, style: TextStyle(color: t.ink)),
                  Icon(Icons.expand_more, color: t.ink2),
                ],
              )
            : Icon(Icons.swap_vert, color: t.ink2, semanticLabel: sortLabel),
      ),
    );
    return Row(
      children: [
        Expanded(child: field),
        const SizedBox(width: 12),
        sort,
      ],
    );
  }
}

/// All, then the gallery's own categories with their counts, as a wrapped
/// row of buttons (the selected one filled, as in the dashboard's wrapped
/// status strip).
class _CategoryStrip extends StatelessWidget {
  const _CategoryStrip({required this.vm, required this.wrap});

  final GalleryBrowseViewModel vm;

  /// Wrapped onto as many rows as it takes; on a phone it is one row that
  /// scrolls sideways, or the categories would push the templates off screen.
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final cats = vm.categories;
    if (cats.isEmpty) return const SizedBox(height: 36);
    final buttons = [
      _CategoryButton(
        label: context.tr('all'),
        selected: vm.category.isEmpty,
        onTap: () => vm.selectCategory(''),
      ),
      for (final c in cats)
        _CategoryButton(
          label: kGalleryCategoryLabelKeys[c.slug] == null
              ? c.short
              : context.tr(kGalleryCategoryLabelKeys[c.slug]!),
          count: c.slug == kGallerySetsCategory ? null : c.count,
          selected: vm.category == c.slug,
          onTap: () => vm.selectCategory(c.slug),
        ),
    ];
    if (wrap) return Wrap(spacing: 6, runSpacing: 6, children: buttons);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            buttons[i],
          ],
        ],
      ),
    );
  }
}

class _CategoryButton extends StatelessWidget {
  const _CategoryButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r2);
    return Semantics(
      role: SemanticsRole.tab,
      selected: selected,
      child: Material(
        color: selected ? t.accentSoft : t.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? t.accentSoft : t.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? t.accentInk : t.ink2,
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 12,
                        color: selected ? t.accentInk : t.ink3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard({required this.aspectRatio});

  /// The grid's own card shape: a page for items, a strip for sets.
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    Widget bar(double w) => FractionallySizedBox(
      widthFactor: w,
      child: Container(
        height: 12,
        decoration: BoxDecoration(
          color: t.surfaceAlt,
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: aspectRatio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.surfaceAlt,
                border: Border.all(color: t.border),
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          bar(0.7),
          const SizedBox(height: 8),
          bar(0.5),
        ],
      ),
    );
  }
}

/// [EmptyStateBody] centred in what is left of the page, scrolling with it
/// when it doesn't fit (a short window, a large text scale).
class _CentredState extends StatelessWidget {
  const _CentredState({
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: EmptyStateBody(
        icon: icon,
        title: title,
        subtitle: subtitle,
        action: action,
      ),
    ),
  );
}

/// Under the categories: how many templates the category holds, or what is
/// being searched for. The gallery gives no total for All or for a search.
class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.vm});

  final GalleryBrowseViewModel vm;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final count = vm.categories
        .where((c) => c.slug == vm.category)
        .firstOrNull
        ?.count;
    final text = vm.query.isNotEmpty
        ? context.tr('gallery_results_for', {'query': vm.query})
        : count == null
        ? null
        : context.tr(
            vm.showingSets ? 'gallery_set_count' : 'gallery_template_count',
            {'count': '$count'},
          );
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Text(text ?? '', style: TextStyle(fontSize: 13, color: t.ink3)),
    );
  }
}
