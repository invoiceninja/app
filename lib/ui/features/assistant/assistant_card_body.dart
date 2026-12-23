import 'dart:math' as math;

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/line_item_api_model.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/billing/billing_doc_totals.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/domain/payment_types.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/billing_shared/billing_cross_clone.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_figures.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/notes_html.dart';
import 'package:decimal/decimal.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

/// A change the spec can't describe with rows, lines or fields: its subject
/// (null until read) and its body (null until read, which draws the
/// skeleton).
typedef AssistantCustomBody = ({
  String? Function(BuildContext context, AssistantWriteCard card) subject,
  Widget? Function(
    BuildContext context,
    AssistantWriteCard card,
    Formatter? formatter,
  )
  build,
});

/// The body of each [AssistantCardBody.custom] card, by its write tool.
const Map<String, AssistantCustomBody> kAssistantCustomBodies = {
  'clone_invoice': (subject: _cloneSubject, build: _cloneBody),
  'make_invoice_recurring': (subject: _recurringSubject, build: _recurringBody),
  'enter_payment': (subject: _paymentSubject, build: _paymentBody),
};

/// Whether [card] still waits for what it shows.
bool assistantCardLoading(AssistantWriteCard card, AssistantCardSpec spec) =>
    !card.dataFailed &&
    (card.data == null ||
        (spec.body == AssistantCardBody.rows && card.data!.plan == null));

/// A card's bold line: the record or the count; null until it is read.
String? assistantCardSubject(
  BuildContext context,
  AssistantWriteCard card,
  AssistantCardSpec spec,
) {
  final data = card.data;
  switch (spec.body) {
    case AssistantCardBody.rows:
      final ids = card.write.call.data['ids'];
      return assistantCountLabel(
        context,
        spec,
        data?.plan?.sendIds.length ?? (ids is List ? ids.length : 0),
      );
    case AssistantCardBody.lines:
      if (data == null && !card.dataFailed) return null;
      if (data?.project case final project?) {
        return project.name.isEmpty ? context.tr('project') : project.name;
      }
      return assistantClientLabel(
        context,
        data?.create?.clientName ??
            data?.clients['${card.write.call.data['client_id']}']?.label,
      );
    case AssistantCardBody.fields:
      final path = spec.subjectPath;
      final value = path == null
          ? ''
          : assistantFieldValue(_fieldsOf(card), path);
      return value.isEmpty ? context.tr(spec.record.labelKey) : value;
    case AssistantCardBody.custom:
      return kAssistantCustomBodies[card.write.name]?.subject(context, card);
  }
}

/// What the button that approves [card] says.
String assistantCardPrimary(
  BuildContext context,
  AssistantWriteCard card,
  AssistantCardSpec spec,
) {
  final count = card.data?.plan?.sendIds.length ?? 0;
  // Nothing left (0) reads as the plain action, never "Mark 0 …".
  return count <= 1 || spec.primaryManyKey == null
      ? context.tr(spec.primaryOneKey)
      : context.tr(spec.primaryManyKey!, {
          'count': '$count',
          'records': assistantCountLabel(context, spec, count),
        });
}

/// The total [card] showed; null where it shows none.
String? assistantCardTotal(AssistantWriteCard card, Formatter? formatter) {
  final total = Decimal.tryParse(card.expectedTotal ?? '');
  if (total == null || formatter == null) return null;
  final client = '${card.write.call.data['client_id'] ?? ''}';
  return formatter.money(
    total,
    clientCurrencyId:
        card.data?.create?.clientCurrencyId ??
        card.data?.clients[client]?.currencyId,
  );
}

/// What a [AssistantCardBody.fields] card reads: the record as it will be
/// saved, and until that is known what was asked for.
Map<String, Object?> _fieldsOf(AssistantWriteCard card) =>
    card.data?.record?.draft.shown ?? card.write.call.data;

/// "2 invoices".
String assistantCountLabel(
  BuildContext context,
  AssistantCardSpec spec,
  int count,
) => count == 1
    ? context.tr(spec.record.countOneKey)
    : context.tr(spec.record.countManyKey, {'count': '$count'});

/// A client's name on a card, or "Client" when it has none to show.
String assistantClientLabel(BuildContext context, String? label) =>
    label == null || label.isEmpty ? context.tr('client') : label;

/// The draft a create card describes — the same one Edit in form opens —
/// with what the server applies on save ([defaults]): the client's
/// inclusive-tax mode, the company's default taxes, the client's own public
/// notes over the request's, and no taxes at all for a tax-exempt client. One
/// the request doesn't date is dated [date].
BillingDocFields assistantDocSeed(
  AssistantDoc doc,
  Map<String, Object?> data, {
  AssistantCreateDefaults? defaults,
  Date? date,
}) {
  final invoice = _invoiceSeed(data, defaults: defaults, date: date);
  return switch (doc) {
    AssistantDoc.invoice => invoice,
    // The same lines, discount, taxes and notes, as the app's own clone to a
    // quote carries them, with the request's dates.
    AssistantDoc.quote => cloneToQuote(
      billingCloneFromInvoice(invoice),
    ).copyWith(date: invoice.date, dueDate: invoice.dueDate),
    // Likewise, and when it goes out.
    AssistantDoc.recurringInvoice => _scheduled(
      cloneToRecurringInvoice(
        billingCloneFromInvoice(invoice),
      ).copyWith(date: invoice.date),
      AssistantSchedule.of(data),
    ),
    // No lines: never a card of them.
    AssistantDoc.payment ||
    AssistantDoc.client ||
    AssistantDoc.product ||
    AssistantDoc.vendor ||
    AssistantDoc.expense ||
    AssistantDoc.task ||
    AssistantDoc.project => invoice,
  };
}

RecurringInvoice _scheduled(
  RecurringInvoice draft,
  AssistantSchedule schedule,
) => draft.copyWith(
  frequencyId: schedule.frequencyId,
  nextSendDate: schedule.first,
  remainingCycles: schedule.data['remaining_cycles']! as int,
  dueDateDays: schedule.data['due_date_days']! as String,
);

