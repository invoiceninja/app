import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/api/line_item_api_model.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/billing/billing_doc_totals.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/billing_shared/billing_cross_clone.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_figures.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/utils/formatting.dart';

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
      return assistantClientLabel(
        context,
        data?.create?.clientName ??
            data?.clients['${card.write.call.data['client_id']}']?.label,
      );
    case AssistantCardBody.fields:
      final path = spec.subjectPath;
      final value = path == null
          ? ''
          : assistantFieldValue(card.write.call.data, path);
      return value.isEmpty ? context.tr(spec.record.labelKey) : value;
    case AssistantCardBody.custom:
      return kAssistantCustomBodies[card.write.name]?.subject(context, card);
  }
}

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
/// notes over the request's, and no taxes at all for a tax-exempt client.
BillingDocFields assistantDocSeed(
  AssistantDoc doc,
  Map<String, Object?> data, {
  AssistantCreateDefaults? defaults,
}) {
  final invoice = _invoiceSeed(data, defaults: defaults);
  return switch (doc) {
    AssistantDoc.invoice => invoice,
    // The same lines, discount, taxes and notes, as the app's own clone to a
    // quote carries them, with the request's dates.
    AssistantDoc.quote => cloneToQuote(
      billingCloneFromInvoice(invoice),
    ).copyWith(date: invoice.date, dueDate: invoice.dueDate),
  };
}

