import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/api/line_item_api_model.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/billing/billing_doc_totals.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/utils/formatting.dart';

/// A change the assistant proposed (docs/ai-assistant.md § Confirm cards):
/// what will happen, in full, and a button named for it — or, once settled,
/// the receipt the app writes (never the model).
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
  });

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

  /// The newest waiting card, which the composer's Cmd/Ctrl+Enter approves:
  /// only it shows that chord.
  final bool chordTarget;

  /// Opens a new invoice in the editor, pre-filled; create cards only.
  final void Function(Invoice invoice)? onEditInForm;

  /// Deletes the draft a create made, with the app's own delete and its
  /// confirmation; true once it is deleted. Null where it can't be offered.
  final Future<bool> Function(String invoiceId)? onDeleteDraft;

  /// Redraws the card after its draft is deleted.
  final VoidCallback? onChanged;

  /// Reads a bulk card's invoices again after a failed read.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final settled =
        card.state != AssistantWriteState.waiting &&
        card.state != AssistantWriteState.running;
    final child = switch (card.state) {
      AssistantWriteState.waiting ||
      AssistantWriteState.running => _Proposal(view: this),
      AssistantWriteState.declined => _Muted(context.tr('assistant_declined')),
      AssistantWriteState.openedInEditor => _Muted(
        context.tr('assistant_editor_opened'),
      ),
      AssistantWriteState.done ||
      AssistantWriteState.notDone ||
      AssistantWriteState.unknown => _Receipt(view: this),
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

/// Which change a card is.
enum _Kind {
  create,
  markPaid,
  email,

  /// An email with one reminder template for all its invoices.
  remind,

  /// Drafts marked sent, with no email.
  markSent,

  /// A copy of one invoice, saved as a new draft.
  clone;

  bool get sendsEmail => this == email || this == remind;

  /// Saves a new draft invoice: its receipt opens it, or deletes it.
  bool get savesDraft => this == create || this == clone;
}

_Kind _kindOf(AssistantWriteCard card) => switch (card.write.name) {
  'mark_invoices_paid' => _Kind.markPaid,
  'email_invoices' => _Kind.email,
  'send_invoice_reminders' => _Kind.remind,
  'mark_invoices_sent' => _Kind.markSent,
  'clone_invoice' => _Kind.clone,
  _ => _Kind.create,
};

/// A reminder level's name ("Second Reminder"), as the server's templates
/// are named.
String _reminderLabel(BuildContext context, int level) =>
    context.tr(switch (level) {
      1 => 'first_reminder',
      2 => 'second_reminder',
      _ => 'third_reminder',
    });

/// The reminder a card sends: the level its read picked, or the one the
/// user named before the read lands.
int? _reminderLevelOf(AssistantWriteCard card) {
  final planned = card.data?.plan?.reminderLevel;
  if (planned != null) return planned;
  final named = RegExp(
    r'^reminder([123])$',
  ).firstMatch('${card.write.call.data['email_type'] ?? ''}');
  return named == null ? null : int.parse(named.group(1)!);
}

/// The invoice a create card describes — the same one Edit in form opens —
/// with what the server applies on save ([defaults]): the client's
/// inclusive-tax mode, the company's default taxes, the client's own public
/// notes over the request's, and no taxes at all for a tax-exempt client.
Invoice assistantInvoiceSeed(
  Map<String, Object?> data, {
  AssistantCreateDefaults? defaults,
}) {
  final exempt = defaults?.taxExempt ?? false;
  final lines = [
    for (final raw in (data['line_items'] as List? ?? const []))
      () {
        final line = LineItem.fromApi(
          LineItemApi.fromJson(Map<String, dynamic>.from(raw as Map)),
        );
        // The server zeroes an exempt client's line taxes.
        return exempt
            ? line.copyWith(
                taxName1: '',
                taxName2: '',
                taxName3: '',
                taxRate1: Decimal.zero,
                taxRate2: Decimal.zero,
                taxRate3: Decimal.zero,
              )
            : line;
      }(),
  ];
  final tiers = defaults?.taxTiers ?? const <(String, String)>[];
  (String, Decimal) tier(int i) => i < tiers.length
      ? (tiers[i].$1, Decimal.tryParse(tiers[i].$2) ?? Decimal.zero)
      : ('', Decimal.zero);
  final clientNotes = defaults?.clientNotes ?? '';
  final base = emptyInvoice();
  return base.copyWith(
    clientId: '${data['client_id'] ?? ''}',
    lineItems: lines,
    date: Date.tryParse(data['date'] as String?) ?? base.date,
    dueDate: Date.tryParse(data['due_date'] as String?),
    poNumber: '${data['po_number'] ?? ''}',
    publicNotes: clientNotes.isNotEmpty
        ? clientNotes
        : '${data['public_notes'] ?? ''}',
    discount: Decimal.tryParse('${data['discount'] ?? 0}') ?? Decimal.zero,
    isAmountDiscount: data['is_amount_discount'] == true,
    usesInclusiveTaxes: defaults?.inclusiveTaxes ?? false,
    taxName1: tier(0).$1,
    taxRate1: tier(0).$2,
    taxName2: tier(1).$1,
    taxRate2: tier(1).$2,
    taxName3: tier(2).$1,
    taxRate3: tier(2).$2,
  );
}

/// A create card's figures, in the client's currency.
({BillingTotalsResult totals, String? currencyId, int precision})
_createFigures(AssistantWriteCard card, Invoice invoice, Formatter? f) {
  final defaults = card.data?.create;
  final currencyId =
      defaults?.clientCurrencyId ??
      card.data?.clients[invoice.clientId]?.currencyId;
  final precision = f?.precisionFor(clientCurrencyId: currencyId) ?? 2;
  return (
    totals: computeTotals(invoice.totalsInput, precision),
    currencyId: currencyId,
    precision: precision,
  );
}

class _Proposal extends StatefulWidget {
  const _Proposal({required this.view});
  final AssistantWriteCardView view;

  @override
  State<_Proposal> createState() => _ProposalState();
}

class _ProposalState extends State<_Proposal> {
  final _cancel = FocusNode(debugLabel: 'assistant card cancel');

  AssistantWriteCardView get view => widget.view;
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

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final kind = _kindOf(card);
    final running = card.state == AssistantWriteState.running;
    final seed = kind == _Kind.create
        ? assistantInvoiceSeed(
            card.write.call.data,
            defaults: card.data?.create,
          )
        : null;
    // The total the card shows, which the receipt checks the saved one
    // against — none when the company calculates taxes on save. A copy's
    // is the total of the invoice it copies.
    final autoTaxes = card.data?.create?.autoTaxes ?? false;
    final cloned = card.data?.clone;
    final copyCall = kind == _Kind.clone ? cloned?.call : null;
    final expectedTotal = autoTaxes
        ? null
        : seed != null
        ? _createFigures(card, seed, view.formatter).totals.total.toString()
        : kind == _Kind.clone && cloned != null && !cloned.isSkipped
        ? cloned.source.amount
        : null;
    // Kept for the composer's chord, which approves without this widget —
    // only once drawn from the card's data, never a total from before it.
    if (card.data != null) {
      card
        ..expectedTotal = expectedTotal
        ..drawnData = card.data;
    }
    final body = switch (kind) {
      _Kind.create => _CreateBody(card: card, invoice: seed!, view: view),
      _Kind.clone => _CloneBody(card: card, view: view),
      _ => _BulkBody(card: card, kind: kind, view: view),
    };
    final plan = card.data?.plan;
    final count = plan?.sendIds.length;
    final primary = switch (kind) {
      _Kind.create => context.tr('assistant_create_invoice'),
      _Kind.markPaid =>
        // Nothing left (0) reads as the plain action, never "Mark 0 …".
        count == null || count <= 1
            ? context.tr('assistant_mark_paid_one')
            : context.tr('assistant_mark_paid_many', {'count': '$count'}),
      _Kind.email =>
        count == null || count <= 1
            ? context.tr('assistant_send_one')
            : context.tr('assistant_send_many', {'count': '$count'}),
      _Kind.remind =>
        count == null || count <= 1
            ? context.tr('assistant_remind_one')
            : context.tr('assistant_remind_many', {'count': '$count'}),
      _Kind.markSent =>
        count == null || count <= 1
            ? context.tr('assistant_mark_sent_one')
            : context.tr('assistant_mark_sent_many', {'count': '$count'}),
      _Kind.clone => context.tr('assistant_duplicate_invoice'),
    };
    final nothingLeft = plan != null && plan.isEmpty;
    final clientGone = card.data?.create?.clientDeleted ?? false;
    final canApprove = !running && !view.busy && card.approvable;
    void approve() => view.onApprove(expectedTotal);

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
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 14, 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    headingLevel: 2,
                    child: Text(
                      switch (kind) {
                        _Kind.create => context.tr('new_invoice'),
                        _Kind.markPaid => context.tr('mark_paid'),
                        _Kind.email => context.tr('email'),
                        _Kind.remind => switch (_reminderLevelOf(card)) {
                          final level? => _reminderLabel(context, level),
                          null => context.tr('send_reminders'),
                        },
                        _Kind.markSent => context.tr('mark_sent'),
                        _Kind.clone => context.tr(
                          'assistant_duplicate_invoice',
                        ),
                      }.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: theme.ink3,
                      ),
                    ),
                  ),
                ),
                if (view.companyLabel case final company?)
                  Flexible(
                    child: Text(
                      company,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: theme.ink3),
                    ),
                  ),
              ],
            ),
          ),
          body,
          for (final value in card.write.tainted)
            _Flag(text: '$value · ${context.tr('assistant_from_record')}'),
          if (kind.sendsEmail) _Flag(text: context.tr('assistant_email_note')),
          if (kind == _Kind.markSent)
            _Flag(text: context.tr('assistant_mark_sent_note')),
          if (nothingLeft) _Flag(text: context.tr('assistant_nothing_left')),
          if (clientGone) _Flag(text: context.tr('assistant_client_archived')),
          if (kind == _Kind.create && _mentionsOtherClient())
            _Flag(text: context.tr('assistant_other_records')),
          // The exact request the change sends, for anyone who wants to
          // check it (ids as the server knows them).
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(6, 0, 14, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: theme.ink3,
                    minimumSize: Size(0, Env.isTouchPrimary ? 44 : 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () =>
                      setState(() => card.showRequest = !card.showRequest),
                  child: Text(context.tr('assistant_show_request')),
                ),
                if (card.showRequest)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsetsDirectional.only(start: 8),
                    padding: const EdgeInsets.all(InSpacing.sm),
                    decoration: BoxDecoration(
                      color: theme.surfaceAlt,
                      borderRadius: BorderRadius.circular(InRadii.r1),
                    ),
                    child: SelectableText(
                      // A copy sends the new invoice built from the one it
                      // read; until then, that read.
                      copyCall != null
                          ? const JsonEncoder.withIndent('  ').convert({
                              'tool': copyCall.tool,
                              'operation': copyCall.operation,
                              'data': copyCall.data,
                            })
                          : const JsonEncoder.withIndent('  ').convert({
                              'tool': card.write.call.tool,
                              'operation': card.write.call.operation,
                              if (card.write.call.parameters.isNotEmpty)
                                'parameters': card.write.call.parameters,
                              if (card.write.call.data.isNotEmpty)
                                // With the default taxes a create adds, as sent.
                                'data': {
                                  ...card.write.call.data,
                                  // The reminder the card picked, as sent.
                                  if (kind == _Kind.remind)
                                    'email_type': ?card.data?.plan?.emailType,
                                  ...?card.data?.create?.taxData,
                                },
                            }),
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: kMonoFontFamily,
                        fontSize: 12,
                        color: theme.ink2,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: theme.border)),
            ),
            padding: const EdgeInsets.all(14),
            child: _Buttons(
              children: [
                OutlinedButton(
                  focusNode: _cancel,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: running ? null : view.onDecline,
                  child: Text(context.tr('cancel')),
                ),
                if (kind == _Kind.create && view.onEditInForm != null) ...[
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: theme.accentInk,
                    ),
                    onPressed: running ? null : () => view.onEditInForm!(seed!),
                    child: Text(context.tr('assistant_edit_in_form')),
                  ),
                ],
                if (card.dataFailed && view.onRetry != null) ...[
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: theme.accentInk,
                    ),
                    onPressed: view.onRetry,
                    child: Text(context.tr('retry')),
                  ),
                ],
                Expanded(
                  child: Shortcuts(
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
                        minimumSize: const Size(64, 44),
                      ),
                      onPressed: canApprove ? approve : null,
                      // Enter on a focused button would approve too: only
                      // Cmd/Ctrl+Enter (above) and a tap do.
                      child: running
                          ? SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.ink3,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    primary,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                // The chord that approves, as the dialog's
                                // dimmed ↵: bare glyphs, which a bordered cap
                                // would clash with on the filled button.
                                if (!Env.isTouchPrimary &&
                                    canApprove &&
                                    view.chordTarget) ...[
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
                  ),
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

class _CreateBody extends StatelessWidget {
  const _CreateBody({
    required this.card,
    required this.invoice,
    required this.view,
  });

  final AssistantWriteCard card;
  final Invoice invoice;
  final AssistantWriteCardView view;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final formatter = view.formatter;
    final defaults = card.data?.create;
    final figures = _createFigures(card, invoice, formatter);
    final totals = figures.totals;
    final currencyId = figures.currencyId;
    String money(Decimal v) =>
        formatter?.money(v, clientCurrencyId: currencyId) ?? v.toString();
    String day(Date d) => formatter?.date(d.toIso()) ?? '';
    final clientName = _clientLabel(
      context,
      defaults?.clientName ?? card.data?.clients[invoice.clientId]?.label,
    );
    final due = invoice.dueDate;
    final sub = [
      context.tr('assistant_draft'),
      context.tr(
        (defaults?.numberWhenSent ?? false)
            ? 'assistant_number_on_send'
            : 'assistant_number_on_save',
      ),
      if (formatter != null && invoice.date != null)
        '${context.tr('date')} ${day(invoice.date!)}',
      if (due != null && formatter != null)
        '${context.tr('due_date')} ${day(due)}'
      else if (due == null)
        context.tr('assistant_due_from_terms'),
    ].join(' · ');
    final autoTaxes = defaults?.autoTaxes ?? false;
    final productLines = [
      for (final line in invoice.lineItems)
        if (line.productKey.isNotEmpty && line.typeId == LineItemType.standard)
          line.productKey,
    ];
    final unconverted = defaults?.unconvertedPrices ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(title: clientName, subtitle: sub),
        for (final line in invoice.lineItems)
          _Line(
            title: line.notes.isNotEmpty ? line.notes : line.productKey,
            detail: [
              if (line.notes.isNotEmpty && line.productKey.isNotEmpty)
                line.productKey,
              '${formatter?.decimal(line.quantity.toDouble()) ?? line.quantity} × '
                  '${money(line.cost)}',
              if (line.discount != Decimal.zero)
                '${context.tr('discount')} '
                    '${invoice.isAmountDiscount ? money(line.discount) : _percent(view.formatter, line.discount)}',
            ].join(' · '),
            amount: money(_lineAmount(line, invoice.isAmountDiscount)),
          ),
        if (invoice.discount != Decimal.zero)
          _Sum(
            label: context.tr('discount'),
            value: invoice.isAmountDiscount
                ? '−${money(invoice.discount)}'
                : _percent(view.formatter, invoice.discount),
          ),
        _Sum(label: context.tr('subtotal'), value: money(totals.subtotal)),
        if (autoTaxes)
          _Note(text: context.tr('assistant_taxes_on_save'))
        else ...[
          for (final tax in totals.taxBreakdown.entries)
            _Sum(label: tax.key, value: money(tax.value)),
          _Sum(
            label: context.tr('total'),
            value: money(totals.total),
            strong: true,
          ),
        ],
        if (invoice.poNumber.isNotEmpty)
          _Note(text: '${context.tr('po_number')}: ${invoice.poNumber}'),
        if (invoice.publicNotes.isNotEmpty)
          _Note(text: invoice.publicNotes, color: theme.ink2),
        if ((defaults?.clientNotes ?? '').isNotEmpty)
          _Note(
            text: context.tr('assistant_client_notes', {'client': clientName}),
          ),
        if ((defaults?.updatesProducts ?? false) &&
            !(defaults?.foreignCurrency ?? false) &&
            productLines.isNotEmpty)
          _Flag(
            text: context.tr('assistant_updates_products', {
              'products': productLines.toSet().join(', '),
            }),
          ),
        if (unconverted && productLines.isNotEmpty)
          _Flag(text: context.tr('assistant_unconverted_prices')),
      ],
    );
  }
}