Invoice _invoiceSeed(
  Map<String, Object?> data, {
  AssistantCreateDefaults? defaults,
  Date? date,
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
    date: Date.tryParse(data['date'] as String?) ?? date ?? base.date,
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

/// Whether saving an invoice of [lines] takes products out of stock
/// (`AdjustProductInventory`).
bool _takesStock(
  AssistantCreateDefaults? defaults,
  Iterable<(String product, LineItemType type)> lines,
) =>
    (defaults?.tracksStock ?? false) &&
    lines.any((l) => l.$1.isNotEmpty && l.$2 == LineItemType.standard);

/// A create card's figures, in the client's currency.
({BillingTotalsResult totals, String? currencyId}) assistantCreateFigures(
  AssistantWriteCard card,
  BillingDocFields draft,
  Formatter? formatter,
) {
  final currencyId =
      card.data?.create?.clientCurrencyId ??
      card.data?.clients[draft.clientId]?.currencyId;
  final precision = formatter?.precisionFor(clientCurrencyId: currencyId) ?? 2;
  return (
    totals: computeTotals(
      draft.totalsInput,
      precision,
      rappenRounding: card.data?.create?.rappenRounding ?? false,
    ),
    currencyId: currencyId,
  );
}

/// What a card lists: placeholders until it is read, why it couldn't be, or
/// the records, lines or fields its spec names.
class AssistantCardBodyView extends StatelessWidget {
  const AssistantCardBodyView({
    super.key,
    required this.card,
    required this.spec,
    required this.seed,
    required this.formatter,
    this.onPreview,
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;

  /// The draft a [AssistantCardBody.lines] card describes.
  final BillingDocFields? seed;
  final Formatter? formatter;

  /// Shows the emails it would send.
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) {
    if (assistantCardLoading(card, spec)) return _skeleton();
    final body = switch (spec.body) {
      AssistantCardBody.rows =>
        card.data?.plan == null
            ? null
            : _RowsBody(
                card: card,
                spec: spec,
                formatter: formatter,
                onPreview: onPreview,
              ),
      // From the request, so shown (and editable in the form) even when its
      // client couldn't be read.
      AssistantCardBody.lines when seed == null => const SizedBox.shrink(),
      AssistantCardBody.lines => _LinesBody(
        card: card,
        draft: seed!,
        formatter: formatter,
      ),
      AssistantCardBody.fields => _FieldsBody(
        card: card,
        spec: spec,
        formatter: formatter,
      ),
      AssistantCardBody.custom =>
        kAssistantCustomBodies[card.write.name]?.build(
          context,
          card,
          formatter,
        ),
    };
    if (!card.dataFailed) return body ?? _skeleton();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?body,
        AssistantCardFlag(
          text: context.tr(
            spec.body == AssistantCardBody.lines
                ? 'assistant_card_unread_client'
                : spec.record.unreadKey,
          ),
        ),
      ],
    );
  }

  Widget _skeleton() {
    final data = card.write.call.data;
    final rows = switch (spec.body) {
      AssistantCardBody.rows => data['ids'],
      AssistantCardBody.fields => [...data.keys],
      _ => data['line_items'],
    };
    return _Skeleton(
      rows: math.max(1, math.min(3, rows is List ? rows.length : 2)),
    );
  }
}

/// What a card calls one of its records.
String assistantRowTitle(
  BuildContext context,
  AssistantCardSpec spec,
  AssistantCardData data,
  AssistantDocFacts record,
) => [
  // An id is no name: a record that has neither is what it is.
  if (record.number.isEmpty && record.name.isEmpty)
    context.tr(spec.record.labelKey),
  record.number,
  record.name,
  data.clients[record.clientId]?.label,
].where((v) => v != null && v.isNotEmpty).join(' · ');

/// Whom a card emails one of its records to, and the email's [subject] once
/// that is read.
List<Widget> assistantRowRecipients(
  BuildContext context,
  AssistantCardSpec spec,
  AssistantBulkPlan plan,
  AssistantDocFacts record, {
  String? subject,
}) => [
  ..._recipients(
    context,
    spec,
    assistantRecipients(record, plan.contacts),
    assistantCc(record, plan.contacts),
  ),
  if (subject != null)
    _Recipient(label: context.tr('subject'), value: subject, isText: true),
];

/// Placeholder rows while a card's records are read.
class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.rows});
  final int rows;

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.tr('assistant_working'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows; i++)
          const _Ruled(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  FigureSkeletonBar(width: 132),
                  Spacer(),
                  FigureSkeletonBar(width: 56),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

/// A bulk change's records: number, client and amount, a skipped one greyed
/// with the reason.
class _RowsBody extends StatelessWidget {
  const _RowsBody({
    required this.card,
    required this.spec,
    required this.formatter,
    required this.onPreview,
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;
  final Formatter? formatter;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) {
    final data = card.data!;
    final plan = data.plan!;

    Decimal amountOf(AssistantDocFacts i) =>
        Decimal.tryParse(switch (spec.rowAmount) {
          // What is shown of a client is what it owes.
          _ when plan.doc == AssistantDoc.client => i.balance,
          AssistantRowAmount.total => i.amount,
          AssistantRowAmount.balance => i.balance,
          AssistantRowAmount.payable => i.isDraft ? i.amount : i.balance,
        }) ??
        Decimal.zero;
    String format(Decimal amount, String? clientCurrency) =>
        formatter?.money(amount, clientCurrencyId: clientCurrency) ??
        amount.toString();
    bool currencyKnownFor(AssistantDocFacts i) =>
        _currencyKnown(data, i.clientId);
    // A payment or an expense says its own currency.
    String money(AssistantDocFacts i) => switch (plan.doc) {
      AssistantDoc.vendor || AssistantDoc.project => '',
      // Until now: a timer's goes on.
      AssistantDoc.task when plan.kind == AssistantBulkKind.stop =>
        assistantHours(i.runningBy(plan.now ?? DateTime.now())),
      AssistantDoc.task => assistantHours(
        i.workedBy(plan.now ?? DateTime.now()),
      ),
      // In the company's own.
      AssistantDoc.product =>
        formatter?.money(amountOf(i), roundToPrecision: false) ??
            amountOf(i).toString(),
      AssistantDoc.client => assistantClientMoney(
        card,
        formatter,
        i.id,
        amountOf(i),
      ),
      _ when i.currencyId.isNotEmpty =>
        formatter?.money(amountOf(i), currencyId: i.currencyId) ??
            amountOf(i).toString(),
      _ => assistantClientMoney(card, formatter, i.clientId, amountOf(i)),
    };

    // Per currency, never added across currencies. One row needs no total,
    // and a client whose currency this device can't resolve has none: it
    // would be added into the company's.
    final sent = [
      for (final r in plan.rows)
        if (r.isSent) r.record,
    ];
    final totals = <String?, Decimal>{};
    if (spec.totalsRows && sent.length > 1 && sent.every(currencyKnownFor)) {
      for (final i in sent) {
        final currency = data.clients[i.clientId]?.currencyId;
        totals[currency] = (totals[currency] ?? Decimal.zero) + amountOf(i);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (spec.makesInvoices && sent.isNotEmpty)
          _Meta(
            [
              // The server dates it by UTC, whose day can be another.
              if (DateTime.now().day == DateTime.now().toUtc().day)
                context.tr('assistant_dated_today'),
              context.tr('assistant_due_from_terms'),
            ].join(' · '),
          ),
        for (final row in plan.rows) ...[
          _Line(
            title: assistantRowTitle(context, spec, data, row.record),
            detail: row.skipReasonKey != null
                ? context.tr('assistant_skipped', {
                    'reason': context.tr(row.skipReasonKey!),
                  })
                : _rowNote(context, row, plan.reminderLevel),
            detailIsWarning:
                row.isSent &&
                (row.warnings.isNotEmpty || _expiresUnsent(row.record)),
            amount: money(row.record),
            muted: !row.isSent,
          ),
          if (spec.tier == AssistantRiskTier.outward && row.isSent)
            ...assistantRowRecipients(context, spec, plan, row.record),
        ],
        // Never its hashed id: the record simply wasn't found.
        for (final _ in plan.missing)
          _Line(
            title: context.tr(spec.record.labelKey),
            detail: context.tr('assistant_skipped', {
              'reason': context.tr('assistant_skip_not_found'),
            }),
            amount: '',
            muted: true,
          ),
        if (onPreview != null &&
            plan.previewTemplate != null &&
            sent.isNotEmpty)
          // The emails it would send, under whom they go to.
          AssistantCardLink(
            icon: Icons.visibility_outlined,
            label: context.tr('preview'),
            onPressed: card.state == AssistantWriteState.waiting
                ? onPreview
                : null,
          ),
        for (final total in totals.entries)
          _Sum(
            label: context.tr('total'),
            value: format(total.value, total.key),
            strong: true,
            ruled: true,
          ),
        if (spec.makesInvoices) ...[
          for (final id in {for (final i in sent) i.clientId})
            if ((data.defaults[id]?.clientNotes ?? '').isNotEmpty)
              _Note(
                text: context.tr('assistant_client_notes', {
                  'client': assistantClientLabel(
                    context,
                    data.clients[id]?.label,
                  ),
                }),
              ),
          if (sent.any(
            (i) => data.defaults[i.clientId]?.archivesQuotes ?? false,
          ))
            _Note(text: context.tr('assistant_archives_quotes')),
          if (sent.any(
            (i) =>
                (data.defaults[i.clientId]?.tracksStock ?? false) &&
                i.hasProducts,
          ))
            _Note(text: context.tr('assistant_takes_stock')),
        ],
        if (plan.kind == AssistantBulkKind.markPaid &&
            sent.any(
              (i) => data.defaults[i.clientId]?.archivesInvoices ?? false,
            ))
          _Note(text: context.tr('assistant_archives_invoices')),
        if (plan.kind == AssistantBulkKind.stop && sent.isNotEmpty)
          _Note(text: context.tr('assistant_timer_runs_on')),
        if (plan.kind.sendsEmail &&
            plan.doc == AssistantDoc.payment &&
            sent.any((p) => p.paidInvoiceIds.isNotEmpty))
          _Note(text: context.tr('assistant_receipt_attachments')),
      ],
    );
  }

  /// What a row going ahead needs said: what the plan flagged (a reminder not
  /// due yet, the user's call, so not skipped) or noted, that the reminder
  /// schedule already sent it, and what the change also does to it.
  String? _rowNote(BuildContext context, AssistantPlanRow row, int? level) {
    final record = row.record;
    final notes = [
      for (final key in row.warnings) context.tr(key),
      for (final key in row.notes) context.tr(key),
      if (level != null && record.hadReminder(level))
        context.tr('assistant_reminder_resent'),
      if (record.isDraft && spec.draftNoteKey != null)
        context.tr(spec.draftNoteKey!),
      if (record.number.isEmpty && spec.unnumberedNoteKey != null)
        context.tr(spec.unnumberedNoteKey!),
      ?_validity(context, record),
    ];
    return notes.isEmpty ? null : notes.join(' · ');
  }

  /// The last day a draft quote can be accepted once this sends it: its own,
  /// or the one the server then gives it; null where it has none, or it isn't
  /// known.
  Date? _validUntil(AssistantDocFacts quote) {
    if (!spec.datesQuotes || !quote.isDraft) return null;
    if (quote.dueDate case final until?) return until;
    final days = card.data?.defaults[quote.clientId]?.validDays;
    return days == null ? null : quote.date?.addDays(days);
  }

  /// A draft whose date, set from its own old one as it is sent, is already
  /// past: the client gets a quote they can't accept.
  bool _expiresUnsent(AssistantDocFacts quote) {
    final until = _validUntil(quote);
    return until != null && until.compareTo(Date.today()) < 0;
  }

  /// Until when a draft quote is valid once sent.
  String? _validity(BuildContext context, AssistantDocFacts quote) {
    if (!spec.datesQuotes || !quote.isDraft) return null;
    final until = _validUntil(quote);
    final day = until == null ? '' : formatter?.date(until.toIso()) ?? '';
    if (day.isNotEmpty) {
      if (_expiresUnsent(quote)) {
        return context.tr('assistant_quote_expires_unsent', {'date': day});
      }
      return quote.dueDate != null
          ? '${context.tr('valid_until')} $day'
          : context.tr('assistant_valid_when_sent', {'date': day});
    }
    final defaults = card.data?.defaults[quote.clientId];
    return quote.dueDate == null &&
            defaults != null &&
            defaults.validDays == null
        ? context.tr('assistant_no_valid_until')
        : null;
  }
}

/// Whether this device can tell a client's currency: one it hasn't read, or
/// whose group it doesn't hold, it can't.
bool _currencyKnown(AssistantCardData? data, String clientId) {
  final client = data?.clients[clientId];
  return client != null && !client.currencyUnknown;
}

/// An amount in a client's currency, and a plain one where that isn't known:
/// never the company's symbol on what may be another currency.
String assistantClientMoney(
  AssistantWriteCard card,
  Formatter? formatter,
  String clientId,
  Decimal amount,
) => _currencyKnown(card.data, clientId)
    ? formatter?.money(
            amount,
            clientCurrencyId: card.data?.clients[clientId]?.currencyId,
          ) ??
          amount.toString()
    : formatter?.decimal(amount.toDouble(), minDecimals: 2, maxDecimals: 2) ??
          amount.toString();

/// A new document, as the server will save it: its lines, discount, taxes
/// and total.
class _LinesBody extends StatelessWidget {
  const _LinesBody({
    required this.card,
    required this.draft,
    required this.formatter,
  });

  final AssistantWriteCard card;
  final BillingDocFields draft;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final defaults = card.data?.create;
    final (:totals, :currencyId) = assistantCreateFigures(
      card,
      draft,
      formatter,
    );
    String money(Decimal v) =>
        formatter?.money(v, clientCurrencyId: currencyId) ?? v.toString();
    // What is sent, to all its decimals: the server keeps a price finer than
    // its currency, and rounds only what it comes to.
    String exact(Decimal v) =>
        formatter?.money(
          v,
          clientCurrencyId: currencyId,
          roundToPrecision: false,
        ) ??
        v.toString();
    final project = card.data?.project;
    final schedule = card.doc == AssistantDoc.recurringInvoice
        ? AssistantSchedule.of(card.write.call.data)
        : null;
    // Whom it is for and its number, then its dates; a recurring invoice's are
    // its schedule's.
    final meta = [
      if (project != null)
        assistantClientLabel(
          context,
          defaults?.clientName ?? card.data?.clients[draft.clientId]?.label,
        ),
      context.tr(
        defaults?.numberWhenSent ?? false
            ? 'assistant_number_on_send'
            : 'assistant_number_on_save',
      ),
    ].join(' · ');
    final due = _due(context, defaults);
    final dates = [
      if (formatter != null && draft.date != null)
        (context.tr('date'), _day(draft.date!)),
      if (due case (final label?, final day)) (label, day),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (schedule == null) ...[
          // Known only by its terms, it is said rather than dated.
          _Meta([meta, if (due case (null, final words)) words].join(' · ')),
          if (dates.isNotEmpty) _Dates(dates),
        ] else
          ..._scheduleRows(context, schedule, formatter, defaults),
        for (final line in draft.lineItems)
          _Line(
            // A project's are a record's own text, which can be HTML and
            // long.
            title: project != null && line.notes.isNotEmpty
                ? assistantCleanText(
                    plainTextFromHtml(line.notes),
                    multiline: true,
                    max: 200,
                  )
                : line.notes.isNotEmpty
                ? line.notes
                : line.productKey,
            detail: [
              if (line.notes.isNotEmpty && line.productKey.isNotEmpty)
                line.productKey,
              '${formatter?.decimal(line.quantity.toDouble()) ?? line.quantity} × '
                  '${exact(line.cost)}',
              if (line.discount != Decimal.zero)
                '${context.tr('discount')} '
                    '${draft.isAmountDiscount ? exact(line.discount) : _percent(formatter, line.discount)}',
            ].join(' · '),
            amount: money(_lineAmount(line, draft.isAmountDiscount)),
          ),
        if (draft.discount != Decimal.zero)
          _Sum(
            label: context.tr('discount'),
            value: draft.isAmountDiscount
                ? '−${exact(draft.discount)}'
                : _percent(formatter, draft.discount),
            ruled: true,
          ),
        _Sum(
          label: context.tr('subtotal'),
          value: money(totals.subtotal),
          ruled: draft.discount == Decimal.zero,
        ),
        if (defaults?.autoTaxes ?? false)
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
        for (final work in project?.leftOut ?? const <AssistantUnbilledWork>[])
          _Line(
            title: work.label.isEmpty
                ? context.tr(work.doc.type)
                : '${context.tr(work.doc.type)} ${work.label}',
            detail: context.tr('assistant_skipped', {
              'reason': context.tr(work.reasonKey),
            }),
            amount: '',
            muted: true,
          ),
        if (draft.poNumber.isNotEmpty)
          AssistantQuoted(label: context.tr('po_number'), text: draft.poNumber),
        if (draft.publicNotes.isNotEmpty)
          AssistantQuoted(
            label: context.tr('public_notes'),
            text: draft.publicNotes,
          ),
        if (draft is Invoice &&
            _takesStock(
              defaults,
              draft.lineItems.map((l) => (l.productKey, l.typeId)),
            ))
          _Note(text: context.tr('assistant_takes_stock')),
        if ((defaults?.clientNotes ?? '').isNotEmpty)
          _Note(
            text: context.tr('assistant_client_notes', {
              'client': assistantClientLabel(
                context,
                defaults?.clientName ??
                    card.data?.clients[draft.clientId]?.label,
              ),
            }),
          ),
        if (schedule != null)
          ..._scheduleNotes(
            context,
            schedule,
            formatter,
            defaults: defaults,
            clientId: draft.clientId,
            card: card,
          ),
      ],
    );
  }

  String _day(Date d) => formatter?.date(d.toIso()) ?? '';

  /// When it falls due or, a quote, expires: the date it is saved with, under
  /// its label, else how it gets one. Null where a date can't be written yet.
  (String?, String)? _due(
    BuildContext context,
    AssistantCreateDefaults? defaults,
  ) {
    final isQuote = card.doc == AssistantDoc.quote;
    final due = draft.dueDate;
    if (due != null) {
      if (formatter == null) return null;
      return (context.tr(isQuote ? 'valid_until' : 'due_date'), _day(due));
    }
    if (!isQuote) return (null, context.tr('assistant_due_from_terms'));
    // The server dates a blank one when the quote is sent, from its own date.
    final date = draft.date;
    final days = defaults?.validDays;
    if (defaults == null) return null;
    if (days == null) return (null, context.tr('assistant_no_valid_until'));
    if (date == null || formatter == null) return null;
    return (
      null,
      context.tr('assistant_valid_when_sent', {
        'date': _unbroken(_day(date.addDays(days))),
      }),
    );
  }
}

