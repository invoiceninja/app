import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/quote_status.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_invoice_row.dart';
import 'package:admin/domain/assistant/assistant_markup.dart';
import 'package:admin/domain/assistant/assistant_quote_row.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// What the user may have the assistant do in this conversation: a suggestion
/// is never one the app would then refuse.
class AssistantAbilities {
  const AssistantAbilities({
    this.changes = false,
    this.createInvoices = false,
    this.createRecurring = false,
    this.createExpenses = false,
    this.createTasks = false,
    this.editTasks = false,
    this.billProjects = false,
    this.editInvoices = false,
    this.editQuotes = false,
    this.convertQuotes = false,
    this.createPayments = false,
    this.editPayments = false,
    this.sendEmails = false,
    this.filesEInvoices = false,
  });

  /// The conversation proposes changes at all; every other flag needs it.
  final bool changes;
  final bool createInvoices;
  final bool createRecurring;
  final bool createExpenses;
  final bool createTasks;
  final bool editTasks;

  /// They may create invoices, and the company uses them and projects.
  final bool billProjects;
  final bool editInvoices;
  final bool editQuotes;

  /// The company uses invoices, which a quote is converted to.
  final bool convertQuotes;
  final bool createPayments;
  final bool editPayments;
  final bool sendEmails;

  /// The company files e-invoices, where a card skips emailing or marking
  /// sent an invoice not yet filed (`planBulk`). A row doesn't say which are,
  /// so neither is suggested for any.
  final bool filesEInvoices;

  bool get mayCreate => changes && createInvoices;
  bool get mayCreateRecurring => changes && createRecurring;
  bool get mayCreateExpenses => changes && createExpenses;
  bool get mayCreateTasks => changes && createTasks;
  bool get mayRunTimers => changes && editTasks;

  /// The timer of a task they just added, which is theirs to run.
  bool get mayRunOwnTimer => mayCreateTasks;
  bool get mayBillProjects => changes && billProjects;
  bool get mayEmail => mayMarkSent && sendEmails;
  bool get mayMarkSent => changes && editInvoices && !filesEInvoices;
  bool get mayMarkPaid => changes && editInvoices && createPayments;
  bool get mayEnterPayment => changes && createPayments;
  bool get mayEmailReceipts => changes && editPayments && sendEmails;

  /// The receipt of a payment they just entered, which is theirs to edit.
  bool get mayEmailOwnReceipt => mayEnterPayment && sendEmails;

  // A quote is never filed with a tax authority, nor is the draft it becomes.
  bool get mayMarkQuotesSent => changes && editQuotes;
  bool get mayEmailQuotes => mayMarkQuotesSent && sendEmails;
  bool get mayConvert => mayMarkQuotesSent && convertQuotes;
}

