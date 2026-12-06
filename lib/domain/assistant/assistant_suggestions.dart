import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_invoice_row.dart';
import 'package:admin/domain/assistant/assistant_markup.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// What the user may have the assistant do in this conversation: a suggestion
/// is never one the app would then refuse.
class AssistantAbilities {
  const AssistantAbilities({
    this.changes = false,
    this.createInvoices = false,
    this.editInvoices = false,
    this.createPayments = false,
    this.sendEmails = false,
    this.filesEInvoices = false,
  });

  /// The conversation proposes changes at all; every other flag needs it.
  final bool changes;
  final bool createInvoices;
  final bool editInvoices;
  final bool createPayments;
  final bool sendEmails;

  /// The company files e-invoices, where a card skips emailing or marking
  /// sent an invoice not yet filed (`planBulk`). A row doesn't say which are,
  /// so neither is suggested for any.
  final bool filesEInvoices;

  bool get mayCreate => changes && createInvoices;
  bool get mayEmail => mayMarkSent && sendEmails;
  bool get mayMarkSent => changes && editInvoices && !filesEInvoices;
  bool get mayMarkPaid => changes && editInvoices && createPayments;
}

/// What a suggestion is about, for its icon.
enum AssistantSuggestionKind {
  overdue,
  remind,
  email,
  markSent,
  markPaid,
  records,
  create,
  payments,
  topDebtor,
  explain,
  review,
  findSetting,
  report,
  usage,
  cashflow,
  payers,
}

/// Something the app offers the user to say: a starter in the empty chat, a
/// follow-up under a reply or a receipt. Tapping it sends [textKey] as the
/// user's own message (or fills the composer, [fills]); the model and its
/// card take it from there.
class AssistantSuggestion {
  const AssistantSuggestion(
    this.kind,
    this.labelKey, {
    this.params = const {},
    String? textKey,
    this.fills = false,
    this.aboutScreen = false,
  }) : textKey = textKey ?? labelKey;

  final AssistantSuggestionKind kind;

  /// The copy key it shows, and the key it sends where that differs.
  final String labelKey;
  final String textKey;
  final Map<String, String> params;

  /// Put in the composer for the user to finish, rather than sent.
  final bool fills;

  /// About the record on screen, which goes with the message.
  final bool aboutScreen;

  @override
  bool operator ==(Object other) =>
      other is AssistantSuggestion &&
      other.kind == kind &&
      other.labelKey == labelKey &&
      other.textKey == textKey &&
      other.fills == fills &&
      other.aboutScreen == aboutScreen &&
      '${other.params}' == '$params';

  @override
  int get hashCode => Object.hash(kind, labelKey, textKey, '$params');

  @override
  String toString() => '$labelKey$params';
}

/// [text] (a client's name, a number) where a suggestion may quote it, else
/// empty.
///
/// What a suggestion sends counts as the user's own words, and a client can
/// name itself in the portal (a number can be made of its fields). So nothing
/// is quoted that the user can't see all of on the chip (hidden characters,
/// line breaks, a long run of text), nor what the app treats as typed by the
/// user (an email, a link, an IBAN: `taintedValues`).
String _quotable(String text) =>
    assistantCleanText(text, max: _kMaxQuoted) != text ||
        kAssistantHiddenChars.hasMatch(text) ||
        _drawsNothing.hasMatch(text) ||
        sensitiveValuesIn(text, strict: true).isNotEmpty
    ? ''
    : text;

const int _kMaxQuoted = 40;

/// The rest of Unicode's characters that draw nothing: a run of variation
/// selectors can spell out text only the model would read.
final RegExp _drawsNothing = RegExp(
  r'[\p{Cf}\p{Default_Ignorable_Code_Point}]',
  unicode: true,
);

// ---------------------------------------------------------------------------
// Starters

const int kAssistantMaxStarters = 4;

/// The discovery starters, one a day in turn.
const _discoveries = [
  AssistantSuggestion(
    AssistantSuggestionKind.topDebtor,
    'assistant_starter_top_debtor',
  ),
  AssistantSuggestion(
    AssistantSuggestionKind.payments,
    'assistant_starter_payments',
  ),
];

/// The others, where the server can answer them.
const _findSetting = AssistantSuggestion(
  AssistantSuggestionKind.findSetting,
  'assistant_starter_find_setting',
);
const _report = AssistantSuggestion(
  AssistantSuggestionKind.report,
  'assistant_starter_report',
);
const _usage = AssistantSuggestion(
  AssistantSuggestionKind.usage,
  'assistant_starter_usage',
);
const _cashflow = AssistantSuggestion(
  AssistantSuggestionKind.cashflow,
  'assistant_starter_cashflow',
);
const _payers = AssistantSuggestion(
  AssistantSuggestionKind.payers,
  'assistant_starter_payers',
);

