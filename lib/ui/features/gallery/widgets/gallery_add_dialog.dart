import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_add_view_model.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_by_hand_dialog.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_card.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_preview_image.dart';

/// Where the pickers that take a design are.
const String kGalleryUseItRoute = '/settings/invoice_design';

/// Where every added design is listed.
const String kGalleryCustomDesignsRoute =
    '/settings/invoice_design/custom_designs';

/// One server repository per server: what one says about the import says
/// nothing about the next one signed in to.
final Map<String, ServerGalleryImportRepository> _serverRepos = {};

/// An Add already starting: a second tap waits for it rather than opening a
/// second dialog.
bool _starting = false;

/// Add, from an item or a set page (docs/template-gallery.md): the Add dialog,
/// which asks the server to import by ID, or the by-hand steps — for an email
/// or portal style, a server without the import, or one that couldn't get
/// the item.
Future<void> startGalleryAdd(
  BuildContext context, {
  required List<GalleryItem> items,
  GallerySet? set,
  bool autoStart = false,
}) async {
  if (_starting) return;
  Future<void> byHand([
    GalleryByHandReason? reason,
    VoidCallback? onTryAgain,
  ]) => set != null
      ? showGallerySetByHandDialog(
          context,
          set: set,
          reason: reason,
          stylesOnly: !items.any((i) => i.isPdf),
        )
      : showGalleryAddByHandDialog(
          context,
          item: items.single,
          reason: reason,
          onTryAgain: onTryAgain,
        );
  final services = context.read<Services?>();
  // Styles aren't designs: the server never imports them. No server to ask
  // (a test harness): the by-hand steps too.
  if (services == null || !items.any((i) => i.isPdf)) return byHand();
  final name = set == null
      ? items.single.name
      : context.tr('gallery_set_name', {'name': set.name});
  final blocked = galleryAddBlockedText(context, GalleryKind.design);
  if (blocked != null) {
    return showGalleryAddBlockedDialog(context, name, blocked);
  }
  final session = services.auth.session.value;
  final repo = _serverRepos[session?.baseUrl ?? ''] ??=
      ServerGalleryImportRepository(services.apiClient);
  if (repo.knownUnsupported) return byHand(GalleryByHandReason.notSupported);
  final companyId = session?.currentCompanyId ?? '';
  GalleryByHandReason? reason;
  _starting = true;
  try {
    final existing = companyId.isEmpty
        ? const <String>[]
        : [
            for (final d
                in await services.designs.watchAll(companyId: companyId).first)
              d.name,
          ];
    if (!context.mounted) return;
    final vm = GalleryAddViewModel(
      items: items,
      set: set,
      repository: repo,
      existingNames: existing,
      fetchDesigns: (ids) =>
          services.designs.refreshByIds(companyId: companyId, ids: ids),
      refreshDesigns: () => services.designs.refreshAll(companyId: companyId),
    );
    if (autoStart) unawaited(vm.add());
    reason = await showDialog<GalleryByHandReason>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => GalleryAddDialog(
        vm: vm,
        companyName: session?.currentCompany?.displayName ?? '',
        isHosted: session?.isHosted ?? false,
        onOpen: (route) {
          if (context.mounted) context.go(route);
        },
      ),
    );
    vm.dispose();
  } finally {
    // Held until the dialog is gone, so a second tap never opens another.
    _starting = false;
  }
  if (reason == null || !context.mounted) return;
  // The server tried and couldn't: Try again may pass.
  final retry =
      reason == GalleryByHandReason.notSupported ||
          reason == GalleryByHandReason.disabled
      ? null
      : () => unawaited(
          startGalleryAdd(context, items: items, set: set, autoStart: true),
        );
  await byHand(reason, retry);
}

/// The Add dialog (the approved mockup: Add, Added, a set, no answer). It
/// closes with a [GalleryByHandReason] when the by-hand steps take over.
class GalleryAddDialog extends StatefulWidget {
  const GalleryAddDialog({
    super.key,
    required this.vm,
    required this.companyName,
    required this.onOpen,
    this.isHosted = false,
  });

  final GalleryAddViewModel vm;

  /// The company the designs are added to.
  final String companyName;

  /// Opens an in-app route once the dialog is closed.
  final void Function(String route) onOpen;

  /// Says "your account will be updated" rather than "update your server".
  final bool isHosted;

  @override
  State<GalleryAddDialog> createState() => _GalleryAddDialogState();
}