/// What a suggestion is about, for its icon.
enum AssistantSuggestionKind {
  overdue,
  remind,
  email,
  markSent,
  markPaid,
  convert,
  records,
  create,
  payments,
  topDebtor,
  explain,
  review,
  findSetting,
  report,
  start,
  stop,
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
String assistantQuotable(String text) =>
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

const int kAssistantMaxStarters = 6;

/// The questions the empty chat offers, past what is late and making an
/// invoice: each a plain thing to ask, which the assistant answers well.
const _dueThisWeek = AssistantSuggestion(
  AssistantSuggestionKind.overdue,
  'assistant_starter_due_week',
);
const _topClient = AssistantSuggestion(
  AssistantSuggestionKind.topDebtor,
  'assistant_starter_top_client',
);
const _quotesWaiting = AssistantSuggestion(
  AssistantSuggestionKind.records,
  'assistant_starter_quotes_waiting',
);
const _unbilled = AssistantSuggestion(
  AssistantSuggestionKind.start,
  'assistant_starter_unbilled',
);
const _paymentsThisWeek = AssistantSuggestion(
  AssistantSuggestionKind.payments,
  'assistant_starter_payments_week',
);
const _findSetting = AssistantSuggestion(
  AssistantSuggestionKind.findSetting,
  'assistant_starter_find_setting',
);

/// What the empty chat offers, at most [kAssistantMaxStarters]: plain
/// questions, never one as broad as reviewing the account but where it is new;
/// [offers] says which tools the server has, so that none is suggested that
/// nothing answers.
///
/// [overdue] is what this device says is past due, null while that is read
/// (the starters are then the fixed ones). [money] formats an amount, null
/// while the company's formats load. [isNew] is an account with no invoices at
/// all: every question about them would come back empty. [record] is the
/// record on screen, with [recordInfo] once it is read: an invoice's or a
/// client's own starters then replace the general ones.
List<AssistantSuggestion> assistantStarters({
  required AssistantAbilities can,
  required Date today,
  List<AssistantOverdueTotal>? overdue,
  bool isNew = false,
  String Function(Decimal amount, String currencyId)? money,
  AssistantRecordRef? record,
  AssistantRecordInfo? recordInfo,
  bool Function(String tool)? offers,
}) {
  final own = record == null
      ? const <AssistantSuggestion>[]
      : assistantRecordStarters(record, recordInfo, can, offers: offers);
  if (own.isNotEmpty) return own;

  bool has(String tool) => offers?.call(tool) ?? false;
  const review = AssistantSuggestion(
    AssistantSuggestionKind.review,
    'assistant_starter_review',
  );
  const create = AssistantSuggestion(
    AssistantSuggestionKind.create,
    'assistant_starter_create',
    textKey: 'assistant_starter_create_prefix',
    fills: true,
  );
  if (isNew) {
    final first = [
      if (can.mayCreate) create,
      if (has('review_account')) review,
      if (has('find_setting')) _findSetting,
    ];
    if (first.isNotEmpty) return first;
  }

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
            top.count == 1
                ? 'assistant_starter_money_one_read'
                : 'assistant_starter_money_many_read',
            params: {'count': '${top.count}', 'amount': amount},
          );
  }
  return [
    ?late,
    if (can.mayCreate) create,
    _dueThisWeek,
    _topClient,
    if (has('find_quotes')) _quotesWaiting,
    if (has('find_tasks')) _unbilled,
    // Nothing late to lead with: another one too.
    if (late == null) _paymentsThisWeek,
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
  final client = assistantQuotable(info?.clientName ?? '');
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
    case 'project':
      return [
        if (can.mayBillProjects)
          const AssistantSuggestion(
            AssistantSuggestionKind.create,
            'assistant_starter_bill_project',
            aboutScreen: true,
          ),
        const AssistantSuggestion(
          AssistantSuggestionKind.records,
          'assistant_starter_project_tasks',
          aboutScreen: true,
        ),
      ];
    case 'task' when info != null && !info.billed && can.mayRunTimers:
      return [
        info.running
            ? const AssistantSuggestion(
                AssistantSuggestionKind.stop,
                'assistant_starter_stop_task',
                aboutScreen: true,
              )
            : const AssistantSuggestion(
                AssistantSuggestionKind.start,
                'assistant_starter_start_task',
                aboutScreen: true,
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
  final shown = _shown(text, results, resultOf);
  for (final (entity, rows, partial, _) in shown) {
    final chips = switch (entity) {
      'invoices' => _invoiceFollowUps(rows, can, today, partial: partial),
      'quotes' => [
        ..._quoteFollowUps(rows, can, today, partial: partial),
        ..._clientFollowUps(entity, rows),
      ],
      'payments' => [
        ?_receiptFollowUp(rows, can),
        ..._clientFollowUps(entity, rows),
      ],
      'clients' => _clientFollowUps(entity, rows),
      'tasks' => [?_taskFollowUp(rows, can)],
      'projects' => [?_projectFollowUp(rows, can)],
      'aging' => _agingFollowUps(rows),
      _ => const <AssistantSuggestion>[],
    };
    for (final chip in chips) {
      if (!out.contains(chip)) out.add(chip);
    }
  }
  // The rest of the list it ends with.
  final more = switch (shown) {
    [(_, _, _, final next), ...] => _nextPage(next),
    _ => null,
  };
  return [...out.take(kAssistantMaxFollowUps - (more == null ? 0 : 1)), ?more];
}

/// What the chip for a list's next page says.
const kAssistantNextPage = 'assistant_next_more';

/// The [next] rows of a list read a page at a time; null where there are none.
AssistantSuggestion? _nextPage(int next) => next == 0
    ? null
    : AssistantSuggestion(
        AssistantSuggestionKind.records,
        kAssistantNextPage,
        params: {'count': '$next'},
      );

/// Some rows, whether they are only part of what there is, and how many the
/// next page of it has.
typedef _Rows = (
  String entity,
  List<Map<String, Object?>> rows,
  bool partial,
  int next,
);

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
        if (resultOf(s.ref) case final p?)
          (p.entity, p.rows, !p.complete, p.next),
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
      for (final e in out.entries) (e.key, e.value.values.toList(), false, 0),
    ];
  }

  // One record read, or the totals.
  final last = results.lastOrNull;
  if (last == null) return const [];
  if (last.rows.length == 1 || last.entity == 'aging') {
    return [(last.entity, last.rows, !last.complete, 0)];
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
  bool offers(List<AssistantInvoiceRow> some) =>
      _offersAll(some.length, partial: partial);

  AssistantSuggestion? chip(
    AssistantSuggestionKind kind,
    String key,
    List<AssistantInvoiceRow> some,
  ) => _recordsChip(
    kind,
    key,
    number: some.length == 1 ? some.single.number : '',
    // A draft with no number yet is "it".
    unnamed: some.length == 1 && some.single.isDraft,
    count: some.length,
    all: some.length == invoices.length,
  );

  // Of a list too long for one card, the page shown: where all of it is late
  // and the rest can wait for it.
  final worst =
      partial &&
      invoices.isNotEmpty &&
      invoices.every((i) => i.isOverdue(today)) &&
      _worstFirst(invoices);
  return [
    if ((offers(late) || worst) && can.mayEmail)
      ?chip(AssistantSuggestionKind.remind, 'assistant_next_remind', late),
    if (offers(drafts) && can.mayEmail)
      ?chip(AssistantSuggestionKind.email, 'assistant_next_email', drafts),
    if (offers(drafts) && can.mayMarkSent)
      ?chip(AssistantSuggestionKind.markSent, 'assistant_next_sent', drafts),
    if (invoices.length == 1 &&
        invoices.single.isUnpaid &&
        assistantQuotable(invoices.single.number).isNotEmpty &&
        can.mayMarkPaid)
      AssistantSuggestion(
        AssistantSuggestionKind.markPaid,
        'assistant_next_paid_one',
        params: {'number': invoices.single.number},
      ),
    // Part of what it owes: the model asks how much.
    if (invoices.length == 1 &&
        invoices.single.isUnpaid &&
        assistantQuotable(invoices.single.number).isNotEmpty &&
        can.mayEnterPayment)
      AssistantSuggestion(
        AssistantSuggestionKind.payments,
        'assistant_next_payment_one',
        params: {'number': invoices.single.number},
      ),
    if (invoices.length == 1) ?_clientInvoices(invoices.single.clientName),
  ];
}