/// A duplicate: the invoice it copies, as read now, and what the copy
/// gets. The copy itself is that invoice's lines and totals, so the card
/// names the invoice rather than repeating it.
class _CloneBody extends StatelessWidget {
  const _CloneBody({required this.card, required this.view});

  final AssistantWriteCard card;
  final AssistantWriteCardView view;

  @override
  Widget build(BuildContext context) {
    final plan = card.data?.clone;
    if (plan == null) {
      return _Title(
        title: context.tr('invoice'),
        subtitle: card.dataFailed
            ? context.tr('assistant_card_unread')
            : context.tr('assistant_working'),
      );
    }
    final source = plan.source;
    final defaults = card.data?.create;
    final formatter = view.formatter;
    final client = card.data?.clients[source.clientId];
    final clientName = _clientLabel(
      context,
      defaults?.clientName ?? client?.label,
    );
    final currencyId = defaults?.clientCurrencyId ?? client?.currencyId;
    final amount = Decimal.tryParse(source.amount) ?? Decimal.zero;
    final number = source.number.isEmpty
        ? context.tr('assistant_draft')
        : source.number;
    final missing = plan.skipReasonKey == 'assistant_skip_not_found';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          title: missing ? context.tr('invoice') : clientName,
          subtitle: [
            context.tr('assistant_draft'),
            context.tr(
              (defaults?.numberWhenSent ?? false)
                  ? 'assistant_number_on_send'
                  : 'assistant_number_on_save',
            ),
            context.tr('assistant_dated_today'),
            context.tr('assistant_due_from_terms'),
          ].join(' · '),
        ),
        _Line(
          title: missing
              ? context.tr('invoice')
              : context.tr('assistant_copy_of', {'invoice': number}),
          detail: plan.skipReasonKey != null
              ? context.tr('assistant_skipped', {
                  'reason': context.tr(plan.skipReasonKey!),
                })
              : plan.lineCount == 1
              ? context.tr('assistant_line_count_one')
              : context.tr('assistant_line_count', {
                  'count': '${plan.lineCount}',
                }),
          detailIsWarning: plan.isSkipped,
          amount: missing
              ? ''
              : formatter?.money(amount, clientCurrencyId: currencyId) ??
                    amount.toString(),
          muted: plan.isSkipped,
        ),
        if (!plan.isSkipped) ...[
          _Note(text: context.tr('assistant_clone_note', {'invoice': number})),
          if ((defaults?.clientNotes ?? '').isNotEmpty)
            _Note(
              text: context.tr('assistant_client_notes', {
                'client': clientName,
              }),
            ),
          if (defaults?.autoTaxes ?? false)
            _Note(text: context.tr('assistant_taxes_on_save')),
        ],
      ],
    );
  }
}