/// The days a new document is dated and due.
class _Dates extends StatelessWidget {
  const _Dates(this.dates);

  final List<(String, String)> dates;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final cells = [
      for (final (label, day) in dates)
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(label, style: TextStyle(color: theme.ink2, fontSize: 12)),
              LtrText(
                _unbroken(day),
                style: TextStyle(
                  color: theme.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
    ];
    final large = MediaQuery.textScalerOf(context).scale(14) > 22;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.brightness == Brightness.light
              ? theme.bg
              : theme.assistantPage,
          borderRadius: BorderRadius.circular(InRadii.r3),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: large
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: InSpacing.sm,
                  children: cells,
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [for (final c in cells) Expanded(child: c)],
                ),
        ),
      ),
    );
  }
}

/// A new record's fields, as the request has them.
class _FieldsBody extends StatelessWidget {
  const _FieldsBody({
    required this.card,
    required this.spec,
    required this.formatter,
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final data = _fieldsOf(card);
    final rows = [
      for (final f in spec.fields) (field: f, value: _value(context, f, data)),
    ].where((r) => r.value.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in rows)
          _Field(
            label: context.tr(r.field.labelKey),
            value: r.value,
            isText:
                r.field.format == AssistantFieldFormat.text ||
                r.field.format == AssistantFieldFormat.timer ||
                r.field.format == AssistantFieldFormat.yes,
            money:
                r.field.format == AssistantFieldFormat.money ||
                r.field.format == AssistantFieldFormat.unitPrice,
          ),
        for (final note
            in card.data?.record?.draft.notes ??
                const <AssistantRecordRemark>[])
          _Note(text: context.tr(note.key, note.params)),
      ],
    );
  }

  String _value(
    BuildContext context,
    AssistantCardField field,
    Map<String, Object?> data,
  ) {
    switch ((field.format, data[field.path])) {
      case (
        AssistantFieldFormat.tax,
        {'name': final String name, 'rate': final num rate},
      ):
        return '$name ${formatter?.percent(rate) ?? '$rate%'}';
      case (
        AssistantFieldFormat.paymentType,
        {'id': final String id, 'name': final String name},
      ):
        return paymentTypeLabel(Localization.of(context), id, name);
      case (
        AssistantFieldFormat.worked,
        {'start': final int start, 'end': final int end},
      ):
        return _worked(start, end);
      case (AssistantFieldFormat.timer, true):
        return context.tr('assistant_timer_starts');
    }
    final value = assistantFieldValue(data, field.path);
    if (value.isEmpty) return '';
    final record = card.data?.record;
    return switch (field.format) {
      AssistantFieldFormat.money ||
      AssistantFieldFormat.unitPrice when record != null => _amount(
        value,
        record.draft.currencyId,
        exact: field.format == AssistantFieldFormat.unitPrice,
      ),
      AssistantFieldFormat.money || AssistantFieldFormat.unitPrice =>
        assistantCardMoney(card, formatter, value),
      AssistantFieldFormat.date => formatter?.date(value) ?? value,
      AssistantFieldFormat.number => switch (num.tryParse(value)) {
        null => value,
        final n => formatter?.decimal(n) ?? value,
      },
      AssistantFieldFormat.yes => value == 'true' ? context.tr('yes') : '',
      AssistantFieldFormat.terms =>
        value == '0'
            ? context.tr('due_on_receipt')
            : '${context.tr('net')} $value',
      AssistantFieldFormat.text ||
      AssistantFieldFormat.code ||
      AssistantFieldFormat.paymentType ||
      AssistantFieldFormat.worked ||
      AssistantFieldFormat.timer ||
      AssistantFieldFormat.tax => value,
    };
  }

  /// "2:30 · Dec 5, 2026 9:00 AM – 11:30 AM", on this device's clock, as the
  /// task itself shows it.
  String _worked(int start, int end) {
    DateTime at(int seconds) =>
        DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    String write(DateTime t, {required bool day}) =>
        formatter?.date(
          t.toUtc().toIso8601String(),
          showDate: day,
          showTime: true,
          showSeconds: false,
        ) ??
        '';
    final from = at(start);
    final to = at(end);
    final hours = assistantHours(to.difference(from));
    if (formatter == null) return hours;
    final sameDay =
        from.year == to.year && from.month == to.month && from.day == to.day;
    return '$hours · ${write(from, day: true)} – ${write(to, day: !sameDay)}';
  }

  /// [exact]: to all its decimals.
  String _amount(String value, String currencyId, {required bool exact}) {
    final amount = Decimal.tryParse(value);
    final shown = formatter?.money(
      amount,
      currencyId: currencyId.isEmpty ? null : currencyId,
      roundToPrecision: !exact,
    );
    return shown == null || shown.isEmpty ? value : shown;
  }
}

