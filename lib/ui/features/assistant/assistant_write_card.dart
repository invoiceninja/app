import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_receipt.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_figures.dart';
import 'package:admin/utils/formatting.dart';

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
    this.onChanged,
    required this.onApprove,
    required this.onDecline,
    this.onEditInForm,
    this.onRetry,
    this.busy = false,
    this.chordTarget = false,
    this.companyLabel,
    this.takeFocus = false,
    this.otherClients = const {},
    this.followUps,
    @visibleForTesting this.spec,
  });

  /// Draws this spec instead of the tool's own.
  final AssistantCardSpec? spec;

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

  /// Opens a new document in its editor, pre-filled; create cards only.
  final void Function(BillingDocFields draft)? onEditInForm;

  /// Deletes the draft a create made, with the app's own delete and its
  /// confirmation; true once it is deleted. Null where it can't be offered.
  final Future<bool> Function(String id)? onDeleteDraft;

  /// Redraws the card after its draft is deleted.
  final VoidCallback? onChanged;

  /// Reads a card's records again after a failed read.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final settled =
        card.state != AssistantWriteState.waiting &&
        card.state != AssistantWriteState.running;
    final spec = this.spec ?? kAssistantCardSpecs[card.write.name];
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
  void dispose() {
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
        (card.data?.clone?.data ?? card.write.call.data)['line_items'];
    return {
      if (lines is List)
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
    final defaults = card.data?.create;
    return defaults != null &&
            defaults.updatesProducts &&
            !defaults.foreignCurrency
        ? _products
        : const {};
  }

  /// What surprises or reaches outside, the gravest first: past the first
  /// few they fold into "+2 notes". The values that came from a record are
  /// one note, and so is everyone else who gets an email, so none of those
  /// can be pushed out of sight.
  List<String> _exceptions(BillingDocFields? seed) {
    final data = card.data;
    final defaults = data?.create;
    final receiptClients = data?.receiptClients ?? const <String>{};
    final updated = _updatedProducts;
    return [
      if (data?.blockedKey case final key?) context.tr(key),
      if (data?.plan?.isEmpty ?? false) context.tr('assistant_nothing_left'),
      if (defaults?.clientDeleted ?? false)
        context.tr('assistant_client_archived'),
      if (card.write.tainted.isNotEmpty)
        '${card.write.tainted.join(', ')} · '
            '${context.tr('assistant_from_record')}',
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
    final seed = spec.body == AssistantCardBody.lines
        ? assistantDocSeed(
            card.doc,
            card.write.call.data,
            defaults: data?.create,
          )
        : null;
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
        : null;
    // Kept for the composer's chord, which approves without this widget —
    // only once drawn from the card's data, never a total from before it.
    if (data != null) {
      card
        ..expectedTotal = expectedTotal
        ..drawnData = data;
    }
    final loading = assistantCardLoading(card, spec);
    final tier = assistantCardTier(spec, data);
    final count = data?.plan?.sendIds.length ?? 0;
    // Nothing left (0) reads as the plain action, never "Mark 0 …".
    final primary = count <= 1 || spec.primaryManyKey == null
        ? context.tr(spec.primaryOneKey)
        : context.tr(spec.primaryManyKey!, {'count': '$count'});
    final canApprove = !running && !view.busy && !loading && card.approvable;
    void approve() => view.onApprove(expectedTotal);
    // Nothing here to approve: there is no risk to name either.
    final blocked = data != null && !running && !card.approvable;

    final content = Container(
      decoration: BoxDecoration(
        color: theme.surface,
        border: Border.all(color: theme.borderStrong),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            icon: spec.icon,
            title: _titleOf(context, card, spec),
            company: view.companyLabel,
            onTechnicalDetails: running
                ? null
                : () => _showTechnicalDetails(context, card),
          ),
          _Subject(
            subject: assistantCardSubject(context, card, spec),
            effect: context.tr(spec.effectKey),
          ),
          AssistantCardBodyView(
            card: card,
            spec: spec,
            seed: seed,
            formatter: view.formatter,
          ),
          _Exceptions(
            notes: _exceptions(seed),
            expanded: card.notesExpanded,
            onExpand: () => setState(() => card.notesExpanded = true),
          ),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: theme.border)),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!blocked) ...[
                  _RiskFooter(
                    spec: spec,
                    tier: tier,
                    updatesProducts: _updatedProducts.isNotEmpty,
                  ),
                  SizedBox(height: InSpacing.md(context)),
                ],
                _Buttons(
                  children: [
                    OutlinedButton(
                      focusNode: _cancel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 40),
                      ),
                      onPressed: running ? null : view.onDecline,
                      child: Text(context.tr('cancel')),
                    ),
                    if (seed != null &&
                        spec.editsInForm &&
                        data?.blockedKey == null &&
                        view.onEditInForm != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: theme.accentInk,
                        ),
                        onPressed: running
                            ? null
                            : () => view.onEditInForm!(seed),
                        child: Text(context.tr('assistant_edit_in_form')),
                      ),
                    if (card.dataFailed && view.onRetry != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: theme.accentInk,
                        ),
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

