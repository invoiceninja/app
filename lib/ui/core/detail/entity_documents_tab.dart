import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/document_open_actions.dart';
import 'package:admin/ui/core/widgets/attachments_plan_gate.dart';
import 'package:admin/ui/core/widgets/document_thumbnail.dart';
import 'package:admin/ui/core/widgets/rename_document_dialog.dart';
import 'package:admin/ui/core/widgets/document_capture.dart';
import 'package:admin/ui/core/widgets/documents_save_first.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/plan_gate_banner.dart';
import 'package:admin/utils/document_upload_validation.dart';
import 'package:admin/utils/formatting.dart';

/// Reusable per-entity Documents tab body. Used on the Client and Product
/// detail screens (and any future entity that supports attachments).
///
/// The widget is entity-agnostic — the host wires the four callbacks to
/// the right repository methods (`uploadDocument`, `deleteDocument`,
/// `setDocumentVisibility`) and supplies the document list. The tab
/// short-circuits to a save-first message when [entityId] is a tmp id
/// (the entity doesn't exist server-side yet — uploads would 404).
class EntityDocumentsTab extends StatefulWidget {
  const EntityDocumentsTab({
    super.key,
    required this.entityId,
    required this.documents,
    required this.onUpload,
    required this.onDelete,
    required this.onToggleVisibility,
    this.formatter,
    this.readOnly = false,
    this.onRename,
    this.padded = true,
    this.rowAction,
  });

  /// An extra control on a file's row, before its ⋮ menu — New Expense's
  /// Read receipt on a saved expense. Null for most records.
  final Widget? Function(Document doc)? rowAction;

  /// Server id of the parent entity. When it starts with `tmp_`, only the
  /// "save first" banner renders — the entity has to round-trip to the
  /// server before its documents URL is reachable.
  final String entityId;

  /// Current document list, derived from the entity's domain row by the
  /// host (typically `vm.client.documents` / `vm.product.documents`).
  final List<Document> documents;

  /// Callback for one or more newly picked / dropped files, each wrapped in
  /// an [UploadSource] (native file path or in-memory web bytes). The host
  /// typically does `sources.forEach(repo.uploadDocument)` — the outbox
  /// handles sequencing.
  final Future<void> Function(List<UploadSource> sources) onUpload;

  /// Callback when the user picks **Delete** on a row. The host enqueues
  /// `repo.deleteDocument`; the sync engine prompts for the password
  /// because `requiresPasswordFor(MutationKind.documentDelete)` is true.
  /// No pre-confirmation dialog — typing the password is the
  /// confirmation.
  final Future<void> Function(Document doc) onDelete;

  /// Callback for the Set Private / Set Public menu items.
  final Future<void> Function(Document doc) onToggleVisibility;

  /// Optional [Formatter] for rendering dates in the company's preferred
  /// `date_format_id`. When null, falls back to the iso `YYYY-MM-DD`.
  final Formatter? formatter;

  /// When true, hide the upload affordance + per-row actions menu. Used
  /// when the user lacks `edit_<entity>` permission, mirroring React's
  /// `disableEditableOptions`.
  final bool readOnly;

  /// Rename a file (invoiceninja/app#206); null leaves the item out of the
  /// row menu. Through `DocumentRepository.renameAttached` — see
  /// [entityDocumentsTabFor].
  final Future<void> Function(Document doc, String name)? onRename;

  /// False inside a card that already pads its body — a record's edit form
  /// (invoiceninja/app#205).
  final bool padded;

  @override
  State<EntityDocumentsTab> createState() => _EntityDocumentsTabState();
}