/// An amount from the request or the server, in the card's client currency.
String assistantCardMoney(
  AssistantWriteCard card,
  Formatter? formatter,
  String raw,
) {
  final value = Decimal.tryParse(raw);
  if (value == null) return raw;
  return formatter?.money(
        value,
        clientCurrencyId: card.data?.create?.clientCurrencyId,
      ) ??
      raw;
}

String _cloneNumber(BuildContext context, AssistantDocFacts source) =>
    source.number.isEmpty ? context.tr('assistant_draft') : source.number;

String? _cloneSubject(BuildContext context, AssistantWriteCard card) {
  final plan = card.data?.clone;
  if (plan == null) return card.dataFailed ? context.tr('invoice') : null;
  return plan.skipReasonKey == 'assistant_skip_not_found'
      ? context.tr('invoice')
      : context.tr('assistant_copy_of', {
          'invoice': _cloneNumber(context, plan.source),
        });
}

/// A duplicate: the invoice it copies, as read now, and what the copy gets.
/// The copy itself is that invoice's lines and totals, so the card names the
/// invoice rather than repeating it.
Widget? _cloneBody(
  BuildContext context,
  AssistantWriteCard card,
  Formatter? formatter,
) {
  final plan = card.data?.clone;
  if (plan == null) return null;
  final source = plan.source;
  final defaults = card.data?.create;
  final client = card.data?.clients[source.clientId];
  final clientName = assistantClientLabel(
    context,
    defaults?.clientName ?? client?.label,
  );
  final currencyId = defaults?.clientCurrencyId ?? client?.currencyId;
  final amount = Decimal.tryParse(source.amount) ?? Decimal.zero;
  final number = _cloneNumber(context, source);
  final missing = plan.skipReasonKey == 'assistant_skip_not_found';
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!plan.isSkipped)
        _Meta(
          [
            context.tr(
              (defaults?.numberWhenSent ?? false)
                  ? 'assistant_number_on_send'
                  : 'assistant_number_on_save',
            ),
            [
              switch (card.data?.date) {
                final date? when formatter != null => _unbroken(
                  '${context.tr('date')} ${formatter.date(date.toIso())}',
                ),
                _ => context.tr('assistant_dated_today'),
              },
              context.tr('assistant_due_from_terms'),
            ].join(' · '),
          ].join('\n'),
        ),
      _Line(
        title: missing ? context.tr('invoice') : '$number · $clientName',
        detail: plan.skipReasonKey != null
            ? context.tr('assistant_skipped', {
                'reason': context.tr(plan.skipReasonKey!),
              })
            : plan.lineCount == 1
            ? context.tr('assistant_line_count_one')
            : context.tr('assistant_line_count', {
                'count': '${plan.lineCount}',
              }),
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
            text: context.tr('assistant_client_notes', {'client': clientName}),
          ),
        if (defaults?.autoTaxes ?? false)
          _Note(text: context.tr('assistant_taxes_on_save')),
        if (_takesStock(defaults, [
          for (final line in plan.data['line_items'] as List)
            if (line is Map)
              (
                '${line['product_key'] ?? ''}',
                LineItemType.fromWire('${line['type_id'] ?? ''}'),
              ),
        ]))
          _Note(text: context.tr('assistant_takes_stock')),
      ],
    ],
  );
}