class _BulkBody extends StatelessWidget {
  const _BulkBody({required this.card, required this.kind, required this.view});

  final AssistantWriteCard card;
  final _Kind kind;
  final AssistantWriteCardView view;

  @override
  Widget build(BuildContext context) {
    final data = card.data;
    final plan = data?.plan;
    final formatter = view.formatter;
    if (plan == null) {
      final ids = card.write.call.data['ids'] as List? ?? const [];
      return _Title(
        title: _invoiceCount(context, ids.length),
        subtitle: card.dataFailed
            ? context.tr('assistant_card_unread')
            : context.tr('assistant_working'),
      );
    }

    // A reminder is about what is still owed.
    Decimal amountOf(AssistantInvoiceFacts i) =>
        Decimal.tryParse(
          (kind == _Kind.markPaid && !i.isDraft) || kind == _Kind.remind
              ? i.balance
              : i.amount,
        ) ??
        Decimal.zero;
    String format(Decimal amount, String? clientCurrency) =>
        formatter?.money(amount, clientCurrencyId: clientCurrency) ??
        amount.toString();
    // A client whose currency this device can't tell (not read, or its
    // group's unresolved) shows a plain amount: never the company's symbol
    // on what may be another currency.
    bool currencyKnownFor(AssistantInvoiceFacts i) {
      final client = data!.clients[i.clientId];
      return client != null && !client.currencyUnknown;
    }

    String money(AssistantInvoiceFacts i) => currencyKnownFor(i)
        ? format(amountOf(i), data!.clients[i.clientId]?.currencyId)
        : formatter?.decimal(
                amountOf(i).toDouble(),
                minDecimals: 2,
                maxDecimals: 2,
              ) ??
              amountOf(i).toString();

    // What marking them paid records, or marking them sent adds to the
    // clients' balances, per currency — never added across currencies. One
    // row needs no total.
    final totals = <String?, Decimal>{};
    if (kind == _Kind.markPaid || kind == _Kind.markSent) {
      for (final r in plan.rows) {
        if (!r.isSent) continue;
        final currency = data!.clients[r.invoice.clientId]?.currencyId;
        totals[currency] =
            (totals[currency] ?? Decimal.zero) + amountOf(r.invoice);
      }
    }
    final sentCount = plan.rows.where((r) => r.isSent).length;
    // A client whose currency this device can't resolve (its group's) has
    // no total: it would be added into the company's currency.
    final currencyKnown = plan.rows
        .where((r) => r.isSent)
        .every((r) => currencyKnownFor(r.invoice));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Title(
          title: _invoiceCount(context, plan.sendIds.length),
          subtitle: switch (kind) {
            _Kind.markPaid => context.tr('assistant_mark_paid_sub'),
            _Kind.remind => context.tr('assistant_remind_sub'),
            _Kind.markSent => context.tr('assistant_mark_sent_sub'),
            _ => context.tr('assistant_email_sub'),
          },
        ),
        for (final row in plan.rows) ...[
          _Line(
            title: [
              row.invoice.number,
              data!.clients[row.invoice.clientId]?.label,
            ].where((v) => v != null && v.isNotEmpty).join(' · '),
            detail: row.skipReasonKey != null
                ? context.tr('assistant_skipped', {
                    'reason': context.tr(row.skipReasonKey!),
                  })
                : kind == _Kind.remind
                ? _reminderNote(context, row, plan.reminderLevel)
                : kind == _Kind.markSent
                ? (row.invoice.number.isEmpty
                      ? context.tr('assistant_number_when_sent')
                      : null)
                : row.invoice.isDraft
                ? context.tr('assistant_marks_sent')
                : null,
            detailIsWarning: row.skipReasonKey != null || row.notDue,
            amount: money(row.invoice),
            muted: !row.isSent,
          ),
          if (kind.sendsEmail && row.isSent)
            ..._recipients(context, row.invoice, plan.contacts),
        ],
        // Never its hashed id: the record simply wasn't found.
        for (final _ in plan.missing)
          _Line(
            title: context.tr('invoice'),
            detail: context.tr('assistant_skipped', {
              'reason': context.tr('assistant_skip_not_found'),
            }),
            detailIsWarning: true,
            amount: '',
            muted: true,
          ),
        // Only where the client's settings send one (the server reads
        // `send_email_on_mark_paid` for each client).
        if (kind == _Kind.markPaid)
          for (final clientId in {
            for (final r in plan.rows)
              if (r.isSent) r.invoice.clientId,
          }.where(data!.receiptClientIds.contains))
            _Flag(
              text: context.tr('assistant_receipt_to', {
                'client': _clientLabel(context, data.clients[clientId]?.label),
              }),
            ),
        if (sentCount > 1 && currencyKnown)
          for (final total in totals.entries)
            _Sum(
              label: context.tr('total'),
              value: format(total.value, total.key),
              strong: true,
            ),
      ],
    );
  }
}