/// What the empty chat offers, at most [kAssistantMaxStarters]; [offers] says
/// which tools the server has, so that none is suggested that nothing answers.
///
/// [overdue] is what this device says is past due, null while that is read
/// (the starters are then the fixed ones). [money] formats an amount, null
/// while the company's formats load. [record] is the record on screen, with
/// [recordInfo] once it is read: an invoice's or a client's own starters then
/// replace the general ones.
List<AssistantSuggestion> assistantStarters({
  required AssistantAbilities can,
  required Date today,
  List<AssistantOverdueTotal>? overdue,
  String Function(Decimal amount, String currencyId)? money,
  AssistantRecordRef? record,
  AssistantRecordInfo? recordInfo,
  bool Function(String tool)? offers,
}) {
  final own = record == null
      ? const <AssistantSuggestion>[]
      : assistantRecordStarters(record, recordInfo, can, offers: offers);
  if (own.isNotEmpty) return own;

  const fixed = AssistantSuggestion(
    AssistantSuggestionKind.overdue,
    'assistant_starter_overdue',
  );
  final AssistantSuggestion? late;
  if (overdue == null || money == null) {
    late = fixed;
  } else if (overdue.isEmpty) {
    late = null;
  } else {
    // Currencies are never added together: the biggest one's own figures, of
    // those this device can tell.
    final known = [
      for (final t in overdue)
        if (t.currencyId != null) t,
    ];
    final top = known.isEmpty
        ? null
        : known.reduce((a, b) => b.total > a.total ? b : a);
    final amount = top == null ? '' : money(top.total, top.currencyId!);
    late = top == null || amount.isEmpty
        ? fixed
        : AssistantSuggestion(
            AssistantSuggestionKind.overdue,
            [
              'assistant_starter_money',
              top.count == 1 ? 'one' : 'many',
              // "Chase them?" only where it can.
              if (!can.mayEmail) 'read',
            ].join('_'),
            params: {'count': '${top.count}', 'amount': amount},
            textKey: 'assistant_starter_overdue',
          );
  }
  final discoveries = [
    ..._discoveries,
    if (offers?.call('find_setting') ?? false) _findSetting,
    if (offers?.call('build_report') ?? false) _report,
    if (offers?.call('feature_usage') ?? false) _usage,
    if (offers?.call('cashflow_outlook') ?? false) _cashflow,
    if (offers?.call('late_payers') ?? false) _payers,
  ];
  final day =
      today.differenceInDays(const Date(2026, 1, 1)) % discoveries.length;
  return [
    ?late,
    if (offers?.call('review_account') ?? false)
      const AssistantSuggestion(
        AssistantSuggestionKind.review,
        'assistant_starter_review',
      ),
    if (can.mayCreate)
      const AssistantSuggestion(
        AssistantSuggestionKind.create,
        'assistant_starter_create',
        textKey: 'assistant_starter_create_prefix',
        fills: true,
      ),
    discoveries[day],
    // Nothing late to lead with: another one too.
    if (late == null) discoveries[(day + 1) % discoveries.length],
  ].take(kAssistantMaxStarters).toList();
}