class _GalleryAddDialogState extends State<GalleryAddDialog> {
  GalleryAddViewModel get vm => widget.vm;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    vm.addListener(_onChange);
  }

  @override
  void dispose() {
    vm.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (vm.step == GalleryAddStep.byHand && !_closed) {
      _closed = true;
      Navigator.of(context).pop(vm.byHandReason);
    }
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  void _open(String route) {
    _close();
    widget.onOpen(route);
  }

  String get _name => vm.set == null
      ? vm.items.single.name
      : context.tr('gallery_set_name', {'name': vm.set!.name});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) => PopScope(
        // Leaving while the server works loses its answer.
        canPop: vm.step != GalleryAddStep.adding,
        child: switch (vm.step) {
          GalleryAddStep.confirm ||
          GalleryAddStep.adding ||
          GalleryAddStep.byHand => _confirm(context),
          GalleryAddStep.added => _added(context),
          GalleryAddStep.refused => _refused(context),
          GalleryAddStep.noAnswer => _noAnswer(context),
        },
      ),
    );
  }

  Widget _confirm(BuildContext context) {
    final t = context.inTheme;
    final adding = vm.step == GalleryAddStep.adding;
    final count = vm.designs.length;
    final clashes = vm.nameClashes;
    final notSent = vm.notSent;
    final Widget body;
    if (vm.set == null) {
      final item = vm.items.single;
      body = _ThumbRow(
        item: item,
        children: [
          _Identity(item: item),
          _Line(
            icon: Icons.add_circle_outline,
            spans: _bold(
              context,
              context.tr('gallery_add_copy_to', {
                'company': widget.companyName,
              }),
              widget.companyName,
            ),
          ),
          if (clashes.isNotEmpty)
            _Line(
              icon: Icons.content_copy,
              color: t.warning,
              spans: [
                TextSpan(
                  text: context.tr('gallery_add_name_taken', {
                    'name': item.name,
                  }),
                ),
              ],
            )
          else
            _Line(
              icon: Icons.info_outline,
              spans: [
                TextSpan(text: context.tr('gallery_add_nothing_changes')),
              ],
            ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              children: _bold(
                context,
                context.tr('gallery_add_set_to', {
                  'count': '$count',
                  'company': widget.companyName,
                }),
                widget.companyName,
              ),
            ),
            style: _bodyStyle(t),
          ),
          const SizedBox(height: 4),
          for (final item in vm.designs)
            _ItemRow(
              name: item.name,
              kind: galleryKindText(context, item),
              item: item,
            ),
          if (clashes.isNotEmpty) ...[
            const SizedBox(height: 6),
            _Line(
              icon: Icons.content_copy,
              color: t.warning,
              spans: [
                TextSpan(
                  text: context.tr('gallery_add_names_taken', {
                    'names': clashes.join(', '),
                  }),
                ),
              ],
            ),
          ],
          ..._styles(context),
        ],
      );
    }
    return _Shell(
      title: context.tr('gallery_add_title', {'name': _name}),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          body,
          if (notSent != null) ...[
            const SizedBox(height: 8),
            _Line(
              icon: Icons.error_outline,
              color: t.overdue,
              spans: [TextSpan(text: context.tr(_notSentKey(notSent)))],
            ),
          ],
        ],
      ),
      actions: [
        _Outlined(
          label: context.tr('cancel'),
          onPressed: adding ? null : _close,
        ),
        PrimaryDialogAction(
          label: vm.set == null || count == 1
              ? context.tr('add')
              : context.tr('gallery_add_n_templates', {'count': '$count'}),
          icon: Icons.add,
          busy: adding,
          onPressed: () => unawaited(vm.add()),
        ),
      ],
    );
  }

  /// A set's email and portal styles, each a link to its own page.
  List<Widget> _styles(BuildContext context) {
    final styles = vm.styles;
    if (styles.isEmpty) return const [];
    final t = context.inTheme;
    return [
      Divider(color: t.border, height: 22),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          context.tr('gallery_add_styles_from_pages'),
          style: _bodyStyle(t),
        ),
      ),
      for (final item in styles)
        _ItemRow(
          name: item.name,
          kind: galleryKindText(context, item),
          item: item,
          onTap: () => _open(GalleryItemRef(item.id).route),
        ),
    ];
  }

  Widget _added(BuildContext context) {
    final t = context.inTheme;
    final outcome = vm.outcome! as GalleryImportAdded;
    final added = outcome.added;
    // A set's styles are listed below as links, not as failures.
    final notAdded = [
      for (final r in outcome.skipped)
        if (r.code != 'not_a_design') r,
    ];
    final partly = notAdded.isNotEmpty;
    final useKey = _useKey(added);
    final Widget body;
    if (vm.set == null) {
      final item = vm.items.single;
      final saved = added.first.name;
      body = _ThumbRow(
        item: item,
        children: [
          Text(
            saved.isEmpty || saved == item.name
                ? context.tr('gallery_added_in_designs')
                : context.tr('gallery_added_in_designs_as', {'name': saved}),
            style: TextStyle(color: t.ink, fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 10),
          Text(context.tr(useKey), style: _bodyStyle(t)),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('gallery_added_set_in_designs'),
            style: TextStyle(color: t.ink, fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 4),
          for (final r in added)
            _ItemRow(
              name: r.name.isEmpty ? (vm.itemOf(r.id)?.name ?? r.id) : r.name,
              kind: vm.itemOf(r.id) == null
                  ? ''
                  : galleryKindText(context, vm.itemOf(r.id)!),
              item: vm.itemOf(r.id),
            ),
          const SizedBox(height: 6),
          Text(context.tr(useKey), style: _bodyStyle(t)),
          if (partly) ...[
            Divider(color: t.border, height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                context.tr('gallery_add_not_added'),
                style: _bodyStyle(t),
              ),
            ),
            for (final r in notAdded)
              _ItemRow(
                name: vm.itemOf(r.id)?.name ?? r.id,
                kind: _reason(context, r.code, r.message),
                item: vm.itemOf(r.id),
              ),
          ],
          ..._styles(context),
        ],
      );
    }
    final usable = useKey != 'gallery_added_use_run_template';
    return _Shell(
      icon: partly ? Icons.error_outline : Icons.check_circle,
      iconColor: partly ? t.warning : t.paid,
      title: partly
          ? context.tr('gallery_add_partly', {
              'count': '${added.length}',
              'total': '${added.length + notAdded.length}',
            })
          : context.tr('gallery_add_was_added', {'name': _name}),
      body: body,
      actions: [
        if (usable) ...[
          _Outlined(label: context.tr('done'), onPressed: _close),
          PrimaryDialogAction(
            label: context.tr('gallery_add_choose_where'),
            onPressed: () => _open(kGalleryUseItRoute),
          ),
        ] else
          PrimaryDialogAction(label: context.tr('done'), onPressed: _close),
      ],
    );
  }

  /// How to use what was added: a design is picked in Invoice Design, and so
  /// is a template for a document or a statement; one only run on demand is
  /// picked when it runs.
  String _useKey(List<GalleryImportItemResult> added) {
    if (vm.set != null) return 'gallery_added_use_set';
    final item = vm.items.single;
    if (item.kind == GalleryKind.design) return 'gallery_added_use_design';
    const pickers = {
      'invoice',
      'quote',
      'credit',
      'purchase_order',
      'statement',
      'delivery_note',
      'payment_receipt',
      'refund_receipt',
    };
    final onDemand =
        item.worksFor.isNotEmpty && !item.worksFor.any(pickers.contains);
    return onDemand
        ? 'gallery_added_use_run_template'
        : 'gallery_added_use_template';
  }

  Widget _refused(BuildContext context) {
    final t = context.inTheme;
    final outcome = vm.outcome! as GalleryImportRefused;
    final perItem = vm.set != null && outcome.results.isNotEmpty;
    return _Shell(
      icon: Icons.error_outline,
      iconColor: t.warning,
      title: context.tr('gallery_add_couldnt', {'name': _name}),
      body: perItem
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in outcome.results)
                  _ItemRow(
                    name: vm.itemOf(r.id)?.name ?? r.id,
                    kind: _reason(context, r.code, r.message),
                    item: vm.itemOf(r.id),
                  ),
              ],
            )
          : Text(
              _reason(context, outcome.code, outcome.message),
              style: _bodyStyle(t),
            ),
      actions: [
        PrimaryDialogAction(label: context.tr('close'), onPressed: _close),
      ],
    );
  }

  /// The server's reason for an item, in the user's language where we know
  /// the code; its own English sentence otherwise.
  String _reason(BuildContext context, String code, String message) {
    switch (code) {
      case 'not_found':
        return context.tr('gallery_add_reason_not_found');
      case 'withdrawn':
        final why = message.trim();
        final removed = context.tr('gallery_withdrawn');
        return why.isEmpty || why == kGalleryWithdrawnDefaultMessage
            ? removed
            : '$removed: $why';
      case 'requires_newer_version':
        final version = RegExp(r'\d+\.\d+(\.\d+)?').firstMatch(message)?[0];
        final update = context.tr(
          widget.isHosted
              ? 'gallery_add_update_hosted'
              : 'gallery_add_update_self_hosted',
        );
        return version == null
            ? context.tr('gallery_add_item_needs_newer')
            : '${context.tr('gallery_requires', {'version': version})}. $update';
      case 'not_a_design':
        return context.tr('gallery_add_reason_style');
    }
    return message.trim().isEmpty ? context.tr('gallery_add_failed') : message;
  }

  Widget _noAnswer(BuildContext context) {
    final t = context.inTheme;
    return _Shell(
      icon: Icons.help_outline,
      iconColor: t.ink3,
      title: context.tr('gallery_add_no_answer_title'),
      body: Text(
        context.tr('gallery_add_no_answer', {'name': _name}),
        style: _bodyStyle(t),
      ),
      actions: [
        _Outlined(label: context.tr('close'), onPressed: _close),
        PrimaryDialogAction(
          label: context.tr('gallery_open_custom_designs'),
          onPressed: () => _open(kGalleryCustomDesignsRoute),
        ),
      ],
    );
  }
}