/// What a reminder row needs said: that it isn't due yet (the user's call,
/// so flagged, not skipped), and that it already had this reminder (sent
/// by the reminder schedule).
String? _reminderNote(BuildContext context, AssistantPlanRow row, int? level) {
  final notes = [
    if (row.notDue) context.tr('assistant_not_due_yet'),
    if (level != null && row.invoice.hadReminder(level))
      context.tr('assistant_reminder_resent'),
  ];
  return notes.isEmpty ? null : notes.join(' · ');
}

String _invoiceCount(BuildContext context, int count) => count == 1
    ? context.tr('assistant_invoice_count_one')
    : context.tr('assistant_invoice_count', {'count': '$count'});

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

class _Title extends StatelessWidget {
  const _Title({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(subtitle, style: TextStyle(fontSize: 12.5, color: theme.ink3)),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.title,
    required this.amount,
    this.detail,
    this.detailIsWarning = false,
    this.muted = false,
  });

  final String title;
  final String? detail;
  final bool detailIsWarning;
  final String amount;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Opacity(
      opacity: muted ? 0.6 : 1,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: theme.border)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 13)),
                  if (detail != null)
                    Text(
                      detail!,
                      style: TextStyle(
                        fontSize: 12,
                        color: detailIsWarning ? theme.warning : theme.ink3,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            LtrText(amount, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _Sum extends StatelessWidget {
  const _Sum({required this.label, required this.value, this.strong = false});
  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final style = TextStyle(
      fontSize: strong ? 14 : 13,
      fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
      color: strong ? theme.ink : theme.ink2,
    );
    return Container(
      decoration: strong
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: theme.border)),
            ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          LtrText(value, style: style),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Container(
      color: theme.surfaceAlt,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, color: color ?? theme.ink2),
      ),
    );
  }
}