/// The longest due first, or those that owe the most.
bool _worstFirst(List<AssistantInvoiceRow> invoices) {
  bool ordered(int Function(AssistantInvoiceRow a, AssistantInvoiceRow b) by) {
    for (var i = 1; i < invoices.length; i++) {
      if (by(invoices[i - 1], invoices[i]) > 0) return false;
    }
    return invoices.isNotEmpty;
  }

  // As the server orders them: by the invoice's date, not a deposit's.
  String due(AssistantInvoiceRow i) => '${i.row['due_date'] ?? ''}';
  return ordered((a, b) => due(a).compareTo(due(b))) ||
      // All the same says nothing of their order.
      (invoices.first.balance > invoices.last.balance &&
          ordered((a, b) => b.balance.compareTo(a.balance)));
}

/// The quotes a reply shows: the approved ones are billed, the drafts sent.
List<AssistantSuggestion> _quoteFollowUps(
  List<Map<String, Object?>> rows,
  AssistantAbilities can,
  Date today, {
  required bool partial,
}) {
  final quotes = [
    for (final r in rows)
      if (r['is_deleted'] != true) AssistantQuoteRow(r),
  ];
  List<AssistantQuoteRow> of(QuoteStatus status) => [
    for (final q in quotes)
      if (q.pillStatus(today) == status.wireId) q,
  ];
  AssistantSuggestion? chip(
    AssistantSuggestionKind kind,
    String key,
    List<AssistantQuoteRow> some, {
    String? oneKey,
  }) => !_offersAll(some.length, partial: partial)
      ? null
      : _recordsChip(
          kind,
          key,
          oneKey: oneKey,
          number: some.length == 1 ? some.single.number : '',
          unnamed: some.length == 1,
          count: some.length,
          all: some.length == rows.length,
        );

  return [
    if (can.mayConvert)
      ?chip(
        AssistantSuggestionKind.convert,
        'assistant_next_convert',
        of(QuoteStatus.approved),
      ),
    if (can.mayEmailQuotes)
      ?chip(
        AssistantSuggestionKind.email,
        'assistant_next_email',
        of(QuoteStatus.draft),
        // An invoice can have the same number.
        oneKey: 'assistant_next_email_quote_one',
      ),
  ];
}