/// The server's sentence for a withdrawn item with no reason of its own
/// (`GalleryImporter::import`).
const String kGalleryWithdrawnDefaultMessage =
    'This template was withdrawn from the gallery.';

String _notSentKey(GalleryNotSentReason reason) => switch (reason) {
  GalleryNotSentReason.offline => 'gallery_add_not_sent',
  GalleryNotSentReason.busy => 'gallery_add_busy',
  GalleryNotSentReason.failed => 'gallery_add_failed',
};

TextStyle _bodyStyle(InTheme t) =>
    TextStyle(color: t.ink2, fontSize: 14, height: 1.45);

/// [text] with [bold] (the company's name) in the ink colour and weight.
List<InlineSpan> _bold(BuildContext context, String text, String bold) {
  final at = bold.isEmpty ? -1 : text.indexOf(bold);
  if (at < 0) return [TextSpan(text: text)];
  final t = context.inTheme;
  return [
    TextSpan(text: text.substring(0, at)),
    TextSpan(
      text: bold,
      style: TextStyle(color: t.ink, fontWeight: FontWeight.w600),
    ),
    TextSpan(text: text.substring(at + bold.length)),
  ];
}

class _Shell extends StatelessWidget {
  const _Shell({
    required this.title,
    required this.body,
    required this.actions,
    this.icon,
    this.iconColor,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final IconData? icon;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return AlertDialog(
      // A phone keeps the width for the preview and its lines.
      insetPadding: narrow
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : null,
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, color: iconColor, size: 24),
              const SizedBox(width: 10),
            ],
            Expanded(child: Text(title)),
          ],
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(child: body),
      ),
      actions: actions,
    );
  }
}

