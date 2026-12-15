import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/db/dao/outbox_dao.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/repositories/document_bearing_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/run_template_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/run_template.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/list/entity_list_screen_scaffold.dart';
import 'package:admin/ui/core/widgets/attachments_plan_gate.dart';
import 'package:admin/ui/core/widgets/document_viewer.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/utils/document_preview.dart';
import 'package:admin/utils/file_names.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// Run Template on [ids] — one record from its actions menu, or a list
/// selection (the server merges them into one PDF).
///
/// Asks for the template and whether to email it, then either opens the
/// rendered PDF in the document viewer (with Download) or asks the server to
/// email it to the user. Online-only and outside the outbox: nothing here
/// writes a record, and the PDF comes back only to the caller that started
/// the job (`RunTemplateApi`, `docs/running-a-template.md`).
///
/// The server renders the copy of a record it has, so a record with a change
/// it hasn't accepted would print its older copy. Every id is checked against
/// the outbox ([runTemplateHold]), on the single and the bulk path alike, and
/// the outbox decides, not the local `is_dirty` flag, which can outlive the
/// change that set it (invoiceninja/app#249: "Sync before continuing", which
/// a sync could not clear):
/// - a change still on its way is sent now and waited for, up to [syncWait],
///   and the run carries on once it lands ("Saving your changes first");
/// - a change that may already have reached the server (`unconfirmed`) or
///   that the server refused (`dead`) waits on the user, so the message says
///   which and offers the Outbox.
///
/// [attachable] is whether the PDF may be kept as one of the record's
/// documents (invoiceninja/app#237): a single record, not deleted.
///
/// Returns false when the user backed out — the list bulk bar keeps its
/// selection then ([SelectionActionOutcome.cancelled], via
/// [runTemplateOnSelection]).
Future<bool> runTemplate(
  BuildContext context, {
  required RunTemplateEntity entity,
  required List<String> ids,
  bool attachable = false,
  @visibleForTesting Duration syncWait = const Duration(seconds: 45),
  @visibleForTesting Duration syncPoll = const Duration(milliseconds: 250),
}) async {
  if (ids.isEmpty) return false;
  final services = context.read<Services>();
  final session = services.auth.session.value;
  if (session != null) {
    final companyId = session.currentCompanyId;
    Future<RunTemplateHold> hold() => runTemplateHold(
      services.db.outboxDao,
      companyId: companyId,
      entity: entity,
      ids: ids,
    );
    var held = await hold();
    if (held == RunTemplateHold.saving && context.mounted) {
      Notify.info(context, context.tr('run_template_saving_first'));
      held = await awaitRunTemplateHold(
        hold: hold,
        // Sends what is waiting out a retry too, as the Sync button does.
        flush: () => services.sync.flushNow(companyId: companyId),
        wait: syncWait,
        poll: syncPoll,
      );
    }
    if (held != RunTemplateHold.none) {
      if (context.mounted) {
        Notify.error(
          context,
          context.tr(switch (held) {
            RunTemplateHold.saving => 'run_template_still_saving',
            RunTemplateHold.needsCheck => 'run_template_change_to_check',
            RunTemplateHold.refused => 'run_template_change_refused',
            RunTemplateHold.none => 'sync_first_generic',
          }),
          action: NotifyAction(
            context.tr('outbox'),
            () => context.go('/sync/outbox'),
          ),
        );
      }
      return false;
    }
  }
  if (!context.mounted) return false;
  final pdfBlock = session == null
      ? null
      : runTemplatePdfBlock(
          canViewReports: session.currentCompany?.can('view_reports') ?? false,
          isHosted: session.isHosted,
          isPaidPlanSlug: session.isPaidPlanSlug,
          isPlanExpired: session.isPlanExpired,
        );
  final choice = await showRunTemplateDialog(
    context,
    entity: entity,
    count: ids.length,
    pdfBlock: pdfBlock,
  );
  if (choice == null || !context.mounted) return false;
  final api = services.runTemplate;

  if (choice.sendEmail) {
    try {
      await api.start(
        entityPath: entity.path,
        ids: ids,
        templateId: choice.template.id,
        sendEmail: true,
      );
      if (!context.mounted) return true;
      Notify.success(context, context.tr('run_template_emailed'));
    } catch (e) {
      if (!context.mounted) return true;
      Notify.error(context, context.tr('run_template'), error: e);
    }
    return true;
  }

  // The viewer shows the spinner, the error with Retry, and the PDF with
  // Download. Closing it stops the polling; a Retry starts a fresh job,
  // because the server deletes a finished PDF once it has been read.
  var closed = false;
  final timedOut = context.tr('run_template_timed_out');
  final refused = context.tr('run_template_pdf_refused');
  final doc = Document(name: choice.template.name, type: 'pdf');
  final companyId = session?.currentCompanyId ?? '';
  final attaches =
      attachable &&
      ids.length == 1 &&
      !ids.single.startsWith('tmp_') &&
      companyId.isNotEmpty &&
      attachmentsAllowed(context);
  await showDocumentViewer(
    context,
    doc: doc,
    onAttach: !attaches
        ? null
        : (bytes) => runTemplateDocuments(services, entity).uploadDocument(
            companyId: companyId,
            entityId: ids.single,
            source: BytesUploadSource(
              bytes,
              sanitizeFileName(documentFileName(doc.name, doc.type)),
            ),
          ),
    fetch: () async {
      try {
        final hash = await api.start(
          entityPath: entity.path,
          ids: ids,
          templateId: choice.template.id,
          sendEmail: false,
        );
        return await api.fetchPdf(hash!, isCancelled: () => closed);
      } on RunTemplateTimeout {
        throw _RunTemplateMessage(timedOut);
      } on PlanRequiredException {
        throw DocumentFetchRefused(refused);
      } on ServerException catch (e) {
        // `ReportPreviewRequest` refused this user the file. Asking again
        // would only queue another job nobody can read.
        if (e.statusCode == 403) throw DocumentFetchRefused(refused);
        rethrow;
      }
    },
  );
  closed = true;
  return true;
}