String? _recurringSubject(BuildContext context, AssistantWriteCard card) {
  final plan = card.data?.recurring;
  final source = plan?.source;
  if (source == null) return card.dataFailed ? context.tr('invoice') : null;
  return plan!.skipReasonKey == 'assistant_skip_not_found'
      ? context.tr('invoice')
      : context.tr('assistant_recurring_from', {
          'invoice': _cloneNumber(context, source),
        });
}

/// What each invoice of one made recurring comes to: the invoice's own total,
/// or where a fee on it is left out, that of the rest. Null until it is read.
Decimal? assistantRecurringTotal(
  AssistantWriteCard card,
  Formatter? formatter,
) {
  final plan = card.data?.recurring;
  final source = plan?.source;
  if (source == null || plan!.isSkipped) return null;
  if (plan.withoutFees case final kept?) {
    return assistantCreateFigures(
      card,
      Invoice.fromApi(InvoiceApi.fromJson(Map<String, dynamic>.from(kept))),
      formatter,
    ).totals.total;
  }
  return Decimal.tryParse(source.amount) ?? Decimal.zero;
}

/// An invoice made recurring: the invoice, as read now, and when it is made
/// again. Like a copy's card it names the invoice rather than repeating it.
Widget? _recurringBody(
  BuildContext context,
  AssistantWriteCard card,
  Formatter? formatter,
) {
  final plan = card.data?.recurring;
  final source = plan?.source;
  if (source == null) return null;
  final defaults = card.data?.create;
  final client = card.data?.clients[source.clientId];
  final clientName = assistantClientLabel(
    context,
    defaults?.clientName ?? client?.label,
  );
  final missing = plan!.skipReasonKey == 'assistant_skip_not_found';
  final amount =
      assistantRecurringTotal(card, formatter) ??
      Decimal.tryParse(source.amount) ??
      Decimal.zero;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Line(
        title: missing
            ? context.tr('invoice')
            : '${_cloneNumber(context, source)} · $clientName',
        detail: plan.skipReasonKey != null
            ? context.tr('assistant_skipped', {
                'reason': context.tr(plan.skipReasonKey!),
              })
            : plan.lineCount == 1
            ? context.tr('assistant_line_count_one')
            : context.tr('assistant_line_count', {
                'count': '${plan.lineCount}',
              }),
        amount: missing
            ? ''
            : assistantClientMoney(card, formatter, source.clientId, amount),
        muted: plan.isSkipped,
      ),
      if (!plan.isSkipped) ...[
        ..._scheduleRows(context, plan.schedule, formatter, defaults),
        if ((defaults?.clientNotes ?? '').isNotEmpty)
          _Note(
            text: context.tr('assistant_client_notes', {'client': clientName}),
          ),
        if (defaults?.autoTaxes ?? false)
          _Note(text: context.tr('assistant_taxes_on_save')),
        ..._scheduleNotes(
          context,
          plan.schedule,
          formatter,
          defaults: defaults,
          clientId: source.clientId,
          card: card,
        ),
        if (plan.namesAPeriod(_monthNames(context)))
          _Note(text: context.tr('assistant_recurring_wording')),
      ],
    ],
  );
}

