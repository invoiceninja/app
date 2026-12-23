import 'dart:convert';
import 'dart:math' as math;

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/recurring_frequency.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_email_preview.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_receipt.dart';
import 'package:admin/ui/features/assistant/assistant_record_draft.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_figures.dart';
import 'package:admin/utils/formatting.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A change the assistant proposed (docs/ai-assistant.md § Confirm cards):
/// what will happen, in full, and a button named for it — or, once settled,
/// the receipt the app writes (never the model).
///
/// One widget for every change: what differs between them is their
/// [AssistantCardSpec].
class AssistantWriteCardView extends StatelessWidget {
  const AssistantWriteCardView({
    super.key,
    required this.card,
    required this.formatter,
    required this.onOpenRecord,
    this.onDeleteDraft,
    this.onUndo,
    this.onChanged,
    required this.onApprove,
    required this.onDecline,
    this.onEditInForm,
    this.onRetry,
    this.readEmail,
    this.busy = false,
    this.chordTarget = false,
    this.companyLabel,
    this.takeFocus = false,
    this.otherClients = const {},
    this.followUps,
  });

  /// What to ask next, under the receipt of a change that was made.
  final AssistantFollowUpsBuilder? followUps;

  /// Names and emails of the other clients this conversation read, by
  /// client id: a create whose free text mentions one of them is flagged
  /// (text planted in one client's records steering another's invoice).
  final Map<String, Set<String>> otherClients;

  /// The company it changes, for a user with more than one.
  final String? companyLabel;

  /// Focus Cancel once the card is up (a high-risk change, reached from an
  /// idle composer).
  final bool takeFocus;

  final AssistantWriteCard card;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;

  /// Approves the change; a create passes the total the card showed, which
  /// the receipt compares with the one the server saved.
  final void Function(String? expectedTotal) onApprove;
  final VoidCallback onDecline;

  /// Another change is being made: one at a time, so this one waits.
  final bool busy;

  /// The newest waiting card, which the composer's Cmd/Ctrl+Enter approves
  /// where its spec lets it: only it shows that chord.
  final bool chordTarget;

  /// Opens what a create card saves in its own editor, pre-filled: a billing
  /// document, or the record [assistantRecordDraft] makes.
  final void Function(Object draft)? onEditInForm;

  /// Deletes the draft a create made, with the app's own delete and its
  /// confirmation; true once it is deleted. Null where it can't be offered.
  final Future<bool> Function(String id)? onDeleteDraft;

  /// Takes an archive or a restore back; null once it couldn't be. Null where
  /// it can't be offered.
  final Future<AssistantUndone?> Function()? onUndo;

  /// Redraws the card after its draft is deleted, or it was undone.
  final VoidCallback? onChanged;

  /// Reads a card's records again after a failed read.
  final VoidCallback? onRetry;

  /// Reads an email the card would send, for its Preview.
  final AssistantEmailReader? readEmail;

  @override
  Widget build(BuildContext context) {
    final settled =
        card.state != AssistantWriteState.waiting &&
        card.state != AssistantWriteState.running;
    final spec = assistantSpecOf(card.write.name, card.write.call);
    final child = switch (card.state) {
      AssistantWriteState.declined => _Muted(context.tr('assistant_declined')),
      AssistantWriteState.openedInEditor => _Muted(
        context.tr('assistant_editor_opened'),
      ),
      // A change this build has no card for can't be approved.
      _ when spec == null => _Muted(context.tr('assistant_update_app')),
      AssistantWriteState.waiting ||
      AssistantWriteState.running => _Proposal(view: this, spec: spec),
      AssistantWriteState.done ||
      AssistantWriteState.notDone ||
      AssistantWriteState.unknown => AssistantReceipt(
        card: card,
        spec: spec,
        formatter: formatter,
        onOpenRecord: onOpenRecord,
        onDeleteDraft: onDeleteDraft,
        onUndo: onUndo,
        onChanged: onChanged,
        followUps: followUps,
      ),
    };
    final motion = InMotion.of(context);
    // A card arrives like a message, and folds into its receipt: the
    // height eases while the two cross-fade.
    return AssistantAppear(
      seen: card.shown,
      onShown: () => card.shown = true,
      child: AnimatedSize(
        duration: motion(InMotion.slow),
        curve: InMotion.move,
        alignment: AlignmentDirectional.topStart,
        child: AnimatedSwitcher(
          duration: motion(InMotion.fast),
          switchInCurve: InMotion.out,
          switchOutCurve: InMotion.in_,
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.topStart,
            children: [...previous, ?current],
          ),
          child: KeyedSubtree(key: ValueKey(settled), child: child),
        ),
      ),
    );
  }
}

