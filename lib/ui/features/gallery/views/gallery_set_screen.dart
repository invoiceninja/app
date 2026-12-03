import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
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
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 720;
        final pad = wide ? 24.0 : 16.0;
        final columns = ((c.maxWidth - 2 * pad + 14) / (wide ? 230 : 180))
            .floor()
            .clamp(2, 6);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            pad,
            wide ? 20 : 16,
            pad,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                headingLevel: 1,
                child: Text(
                  context.tr('gallery_set_name', {'name': set.name}),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: t.ink,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              GalleryCreatorLine(
                creator: set.creator,
                prefix: context.tr('gallery_template_count', {
                  'count': '${set.items.length}',
                }),
                style: TextStyle(color: t.ink2, fontSize: 13.5),
              ),
              if (set.description != null) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: SelectableText(
                    set.description!,
                    style: TextStyle(color: t.ink2, height: 1.5),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 12,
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
                    label: Text(context.tr('gallery_add_set')),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 44),
                    ),
                    onPressed: () => copyToClipboard(context, set.id),
                    icon: const Icon(Icons.content_copy, size: 18),
                    label: Text(set.id),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              _ItemsGrid(items: set.items, columns: columns),
            ],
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
        const gap = 14.0;
        final width = (c.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 16,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: GalleryItemCard(
                  item: item,
                  onTap: () => context.go(GalleryItemRef(item.id).route),
                ),
              ),
          ],
        );
      },
    );
  }
}
