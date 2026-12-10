import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_browse_view_model.dart';
import 'package:admin/ui/features/gallery/views/gallery_item_screen.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_dialog.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_scaffold.dart';

/// A set: Invoice Ninja's named list of items that go together
/// (`/gallery/set/<s-id>`).
class GallerySetScreen extends StatefulWidget {
  const GallerySetScreen({super.key, required this.id});

  final String id;

  @override
  State<GallerySetScreen> createState() => _GallerySetScreenState();
}

class _GallerySetScreenState extends State<GallerySetScreen> {
  late final GalleryDetailViewModel<GallerySet> _vm;

  @override
  void initState() {
    super.initState();
    final repo = context.read<GalleryRepository>();
    _vm = GalleryDetailViewModel<GallerySet>(
      ({bool refresh = false}) => repo.set(widget.id),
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
        final set = _vm.value;
        return GalleryScaffold(
          title: set == null
              ? context.tr('templates')
              : context.tr('gallery_set_name', {'name': set.name}),
          siteUrl: set?.url,
          actions: [
            if (set != null && set.url.isNotEmpty)
              IconButton(
                tooltip: context.tr('copy_link'),
                icon: const Icon(Icons.link),
                onPressed: () =>
                    copyToClipboard(context, set.url, label: set.name),
              ),
          ],
          body: set != null
              ? _SetBody(set: set)
              : (_vm.loading || _vm.errorCode == null)
              ? const Center(child: CircularProgressIndicator())
              : GalleryErrorState(
                  code: _vm.errorCode!,
                  id: widget.id,
                  onRetry: () => _vm.load(refresh: true),
                ),
        );
      },
    );
  }
}

class _SetBody extends StatelessWidget {
  const _SetBody({required this.set});

  final GallerySet set;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final count = set.items.length;
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 720;
        final pad = wide ? 24.0 : 16.0;
        final columns = ((c.maxWidth - 2 * pad + 20) / (wide ? 260 : 180))
            .floor()
            .clamp(2, 6);
        final divider = Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Divider(height: 1, color: t.border),
        );
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            pad,
            wide ? 24 : 16,
            pad,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('gallery_template_set').toUpperCase(),
                    style: galleryOverline(t),
                  ),
                  const SizedBox(height: 6),
                  Semantics(
                    header: true,
                    headingLevel: 1,
                    child: SelectableText(
                      context.tr('gallery_set_name', {'name': set.name}),
                      style: TextStyle(
                        fontSize: 26,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        color: t.ink,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  GalleryByLine(
                    creator: set.creator,
                    leading: [
                      context.tr('gallery_template_count', {'count': '$count'}),
                    ],
                  ),
                  if (set.description != null) ...[
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: SelectableText(
                        set.description!,
                        style: TextStyle(
                          fontSize: 15,
                          color: t.ink2,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 44),
                        ),
                        onPressed: set.items.isEmpty
                            ? null
                            : () => startGalleryAdd(
                                context,
                                items: set.items,
                                set: set,
                              ),
                        icon: const Icon(Icons.add),
                        label: Text(
                          count > 1
                              ? context.tr('gallery_add_all_n', {
                                  'count': '$count',
                                })
                              : context.tr('gallery_add_set'),
                        ),
                      ),
                      IntrinsicWidth(
                        child: GalleryIdRow(
                          labelKey: 'gallery_set_id',
                          tooltipKey: 'gallery_copy_set_id',
                          id: set.id,
                        ),
                      ),
                      const GallerySafetyLine(),
                    ],
                  ),
                  divider,
                  Semantics(
                    header: true,
                    headingLevel: 2,
                    child: Text(
                      context.tr('gallery_in_this_set').toUpperCase(),
                      style: galleryOverline(t),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _ItemsGrid(items: set.items, columns: columns),
                  if (set.url.isNotEmpty) ...[
                    divider,
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: t.ink2),
                      onPressed: () => openExternalUrl(context, set.url),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      iconAlignment: IconAlignment.end,
                      label: Text(context.tr('gallery_open_website')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ItemsGrid extends StatelessWidget {
  const _ItemsGrid({required this.items, required this.columns});

  final List<GalleryItem> items;
  final int columns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        const gap = 20.0;
        final width = (c.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 20,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: GalleryItemCard(
                  item: item,
                  inSet: true,
                  onTap: () => context.go(GalleryItemRef(item.id).route),
                ),
              ),
          ],
        );
      },
    );
  }
}