/// The reminder a card sends: the level its read picked, or the one the
/// user named before the read lands. Null for any other change.
int? _reminderLevelOf(AssistantWriteCard card) {
  final planned = card.data?.plan?.reminderLevel;
  if (planned != null) return planned;
  final named = RegExp(
    r'^reminder([123])$',
  ).firstMatch('${card.write.call.data['email_type'] ?? ''}');
  return named == null ? null : int.parse(named.group(1)!);
}

/// The action's name; a reminder's is its own ("Second Reminder"), as the
/// server's templates are named.
String _titleOf(
  BuildContext context,
  AssistantWriteCard card,
  AssistantCardSpec spec,
) => context.tr(switch (_reminderLevelOf(card)) {
  null => spec.titleKey,
  1 => 'first_reminder',
  2 => 'second_reminder',
  _ => 'third_reminder',
});

class _Proposal extends StatefulWidget {
  const _Proposal({required this.view, required this.spec});
  final AssistantWriteCardView view;
  final AssistantCardSpec spec;

  @override
  State<_Proposal> createState() => _ProposalState();
}

class _ProposalState extends State<_Proposal> {
  final _cancel = FocusNode(debugLabel: 'assistant card cancel');

  /// Set once the card is no longer the user's to approve, which closes the
  /// preview of its emails. Never disposed: that may still be listening.
  final _settled = ValueNotifier(false);

  AssistantWriteCardView get view => widget.view;
  AssistantCardSpec get spec => widget.spec;
  AssistantWriteCard get card => view.card;