class _EntityDocumentsTabState extends State<EntityDocumentsTab> {
  bool get _isTmp => widget.entityId.startsWith('tmp_');

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    if (_isTmp) return const DocumentsSaveFirstNotice();
    // Document attachments are an Enterprise feature on hosted (parity with
    // admin-portal `document_grid.dart` & React `Upload.tsx`), and not during
    // a trial, as the server has it (`canAttachDocuments`). Existing documents
    // stay viewable / downloadable (read-value policy) — only upload and the
    // per-row mutate actions are gated.
    final planGated = !attachmentsAllowed(context);
    final readOnly = widget.readOnly || planGated;
    final sorted = [...widget.documents]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return Padding(
      padding: widget.padded
          ? EdgeInsets.all(InSpacing.lg(context))
          : EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (planGated)
            const PlanGateBanner(
              style: PlanGateStyle.inset,
              level: PlanGateLevel.enterprisePaid,
            ),
          if (!readOnly) _buildUploadAffordance(context),
          if (sorted.isEmpty)
            Padding(
              padding: EdgeInsets.only(
                top: readOnly ? 0 : InSpacing.lg(context),
              ),
              child: Text(
                context.tr('no_records_found'),
                style: TextStyle(color: tokens.ink3),
              ),
            )
          else ...[
            SizedBox(height: InSpacing.lg(context)),
            _DocumentList(
              documents: sorted,
              formatter: widget.formatter,
              readOnly: readOnly,
              onView: _onView,
              onDownload: _onDownload,
              onDelete: widget.onDelete,
              onToggleVisibility: widget.onToggleVisibility,
              onRename: widget.onRename == null ? null : _onRename,
              rowAction: widget.rowAction,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _onRename(Document doc) async {
    final rename = widget.onRename;
    if (rename == null) return;
    final name = await showRenameDocumentDialog(context, doc);
    if (name == null || !mounted) return;
    try {
      await rename(doc, name);
      if (!mounted) return;
      Notify.success(context, context.tr('renamed_document'));
    } catch (e) {
      if (!mounted) return;
      Notify.error(context, context.tr('an_error_occurred'), error: e);
    }
  }

  Widget _buildUploadAffordance(BuildContext context) {
    return FileDropZone(
      allowedExtensions: kDocumentAllowedExtensions,
      allowMultiple: true,
      allowPhotos: true,
      allowPaste: true,
      onFiles: _validateAndUpload,
    );
  }

  Future<void> _validateAndUpload(List<UploadSource> sources) async {
    if (sources.isEmpty) return;
    // A photo taken here sits in the app's own folder until its upload is
    // sent; one that never reaches the outbox is handed straight back.
    final intake = intakeOf(context);
    final batch = await validateDocumentSources(sources);
    unawaited(releaseCapturedPhotos(intake, batch.rejected));
    if (!mounted) {
      unawaited(releaseCapturedPhotos(intake, batch.accepted));
      return;
    }
    for (final notice in batch.rejectNotices) {
      Notify.warning(context, context.tr(notice.key, notice.params));
    }
    final good = batch.accepted;
    if (good.isEmpty) return;
    try {
      await widget.onUpload(good);
      if (!mounted) return;
      Notify.success(context, context.tr('uploaded_document'));
    } catch (e) {
      // Nothing was queued (or what was is protected by its row).
      unawaited(releaseCapturedPhotos(intake, good));
      if (!mounted) return;
      Notify.error(context, context.tr('error_uploading_document'), error: e);
    }
  }

  // Never `launchUrl(doc.url)`: that url is a token-gated API route, and a
  // browser opening it got `{"message":"Invalid token"}` for every document.
  // Both actions fetch the bytes with the token instead (`docs/document-urls.md`).
  Future<void> _onView(Document doc) => viewDocument(context, doc);

  Future<void> _onDownload(Document doc) => downloadDocument(context, doc);
}

class _DocumentList extends StatelessWidget {
  const _DocumentList({
    required this.documents,
    required this.formatter,
    required this.readOnly,
    required this.onView,
    required this.onDownload,
    required this.onDelete,
    required this.onToggleVisibility,
    this.onRename,
    this.rowAction,
  });

  final Widget? Function(Document doc)? rowAction;
  final List<Document> documents;
  final Formatter? formatter;
  final bool readOnly;
  final Future<void> Function(Document doc) onView;
  final Future<void> Function(Document doc) onDownload;
  final Future<void> Function(Document doc) onDelete;
  final Future<void> Function(Document doc) onToggleVisibility;
  final Future<void> Function(Document doc)? onRename;

  static const _narrowBreakpoint = 720.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < _narrowBreakpoint;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < documents.length; i++) ...[
              if (i > 0) const SizedBox(height: InSpacing.sm),
              _DocumentRow(
                doc: documents[i],
                narrow: narrow,
                formatter: formatter,
                readOnly: readOnly,
                onView: onView,
                onDownload: onDownload,
                onDelete: onDelete,
                onToggleVisibility: onToggleVisibility,
                onRename: onRename,
                action: rowAction?.call(documents[i]),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// [menu], with [action] before it when there is one.
Widget _withAction(Widget? action, Widget menu) => action == null
    ? menu
    : Row(mainAxisSize: MainAxisSize.min, children: [action, menu]);

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({
    required this.doc,
    required this.narrow,
    required this.formatter,
    required this.readOnly,
    required this.onView,
    required this.onDownload,
    required this.onDelete,
    required this.onToggleVisibility,
    this.onRename,
    this.action,
  });

  final Document doc;
  final Widget? action;
  final bool narrow;
  final Formatter? formatter;
  final bool readOnly;
  final Future<void> Function(Document doc) onView;
  final Future<void> Function(Document doc) onDownload;
  final Future<void> Function(Document doc) onDelete;
  final Future<void> Function(Document doc) onToggleVisibility;
  final Future<void> Function(Document doc)? onRename;

  String _formatDate(BuildContext context) {
    if (doc.updatedAt <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(
      doc.updatedAt * 1000,
      isUtc: true,
    );
    final iso =
        '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';
    return formatter?.date(iso) ?? iso;
  }

  /// The file's thumbnail (a photo, a PDF's first page), or its type icon;
  /// a tap opens it, like View (invoiceninja/app#206).
  Widget _leading(BuildContext context) => Semantics(
    button: true,
    label: context.tr('view'),
    excludeSemantics: true,
    onTap: () => onView(doc),
    child: GestureDetector(
      onTap: () => onView(doc),
      // The whole slot takes the tap, padded to the 44 px floor on touch
      // (docs/touch-targets.md); the picture stays 40.
      behavior: HitTestBehavior.opaque,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: ConstrainedBox(
          constraints: Env.isTouchPrimary
              ? const BoxConstraints(
                  minWidth: InSizes.touchTarget,
                  minHeight: InSizes.touchTarget,
                )
              : const BoxConstraints(),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: DocumentThumbnail(document: doc, size: 40),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final displayName = doc.name.isNotEmpty ? doc.name : doc.hash;
    final dateLabel = _formatDate(context);
    final sizeLabel = doc.size > 0 ? formatSize(doc.size) : '';
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.md(context),
      ),
      decoration: BoxDecoration(
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: narrow
          ? _NarrowLayout(
              leading: _leading(context),
              displayName: displayName,
              isPrivate: !doc.isPublic,
              dateLabel: dateLabel,
              sizeLabel: sizeLabel,
              tokens: tokens,
              // Read-only withholds the two mutating actions, not the
              // menu: a document that is there to be read must stay openable
              // and downloadable. Dropping the whole menu left the row with no
              // way to view it.
              trailing: _withAction(
                action,
                _ActionsMenu(
                  doc: doc,
                  onView: onView,
                  onDownload: onDownload,
                  onDelete: readOnly ? null : onDelete,
                  onToggleVisibility: readOnly ? null : onToggleVisibility,
                  onRename: readOnly ? null : onRename,
                ),
              ),
            )
          : _WideLayout(
              leading: _leading(context),
              displayName: displayName,
              isPrivate: !doc.isPublic,
              dateLabel: dateLabel,
              sizeLabel: sizeLabel,
              tokens: tokens,
              // Read-only withholds the two mutating actions, not the
              // menu: a document that is there to be read must stay openable
              // and downloadable. Dropping the whole menu left the row with no
              // way to view it.
              trailing: _withAction(
                action,
                _ActionsMenu(
                  doc: doc,
                  onView: onView,
                  onDownload: onDownload,
                  onDelete: readOnly ? null : onDelete,
                  onToggleVisibility: readOnly ? null : onToggleVisibility,
                  onRename: readOnly ? null : onRename,
                ),
              ),
            ),
    );
  }
}

class _WideLayout extends StatelessWidget {
  const _WideLayout({
    required this.leading,
    required this.displayName,
    required this.isPrivate,
    required this.dateLabel,
    required this.sizeLabel,
    required this.tokens,
    required this.trailing,
  });

  final Widget leading;
  final String displayName;
  final bool isPrivate;
  final String dateLabel;
  final String sizeLabel;
  final InTheme tokens;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        leading,
        SizedBox(width: InSpacing.md(context)),
        Expanded(
          flex: 4,
          child: Row(
            children: [
              Flexible(
                child: Text(
                  displayName,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: tokens.ink),
                ),
              ),
              if (isPrivate) ...[
                const SizedBox(width: InSpacing.sm),
                Icon(Icons.lock_outline, size: 14, color: tokens.ink3),
              ],
            ],
          ),
        ),
        SizedBox(width: InSpacing.md(context)),
        Expanded(
          flex: 2,
          child: Text(dateLabel, style: TextStyle(color: tokens.ink3)),
        ),
        SizedBox(width: InSpacing.md(context)),
        SizedBox(
          width: 80,
          child: Text(
            sizeLabel,
            textAlign: TextAlign.end,
            style: TextStyle(color: tokens.ink3),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: InSpacing.sm),
          trailing!,
        ],
      ],
    );
  }
}

class _NarrowLayout extends StatelessWidget {
  const _NarrowLayout({
    required this.leading,
    required this.displayName,
    required this.isPrivate,
    required this.dateLabel,
    required this.sizeLabel,
    required this.tokens,
    required this.trailing,
  });

  final Widget leading;
  final String displayName;
  final bool isPrivate;
  final String dateLabel;
  final String sizeLabel;
  final InTheme tokens;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (dateLabel.isNotEmpty) dateLabel,
      if (sizeLabel.isNotEmpty) sizeLabel,
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        leading,
        SizedBox(width: InSpacing.md(context)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      displayName,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: tokens.ink),
                    ),
                  ),
                  if (isPrivate) ...[
                    const SizedBox(width: InSpacing.sm),
                    Icon(Icons.lock_outline, size: 14, color: tokens.ink3),
                  ],
                ],
              ),
              if (subtitleParts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitleParts.join(' · '),
                    style: TextStyle(color: tokens.ink3, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: InSpacing.sm),
          trailing!,
        ],
      ],
    );
  }
}