/// Where an [entity] record's documents are uploaded.
DocumentBearingRepository runTemplateDocuments(
  Services services,
  RunTemplateEntity entity,
) => switch (entity) {
  RunTemplateEntity.invoice => services.invoices,
  RunTemplateEntity.quote => services.quotes,
  RunTemplateEntity.credit => services.credits,
  RunTemplateEntity.purchaseOrder => services.purchaseOrders,
  RunTemplateEntity.project => services.projects,
  RunTemplateEntity.expense => services.expenses,
  RunTemplateEntity.client => services.clients,
  RunTemplateEntity.payment => services.payments,
  RunTemplateEntity.task => services.tasks,
};

/// What stops [runTemplate] from rendering a record now, worst first.
enum RunTemplateHold {
  /// Nothing: the server has this device's copy of every record.
  none,

  /// A change is `pending` or `in_flight`: sending it and waiting helps.
  saving,

  /// A change is `unconfirmed`: it may already have reached the server, and
  /// waits for the user's Check, Resend or Discard. No sync sends it.
  needsCheck,

  /// A change is `dead`: the server refused it, and it waits for the user.
  refused,
}

/// The worst [RunTemplateHold] over [ids]: what the outbox holds of each
/// record's fields (`OutboxDao.recordFieldRowStates`, which leaves out a
/// document upload or a comment). A refused or unconfirmed change outranks a
/// change on its way, since waiting cannot clear it.
Future<RunTemplateHold> runTemplateHold(
  OutboxDao outbox, {
  required String companyId,
  required RunTemplateEntity entity,
  required List<String> ids,
}) async {
  var worst = RunTemplateHold.none;
  for (final id in ids) {
    final states = await outbox.recordFieldRowStates(
      companyId: companyId,
      entityType: entity.entityType.name,
      entityId: id,
    );
    final hold = states.contains('dead')
        ? RunTemplateHold.refused
        : states.contains('unconfirmed')
        ? RunTemplateHold.needsCheck
        : states.isNotEmpty
        ? RunTemplateHold.saving
        : RunTemplateHold.none;
    if (hold.index > worst.index) worst = hold;
  }
  return worst;
}

/// Sends what is queued ([flush]) and waits, up to [wait], while [hold] says
/// a change is still on its way ([RunTemplateHold.saving]); returns the hold
/// it ends on. A flush that fails (offline, refused) only ends the wait
/// sooner or later with the same answer [hold] gives.
Future<RunTemplateHold> awaitRunTemplateHold({
  required Future<RunTemplateHold> Function() hold,
  required Future<void> Function() flush,
  required Duration wait,
  required Duration poll,
}) async {
  try {
    await flush();
  } catch (_) {
    // Offline or refused: [hold] still has the answer.
  }
  final waited = Stopwatch()..start();
  var held = await hold();
  while (held == RunTemplateHold.saving && waited.elapsed < wait) {
    await Future<void>.delayed(poll);
    held = await hold();
  }
  return held;
}