/// The months, as the user and an English speaker write them.
Set<String> _monthNames(BuildContext context) => {
  ..._monthsIn('en_US', short: true),
  ..._monthsIn(Localizations.localeOf(context).toString()),
};

List<String> _monthsIn(String locale, {bool short = false}) {
  try {
    final words = DateFormat(null, locale).dateSymbols;
    return [
      ...words.MONTHS,
      ...words.STANDALONEMONTHS,
      if (short) ...words.SHORTMONTHS,
    ];
  } catch (_) {
    // A language whose dates aren't loaded.
    return const [];
  }
}

/// When a recurring invoice makes its invoices, and what each is.
List<Widget> _scheduleRows(
  BuildContext context,
  AssistantSchedule schedule,
  Formatter? formatter,
  AssistantCreateDefaults? defaults,
) {
  String day(Date d) => formatter?.date(d.toIso()) ?? '';
  // When the next is made isn't known where it waits for this one to be paid.
  final then = defaults?.waitsUntilPaid ?? false
      ? const <Date>[]
      : schedule.then(2);
  final every = context.tr(
    'assistant_every_${assistantFrequency(schedule.frequencyId)}',
  );
  return [
    _Field(
      label: context.tr('frequency'),
      value: switch (schedule.count) {
        null => context.tr('assistant_recurring_endless', {'every': every}),
        1 => context.tr('assistant_invoice_count_one'),
        final n =>
          '$every · ${context.tr('assistant_invoice_count', {'count': '$n'})}',
      },
    ),
    if (schedule.first case final first?)
      _Field(
        label: context.tr('assistant_recurring_first'),
        value: day(first),
        isText: false,
      ),
    if (then.isNotEmpty)
      _Field(
        label: context.tr('assistant_recurring_then'),
        value: then.map(day).map(_unbroken).join(' · '),
        isText: false,
      ),
    // By the client's terms, as any invoice is, unless the user said.
    if (schedule.dueDay case final day?)
      _Field(
        label: context.tr('due_date'),
        value: day == 31
            ? context.tr('last_day_of_the_month')
            : context.tr('assistant_recurring_due_day', {'day': '$day'}),
      ),
  ];
}