class _Flag extends StatelessWidget {
  const _Flag({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Container(
      color: theme.warningSoft,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A mark, not words: a screen reader reads the flag's text only.
          ExcludeSemantics(
            child: Text(
              '!',
              style: TextStyle(
                color: theme.warning,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, color: theme.ink),
            ),
          ),
        ],
      ),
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

/// What the app says happened, with links to the records.
class _Receipt extends StatelessWidget {
  const _Receipt({required this.view});
  final AssistantWriteCardView view;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final card = view.card;
    final outcome = card.outcome;
    final kind = _kindOf(card);
    final done = card.state == AssistantWriteState.done;
    final data = card.data;
    final numbers = {
      for (final r in data?.plan?.rows ?? const <AssistantPlanRow>[])
        r.invoice.id: r.invoice.number,
      // The number a draft got when it was marked sent.
      ...?outcome?.numbers,
    };
    final clientOf = {
      for (final r in data?.plan?.rows ?? const <AssistantPlanRow>[])
        r.invoice.id: data?.clients[r.invoice.clientId]?.label,
    };
    String label(String id) =>
        numbers[id]?.isNotEmpty == true ? numbers[id]! : context.tr('invoice');
    String linkLabel(String id) => [
      label(id),
      clientOf[id],
    ].where((v) => v != null && v.isNotEmpty).join(' · ');

    final headline = switch (card.state) {
      AssistantWriteState.done => switch (kind) {
        _Kind.create => context.tr('assistant_created_invoice'),
        _Kind.markPaid => context.tr('assistant_marked_paid'),
        _Kind.email => context.tr('assistant_emailed'),
        _Kind.remind =>
          (outcome?.recordIds.length ?? 0) == 1
              ? context.tr('assistant_reminded_one')
              : context.tr('assistant_reminded'),
        _Kind.markSent => context.tr('assistant_marked_sent'),
        _Kind.clone => context.tr('assistant_duplicated'),
      },
      AssistantWriteState.unknown when kind.savesDraft =>
        context.tr('assistant_unknown_create', {
          'client': _clientLabel(
            context,
            // A copy's client is the copied invoice's.
            data
                ?.clients[data.clone?.source.clientId ??
                    '${card.write.call.data['client_id']}']
                ?.label,
          ),
        }),
      AssistantWriteState.unknown => context.tr('assistant_unknown'),
      // Already a sentence of its own.
      _ when outcome?.reasonKey == 'assistant_nothing_left' => context.tr(
        'assistant_nothing_left',
      ),
      _ => context.tr('assistant_not_done', {
        'reason':
            outcome?.serverMessage ??
            context.tr(outcome?.reasonKey ?? 'assistant_error'),
      }),
    };
    // Who the emails went to, as the card showed them, and that they can't
    // be taken back.
    String? sentTo() {
      final plan = data?.plan;
      if (plan == null || outcome == null) return null;
      final emails = <String>{
        for (final r in plan.rows)
          if (outcome.recordIds.contains(r.invoice.id))
            for (final c
                in assistantRecipients(r.invoice, plan.contacts) ??
                    const <AssistantContact>[])
              if (c.email.isNotEmpty) c.email,
      }.toList();
      if (emails.isEmpty) return null;
      return emails.length <= 3
          ? emails.join(', ')
          : context.tr('assistant_and_more', {
              'names': emails.take(3).join(', '),
              'count': '${emails.length - 3}',
            });
    }

    final note = switch (kind) {
      _Kind.markPaid when done => context.tr('assistant_reverse_payment'),
      _Kind.markSent when done => context.tr('assistant_reverse_mark_sent'),
      _Kind.email || _Kind.remind when done => switch (sentTo()) {
        final to? => context.tr('assistant_emailed_to', {'recipients': to}),
        null => context.tr('assistant_email_note'),
      },
      _Kind.create ||
      _Kind.clone when done && outcome?.createdAmount != null => context.tr(
        'assistant_created_total',
        {'amount': _money(view, card, outcome!.createdAmount!)},
      ),
      _ => null,
    };
    final mismatch = outcome?.expectedAmount;

    return Container(
      decoration: BoxDecoration(
        color: done ? theme.surfaceAlt : theme.warningSoft,
        border: Border.all(color: done ? theme.border : Colors.transparent),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                done ? Icons.check_circle : Icons.error_outline,
                size: 18,
                color: done ? theme.paid : theme.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headline,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (card.draftDeleted)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
              child: Text(
                context.tr('assistant_draft_deleted'),
                style: TextStyle(fontSize: 12.5, color: theme.ink3),
              ),
            )
          else if (outcome != null && outcome.recordIds.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final id in outcome.recordIds)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size(0, Env.isTouchPrimary ? 44 : 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => view.onOpenRecord('invoices', id),
                      child: Text(
                        kind.savesDraft ? context.tr('open') : linkLabel(id),
                        style: TextStyle(
                          color: theme.accentInk,
                          decoration: TextDecoration.underline,
                          decorationColor: theme.accentInk.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                    ),
                  // A draft the user didn't want goes the way it came:
                  // the normal delete, confirmed, while it is still a draft.
                  if (kind.savesDraft &&
                      done &&
                      view.onDeleteDraft != null &&
                      outcome.recordIds.length == 1)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size(0, Env.isTouchPrimary ? 44 : 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: theme.overdue,
                      ),
                      onPressed: () async {
                        final deleted = await view.onDeleteDraft!(
                          outcome.recordIds.single,
                        );
                        if (deleted) {
                          card.draftDeleted = true;
                          view.onChanged?.call();
                        }
                      },
                      child: Text(context.tr('assistant_delete_draft')),
                    ),
                ],
              ),
            ),
          for (final skip in (outcome?.skipped ?? const {}).entries)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 4),
              child: Text(
                '${label(skip.key)} · ${context.tr('assistant_skipped', {'reason': context.tr(skip.value)})}',
                style: TextStyle(fontSize: 12.5, color: theme.ink2),
              ),
            ),
          for (final id in outcome?.unknownIds ?? const <String>[])
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 4),
              child: Text(
                '${label(id)} · ${context.tr('assistant_unconfirmed')}',
                style: TextStyle(fontSize: 12.5, color: theme.ink2),
              ),
            ),
          if (note != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
              child: Text(
                note,
                style: TextStyle(fontSize: 12.5, color: theme.ink3),
              ),
            ),
          if (mismatch != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 26, top: 6),
              child: Text(
                context.tr('assistant_total_differs', {
                  'amount': _money(view, card, mismatch),
                }),
                style: TextStyle(fontSize: 12.5, color: theme.warning),
              ),
            ),
        ],
      ),
    );
  }
}