  @override
  void initState() {
    super.initState();
    if (view.takeFocus) {
      card.focusOffered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _cancel.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant _Proposal old) {
    super.didUpdateWidget(old);
    if (card.state != AssistantWriteState.waiting) _settled.value = true;
  }

  @override
  void dispose() {
    // Gone with its conversation (New chat, another company).
    _settled.value = true;
    _cancel.dispose();
    super.dispose();
  }

  /// Whether the create's free text (notes, PO number, each line's
  /// description) names another client this conversation read, or one of
  /// its emails. Names under four letters are skipped: too many false hits.
  bool _mentionsOtherClient() {
    final data = card.write.call.data;
    final own = '${data['client_id'] ?? ''}';
    final lines = data['line_items'];
    final text = [
      data['public_notes'],
      data['po_number'],
      if (lines is List)
        for (final l in lines)
          if (l is Map) ...[l['notes'], l['product_key']],
    ].whereType<String>().join('\n').toLowerCase();
    if (text.isEmpty) return false;
    for (final e in view.otherClients.entries) {
      if (e.key == own) continue;
      for (final v in e.value) {
        final needle = v.trim().toLowerCase();
        if (needle.length >= 4 && text.contains(needle)) return true;
      }
    }
    return false;
  }

  /// The products on a new document's lines (a copy's are the ones it copies),
  /// by the server's rule for which a save updates (`UpdateOrCreateProduct`).
  Set<String> get _products {
    final lines =
        (card.data?.clone?.data ??
        (card.data?.recurring?.source == null
            ? null
            : card.data!.recurring!.data) ??
        card.data?.project?.data ??
        card.write.call.data)['line_items'];
    return {
      // None at all once a line is a task's or an expense's.
      if (lines is List &&
          !lines.any(
            (l) =>
                l is Map && (l['task_id'] != null || l['expense_id'] != null),
          ))
        for (final line in lines)
          if (line is Map &&
              '${line['product_key'] ?? ''}'.isNotEmpty &&
              LineItemType.fromWire('${line['type_id'] ?? ''}') ==
                  LineItemType.standard)
            '${line['product_key']}',
    };
  }

  /// Those whose price and description saving it overwrites: deleting the
  /// draft doesn't bring them back.
  Set<String> get _updatedProducts {
    final data = card.data;
    bool updates(AssistantCreateDefaults? defaults) =>
        defaults != null &&
        defaults.updatesProducts &&
        !defaults.foreignCurrency;
    return {
      if (updates(data?.create)) ..._products,
      // The invoices made from quotes, each for its own client.
      if (spec.makesInvoices)
        for (final r in data?.plan?.rows ?? const <AssistantPlanRow>[])
          if (r.isSent && updates(data!.defaults[r.record.clientId]))
            ...r.record.products,
    };
  }

  /// The day a recurring invoice's first is dated, where the time of day it is
  /// sent at makes that another than the one it is set for: never a day gone by,
  /// since one that is due already is made as it is started.
  Date? get _firstDated {
    final data = card.data;
    final recurring = data?.recurring;
    final first = recurring?.schedule.first;
    final today = data?.date;
    final shift = data?.create?.sendShift ?? 0;
    if (first == null || recurring!.isSkipped || view.formatter == null) {
      return null;
    }
    var dated = first.addDays(shift);
    if (today != null && dated.compareTo(today) < 0) dated = today;
    return dated == first ? null : dated;
  }

  /// Marks something sent whose client the reminder schedule then emails.
  bool get _startsReminders {
    final data = card.data;
    final plan = data?.plan;
    if (!spec.startsReminders || plan == null) return false;
    return plan.rows.any((r) {
      final defaults = data!.defaults[r.record.clientId];
      return r.isSent &&
          defaults != null &&
          (plan.doc == AssistantDoc.quote
              ? defaults.quoteReminders
              : defaults.invoiceReminders);
    });
  }

  /// What surprises or reaches outside, the gravest first: past the first
  /// few they fold into "+2 notes". The values that came from a record are
  /// one note, and so is everyone else who gets an email, so none of those
  /// can be pushed out of sight.
  List<_Remark> _exceptions(BillingDocFields? seed) => [
    for (final text in _gravest()) _Remark(text),
    if (card.data?.record case final record?)
      if (record.similar.isNotEmpty && spec.similarKey != null)
        _Remark(
          context.tr(spec.similarKey!),
          links: [
            // The first few: one look at them is enough to tell.
            for (final s in record.similar.take(3))
              (
                label: s.label.isEmpty
                    ? context.tr(spec.record.labelKey)
                    : s.label,
                onTap: () => view.onOpenRecord(spec.record.path, s.id),
              ),
          ],
        ),
    if (card.data?.recurring case final recurring?)
      if (recurring.existing.isNotEmpty && !recurring.isSkipped)
        _Remark(
          context.tr(spec.similarKey!, {
            'client': assistantClientLabel(
              context,
              card.data?.create?.clientName,
            ),
          }),
          links: [
            for (final r in recurring.existing.take(3))
              (
                label: [
                  r.number.isEmpty
                      ? context.tr(spec.record.labelKey)
                      : r.number,
                  if (kRecurringFrequencyLabelKey[r.frequencyId]
                      case final key?)
                    context.tr(key),
                ].join(' · '),
                onTap: () => view.onOpenRecord(spec.record.path, r.id),
              ),
          ],
        ),
    for (final text in _remarks(seed)) _Remark(text),
  ];

  /// Why it can't be approved, and what it holds that nobody typed: never
  /// behind the fold.
  List<String> _gravest() {
    final data = card.data;
    return [
      if (data?.blockedKey case final key?) context.tr(key),
      if (data?.plan?.isEmpty ?? false) context.tr(spec.record.nothingLeftKey),
      if (data?.create?.clientDeleted ?? false)
        context.tr('assistant_client_archived'),
      if (data?.payment?.problemKey case final key?) context.tr(key),
      if (data?.project?.problem case final problem?) context.tr(problem.key),
      // Never billed for a part of its work unsaid.
      if (data?.project?.ownOnlyKey case final key?) context.tr(key),
      if (data?.record?.problem case final problem?)
        context.tr(problem.key, {'record': context.tr(problem.labelKey)}),
      if (card.write.tainted.isNotEmpty)
        '${card.write.tainted.join(', ')} · '
            '${context.tr('assistant_from_record')}',
    ];
  }

  List<String> _remarks(BillingDocFields? seed) {
    final data = card.data;
    final defaults = data?.create;
    final receiptClients = data?.receiptClients ?? const <String>{};
    final updated = _updatedProducts;
    return [
      if (data?.plan case final plan?) ...[
        if (assistantArchiveFlag(plan) case final key?) context.tr(key),
        if (assistantArchiveStopsCharges(plan))
          context.tr('assistant_archive_auto_bill'),
      ],
      // It is a draft, but not out of the client's sight.
      if (data?.project case final project?
          when project.taskIds.isNotEmpty && (defaults?.portalTasks ?? false))
        context.tr('assistant_project_portal'),
      for (final flag
          in data?.record?.draft.flags ?? const <AssistantRecordRemark>[])
        context.tr(flag.key, flag.params),
      if (data?.payment case final payment? when payment.duplicates.isNotEmpty)
        context.tr('assistant_payment_duplicate', {
          'amount': assistantClientMoney(
            card,
            view.formatter,
            payment.clientId,
            payment.amount,
          ),
        }),
      if (_firstDated case final day?)
        context.tr('assistant_recurring_send_time', {
          'date': view.formatter!.date(day.toIso()),
        }),
      if (data?.recurring case final recurring?
          when !recurring.isSkipped &&
              !const {'', 'off'}.contains(defaults?.autoBill ?? 'off'))
        context.tr('assistant_recurring_auto_bill'),
      // Only where the client's settings send one (the server reads
      // `send_email_on_mark_paid` for each client).
      if (receiptClients.isNotEmpty)
        context.tr('assistant_receipt_to', {
          'client': [
            for (final id in receiptClients)
              assistantClientLabel(context, data?.clients[id]?.label),
          ].join(', '),
        }),
      if (_mentionsOtherClient()) context.tr('assistant_other_records'),
      // "Without emailing it" is not the whole of it.
      if (_startsReminders) context.tr('assistant_starts_reminders'),
      if (updated.isNotEmpty)
        context.tr('assistant_updates_products', {
          'products': updated.join(', '),
        }),
      // Never on a copy: its prices are the ones its client was billed.
      if (seed != null &&
          (defaults?.unconvertedPrices ?? false) &&
          _products.isNotEmpty)
        context.tr('assistant_unconverted_prices'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final running = card.state == AssistantWriteState.running;
    final data = card.data;
    final project = data?.project;
    final seed = spec.body != AssistantCardBody.lines
        ? null
        // A project's is what its card read; one it can't bill has no lines.
        : card.write.name == 'invoice_project' && (project?.isBlocked ?? true)
        ? null
        : assistantDocSeed(
            card.doc,
            project?.data ?? card.write.call.data,
            defaults: data?.create,
            date: data?.date,
          );
    // The total the card shows, which the receipt checks the saved one
    // against — none when the company calculates taxes on save. A copy's
    // is the total of the invoice it copies.
    final cloned = data?.clone;
    final expectedTotal = data?.create?.autoTaxes ?? false
        ? null
        : seed != null
        ? assistantCreateFigures(
            card,
            seed,
            view.formatter,
          ).totals.total.toString()
        : cloned != null && !cloned.isSkipped
        ? cloned.source.amount
        : assistantRecurringTotal(card, view.formatter)?.toString();
    // Kept for the composer's chord, which approves without this widget —
    // only once drawn from the card's data, never a total from before it.
    final notes = _exceptions(seed);
    if (data != null) {
      card
        ..expectedTotal = expectedTotal
        ..drawnWithNotes = notes.isNotEmpty
        ..drawnData = data;
    }
    final loading = assistantCardLoading(card, spec);
    final tier = assistantCardTier(spec, data);
    final primary = assistantCardPrimary(context, card, spec);
    final canApprove = !running && !view.busy && !loading && card.approvable;
    void approve() => view.onApprove(expectedTotal);
    // Nothing here to approve: there is no risk to name either.
    final blocked = data != null && !running && !card.approvable;
    final record = data?.record;
    // Edit in form opens the document drawn, or the record.
    final offersForm =
        (record == null ? seed != null : !record.isBlocked) &&
        spec.editsInForm &&
        data?.blockedKey == null &&
        view.onEditInForm != null;
    final offersRetry = card.dataFailed && view.onRetry != null;
    final secondary = TextButton.styleFrom(
      foregroundColor: theme.accentInk,
      minimumSize: Size(0, _kButton),
      padding: const EdgeInsets.symmetric(horizontal: _kSecondaryPad),
    );

    // A new draft: its number is under its name, and what saving it does is by
    // the button that does.
    final drafts = assistantSavesDraft(card.write.name);
    final content = AssistantCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            title: _titleOf(context, card, spec),
            company: view.companyLabel,
            onEdit: !offersForm || running
                ? null
                // Made as it is tapped: a timer it starts, starts then.
                : () => view.onEditInForm!(
                    record == null ? seed! : assistantRecordDraft(record)!,
                  ),
            showsEdit: offersForm,
            onTechnicalDetails: running
                ? null
                : () => _showTechnicalDetails(context, card),
          ),
          _Subject(
            subject: assistantCardSubject(context, card, spec),
            effect: drafts ? null : context.tr(spec.effectKey),
          ),
          AssistantCardBodyView(
            card: card,
            spec: spec,
            seed: seed,
            formatter: view.formatter,
            onPreview: view.readEmail == null || blocked || data == null
                ? null
                : () => showAssistantEmailPreview(
                    context,
                    spec: spec,
                    data: data,
                    read: view.readEmail!,
                    settled: _settled,
                  ),
          ),
          _Exceptions(
            notes: notes,
            expanded: card.notesExpanded,
            onExpand: () => setState(() => card.notesExpanded = true),
          ),
          Container(
            decoration: BoxDecoration(
              color: theme.assistantPage,
              border: Border(top: BorderSide(color: theme.border)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!blocked) ...[
                  _RiskFooter(
                    drafts: drafts,
                    spec: spec,
                    tier: tier,
                    data: data,
                    updatesProducts: _updatedProducts.isNotEmpty,
                    // Not only this account's: what was held back goes out.
                    emailsAgain:
                        data?.plan?.kind == AssistantBulkKind.restore &&
                        assistantArchiveFlag(data!.plan!) != null,
                    undoMayCharge: switch (data?.plan) {
                      final plan? => assistantArchiveUndoMayCharge(plan),
                      null => false,
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                _Buttons(
                  labels: [
                    context.tr('cancel'),
                    if (offersRetry) context.tr('retry'),
                    primary,
                  ],
                  outward: tier == AssistantRiskTier.outward,
                  children: [
                    OutlinedButton(
                      focusNode: _cancel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(64, _kButton),
                        shape: _kButtonShape,
                        backgroundColor: theme.assistantCard,
                      ),
                      onPressed: running ? null : view.onDecline,
                      child: Text(context.tr('cancel')),
                    ),
                    if (offersRetry)
                      TextButton(
                        style: secondary,
                        onPressed: view.onRetry,
                        child: Text(context.tr('retry')),
                      ),
                    Expanded(
                      child: _Primary(
                        label: primary,
                        outward: tier == AssistantRiskTier.outward,
                        running: running,
                        showChord:
                            canApprove &&
                            view.chordTarget &&
                            tier != AssistantRiskTier.outward,
                        onPressed: canApprove ? approve : null,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    // Enter never approves; Cmd/Ctrl+Enter does, while the card has focus,
    // and Esc cancels.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () {
          if (canApprove) approve();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (canApprove) approve();
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!running) view.onDecline();
        },
      },
      // Not a tab stop of its own (it would hold focus with nothing to show
      // for it): the keys above bubble up from the card's buttons.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        child: Semantics(
          container: true,
          label: context.tr('assistant_approval_needed', {'action': primary}),
          child: content,
        ),
      ),
    );
  }
}

/// What it is a proposal to do, the company it changes, and at the end its form
/// and the ⋮.
class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.company,
    required this.showsEdit,
    required this.onEdit,
    required this.onTechnicalDetails,
  });

  final String title;
  final String? company;

  /// Whether it can be edited in its form, and just now.
  final bool showsEdit;
  final VoidCallback? onEdit;
  final VoidCallback? onTechnicalDetails;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final touch = Env.isTouchPrimary;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 10,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.accentSoft,
                    borderRadius: BorderRadius.circular(InRadii.r1),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: AssistantCaps(
                      title,
                      color: theme.accentInk,
                      level: 2,
                    ),
                  ),
                ),
                if (company case final company?)
                  Text(
                    company,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: theme.ink2),
                  ),
              ],
            ),
          ),
          if (showsEdit)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: theme.accentInk,
                padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
                minimumSize: Size(0, touch ? InSizes.touchTarget : 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onEdit,
              child: Text(
                context.tr('assistant_edit_in_form'),
                style: const TextStyle(fontSize: 14),
              ),
            ),
          SizedBox.square(
            dimension: touch ? InSizes.touchTarget : 32,
            child: PopupMenuButton<void>(
              icon: const Icon(Icons.more_vert),
              iconSize: 18,
              iconColor: theme.ink3,
              padding: EdgeInsets.zero,
              enabled: onTechnicalDetails != null,
              itemBuilder: (context) => [
                PopupMenuItem<void>(
                  onTap: onTechnicalDetails,
                  child: Text(context.tr('assistant_technical_details')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The record or the count, and what will happen to it.
class _Subject extends StatelessWidget {
  const _Subject({required this.subject, required this.effect});

  /// Null until it is read.
  final String? subject;

  /// Null where the card says it further down.
  final String? effect;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(16, 6, 16, effect == null ? 2 : 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (subject case final subject?)
          Text(
            subject,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 5),
            child: FigureSkeletonBar(width: 148, height: 15),
          ),
        if (effect case final effect?) ...[
          const SizedBox(height: 2),
          Text(
            effect,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: context.inTheme.ink2,
            ),
          ),
        ],
      ],
    ),
  );
}

/// An amber note, and the records it is about.
class _Remark {
  const _Remark(this.text, {this.links = const []});
  final String text;
  final List<({String label, VoidCallback onTap})> links;
}

/// The most notes a card shows before it folds the rest.
const _maxNotes = 3;

class _Exceptions extends StatelessWidget {
  const _Exceptions({
    required this.notes,
    required this.expanded,
    required this.onExpand,
  });

  final List<_Remark> notes;
  final bool expanded;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final more = expanded ? 0 : notes.length - _maxNotes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final note in more > 0 ? notes.take(_maxNotes) : notes)
          AssistantCardFlag(text: note.text, links: note.links),
        if (more > 0)
          // A Material of its own, so the button's ink shows on the amber.
          Material(
            color: theme.warningSoft,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: theme.ink,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: Size(
                    0,
                    Env.isTouchPrimary ? InSizes.touchTarget : 32,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onExpand,
                child: Text(
                  more == 1
                      ? context.tr('assistant_more_notes_one')
                      : context.tr('assistant_more_notes', {'count': '$more'}),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Who a change affects and whether it can be taken back, in the same words
/// on every card of its tier, unless those wouldn't be true of this one.
class _RiskFooter extends StatelessWidget {
  const _RiskFooter({
    required this.spec,
    required this.tier,
    required this.data,
    required this.updatesProducts,
    this.drafts = false,
    this.emailsAgain = false,
    this.undoMayCharge = false,
  });

  final AssistantCardSpec spec;
  final AssistantRiskTier tier;
  final AssistantCardData? data;

  /// It saves a new draft, and does nothing else.
  final bool drafts;

  /// Automatic emails start again with what is restored.
  final bool emailsAgain;

  /// Undo may refuse what is archived, since a card could be charged.
  final bool undoMayCharge;

  /// Saving the draft changes products too, which deleting it leaves changed:
  /// said wherever the footer says to delete it.
  final bool updatesProducts;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final undoKey = assistantUndoKey(spec, data);
    String undo() => context.tr(undoKey!);
    final several = assistantCardClients(data) > 1;
    final (icon, text) = switch (tier) {
      _ when spec.riskKey != null => (
        Icons.info_outline,
        context.tr(
          several ? spec.riskManyKey ?? spec.riskKey! : spec.riskKey!,
          {if (undoKey != null) 'undo': undo()},
        ),
      ),
      AssistantRiskTier.internal when emailsAgain => (
        Icons.info_outline,
        context.tr(
          several ? 'assistant_restore_risk_many' : 'assistant_restore_risk',
        ),
      ),
      AssistantRiskTier.internal when undoMayCharge => (
        Icons.undo,
        context.tr('assistant_risk_internal_undo', {
          'undo': context.tr('assistant_archive_undo'),
        }),
      ),
      AssistantRiskTier.internal when updatesProducts => (
        Icons.inventory_2_outlined,
        context.tr('assistant_risk_products'),
      ),
      // No button takes it back: how to.
      AssistantRiskTier.internal when spec.undoKey != null => (
        Icons.undo,
        context.tr('assistant_risk_internal_undo', {'undo': undo()}),
      ),
      AssistantRiskTier.internal => (
        Icons.undo,
        context.tr(drafts ? 'assistant_risk_draft' : 'assistant_risk_internal'),
      ),
      AssistantRiskTier.books => (
        Icons.account_balance_outlined,
        context.tr('assistant_risk_books', {'undo': undo()}),
      ),
      // A change to the books that emails the client too.
      AssistantRiskTier.outward when spec.tier == AssistantRiskTier.books => (
        Icons.outgoing_mail,
        context.tr(
          (data?.receiptClients.length ?? 0) > 1
              ? 'assistant_risk_receipt_many'
              : 'assistant_risk_receipt',
          {'undo': undo()},
        ),
      ),
      AssistantRiskTier.outward => (
        Icons.outgoing_mail,
        context.tr(
          several ? 'assistant_risk_outward_many' : 'assistant_risk_outward',
        ),
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Only what reaches outside has one, so that it stands out.
        if (tier == AssistantRiskTier.outward) ...[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 16, color: theme.ink2),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            updatesProducts && tier != AssistantRiskTier.internal
                ? '$text ${context.tr('assistant_products_stay')}'
                : text,
            style: TextStyle(fontSize: 13, height: 1.45, color: theme.ink2),
          ),
        ),
      ],
    );
  }
}

/// The button that approves: by a tap, or the card's Cmd/Ctrl+Enter.
class _Primary extends StatelessWidget {
  const _Primary({
    required this.label,
    required this.outward,
    required this.running,
    required this.showChord,
    required this.onPressed,
  });

  final String label;

  /// A client receives it.
  final bool outward;
  final bool running;
  final bool showChord;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Shortcuts(
    // Enter on the focused button would approve too.
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.enter):
          DoNothingAndStopPropagationIntent(),
      SingleActivator(LogicalKeyboardKey.numpadEnter):
          DoNothingAndStopPropagationIntent(),
      // Nor Space: a key typed by habit never approves.
      SingleActivator(LogicalKeyboardKey.space):
          DoNothingAndStopPropagationIntent(),
    },
    child: FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: Size(64, _kButton),
        shape: _kButtonShape,
      ),
      onPressed: onPressed,
      child: running
          ? SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: context.inTheme.ink3,
                semanticsLabel: label,
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (outward) ...[
                  const Icon(Icons.send_outlined, size: 16),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // The chord that approves, as the dialog's dimmed ↵: bare
                // glyphs, which a bordered cap would clash with on the
                // filled button.
                if (!Env.isTouchPrimary && showChord) ...[
                  const SizedBox(width: 8),
                  ExcludeSemantics(
                    child: Opacity(
                      opacity: 0.7,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(platformModifierLabel()),
                          const SizedBox(width: 3),
                          const Text('↵'),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
    ),
  );
}

/// A card's buttons.
double get _kButton => Env.isTouchPrimary ? 48 : 44;
final _kButtonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(InRadii.r3),
);