/// What happens once it is started, and what if that is late.
List<Widget> _scheduleNotes(
  BuildContext context,
  AssistantSchedule schedule,
  Formatter? formatter, {
  required AssistantCreateDefaults? defaults,
  required String clientId,
  required AssistantWriteCard card,
}) {
  final first = schedule.first;
  final sentences = [
    if (defaults != null)
      context.tr(
        !defaults.emailsRecurring
            ? 'assistant_recurring_drafts'
            : defaults.emailSkipped
            ? 'assistant_recurring_sent'
            : card.data?.recurring?.emailsSomeone ?? true
            ? 'assistant_recurring_emails'
            : 'assistant_recurring_no_email',
        {
          'client': assistantClientLabel(
            context,
            defaults.clientName ?? card.data?.clients[clientId]?.label,
          ),
        },
      ),
    // One alone waits for none, and can't miss any.
    if (schedule.count != 1)
      if (defaults?.waitsUntilPaid ?? false)
        context.tr('assistant_recurring_waits')
      else if (first != null && formatter != null)
        context.tr('assistant_recurring_late', {
          'date': _unbroken(formatter.date(first.toIso())),
        }),
  ];
  return [if (sentences.isNotEmpty) _Note(text: sentences.join(' '))];
}

String _paymentSubject(BuildContext context, AssistantWriteCard card) =>
    assistantClientLabel(
      context,
      card.data?.clients['${card.write.call.data['client_id']}']?.label,
    );

/// A payment: how much, when and how, each invoice with how much of it is paid
/// and what is left, what pays none of them, and who is emailed.
Widget? _paymentBody(
  BuildContext context,
  AssistantWriteCard card,
  Formatter? formatter,
) {
  final plan = card.data?.payment;
  if (plan == null) return null;
  String money(Decimal amount) =>
      assistantClientMoney(card, formatter, plan.clientId, amount);
  String detail(AssistantPaymentLine line) {
    if (line.problemKey case final key?) {
      return context.tr(key, {'amount': money(line.balance)});
    }
    return line.left > Decimal.zero
        ? context.tr('assistant_payment_part', {'amount': money(line.left)})
        : context.tr('assistant_payment_full');
  }

  final type = plan.typeId.isEmpty
      ? ''
      : paymentTypeLabel(Localization.of(context), plan.typeId, plan.typeName);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Field(
        label: context.tr('amount'),
        value: money(plan.amount),
        money: true,
      ),
      _Field(
        label: context.tr('date'),
        value: formatter?.date(plan.date.toIso()) ?? '',
        isText: false,
      ),
      if (type.isNotEmpty) _Field(label: context.tr('type'), value: type),
      if (plan.reference.isNotEmpty)
        _Field(
          label: context.tr('transaction_reference'),
          value: plan.reference,
        ),
      for (final line in plan.lines)
        _Line(
          title: switch (line.invoice?.number ?? '') {
            '' => context.tr('invoice'),
            final number => '${context.tr('invoice')} $number',
          },
          detail: detail(line),
          detailIsWarning: line.problemKey != null,
          amount: money(line.amount),
          muted: line.problemKey != null,
        ),
      if (plan.unapplied > Decimal.zero) ...[
        _Sum(
          label: context.tr('unapplied'),
          value: money(plan.unapplied),
          ruled: true,
        ),
        _Note(text: context.tr('assistant_payment_unapplied_note')),
      ],
      if (!plan.isBlocked && plan.archives)
        _Note(text: context.tr('assistant_archives_invoices')),
      if (!plan.isBlocked)
        if (plan.emailsReceipt)
          // Whom all of it goes to, not the invoice above.
          _TopRule(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _recipients(
                context,
                kAssistantCardSpecs[card.write.name]!,
                plan.recipients,
                plan.cc,
                attaches: plan.lines.isNotEmpty,
              ),
            ),
          )
        else
          _Note(text: context.tr('assistant_payment_no_receipt')),
    ],
  );
}

/// An email row's recipients: To, then the client's Cc. Each address in
/// full, so the user sees exactly where it goes; [to] is null where they
/// couldn't be read.
List<Widget> _recipients(
  BuildContext context,
  AssistantCardSpec spec,
  List<AssistantContact>? to,
  List<AssistantContact> cc, {
  bool attaches = false,
}) {
  // Sent anyway (the server reads its own recipients): say so rather than
  // show nobody.
  if (to == null) {
    return [
      AssistantCardFlag(text: context.tr(spec.record.recipientsUnknownKey)),
      if (attaches) _Note(text: context.tr('assistant_receipt_attachments')),
    ];
  }
  return [
    for (final c in to) _Recipient(label: context.tr('to'), value: c.label),
    for (final c in cc) _Recipient(label: context.tr('cc'), value: c.label),
    for (final c in to)
      if (c.isLocked)
        AssistantCardFlag(
          text: context.tr('assistant_recipient_unsubscribed', {
            'contact': c.name.isEmpty ? c.email : c.name,
          }),
        ),
    if (attaches) _Note(text: context.tr('assistant_receipt_attachments')),
  ];
}