/// A line's amount before document discounts and taxes: quantity × cost,
/// less its discount (an amount or a percentage, as the invoice says).
Decimal _lineAmount(LineItem line, bool amountDiscount) {
  final gross = line.quantity * line.cost;
  if (line.discount == Decimal.zero) return gross;
  if (amountDiscount) return gross - line.discount;
  return gross - (gross * line.discount / Decimal.fromInt(100)).toDecimal();
}

/// An email row's recipients: To, then the client's Cc. Each address in
/// full, so the user sees exactly where it goes.
List<Widget> _recipients(
  BuildContext context,
  AssistantInvoiceFacts invoice,
  Map<String, List<AssistantContact>> contacts,
) {
  final to = assistantRecipients(invoice, contacts);
  // Sent anyway (the server reads its own recipients): say so rather than
  // show nobody.
  if (to == null) {
    return [_Flag(text: context.tr('assistant_recipients_unknown'))];
  }
  final cc = assistantCc(invoice, contacts);
  return [
    for (final c in to) _Recipient(label: context.tr('to'), value: c.label),
    for (final c in cc) _Recipient(label: context.tr('cc'), value: c.label),
  ];
}

class _Recipient extends StatelessWidget {
  const _Recipient({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Container(
      color: theme.surfaceAlt,
      padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sized to the word, which some languages make long.
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: theme.ink,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: LtrText(
              value,
              style: TextStyle(fontSize: 12.5, color: theme.ink2),
            ),
          ),
        ],
      ),
    );
  }
}

/// An amount from the server, in the card's client currency.
String _money(
  AssistantWriteCardView view,
  AssistantWriteCard card,
  String raw,
) {
  final value = Decimal.tryParse(raw);
  if (value == null) return raw;
  final currencyId = card.data?.create?.clientCurrencyId;
  return view.formatter?.money(value, clientCurrencyId: currencyId) ?? raw;
}

/// A client's name on a card, or "Client" when it has none to show.
String _clientLabel(BuildContext context, String? label) =>
    label == null || label.isEmpty ? context.tr('client') : label;

/// A percentage in the company's number format (a comma decimal where the
/// company writes one).
String _percent(Formatter? formatter, Decimal value) =>
    formatter?.percent(value.toDouble()) ?? '$value%';