/// The timer of the one task a reply shows: running, it is stopped; else, not
/// billed yet, started.
AssistantSuggestion? _taskFollowUp(
  List<Map<String, Object?>> rows,
  AssistantAbilities can,
) {
  final task = rows.singleOrNull;
  final number = assistantQuotable('${task?['number'] ?? ''}');
  if (task == null || number.isEmpty || !can.mayRunTimers) return null;
  final running = task['running'] == true;
  if (!running && (task['billed'] == true || task['archived_at'] != null)) {
    return null;
  }
  return AssistantSuggestion(
    running ? AssistantSuggestionKind.stop : AssistantSuggestionKind.start,
    running ? 'assistant_next_stop_one' : 'assistant_next_start_one',
    params: {'number': number},
  );
}

/// The one project a reply shows is billed.
AssistantSuggestion? _projectFollowUp(
  List<Map<String, Object?>> rows,
  AssistantAbilities can,
) {
  final project = rows.singleOrNull;
  final name = assistantQuotable('${project?['name'] ?? ''}');
  return name.isEmpty || !can.mayBillProjects || project!['archived_at'] != null
      ? null
      : AssistantSuggestion(
          AssistantSuggestionKind.create,
          'assistant_next_bill_project',
          params: {'project': name},
        );
}

/// The receipt of the one payment a reply shows, where the money came in and
/// stayed.
AssistantSuggestion? _receiptFollowUp(
  List<Map<String, Object?>> rows,
  AssistantAbilities can,
) {
  final payment = rows.singleOrNull;
  if (payment == null ||
      payment['is_deleted'] == true ||
      '${payment['status_id']}' != '4' ||
      !can.mayEmailReceipts) {
    return null;
  }
  final number = assistantQuotable('${payment['number'] ?? ''}');
  return number.isEmpty
      ? null
      : AssistantSuggestion(
          AssistantSuggestionKind.email,
          'assistant_next_receipt_one',
          params: {'number': number},
        );
}

/// "These 25" of 120 would do less than it says: a list that isn't whole
/// offers nothing for all of it.
bool _offersAll(int count, {required bool partial}) =>
    count > 0 && !partial && count <= kAssistantMaxIds;