/// A card's secondary button, which has no border to keep its words off.
const double _kSecondaryPad = InSpacing.sm;

/// The action buttons: Cancel, Retry where the card couldn't be read, then the
/// primary, which is the last child and [Expanded]. In a row where there is
/// room; where there isn't (a narrow phone, large text) the primary takes
/// its own full-width line and the others wrap above it.
class _Buttons extends StatelessWidget {
  const _Buttons({
    required this.children,
    required this.labels,
    required this.outward,
  });
  final List<Widget> children;

  /// What each says, and whether the primary has its send icon: how wide the
  /// row is.
  final List<String> labels;
  final bool outward;

  /// The width of the row with every label on one line. The shortcut's hint
  /// always has its room, so the row never changes shape as that comes and
  /// goes.
  double _needed(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    double width(String text, FontWeight weight) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: style?.copyWith(fontWeight: weight),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w.ceilToDouble();
    }

    final last = labels.length - 1;
    return [
      for (final (i, label) in labels.indexed)
        i == 0
            ? math.max(64, width(label, FontWeight.w500) + 2 * 14)
            : i < last
            ? width(label, FontWeight.w500) + 2 * _kSecondaryPad
            : width(label, FontWeight.w600) +
                  2 * 18 +
                  (outward
                      ? 24
                      : Env.isTouchPrimary
                      ? 0
                      : 11 +
                            width(platformModifierLabel(), FontWeight.w600) +
                            width('↵', FontWeight.w600)),
      last * InSpacing.sm,
    ].fold(0, (sum, w) => sum + w);
  }

  @override
  Widget build(BuildContext context) {
    final three = children.length > 2;
    final gap = three ? InSpacing.sm : InSpacing.md(context);
    final primary = (children.last as Expanded).child;
    final rest = children.sublist(0, children.length - 1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        // Cancel beside the primary fits the 400 px panel (338 inside the
        // card) and a 360 dp phone, the primary's words over two lines if
        // need be. With a third button (Retry) that would squeeze
        // them: it is beside them only where all three fit as they are.
        final roomy = three
            ? constraints.maxWidth >= _needed(context)
            : constraints.maxWidth >= 280 * scale.clamp(1.0, 3.0) &&
                  scale <= 1.3;
        if (roomy) {
          return Row(
            children: [
              for (final b in rest) ...[b, SizedBox(width: gap)],
              children.last,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(spacing: gap, runSpacing: gap / 2, children: rest),
            SizedBox(height: gap),
            primary,
          ],
        );
      },
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(fontSize: 12.5, color: context.inTheme.ink2));
}