/// A line's amount before document discounts and taxes: quantity × cost,
/// less its discount (an amount or a percentage, as the invoice says).
Decimal _lineAmount(LineItem line, bool amountDiscount) {
  final gross = line.quantity * line.cost;
  if (line.discount == Decimal.zero) return gross;
  if (amountDiscount) return gross - line.discount;
  return gross - (gross * line.discount / Decimal.fromInt(100)).toDecimal();
}

/// A percentage in the company's number format (a comma decimal where the
/// company writes one).
String _percent(Formatter? formatter, Decimal value) =>
    formatter?.percent(value.toDouble()) ?? '$value%';

/// Every amount on a card.
TextStyle _amountStyle({
  required Color color,
  double fontSize = 15,
  FontWeight fontWeight = FontWeight.w600,
}) => assistantAmountStyle(
  fontSize: fontSize,
  fontWeight: fontWeight,
  color: color,
);

/// [text] on one line: a date is never broken inside.
String _unbroken(String text) => text.replaceAll(' ', '\u00A0');

/// The hairline above a part of the body.
class _TopRule extends StatelessWidget {
  const _TopRule({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.inTheme.border)),
    ),
    child: child,
  );
}

/// A row of the body, with the hairline above it.
class _Ruled extends StatelessWidget {
  const _Ruled({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => _TopRule(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: child,
    ),
  );
}

/// A label and its value.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.value,
    this.isText = true,
    this.money = false,
  });

  final String label;
  final String value;

  /// A name or a note in Arabic or Hebrew keeps its own direction; an amount,
  /// date, email or code doesn't turn.
  final bool isText;

  /// The amount a card is about.
  final bool money;

  @override
  Widget build(BuildContext context) => _Ruled(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: TextStyle(fontSize: 14, color: context.inTheme.ink2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: LtrText(
            value,
            keepRtlScript: isText && !money,
            style: money
                ? _amountStyle(color: context.inTheme.ink)
                : const TextStyle(fontSize: 14),
          ),
        ),
      ],
    ),
  );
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
    // Greyed, but never why.
    Widget faded(Widget child) =>
        Opacity(opacity: muted ? 0.6 : 1, child: child);
    return _Ruled(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                faded(
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                ),
                if (detail != null)
                  Text(
                    detail!,
                    style: TextStyle(
                      fontSize: 14,
                      color: detailIsWarning ? theme.warning : theme.ink2,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          faded(LtrText(amount, style: _amountStyle(color: theme.ink))),
        ],
      ),
    );
  }
}

class _Sum extends StatelessWidget {
  const _Sum({
    required this.label,
    required this.value,
    this.strong = false,
    this.ruled = false,
  });
  final String label;
  final String value;

  /// What the rest comes to.
  final bool strong;

  /// The first under the rows it is of: the hairline that ends them.
  final bool ruled;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final row = Padding(
      padding: EdgeInsets.fromLTRB(16, ruled ? 11 : 3, 16, strong ? 12 : 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: strong ? 15 : 14,
                fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
                color: strong ? theme.ink : theme.ink2,
              ),
            ),
          ),
          LtrText(
            value,
            style: _amountStyle(
              fontSize: strong ? 20 : 14,
              fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
              color: strong ? theme.ink : theme.ink2,
            ),
          ),
        ],
      ),
    );
    return ruled ? _TopRule(child: row) : row;
  }
}

/// How a new document is numbered and dated.
class _Meta extends StatelessWidget {
  const _Meta(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
    child: Text(
      text,
      style: TextStyle(fontSize: 14, height: 1.4, color: context.inTheme.ink2),
    ),
  );
}

/// A neutral fact: never amber.
class _Note extends StatelessWidget {
  const _Note({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return ColoredBox(
      color: theme.surfaceAlt,
      child: _Ruled(
        child: Text(text, style: TextStyle(fontSize: 13, color: theme.ink2)),
      ),
    );
  }
}

/// Something that surprises, or reaches outside: amber, with links to the
/// records it is about.
class AssistantCardFlag extends StatelessWidget {
  const AssistantCardFlag({
    super.key,
    required this.text,
    this.links = const [],
  });
  final String text;
  final List<({String label, VoidCallback onTap})> links;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Container(
      color: theme.warningSoft,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(fontSize: 13, color: theme.ink)),
                for (final link in links)
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: theme.ink,
                      padding: EdgeInsets.zero,
                      minimumSize: Size(
                        0,
                        Env.isTouchPrimary ? InSizes.touchTarget : 28,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: link.onTap,
                    child: LtrText(
                      link.label,
                      keepRtlScript: true,
                      style: const TextStyle(
                        fontSize: 12.5,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A quiet row of a card that opens something: the emails it would send, or
/// what it would save in its own form.
class AssistantCardLink extends StatelessWidget {
  const AssistantCardLink({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => _TopRule(
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: context.inTheme.accentInk,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          minimumSize: Size(0, Env.isTouchPrimary ? InSizes.touchTarget : 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label, style: const TextStyle(fontSize: 13)),
      ),
    ),
  );
}

class _Recipient extends StatelessWidget {
  const _Recipient({
    required this.label,
    required this.value,
    this.isText = false,
  });
  final String label;
  final String value;

  /// Words, which keep their own direction; an address doesn't turn.
  final bool isText;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Container(
      color: theme.surfaceAlt,
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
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
              keepRtlScript: isText,
              style: TextStyle(fontSize: 13, color: theme.ink2),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a document says in someone's own words: named, and set off from what
/// the app says of it.
class AssistantQuoted extends StatelessWidget {
  const AssistantQuoted({super.key, required this.label, required this.text});
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return _Ruled(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: theme.ink2)),
          const SizedBox(height: 4),
          Container(
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: theme.borderStrong, width: 2),
              ),
            ),
            padding: const EdgeInsetsDirectional.only(start: 10),
            child: Text(text, style: TextStyle(fontSize: 13, color: theme.ink)),
          ),
        ],
      ),
    );
  }
}