enum _RowAction { view, download, rename, toggleVisibility, delete }

class _ActionsMenu extends StatelessWidget {
  const _ActionsMenu({
    required this.doc,
    required this.onView,
    required this.onDownload,
    required this.onDelete,
    required this.onToggleVisibility,
    this.onRename,
  });

  final Document doc;
  final Future<void> Function(Document doc) onView;
  final Future<void> Function(Document doc) onDownload;

  /// Null on a read-only record, or a host that offers no rename.
  final Future<void> Function(Document doc)? onRename;

  /// Null on a read-only record: the item is left out, not greyed.
  final Future<void> Function(Document doc)? onDelete;
  final Future<void> Function(Document doc)? onToggleVisibility;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<_RowAction>(
      tooltip: context.tr('actions'),
      icon: const Icon(Icons.more_vert),
      onSelected: (action) async {
        switch (action) {
          case _RowAction.view:
            await onView(doc);
          case _RowAction.download:
            await onDownload(doc);
          case _RowAction.rename:
            await onRename?.call(doc);
          case _RowAction.toggleVisibility:
            await onToggleVisibility?.call(doc);
          case _RowAction.delete:
            // Deliberately NOT behind the "Confirm actions" gate
            // (invoiceninja/app#49): `MutationKind.documentDelete` is in
            // every document-bearing entity's `requiresPasswordFor`, so the
            // sync engine already raises `ConfirmPasswordSheet` — and a
            // password prompt *is* the confirmation. Same reasoning keeps bulk
            // delete untagged in `standardCrudBulkActions`.
            await onDelete?.call(doc);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _RowAction.view,
          child: ListTile(
            leading: const Icon(Icons.open_in_new),
            title: Text(context.tr('view')),
          ),
        ),
        PopupMenuItem(
          value: _RowAction.download,
          child: ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(context.tr('download')),
          ),
        ),
        if (onRename != null)
          PopupMenuItem(
            value: _RowAction.rename,
            child: ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: Text(context.tr('rename')),
            ),
          ),
        if (onToggleVisibility != null)
          PopupMenuItem(
            value: _RowAction.toggleVisibility,
            child: ListTile(
              leading: Icon(
                doc.isPublic ? Icons.lock_outline : Icons.lock_open_outlined,
              ),
              title: Text(
                context.tr(doc.isPublic ? 'set_private' : 'set_public'),
              ),
            ),
          ),
        if (onDelete != null)
          PopupMenuItem(
            value: _RowAction.delete,
            child: ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(context.tr('delete')),
            ),
          ),
      ],
    );
  }
}