class _Outlined extends StatelessWidget {
  const _Outlined({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
    onPressed: onPressed,
    child: Text(label),
  );
}

/// A preview of [item]'s first page, cropped to the top.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.item, required this.width, required this.height});

  final GalleryItem? item;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final previews = item?.previews ?? const <GalleryPreview>[];
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        borderRadius: BorderRadius.circular(InRadii.r1),
        border: Border.all(color: t.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExcludeSemantics(
        child: GalleryPreviewImage(
          preview: previews.isEmpty ? null : previews.first,
        ),
      ),
    );
  }
}

/// The item's preview beside [children].
class _ThumbRow extends StatelessWidget {
  const _ThumbRow({required this.item, required this.children});

  final GalleryItem item;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Thumb(
          item: item,
          width: narrow ? 92 : 124,
          height: narrow ? 120 : 160,
        ),
        SizedBox(width: narrow ? 14 : 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ],
    );
  }
}

/// The item's name, and what it is and who made it.
class _Identity extends StatelessWidget {
  const _Identity({required this.item});

  final GalleryItem item;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.name,
            style: TextStyle(
              color: t.ink,
              fontWeight: FontWeight.w600,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 2),
          // Wraps rather than cutting the creator short on a phone.
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: [
                    galleryKindText(context, item),
                    if (item.creator.name.isNotEmpty) item.creator.name,
                  ].join(' · '),
                ),
                if (item.creator.official)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4),
                      child: Icon(
                        Icons.verified_outlined,
                        size: 15,
                        color: t.accent,
                        semanticLabel: context.tr('gallery_official'),
                      ),
                    ),
                  ),
              ],
            ),
            style: TextStyle(color: t.ink3, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.spans, this.color});

  final IconData icon;
  final List<InlineSpan> spans;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: color ?? t.ink3),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(TextSpan(children: spans), style: _bodyStyle(t)),
          ),
        ],
      ),
    );
  }
}

/// A set's item: a small preview, its name and a second line (what it is, or
/// why it wasn't added); a link to its page when [onTap] is given.
class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.name,
    required this.kind,
    required this.item,
    this.onTap,
  });

  final String name;
  final String kind;
  final GalleryItem? item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          _Thumb(item: item, width: 34, height: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: t.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                if (kind.isNotEmpty)
                  Text(kind, style: TextStyle(color: t.ink3, fontSize: 12.5)),
              ],
            ),
          ),
          if (onTap != null) Icon(Icons.chevron_right, color: t.ink3),
        ],
      ),
    );
    if (onTap == null) return row;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(InRadii.r1),
        onTap: onTap,
        child: row,
      ),
    );
  }
}