/// [runTemplate] as a list bulk bar's `onSelection`: [records] are the
/// eligible selection, which stays selected whether it ran or the user backed
/// out — a second template is often next (invoiceninja/app#237).
Future<Object?> runTemplateOnSelection<T>(
  BuildContext context,
  List<Object?> records, {
  required RunTemplateEntity entity,
  required String Function(T record) idOf,
}) async {
  final ran = await runTemplate(
    context,
    entity: entity,
    ids: [for (final r in records.cast<T>()) idOf(r)],
  );
  return ran
      ? SelectionActionOutcome.keepSelection
      : SelectionActionOutcome.cancelled;
}

/// What the picker returns.
typedef RunTemplateChoice = ({Design template, bool sendEmail});

/// The picker on its own: the templates whose `entities` include [entity]
/// (`templatesFor`), and a Send Email switch — locked on when [pdfBlock] says
/// the PDF can't be opened here. Null when cancelled.
Future<RunTemplateChoice?> showRunTemplateDialog(
  BuildContext context, {
  required RunTemplateEntity entity,
  int count = 1,
  RunTemplatePdfBlock? pdfBlock,
}) async {
  final services = context.read<Services>();
  final companyId = services.auth.session.value!.currentCompanyId;
  final allDesigns = await services.designs
      .watchAll(companyId: companyId)
      .first;
  if (!context.mounted) return null;
  return showDialog<RunTemplateChoice>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: helpScoped(
      HelpDialogs.runTemplate,
      (_) => RunTemplateDialog(
        designs: templatesFor(allDesigns, entity),
        count: count,
        pdfBlock: pdfBlock,
      ),
    ),
  );
}

/// Public so a test can pump it without `Services`.
class RunTemplateDialog extends StatefulWidget {
  const RunTemplateDialog({
    super.key,
    required this.designs,
    this.count = 1,
    this.pdfBlock,
  });

  /// Already filtered to the record type — see [templatesFor].
  final List<Design> designs;

  /// How many records the template runs on; shown when more than one.
  final int count;

  /// Set when the server won't hand this user the PDF ([runTemplatePdfBlock]):
  /// Send Email is then on, locked, and says why.
  final RunTemplatePdfBlock? pdfBlock;

  @override
  State<RunTemplateDialog> createState() => _RunTemplateDialogState();
}

class _RunTemplateDialogState extends State<RunTemplateDialog> {
  Design? _selected;
  late bool _sendEmail = widget.pdfBlock != null;

  @override
  void initState() {
    super.initState();
    // One template is the whole choice — don't make the user pick it.
    if (widget.designs.length == 1) _selected = widget.designs.single;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selected;
    final emailOnly = widget.pdfBlock != null;
    return AlertDialog(
      title: Text(context.tr('run_template')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.count > 1) ...[
              Text(
                context.tr('count_records_selected', {
                  'count': '${widget.count}',
                }),
                style: theme.textTheme.bodyMedium,
              ),
              SizedBox(height: InSpacing.md(context)),
            ],
            if (widget.designs.isEmpty)
              Text(
                context.tr('run_template_none_available'),
                style: theme.textTheme.bodyMedium,
              )
            else ...[
              SearchableDropdownField<Design>(
                label: context.tr('template'),
                items: widget.designs,
                initialValue: _selected,
                displayString: (d) => d.name,
                idOf: (d) => d.id,
                onChanged: (d) => setState(() => _selected = d),
              ),
              const SizedBox(height: InSpacing.sm),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _sendEmail,
                title: Text(context.tr('send_email')),
                subtitle: Text(
                  context.tr(switch (widget.pdfBlock) {
                    null => 'run_template_send_email_help',
                    RunTemplatePdfBlock.permission =>
                      'run_template_email_only_permission',
                    RunTemplatePdfBlock.plan => 'run_template_email_only_plan',
                  }),
                ),
                onChanged: emailOnly
                    ? null
                    : (v) => setState(() => _sendEmail = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                context.tr(widget.designs.isEmpty ? 'close' : 'cancel'),
              ),
            ),
            if (widget.designs.isNotEmpty) ...[
              SizedBox(width: InSpacing.md(context)),
              PrimaryDialogAction(
                label: context.tr('run'),
                onPressed: () => Navigator.of(context).pop<RunTemplateChoice>((
                  template: selected!,
                  sendEmail: _sendEmail,
                )),
                enabled: selected != null,
                // The dropdown eats Enter, and Run starts disabled unless
                // there is a single template — so no Enter hint.
                autofocus: false,
                showEnterHint: false,
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// A failure whose text is already the user-facing sentence — the viewer
/// prints `toString()` behind its "failed to load" lead.
class _RunTemplateMessage implements Exception {
  const _RunTemplateMessage(this.message);
  final String message;

  @override
  String toString() => message;
}