/// The starters for a record: the one on screen, or asked about from its menu.
/// None where it has none of its own.
List<AssistantSuggestion> assistantRecordStarters(
  AssistantRecordRef record,
  AssistantRecordInfo? info,
  AssistantAbilities can, {
  bool Function(String tool)? offers,
}) {
  bool has(String tool) => offers?.call(tool) ?? false;
  const total = AssistantSuggestion(
    AssistantSuggestionKind.explain,
    'assistant_starter_explain_total',
    aboutScreen: true,
  );
  final client = _quotable(info?.clientName ?? '');
  final named = {'client': client};
  final paid = AssistantSuggestion(
    AssistantSuggestionKind.payments,
    'assistant_starter_client_paid',
    params: named,
    aboutScreen: true,
  );
  switch (record.type) {
    case 'invoice':
      return [
        if (has('explain_invoice'))
          total
        else
          const AssistantSuggestion(
            AssistantSuggestionKind.explain,
            'assistant_starter_explain_invoice',
            aboutScreen: true,
          ),
        if (client.isNotEmpty) paid,
        if (client.isNotEmpty && (info?.overdue ?? false) && can.mayEmail)
          AssistantSuggestion(
            AssistantSuggestionKind.remind,
            'assistant_starter_remind',
            params: named,
            aboutScreen: true,
          ),
      ];
    case 'quote':
      return [
        if (has('explain_quote')) total,
        if (has('explain_quote') && client.isNotEmpty) paid,
      ];
    case 'client':
      if (client.isEmpty) return const [];
      return [
        AssistantSuggestion(
          AssistantSuggestionKind.topDebtor,
          'assistant_starter_client_owes',
          params: named,
          aboutScreen: true,
        ),
        paid,
        if (has('late_payers'))
          AssistantSuggestion(
            AssistantSuggestionKind.payers,
            'assistant_starter_client_late',
            params: named,
            aboutScreen: true,
          ),
        if (can.mayCreate)
          AssistantSuggestion(
            AssistantSuggestionKind.create,
            'assistant_starter_create_client',
            params: named,
            fills: true,
          ),
      ];
  }
  return const [];
}

// ---------------------------------------------------------------------------
// Follow-ups

const int kAssistantMaxFollowUps = 3;

/// The next steps offered under a complete reply, at most
/// [kAssistantMaxFollowUps], from what the reply *shows*: the rows of the
/// result lists in its [text], else the records it links, else the one record
/// it read. [results] are the reply's own reads, in order; [resultOf] finds
/// any of the conversation's by its ref.
///
/// Deriving them here, not asking the model, keeps them in the user's
/// language, cheap, and never a change the user can't make.
List<AssistantSuggestion> assistantFollowUps({
  required String text,
  required List<AssistantProjection> results,
  required AssistantProjection? Function(String ref) resultOf,
  required AssistantAbilities can,
  required Date today,
}) {
  final out = <AssistantSuggestion>[];
  for (final (entity, rows, partial) in _shown(text, results, resultOf)) {
    final chips = switch (entity) {
      'invoices' => _invoiceFollowUps(rows, can, today, partial: partial),
      'clients' || 'payments' || 'quotes' => _clientFollowUps(entity, rows),
      'aging' => _agingFollowUps(rows),
      _ => const <AssistantSuggestion>[],
    };
    for (final chip in chips) {
      if (!out.contains(chip)) out.add(chip);
    }
  }
  return out.take(kAssistantMaxFollowUps).toList();
}

typedef _Rows = (String entity, List<Map<String, Object?>> rows, bool partial);

/// What the reply shows, the last of it first.
List<_Rows> _shown(
  String text,
  List<AssistantProjection> results,
  AssistantProjection? Function(String ref) resultOf,
) {
  final spans = parseAssistantMarkup(text);
  final lists = [
    for (final s in spans.reversed)
      if (s is AssistantResultsSpan)
        if (resultOf(s.ref) case final p?) (p.entity, p.rows, !p.complete),
  ];
  if (lists.isNotEmpty) return lists;

  // Records named in the sentence: the rows it read for exactly those.
  final linked = {
    for (final s in spans)
      if (s is AssistantRecordSpan) ('${s.type}s', s.id),
  };
  final out = <String, Map<Object?, Map<String, Object?>>>{};
  for (final p in results) {
    for (final r in p.rows) {
      if (linked.contains((p.entity, r['id']))) {
        (out[p.entity] ??= {})[r['id']] = r;
      }
    }
  }
  if (out.isNotEmpty) {
    return [
      for (final e in out.entries) (e.key, e.value.values.toList(), false),
    ];
  }

  // One record read, or the totals.
  final last = results.lastOrNull;
  if (last == null) return const [];
  if (last.rows.length == 1 || last.entity == 'aging') {
    return [(last.entity, last.rows, !last.complete)];
  }
  return const [];
}

