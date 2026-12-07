import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/domain/gallery/gallery_by_hand.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';

/// What Add does until the server can add from the gallery itself (PR A):
/// says so, and gives the by-hand steps with the code to paste (PLAN 5a,
/// "server too old"). The confirm dialog replaces it once the server's
/// gallery endpoints exist.
Future<void> showGalleryAddByHandDialog(
  BuildContext context, {
  required GalleryItem item,
}) {
  final repo = context.read<GalleryRepository?>();
  final blocked = _blockedText(context, item.kind);
  if (blocked != null) return _showBlocked(context, item.name, blocked);
  // A hosted account has no Custom CSS box yet (hosted portal CSS is server
  // PR B): no steps that end at a field it hasn't got.
  final hosted =
      context.read<Services?>()?.auth.session.value?.isHosted ?? false;
  if (hosted && item.kind == GalleryKind.portalStyle) {
    return _showBlocked(
      context,
      item.name,
      context.tr('gallery_portal_hosted_unavailable'),
    );
  }
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => _AddByHandDialog(item: item, repository: repo),
  );
}

/// Why this user can't follow the by-hand steps, or null: every one of them
/// ends at a setting only an admin has, and a design's at New Design, which a
/// hosted plan without custom designs doesn't offer.
String? _blockedText(BuildContext context, GalleryKind kind) {
  final session = context.read<Services?>()?.auth.session.value;
  final company = session?.currentCompany;
  if (session == null || company == null) return null;
  if (!company.isAdmin && !company.isOwner) {
    return context.tr('gallery_add_no_permission', {
      'company': company.displayName,
    });
  }
  final design = kind == GalleryKind.design || kind == GalleryKind.template;
  return design && !session.hasProAccess
      ? context.tr('gallery_add_needs_pro')
      : null;
}

Future<void> _showBlocked(BuildContext context, String name, String text) =>
    showDialog<void>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (dialogContext) => AlertDialog(
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Text(dialogContext.tr('gallery_add_title', {'name': name})),
        ),
        content: Text(text),
        actions: [
          PrimaryDialogAction(
            label: dialogContext.tr('close'),
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );

class _AddByHandDialog extends StatefulWidget {
  const _AddByHandDialog({required this.item, required this.repository});

  final GalleryItem item;
  final GalleryRepository? repository;

  @override
  State<_AddByHandDialog> createState() => _AddByHandDialogState();
}

class _AddByHandDialogState extends State<_AddByHandDialog> {
  late GalleryItem _item = widget.item;
  bool _fetching = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    // A card or a set row has no content: fetch the item to copy it.
    if (_item.content == null) unawaited(_fetch());
  }

  Future<void> _fetch() async {
    final repo = widget.repository;
    if (repo == null) return;
    setState(() {
      _fetching = true;
      _failed = false;
    });
    try {
      final full = await repo.item(_item.id);
      if (!mounted) return;
      setState(() => _item = full);
    } on GalleryException {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final code = galleryByHandCode(_item);
    final steps = galleryByHandStepKeys(_item);
    final copyKey = switch (_item.kind) {
      GalleryKind.emailStyle => 'gallery_copy_email_style',
      GalleryKind.portalStyle => 'gallery_copy_portal_style',
      _ => 'gallery_copy_design_code',
    };
    return AlertDialog(
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Text(context.tr('gallery_add_title', {'name': _item.name})),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('gallery_server_cannot_add'),
                style: TextStyle(color: t.ink2, height: 1.45),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < steps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: t.accentSoft,
                          borderRadius: BorderRadius.circular(InRadii.r1),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: t.accentInk,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          context.tr(steps[i], {
                            'name': galleryCopyName(_item),
                          }),
                          style: TextStyle(color: t.ink, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_failed)
                Text(
                  context.tr('gallery_offline_title'),
                  style: TextStyle(color: t.overdue),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('close')),
        ),
        if (_failed)
          PrimaryDialogAction(
            label: context.tr('retry'),
            onPressed: _fetch,
            showEnterHint: false,
          )
        else
          PrimaryDialogAction(
            label: context.tr(copyKey),
            icon: Icons.content_copy,
            busy: _fetching,
            enabled: code != null,
            onPressed: code == null
                ? null
                : () => copyToClipboard(
                    context,
                    code,
                    label: galleryCopyName(_item),
                  ),
          ),
      ],
    );
  }
}

/// A set's by-hand path: each item is added from its own page.
Future<void> showGallerySetByHandDialog(
  BuildContext context, {
  required GallerySet set,
}) {
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (dialogContext) {
      final t = dialogContext.inTheme;
      return AlertDialog(
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Text(
            dialogContext.tr('gallery_add_title', {
              'name': dialogContext.tr('gallery_set_name', {'name': set.name}),
            }),
          ),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dialogContext.tr('gallery_server_cannot_add_set'),
                  style: TextStyle(color: t.ink2, height: 1.45),
                ),
                const SizedBox(height: 8),
                for (final item in set.items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.name),
                    subtitle: Text(galleryKindText(dialogContext, item)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(dialogContext).pop();
                      context.go(GalleryItemRef(item.id).route);
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(dialogContext.tr('close')),
          ),
        ],
      );
    },
  );
}
