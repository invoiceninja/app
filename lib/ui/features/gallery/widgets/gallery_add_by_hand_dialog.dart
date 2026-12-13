import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/domain/gallery/gallery_by_hand.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';

/// The by-hand steps with the code to paste: what Add does for an email or
/// portal style (the server imports designs only), on a server that can't add
/// from the gallery, and when the server couldn't get the item ([reason]).
/// [onTryAgain] replaces Close with Try again, for a failure that may pass.
Future<void> showGalleryAddByHandDialog(
  BuildContext context, {
  required GalleryItem item,
  GalleryByHandReason? reason,
  VoidCallback? onTryAgain,
}) {
  final repo = context.read<GalleryRepository?>();
  final blocked = galleryAddBlockedText(context, item.kind);
  if (blocked != null) {
    return showGalleryAddBlockedDialog(context, item.name, blocked);
  }
  // A hosted account has no Custom CSS box yet (hosted portal CSS is server
  // PR B): no steps that end at a field it hasn't got.
  final hosted =
      context.read<Services?>()?.auth.session.value?.isHosted ?? false;
  if (hosted && item.kind == GalleryKind.portalStyle) {
    return showGalleryAddBlockedDialog(
      context,
      item.name,
      context.tr('gallery_portal_hosted_unavailable'),
    );
  }
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => _AddByHandDialog(
      item: item,
      repository: repo,
      reason: reason,
      onTryAgain: onTryAgain,
    ),
  );
}

/// Why this user can't add an item of [kind], or null: every by-hand step
/// ends at a setting only an admin has, and a design's at New Design, which a
/// hosted plan without custom designs doesn't offer. The server's import has
/// the same gate as creating a design.
String? galleryAddBlockedText(BuildContext context, GalleryKind kind) {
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

/// Says why this user can't add [name] ([text], from
/// [galleryAddBlockedText]), with Close.
Future<void> showGalleryAddBlockedDialog(
  BuildContext context,
  String name,
  String text,
) => showDialog<void>(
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

/// The sentence above the steps.
String _introKey(GalleryItem item, GalleryByHandReason? reason) =>
    switch ((item.kind, reason)) {
      (GalleryKind.emailStyle, _) => 'gallery_by_hand_email_intro',
      (GalleryKind.portalStyle, _) => 'gallery_by_hand_portal_intro',
      (_, GalleryByHandReason.unreachable) => 'gallery_by_hand_unreachable',
      (_, GalleryByHandReason.disabled) => 'gallery_by_hand_disabled',
      (_, GalleryByHandReason.unavailable) => 'gallery_by_hand_unavailable',
      _ => 'gallery_server_cannot_add',
    };

/// The server tried and couldn't: the title says so.
bool _failed(GalleryByHandReason? reason) =>
    reason != null && reason != GalleryByHandReason.notSupported;

class _AddByHandDialog extends StatefulWidget {
  const _AddByHandDialog({
    required this.item,
    required this.repository,
    this.reason,
    this.onTryAgain,
  });

  final GalleryItem item;
  final GalleryRepository? repository;
  final GalleryByHandReason? reason;
  final VoidCallback? onTryAgain;

  @override
  State<_AddByHandDialog> createState() => _AddByHandDialogState();
}

class _AddByHandDialogState extends State<_AddByHandDialog> {
  late GalleryItem _item = widget.item;
  bool _fetching = false;
  bool _failedFetch = false;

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
      _failedFetch = false;
    });
    try {
      final full = await repo.item(_item.id);
      if (!mounted) return;
      setState(() => _item = full);
    } on GalleryException {
      if (mounted) setState(() => _failedFetch = true);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final code = galleryByHandCode(_item);
    final steps = galleryByHandStepKeys(_item);
    final failed = _failed(widget.reason);
    final copyKey = switch (_item.kind) {
      GalleryKind.emailStyle => 'gallery_copy_email_style',
      GalleryKind.portalStyle => 'gallery_copy_portal_style',
      _ => 'gallery_copy_design_code',
    };
    final onTryAgain = widget.onTryAgain;
    return AlertDialog(
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Row(
          children: [
            if (failed) ...[
              Icon(Icons.error_outline, color: t.warning),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                context.tr(
                  failed ? 'gallery_add_couldnt' : 'gallery_add_title',
                  {'name': _item.name},
                ),
              ),
            ),
          ],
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
                context.tr(_introKey(_item, widget.reason)),
                style: TextStyle(color: t.ink2, height: 1.45),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < steps.length; i++)
                GalleryStepLine(
                  number: i + 1,
                  text: context.tr(steps[i], {'name': galleryCopyName(_item)}),
                ),
              if (_failedFetch)
                Text(
                  context.tr('gallery_offline_title'),
                  style: TextStyle(color: t.overdue),
                ),
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: () {
            Navigator.of(context).pop();
            onTryAgain?.call();
          },
          child: Text(
            context.tr(onTryAgain == null ? 'close' : 'gallery_try_again'),
          ),
        ),
        if (_failedFetch)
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

/// A numbered step: "1  Copy the design code with the button below."
class GalleryStepLine extends StatelessWidget {
  const GalleryStepLine({super.key, required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Padding(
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
              '$number',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: t.accentInk,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(color: t.ink, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

/// A set's by-hand path: each item is added from its own page. [reason]
/// says why — a server without the import, or one that couldn't add it now;
/// null for a set of styles only, which are always added from their pages.
Future<void> showGallerySetByHandDialog(
  BuildContext context, {
  required GallerySet set,
  GalleryByHandReason? reason,
  bool stylesOnly = false,
}) {
  final introKey = stylesOnly
      ? 'gallery_add_styles_from_pages'
      : switch (reason) {
          GalleryByHandReason.unreachable => 'gallery_by_hand_unreachable_set',
          GalleryByHandReason.disabled ||
          GalleryByHandReason.unavailable => 'gallery_by_hand_unavailable_set',
          _ => 'gallery_server_cannot_add_set',
        };
  final failed = !stylesOnly && _failed(reason);
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (dialogContext) {
      final t = dialogContext.inTheme;
      final setName = dialogContext.tr('gallery_set_name', {'name': set.name});
      return AlertDialog(
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Row(
            children: [
              if (failed) ...[
                Icon(Icons.error_outline, color: t.warning),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  dialogContext.tr(
                    failed ? 'gallery_add_couldnt' : 'gallery_add_title',
                    {'name': setName},
                  ),
                ),
              ),
            ],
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
                  dialogContext.tr(introKey),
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