/// The action's icon and name, the company it changes at the end, and the ⋮.
class _Header extends StatelessWidget {
  const _Header({
    required this.icon,
    required this.title,
    required this.company,
    required this.onTechnicalDetails,
  });

  final IconData icon;
  final String title;
  final String? company;
  final VoidCallback? onTechnicalDetails;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final name = Semantics(
      header: true,
      headingLevel: 2,
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: theme.ink2,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 0),
      child: Row(
        children: [
          Icon(icon, size: 16, color: theme.ink3),
          const SizedBox(width: 8),
          Expanded(
            child: company == null
                ? name
                // The name takes what it needs, up to most of the line; the
                // company has the rest, and is cut short only past that.
                : LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.6,
                          ),
                          child: name,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Text(
                              company!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: theme.ink3),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          SizedBox.square(
            dimension: Env.isTouchPrimary ? 44 : 32,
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
  final String effect;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 14, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (subject case final subject?)
          Text(
            subject,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: FigureSkeletonBar(width: 148, height: 14),
          ),
        const SizedBox(height: 2),
        Text(
          effect,
          style: TextStyle(fontSize: 12.5, color: context.inTheme.ink2),
        ),
      ],
    ),
  );
}

/// The most notes a card shows before it folds the rest.
const _maxNotes = 3;

class _Exceptions extends StatelessWidget {
  const _Exceptions({
    required this.notes,
    required this.expanded,
    required this.onExpand,
  });

  final List<String> notes;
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
          AssistantCardFlag(text: note),
        if (more > 0)
          // A Material of its own, so the button's ink shows on the amber.
          Material(
            color: theme.warningSoft,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: theme.ink,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: Size(0, Env.isTouchPrimary ? 44 : 32),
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
    required this.updatesProducts,
  });

  final AssistantCardSpec spec;
  final AssistantRiskTier tier;

  /// Saving the draft changes products too, which deleting it leaves changed.
  final bool updatesProducts;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final (icon, text) = switch (tier) {
      AssistantRiskTier.internal when updatesProducts => (
        Icons.inventory_2_outlined,
        context.tr('assistant_risk_products'),
      ),
      AssistantRiskTier.internal => (
        Icons.undo,
        context.tr('assistant_risk_internal'),
      ),
      AssistantRiskTier.books => (
        Icons.account_balance_outlined,
        context.tr('assistant_risk_books', {'undo': context.tr(spec.undoKey!)}),
      ),
      // A change to the books that emails the client too.
      AssistantRiskTier.outward when spec.tier == AssistantRiskTier.books => (
        Icons.outgoing_mail,
        context.tr('assistant_risk_receipt', {
          'undo': context.tr(spec.undoKey!),
        }),
      ),
      AssistantRiskTier.outward => (
        Icons.outgoing_mail,
        context.tr('assistant_risk_outward'),
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: theme.ink3),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 12, color: theme.ink2)),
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
      style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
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

/// The action buttons: Cancel, any secondary (Edit in form, Retry), then the
/// primary, which is the last child and [Expanded]. In a row where there is
/// room; where there isn't (a narrow phone, large text) the primary takes
/// its own full-width line and the others wrap above it.
class _Buttons extends StatelessWidget {
  const _Buttons({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final gap = InSpacing.md(context);
    final primary = (children.last as Expanded).child;
    final rest = children.sublist(0, children.length - 1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        // Cancel beside the primary fits the 400 px panel (338 inside the
        // card) and a 360 dp phone; a third button (Edit in form) needs
        // more, and stacks above the primary rather than squeeze it.
        final needed = children.length <= 2 ? 280.0 : 380.0;
        final roomy =
            constraints.maxWidth >= needed * scale.clamp(1.0, 3.0) &&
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
      Text(text, style: TextStyle(fontSize: 12.5, color: context.inTheme.ink3));
}

/// The exact request a change sends, for anyone who wants to check it (ids
/// as the server knows them).
Map<String, Object?> _request(AssistantWriteCard card) {
  // A copy sends the new invoice built from the one it read; until then,
  // that read.
  final copy = card.data?.clone?.call;
  final call = copy ?? card.write.call;
  return {
    'tool': call.tool,
    'operation': call.operation,
    if (call.parameters.isNotEmpty) 'parameters': call.parameters,
    if (call.data.isNotEmpty)
      'data': {
        ...call.data,
        // The reminder the card picked, as sent.
        'email_type': ?card.data?.plan?.emailType,
        // With the default taxes a create adds, as sent.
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