/// The exact request a change sends, for anyone who wants to check it (ids
/// as the server knows them).
Map<String, Object?> _request(AssistantWriteCard card) {
  // A copy sends the new invoice built from the one it read, a project the one
  // built from its work, and a payment or another record what its card filled
  // in; until then, what was asked.
  final date = card.data?.date?.toIso();
  final copy =
      card.data?.clone?.callOn(card.data?.date) ??
      switch (card.data?.recurring) {
        final plan? when plan.source != null && !plan.isSkipped => plan.callOn(
          card.data?.date,
        ),
        _ => null,
      } ??
      card.data?.payment?.call ??
      card.data?.record?.call ??
      (card.data?.project?.isBlocked ?? true
          ? null
          : card.data?.project?.call({
              ...?card.data?.create?.taxData,
              'date': ?date,
            }));
  final call = copy ?? card.write.call;
  return {
    'tool': call.tool,
    'operation': call.operation,
    if (call.parameters.isNotEmpty) 'parameters': call.parameters,
    if (call.data.isNotEmpty)
      'data': {
        // With the date and the default taxes a create adds, as sent.
        if (copy == null) 'date': ?date,
        ...call.data,
        // The reminder the card picked, as sent.
        'email_type': ?card.data?.plan?.emailType,
        if (copy == null) ...?card.data?.create?.taxData,
      },
  };
}

Future<void> _showTechnicalDetails(
  BuildContext context,
  AssistantWriteCard card,
) async {
  if (!context.mounted) return;
  final text = const JsonEncoder.withIndent('  ').convert(_request(card));
  await showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (ctx) {
      final theme = ctx.inTheme;
      return AlertDialog(
        // A long invoice outgrows the screen: the request scrolls.
        scrollable: true,
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Text(ctx.tr('assistant_technical_details')),
        ),
        content: Container(
          width: 480,
          padding: const EdgeInsets.all(InSpacing.sm),
          decoration: BoxDecoration(
            color: theme.surfaceAlt,
            borderRadius: BorderRadius.circular(InRadii.r1),
          ),
          child: SelectableText(
            text,
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontFamily: kMonoFontFamily,
              fontSize: 12,
              color: theme.ink2,
            ),
          ),
        ),
        actions: [
          PrimaryDialogAction(
            label: ctx.tr('ok'),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      );
    },
  );
}