Invoice _invoiceSeed(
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
    totals: computeTotals(draft.totalsInput, precision),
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
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;

  /// The draft a [AssistantCardBody.lines] card describes.
  final BillingDocFields? seed;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    if (assistantCardLoading(card, spec)) return _skeleton();
    final body = switch (spec.body) {
      AssistantCardBody.rows =>
        card.data?.plan == null
            ? null
            : _RowsBody(card: card, spec: spec, formatter: formatter),
      // From the request, so shown (and editable in the form) even when its
      // client couldn't be read.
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
            spec.body == AssistantCardBody.rows ||
                    spec.body == AssistantCardBody.custom
                ? 'assistant_card_unread'
                : 'assistant_card_unread_client',
          ),
        ),
      ],
    );
  }

  Widget _skeleton() {
    final listed = card
        .write
        .call
        .data[spec.body == AssistantCardBody.rows ? 'ids' : 'line_items'];
    return _Skeleton(
      rows: math.max(1, math.min(3, listed is List ? listed.length : 2)),
    );
  }
}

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
  });

  final AssistantWriteCard card;
  final AssistantCardSpec spec;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final data = card.data!;
    final plan = data.plan!;

    Decimal amountOf(AssistantInvoiceFacts i) =>
        Decimal.tryParse(switch (spec.rowAmount) {
          AssistantRowAmount.total => i.amount,
          AssistantRowAmount.balance => i.balance,
          AssistantRowAmount.payable => i.isDraft ? i.amount : i.balance,
        }) ??
        Decimal.zero;
    String format(Decimal amount, String? clientCurrency) =>
        formatter?.money(amount, clientCurrencyId: clientCurrency) ??
        amount.toString();
    // A client whose currency this device can't tell (not read, or its
    // group's unresolved) shows a plain amount: never the company's symbol
    // on what may be another currency.
    bool currencyKnownFor(AssistantInvoiceFacts i) {
      final client = data.clients[i.clientId];
      return client != null && !client.currencyUnknown;
    }

    String money(AssistantInvoiceFacts i) => currencyKnownFor(i)
        ? format(amountOf(i), data.clients[i.clientId]?.currencyId)
        : formatter?.decimal(
                amountOf(i).toDouble(),
                minDecimals: 2,
                maxDecimals: 2,
              ) ??
              amountOf(i).toString();

    // Per currency, never added across currencies. One row needs no total,
    // and a client whose currency this device can't resolve has none: it
    // would be added into the company's.
    final sent = [
      for (final r in plan.rows)
        if (r.isSent) r.invoice,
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
        for (final row in plan.rows) ...[
          _Line(
            title: [
              row.invoice.number,
              data.clients[row.invoice.clientId]?.label,
            ].where((v) => v != null && v.isNotEmpty).join(' · '),
            detail: row.skipReasonKey != null
                ? context.tr('assistant_skipped', {
                    'reason': context.tr(row.skipReasonKey!),
                  })
                : _rowNote(context, row, plan.reminderLevel),
            detailIsWarning: row.skipReasonKey != null || row.notDue,
            amount: money(row.invoice),
            muted: !row.isSent,
          ),
          if (spec.tier == AssistantRiskTier.outward && row.isSent)
            ..._recipients(context, row.invoice, plan.contacts),
        ],
        // Never its hashed id: the record simply wasn't found.
        for (final _ in plan.missing)
          _Line(
            title: context.tr(spec.record.labelKey),
            detail: context.tr('assistant_skipped', {
              'reason': context.tr('assistant_skip_not_found'),
            }),
            detailIsWarning: true,
            amount: '',
            muted: true,
          ),
        for (final total in totals.entries)
          _Sum(
            label: context.tr('total'),
            value: format(total.value, total.key),
            strong: true,
          ),
      ],
    );
  }

  /// What a row going ahead needs said: that a reminder isn't due yet (the
  /// user's call, so flagged, not skipped) or already went out (sent by the
  /// reminder schedule), and what the change also does to it.
  String? _rowNote(BuildContext context, AssistantPlanRow row, int? level) {
    final invoice = row.invoice;
    final notes = [
      if (row.notDue) context.tr('assistant_not_due_yet'),
      if (level != null && invoice.hadReminder(level))
        context.tr('assistant_reminder_resent'),
      if (invoice.isDraft && spec.draftNoteKey != null)
        context.tr(spec.draftNoteKey!),
      if (invoice.number.isEmpty && spec.unnumberedNoteKey != null)
        context.tr(spec.unnumberedNoteKey!),
    ];
    return notes.isEmpty ? null : notes.join(' · ');
  }
}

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
    final meta = [
      context.tr(
        (defaults?.numberWhenSent ?? false)
            ? 'assistant_number_on_send'
            : 'assistant_number_on_save',
      ),
      if (formatter != null && draft.date != null)
        '${context.tr('date')} ${_day(draft.date!)}',
      ?_due(context, defaults),
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Meta(meta),
        for (final line in draft.lineItems)
          _Line(
            title: line.notes.isNotEmpty ? line.notes : line.productKey,
            detail: [
              if (line.notes.isNotEmpty && line.productKey.isNotEmpty)
                line.productKey,
              '${formatter?.decimal(line.quantity.toDouble()) ?? line.quantity} × '
                  '${money(line.cost)}',
              if (line.discount != Decimal.zero)
                '${context.tr('discount')} '
                    '${draft.isAmountDiscount ? money(line.discount) : _percent(formatter, line.discount)}',
            ].join(' · '),
            amount: money(_lineAmount(line, draft.isAmountDiscount)),
          ),
        if (draft.discount != Decimal.zero)
          _Sum(
            label: context.tr('discount'),
            value: draft.isAmountDiscount
                ? '−${money(draft.discount)}'
                : _percent(formatter, draft.discount),
          ),
        _Sum(label: context.tr('subtotal'), value: money(totals.subtotal)),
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
        if (draft.poNumber.isNotEmpty)
          _Note(text: '${context.tr('po_number')}: ${draft.poNumber}'),
        if (draft.publicNotes.isNotEmpty) _Note(text: draft.publicNotes),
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
      ],
    );
  }

  String _day(Date d) => formatter?.date(d.toIso()) ?? '';

  /// When it falls due or, a quote, expires: the date it is saved with, else
  /// the one it gets when sent. Null where a date can't be written yet.
  String? _due(BuildContext context, AssistantCreateDefaults? defaults) {
    final isQuote = card.doc == AssistantDoc.quote;
    final due = draft.dueDate;
    if (due != null) {
      if (formatter == null) return null;
      return '${context.tr(isQuote ? 'valid_until' : 'due_date')} ${_day(due)}';
    }
    if (!isQuote) return context.tr('assistant_due_from_terms');
    // The server dates a blank one when the quote is sent, from its own date.
    final date = draft.date;
    final days = defaults?.validDays;
    if (defaults == null) return null;
    if (days == null) return context.tr('assistant_no_valid_until');
    if (date == null || formatter == null) return null;
    return context.tr('assistant_valid_when_sent', {
      'date': _day(date.addDays(days)),
    });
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
    final data = card.write.call.data;
    final rows = [
      for (final f in spec.fields)
        (field: f, value: assistantFieldValue(data, f.path)),
    ].where((r) => r.value.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in rows)
          _Ruled(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Text(
                    context.tr(r.field.labelKey),
                    style: TextStyle(fontSize: 13, color: context.inTheme.ink3),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  // A name or a note in Arabic or Hebrew keeps its own
                  // direction; an amount, date, email or code doesn't turn.
                  child: LtrText(
                    _show(r.field, r.value),
                    keepRtlScript: r.field.format == AssistantFieldFormat.text,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  String _show(AssistantCardField field, String value) =>
      switch (field.format) {
        AssistantFieldFormat.text => value,
        AssistantFieldFormat.date => formatter?.date(value) ?? value,
        AssistantFieldFormat.money => assistantCardMoney(
          card,
          formatter,
          value,
        ),
      };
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

String _cloneNumber(BuildContext context, AssistantInvoiceFacts source) =>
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
            context.tr('assistant_dated_today'),
            context.tr('assistant_due_from_terms'),
          ].join(' · '),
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
            text: context.tr('assistant_client_notes', {'client': clientName}),
          ),
        if (defaults?.autoTaxes ?? false)
          _Note(text: context.tr('assistant_taxes_on_save')),
      ],
    ],
  );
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
    return [
      AssistantCardFlag(text: context.tr('assistant_recipients_unknown')),
    ];
  }
  final cc = assistantCc(invoice, contacts);
  return [
    for (final c in to) _Recipient(label: context.tr('to'), value: c.label),
    for (final c in cc) _Recipient(label: context.tr('cc'), value: c.label),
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

/// Every amount on a card, in the app's money face (`moneyTextStyle`), so a
/// column lines up and reads as amounts do everywhere else.
TextStyle _amountStyle({
  double fontSize = 13,
  FontWeight? fontWeight,
  Color? color,
}) => moneyTextStyle(fontSize: fontSize, fontWeight: fontWeight, color: color);

/// A row of the body, with the hairline above it.
class _Ruled extends StatelessWidget {
  const _Ruled({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.inTheme.border)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: child,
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
    return Opacity(
      opacity: muted ? 0.6 : 1,
      child: _Ruled(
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
            LtrText(amount, style: _amountStyle(color: theme.ink)),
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
          LtrText(
            value,
            style: _amountStyle(
              fontSize: strong ? 14 : 13,
              fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
              color: strong ? theme.ink : theme.ink2,
            ),
          ),
        ],
      ),
    );
  }
}

/// How a new document is numbered and dated.
class _Meta extends StatelessWidget {
  const _Meta(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 10),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, color: context.inTheme.ink3),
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
    return Container(
      color: theme.surfaceAlt,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Text(text, style: TextStyle(fontSize: 12.5, color: theme.ink2)),
    );
  }
}

/// Something that surprises, or reaches outside: amber.
class AssistantCardFlag extends StatelessWidget {
  const AssistantCardFlag({super.key, required this.text});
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