List<AssistantSuggestion> _invoiceFollowUps(
  List<Map<String, Object?>> rows,
  AssistantAbilities can,
  Date today, {
  required bool partial,
}) {
  final invoices = [for (final r in rows) AssistantInvoiceRow(r)];
  final late = [
    for (final i in invoices)
      if (i.isChaseable(today)) i,
  ];
  final drafts = [
    for (final i in invoices)
      if (i.isDraft) i,
  ];
  // "These 25" of 120 would do less than it says: a list that isn't whole
  // offers nothing for all of it.
  bool offers(List<AssistantInvoiceRow> some) =>
      some.isNotEmpty && !partial && some.length <= kAssistantMaxIds;

  AssistantSuggestion? chip(
    AssistantSuggestionKind kind,
    String key,
    List<AssistantInvoiceRow> some,
  ) {
    final all = some.length == invoices.length;
    final one = some.length == 1;
    // One invoice is named, so the model can't take it for another; a draft
    // with no number yet is "it", and only when it is all there is.
    final number = one ? _quotable(some.single.number) : '';
    if (number.isNotEmpty) {
      return AssistantSuggestion(
        kind,
        '${key}_one',
        params: {'number': number},
      );
    }
    if (one) {
      return all && some.single.isDraft
          ? AssistantSuggestion(kind, '${key}_it')
          : null;
    }
    return AssistantSuggestion(
      kind,
      all ? '${key}_all' : '${key}_some',
      params: {'count': '${some.length}'},
    );
  }

  return [
    if (offers(late) && can.mayEmail)
      ?chip(AssistantSuggestionKind.remind, 'assistant_next_remind', late),
    if (offers(drafts) && can.mayEmail)
      ?chip(AssistantSuggestionKind.email, 'assistant_next_email', drafts),
    if (offers(drafts) && can.mayMarkSent)
      ?chip(AssistantSuggestionKind.markSent, 'assistant_next_sent', drafts),
    if (invoices.length == 1 &&
        invoices.single.isUnpaid &&
        _quotable(invoices.single.number).isNotEmpty &&
        can.mayMarkPaid)
      AssistantSuggestion(
        AssistantSuggestionKind.markPaid,
        'assistant_next_paid_one',
        params: {'number': invoices.single.number},
      ),
    if (invoices.length == 1) ?_clientInvoices(invoices.single.clientName),
  ];
}

List<AssistantSuggestion> _clientFollowUps(
  String entity,
  List<Map<String, Object?>> rows,
) {
  final field = entity == 'clients' ? 'name' : 'client_name';
  // Payments or quotes of several clients have no one client to look at; a
  // list of clients has its first.
  final names = {for (final r in rows) '${r[field] ?? ''}'.trim()};
  if (names.isEmpty || (entity != 'clients' && names.length > 1)) {
    return const [];
  }
  return [?_clientInvoices(names.first)];
}

AssistantSuggestion? _clientInvoices(String client) => _quotable(client).isEmpty
    ? null
    : AssistantSuggestion(
        AssistantSuggestionKind.records,
        'assistant_next_client_invoices',
        params: {'client': client},
      );

List<AssistantSuggestion> _agingFollowUps(List<Map<String, Object?>> rows) => [
  if (rows.any(
    (r) => (Decimal.tryParse('${r['overdue']}') ?? Decimal.zero) > Decimal.zero,
  ))
    const AssistantSuggestion(
      AssistantSuggestionKind.overdue,
      'assistant_starter_overdue',
    ),
  if (rows.isNotEmpty)
    const AssistantSuggestion(
      AssistantSuggestionKind.topDebtor,
      'assistant_starter_top_debtor',
    ),
];

/// The next steps on a change's receipt, at most two: a new invoice is
/// emailed or marked sent, one marked sent is emailed. [tool] is the curated
/// tool that made the change; [clientName] names who a new invoice is for.
List<AssistantSuggestion> assistantReceiptFollowUps({
  required String tool,
  required AssistantWriteOutcome outcome,
  required AssistantAbilities can,
  String clientName = '',
}) {
  if (outcome.status != AssistantWriteStatus.done) return const [];
  final count = outcome.recordIds.length;
  switch (tool) {
    case 'create_invoice' || 'clone_invoice':
      final client = _quotable(clientName);
      return [
        if (can.mayEmail)
          client.isEmpty
              ? const AssistantSuggestion(
                  AssistantSuggestionKind.email,
                  'assistant_next_email_it',
                )
              : AssistantSuggestion(
                  AssistantSuggestionKind.email,
                  'assistant_next_email_client',
                  params: {'client': client},
                ),
        if (can.mayMarkSent)
          const AssistantSuggestion(
            AssistantSuggestionKind.markSent,
            'assistant_next_sent_it',
          ),
      ];
    case 'mark_invoices_sent' when count > 0 && can.mayEmail:
      return [
        count == 1
            ? const AssistantSuggestion(
                AssistantSuggestionKind.email,
                'assistant_next_email_it',
              )
            : AssistantSuggestion(
                AssistantSuggestionKind.email,
                'assistant_next_email_all',
                params: {'count': '$count'},
              ),
      ];
  }
  return const [];
}