/// A change to [count] of the records shown ([all] of them, or some): one is
/// named by its [number], so the model can't take it for another; one that
/// has none to name is "it" ([unnamed]), and only when it is all there is.
AssistantSuggestion? _recordsChip(
  AssistantSuggestionKind kind,
  String key, {
  required String number,
  required bool unnamed,
  required int count,
  required bool all,
  String? oneKey,
}) {
  if (count != 1) {
    return AssistantSuggestion(
      kind,
      all ? '${key}_all' : '${key}_some',
      params: {'count': '$count'},
    );
  }
  final quoted = assistantQuotable(number);
  if (quoted.isNotEmpty) {
    return AssistantSuggestion(
      kind,
      oneKey ?? '${key}_one',
      params: {'number': quoted},
    );
  }
  return all && unnamed ? AssistantSuggestion(kind, '${key}_it') : null;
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

AssistantSuggestion? _clientInvoices(String client) =>
    assistantQuotable(client).isEmpty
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

/// The next steps on a change's receipt, at most two: a new invoice or quote
/// is emailed or marked sent, one marked sent is emailed, and so is what a
/// quote was converted to; a payment recorded without a receipt ([receiptEmailed]
/// false) has one emailed; a new client is billed, and a new vendor paid; a
/// timer is stopped ([timerStarted]: a new task's was started with it), or
/// started; reminders for a whole page of a list lead to its next ([more]),
/// and where the company sends none by itself ([remindersOff]), to how it
/// could ([findsSettings]: the server can say where).
/// [tool] is the curated tool that made the change; [clientName] names who a new
/// document is for, or the new client or vendor itself.
List<AssistantSuggestion> assistantReceiptFollowUps({
  required String tool,
  required AssistantWriteOutcome outcome,
  required AssistantAbilities can,
  String clientName = '',
  bool receiptEmailed = false,
  bool timerStarted = false,
  int more = 0,
  bool remindersOff = false,
  bool findsSettings = false,
}) {
  if (outcome.status != AssistantWriteStatus.done) return const [];
  final count = outcome.recordIds.length;
  switch (tool) {
    case 'create_invoice' || 'clone_invoice' || 'invoice_project':
      return _newDocument(
        clientName,
        mayEmail: can.mayEmail,
        maySend: can.mayMarkSent,
      );
    case 'create_quote':
      return _newDocument(
        clientName,
        mayEmail: can.mayEmailQuotes,
        maySend: can.mayMarkQuotesSent,
      );
    case 'mark_invoices_sent' when count > 0 && can.mayEmail:
    case 'mark_quotes_sent' when count > 0 && can.mayEmailQuotes:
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
    // Put in the composer: each needs more than its name.
    case 'create_client'
        when can.mayCreate && assistantQuotable(clientName).isNotEmpty:
      return [
        AssistantSuggestion(
          AssistantSuggestionKind.create,
          'assistant_starter_create_client',
          params: {'client': clientName},
          fills: true,
        ),
      ];
    case 'create_vendor'
        when can.mayCreateExpenses && assistantQuotable(clientName).isNotEmpty:
      return [
        AssistantSuggestion(
          AssistantSuggestionKind.create,
          'assistant_next_vendor_expense',
          params: {'vendor': clientName},
          fills: true,
        ),
      ];
    case 'create_task' when can.mayRunOwnTimer:
      return [timerStarted ? _stopTimer : _startTimer];
    case 'start_tasks' when count == 1:
      return const [_stopTimer];
    case 'stop_tasks' when count == 1:
      return const [_startTimer];
    case 'create_project'
        when can.mayCreateTasks && assistantQuotable(clientName).isNotEmpty:
      return [
        AssistantSuggestion(
          AssistantSuggestionKind.create,
          'assistant_next_project_task',
          params: {'project': clientName},
          fills: true,
        ),
      ];
    case 'enter_payment' when !receiptEmailed && can.mayEmailOwnReceipt:
      return const [
        AssistantSuggestion(
          AssistantSuggestionKind.email,
          'assistant_next_receipt_it',
        ),
      ];
    case 'send_invoice_reminders':
      return [
        ?_nextPage(more),
        if (remindersOff && findsSettings)
          const AssistantSuggestion(
            AssistantSuggestionKind.findSetting,
            'assistant_next_auto_reminders',
          ),
      ];
    // The invoices, said so: "it" could be the quote.
    case 'convert_quotes' when outcome.created.isNotEmpty && can.mayEmail:
      return [
        outcome.created.length == 1
            ? const AssistantSuggestion(
                AssistantSuggestionKind.email,
                'assistant_next_email_new_invoice',
              )
            : AssistantSuggestion(
                AssistantSuggestionKind.email,
                'assistant_next_email_new_invoices',
                params: {'count': '${outcome.created.length}'},
              ),
      ];
  }
  return const [];
}

const _startTimer = AssistantSuggestion(
  AssistantSuggestionKind.start,
  'assistant_next_start_it',
);
const _stopTimer = AssistantSuggestion(
  AssistantSuggestionKind.stop,
  'assistant_next_stop_it',
);

List<AssistantSuggestion> _newDocument(
  String clientName, {
  required bool mayEmail,
  required bool maySend,
}) {
  final client = assistantQuotable(clientName);
  return [
    if (mayEmail)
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
    if (maySend)
      const AssistantSuggestion(
        AssistantSuggestionKind.markSent,
        'assistant_next_sent_it',
      ),
  ];
}
