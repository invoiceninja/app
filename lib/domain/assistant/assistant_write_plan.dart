/// What a bulk change (mark paid, email, reminder, mark sent, convert, a timer,
/// an archive) will do to each record, decided from a fresh read
/// (docs/ai-assistant.md § Writes). Which document it changes is its
/// [AssistantDoc]: the rules that leave one out ([_skipInvoice], [_skipQuote],
/// [_skipPayment], [_skipTask]) are that document's own, an archive's
/// ([_skipArchive]) the same for all, and everything else is written once.
///
/// Pure: the app supplies the facts and its own checks; the card shows the
/// plan and the runner sends only [AssistantBulkPlan.sendIds].
library;

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/tasks/task_schedule.dart';

/// The fields of a record a plan reads, from the API's JSON.
class AssistantDocFacts {
  const AssistantDocFacts({
    required this.id,
    required this.number,
    required this.clientId,
    required this.statusId,
    required this.amount,
    required this.balance,
    required this.isDeleted,
    required this.filedGuid,
    required this.userId,
    required this.assignedUserId,
    this.contactIds = const [],
    this.isLocked = false,
    this.date,
    this.dueDate,
    this.partial = '0',
    this.partialDueDate,
    this.reminder1Sent,
    this.reminder2Sent,
    this.reminder3Sent,
    this.invoiceId = '',
    this.products = const {},
    this.hasProducts = false,
    this.hasOptionalLines = false,
    this.currencyId = '',
    this.paidInvoiceIds = const [],
    this.isReceipt = false,
    this.name = '',
    this.namedByContact = false,
    this.isArchived = false,
    this.timeLog = '',
    this.estimatedSeconds = 0,
    this.autoBills = false,
    this.autoBillOn = false,
  });

  /// Reads a `show`'s `data` (or one row of an index).
  factory AssistantDocFacts.fromJson(Map<String, Object?> json) {
    final backup = json['backup'];
    final guid = backup is Map ? backup['guid'] : null;
    final invitations = json['invitations'];
    final paymentables = json['paymentables'];
    final lines = [
      if (json['line_items'] case final List<Object?> list)
        for (final line in list)
          if (line is Map) line,
    ];
    return AssistantDocFacts(
      id: '${json['id'] ?? ''}',
      number: '${json['number'] ?? ''}',
      clientId: '${json['client_id'] ?? ''}',
      statusId: int.tryParse('${json['status_id'] ?? ''}') ?? 0,
      amount: '${json['amount'] ?? json['price'] ?? 0}',
      name: assistantCleanText(
        json.containsKey('name') || json.containsKey('product_key')
            ? assistantRecordName(json)
            : '${json['description'] ?? ''}'.split('\n').first,
        max: 100,
      ),
      namedByContact:
          json.containsKey('name') &&
          '${json['name'] ?? ''}${json['product_key'] ?? ''}'.trim().isEmpty,
      isArchived: (int.tryParse('${json['archived_at'] ?? ''}') ?? 0) != 0,
      timeLog: '${json['time_log'] ?? ''}',
      estimatedSeconds: switch (json['estimated_duration']) {
        final num seconds => seconds.toInt(),
        _ => 0,
      },
      balance: '${json['balance'] ?? 0}',
      isDeleted: json['is_deleted'] == true,
      // Sent only when the request asks (`?is_locked=true`), which the floor
      // refuses on a show: the device computes the lock too
      // ([assistantLockedAmong]), and this is ORed with it.
      isLocked: json['is_locked'] == true,
      date: Date.tryParse('${json['date'] ?? ''}'),
      dueDate: Date.tryParse('${json['due_date'] ?? ''}'),
      partial: '${json['partial'] ?? 0}',
      partialDueDate: Date.tryParse('${json['partial_due_date'] ?? ''}'),
      reminder1Sent: Date.tryParse('${json['reminder1_sent'] ?? ''}'),
      reminder2Sent: Date.tryParse('${json['reminder2_sent'] ?? ''}'),
      reminder3Sent: Date.tryParse('${json['reminder3_sent'] ?? ''}'),
      filedGuid: guid is String && guid.isNotEmpty ? guid : null,
      userId: '${json['user_id'] ?? ''}',
      assignedUserId: '${json['assigned_user_id'] ?? ''}',
      contactIds: [
        if (invitations is List)
          for (final i in invitations)
            if (i is Map && '${i['client_contact_id'] ?? ''}'.isNotEmpty)
              '${i['client_contact_id']}',
      ],
      invoiceId: '${json['invoice_id'] ?? ''}',
      products: {
        // None at all once a line is a task's or an expense's.
        if (!lines.any(
          (l) =>
              '${l['task_id'] ?? ''}'.isNotEmpty ||
              '${l['expense_id'] ?? ''}'.isNotEmpty,
        ))
          for (final l in lines)
            if ('${l['type_id'] ?? ''}' == '1' &&
                '${l['product_key'] ?? ''}'.isNotEmpty)
              '${l['product_key']}',
      },
      hasProducts: lines.any(
        (l) =>
            '${l['type_id'] ?? ''}' == '1' &&
            '${l['product_key'] ?? ''}'.isNotEmpty,
      ),
      hasOptionalLines: lines.any((l) => l['is_optional'] == true),
      currencyId: '${json['currency_id'] ?? ''}',
      paidInvoiceIds: [
        if (paymentables is List)
          for (final p in paymentables)
            if (p is Map && '${p['invoice_id'] ?? ''}'.isNotEmpty)
              '${p['invoice_id']}',
      ],
      autoBills: _autoBills(json),
      autoBillOn: assistantIsOn(json['auto_bill_enabled']),
    );
  }

  /// An invoice still to be paid that is set to auto-bill, or whose payment
  /// schedule (sent only when the read asks, `?show_schedule=true`) charges by
  /// itself.
  static bool _autoBills(Map<String, Object?> json) {
    final status = int.tryParse('${json['status_id'] ?? ''}') ?? 0;
    if (status > 3) return false;
    final owed = num.tryParse('${json['balance'] ?? 0}') ?? 1;
    if (assistantIsOn(json['auto_bill_enabled']) && owed > 0) return true;
    return switch (json['schedule']) {
      final List<Object?> schedule => schedule.any(
        (s) => s is Map && assistantIsOn(s['auto_bill']),
      ),
      _ => false,
    };
  }

  /// This payment, with whom its receipt goes to ([assistantReceiptContacts]):
  /// a payment invites nobody of its own.
  AssistantDocFacts withContacts(List<String>? contactIds) => AssistantDocFacts(
    id: id,
    number: number,
    clientId: clientId,
    statusId: statusId,
    amount: amount,
    balance: balance,
    isDeleted: isDeleted,
    filedGuid: filedGuid,
    userId: userId,
    assignedUserId: assignedUserId,
    contactIds: contactIds,
    isLocked: isLocked,
    date: date,
    dueDate: dueDate,
    partial: partial,
    partialDueDate: partialDueDate,
    reminder1Sent: reminder1Sent,
    reminder2Sent: reminder2Sent,
    reminder3Sent: reminder3Sent,
    invoiceId: invoiceId,
    products: products,
    hasProducts: hasProducts,
    hasOptionalLines: hasOptionalLines,
    currencyId: currencyId,
    paidInvoiceIds: paidInvoiceIds,
    isReceipt: true,
    name: name,
    namedByContact: namedByContact,
    isArchived: isArchived,
    timeLog: timeLog,
    estimatedSeconds: estimatedSeconds,
    autoBills: autoBills,
    autoBillOn: autoBillOn,
  );

  final String id;
  final String number;
  final String clientId;

  /// What a client, a product, a vendor or a project is called, or a task is
  /// about; cleaned, since a client can name itself.
  final String name;

  /// What [doc], which this is one of, is told by: its name, or its number.
  String label(AssistantDoc doc) => switch (doc) {
    AssistantDoc.client ||
    AssistantDoc.product ||
    AssistantDoc.vendor ||
    AssistantDoc.project => name.isEmpty ? number : name,
    AssistantDoc.task => number.isEmpty ? name : number,
    _ => number,
  };

  /// It has no name of its own: [name] is its contact's name or email, which
  /// the model is never told.
  final bool namedByContact;

  /// [label] as the model reads it; empty where it has only an id.
  String modelLabel(AssistantDoc doc) => namedByContact ? number : label(doc);

  /// Archived, and not deleted.
  final bool isArchived;

  /// An invoice the server charges to its client's saved card on its own, so
  /// long as it isn't archived (`AutoBillCron`, `PaymentSchedule`).
  final bool autoBills;

  /// Set to auto-bill, which a draft isn't until it is sent.
  final bool autoBillOn;

  /// A task's, as the server stores it, and how long it is planned to take.
  final String timeLog;
  final int estimatedSeconds;

  /// The entry the server starts after, or stops.
  TimeEntry? get lastEntry => assistantLastEntry(timeLog);

  /// A task whose timer is on.
  bool get isRunning => lastEntry?.isRunning ?? false;

  /// The time worked on a task by [now], the billable part of it, or only what
  /// passed since its timer was started.
  Duration workedBy(DateTime now) =>
      workedDuration(TimeEntry.parseLog(timeLog), now: now, dueDate: dueDate);
  Duration billableBy(DateTime now) => workedDuration(
    [
      for (final e in TimeEntry.parseLog(timeLog))
        if (e.billable) e,
    ],
    now: now,
    dueDate: dueDate,
  );
  Duration runningBy(DateTime now) =>
      lastEntry?.durationUpTo(now) ?? Duration.zero;

  /// An invoice: 1 draft, 2 sent, 3 partial, 4 paid, 5 cancelled, 6 reversed.
  /// A quote: 1 draft, 2 sent, 3 approved, 4 converted, 5 rejected, 6
  /// cancelled, and -1 for one sent that has expired (`Quote::
  /// getStatusIdAttribute`). A payment: 1 pending, 2 cancelled, 3 failed, 4
  /// completed, 5 partly refunded, 6 refunded.
  final int statusId;

  /// Decimal strings, as the API sends them.
  final String amount;
  final String balance;
  final bool isDeleted;

  /// The server said it is locked against edits (it says so only when asked,
  /// `?is_locked=true`). Mark paid skips it, as the invoice menu does on the
  /// same flag; the device's own edit lock (`lock_invoices`) is deliberately
  /// not applied — the server marks a locked invoice paid, and that rule
  /// would skip every sent invoice where sent invoices lock.
  final bool isLocked;

  /// The invoice date, which `lock_invoices = end_of_month` reads.
  final Date? date;

  /// When it falls due (a reminder before then is flagged), or the last day
  /// a quote can be accepted.
  final Date? dueDate;

  /// A decimal string, as the API sends it.
  final String partial;
  final Date? partialDueDate;

  /// When each reminder went out. Set by the server's own reminder runs
  /// only (`touchReminder`), never by an email sent by hand, so this is the
  /// scheduler's count.
  final Date? reminder1Sent;
  final Date? reminder2Sent;
  final Date? reminder3Sent;

  /// The e-invoice filing's guid; null until the invoice was filed.
  final String? filedGuid;
  final String userId;
  final String assignedUserId;

  /// The contacts invited to it — whom an email goes to; null where that
  /// can't be told (a payment's receipt).
  final List<String>? contactIds;

  /// A payment's own currency, and the invoices it paid.
  final String currencyId;
  final List<String> paidInvoiceIds;

  /// A payment whose receipt is emailed, to [contactIds] ([withContacts]).
  final bool isReceipt;

  /// The invoice a quote was converted to; empty until it is.
  final String invoiceId;

  /// The products on its lines whose price and description the server
  /// overwrites when an invoice with these lines is saved, where the company
  /// updates products (`UpdateOrCreateProduct`).
  final Set<String> products;

  /// A line of it is a product, which an invoice takes out of stock
  /// (`AdjustProductInventory`).
  final bool hasProducts;

  /// A quote with items the client may choose and hasn't: they are no part
  /// of its total, nor of an invoice made from it.
  final bool hasOptionalLines;

  /// A quote already turned into an invoice.
  bool get isConverted => statusId == 4 || invoiceId.isNotEmpty;

  /// A quote past the last day it can be accepted
  /// (`Quote::hasLapsedValidUntil`), by [today]. The server's day is the
  /// client's, so on that one day it can judge it otherwise, and then refuses
  /// the change whole.
  bool hasLapsed(Date? today) {
    final until = dueDate;
    return statusId == -1 ||
        (until != null && today != null && until.compareTo(today) < 0);
  }

  bool get isDraft => statusId == 1;
  bool get isNegative => amount.trimLeft().startsWith('-');

  /// When what is owed now falls due: the partial's due date while a
  /// partial is set and dated (as the server's reminders read it), else the
  /// due date.
  Date? get payableBy =>
      (double.tryParse(partial) ?? 0) > 0 && partialDueDate != null
      ? partialDueDate
      : dueDate;

  /// The reminder it is due next by the scheduler's count: the first of 1 to
  /// 3 not yet sent, and never past 3.
  int get nextReminder => reminder1Sent == null
      ? 1
      : reminder2Sent == null
      ? 2
      : 3;

  /// Whether reminder [level] (1 to 3) already went out.
  bool hadReminder(int level) =>
      [reminder1Sent, reminder2Sent, reminder3Sent][level - 1] != null;
}

/// A flag of the API's, which some records store as it was typed.
bool assistantIsOn(Object? value) =>
    value == true || value == 1 || value == '1' || value == 'true';

/// The company and device facts a plan checks per record.
class AssistantPlanChecks {
  const AssistantPlanChecks({
    required this.mayEdit,
    required this.filesEInvoices,
    required this.isVerifactu,
    this.unsynced = const {},
    this.openInEditor = const {},
  });

  /// The server's edit rule for this user (`canEditRecord`); the server
  /// silently skips a record it fails.
  final bool Function(AssistantDocFacts record) mayEdit;

  /// The company files e-invoices (VeriFactu, or a Peppol sender): sending
  /// files the invoice with the tax authority. A quote is never filed.
  final bool filesEInvoices;

  /// VeriFactu: the server refuses to mark a negative invoice paid.
  final bool isVerifactu;

  /// Records with changes on this device that haven't synced (any outbox
  /// row, a failed one included, or a queued payment that touches them).
  final Set<String> unsynced;

  /// Records open in an editor, or with an unsaved draft.
  final Set<String> openInEditor;
}

/// A client contact, as an email card shows it.
class AssistantContact {
  const AssistantContact({
    required this.id,
    required this.name,
    required this.email,
    this.ccOnly = false,
    this.canReceive = true,
    this.isLocked = false,
    this.isPrimary = false,
    this.sendEmail = true,
  });

  final String id;
  final String name;
  final String email;

  /// Copied on an email to the client (`Client::cc_contacts`).
  final bool ccOnly;

  /// Not locked, and has an email: the server sends to it (a deleted
  /// contact is not among a client's contacts at all).
  final bool canReceive;

  /// Unsubscribed, or locked out of the portal: the server sends them no
  /// invoice or quote, but a payment's receipt all the same (`EmailPayment`).
  final bool isLocked;

  /// The client's main contact, and one its emails go to: which of them a
  /// payment's receipt goes to.
  final bool isPrimary;
  final bool sendEmail;

  String get label => name.isEmpty ? email : '$name <$email>';

  /// Reads one of `clients.show`'s `contacts`.
  factory AssistantContact.fromJson(Map<String, Object?> json) {
    final email = '${json['email'] ?? ''}'.trim();
    return AssistantContact(
      id: '${json['id'] ?? ''}',
      name: '${json['first_name'] ?? ''} ${json['last_name'] ?? ''}'.trim(),
      email: email,
      ccOnly: json['cc_only'] == true,
      canReceive: email.isNotEmpty && json['is_locked'] != true,
      isLocked: json['is_locked'] == true,
      isPrimary: json['is_primary'] == true,
      sendEmail: json['send_email'] != false,
    );
  }
}

/// Whom an email of [invoice] goes to: its invited contacts the server will
/// send to (`SendEmail`: an email, not locked, not deleted; a receipt,
/// `EmailPayment`: an email), from the client's contacts read with the plan.
/// Null when that is not known — the client wasn't read, or an invited contact
/// is not among its contacts — so nothing is ever skipped on a guess.
List<AssistantContact>? assistantRecipients(
  AssistantDocFacts invoice,
  Map<String, List<AssistantContact>> contacts,
) {
  final known = contacts[invoice.clientId];
  if (known == null) return null;
  final byId = {for (final c in known) c.id: c};
  final ids = invoice.contactIds;
  if (ids == null || ids.any((id) => !byId.containsKey(id))) return null;
  return [
    for (final id in ids)
      if (_isSent(invoice, byId[id]!)) byId[id]!,
  ];
}

bool _isSent(AssistantDocFacts doc, AssistantContact contact) =>
    doc.isReceipt ? contact.email.contains('@') : contact.canReceive;

/// Whom the server emails a payment's receipt to (`EmailPayment`), as contact
/// ids: the client's one main contact; or, where the client's settings send it
/// to all contacts ([toAll], `payment_email_all_contacts`) and it paid an
/// invoice, everyone invited to that invoice. [invited] are the contacts of
/// each invoice it paid. Empty for nobody, and null where it can't be told:
/// several invoices with other contacts (the server takes the first, in no
/// stated order), a contact not among the client's, or no one main contact.
List<String>? assistantReceiptContacts(
  List<AssistantContact> contacts, {
  required bool toAll,
  List<List<String>?> invited = const [],
}) {
  if (contacts.isEmpty) return const [];
  if (toAll && invited.isNotEmpty) {
    final byId = {for (final c in contacts) c.id: c};
    final each = <String, List<String>>{};
    for (final ids in invited) {
      if (ids == null || ids.any((id) => !byId.containsKey(id))) return null;
      final sent = [
        for (final id in ids)
          if (byId[id]!.sendEmail && byId[id]!.email.contains('@')) id,
      ];
      each[sent.join(',')] = sent;
    }
    return each.length == 1 ? each.values.single : null;
  }
  int rank(AssistantContact c) => (c.isPrimary ? 2 : 0) + (c.sendEmail ? 1 : 0);
  final best = contacts.map(rank).reduce((a, b) => a > b ? a : b);
  final first = contacts.where((c) => rank(c) == best).toList();
  return first.length == 1 ? [first.single.id] : null;
}

/// The client's cc-only contacts the server copies on an email of
/// [invoice] (`EmailDefaults::setCc`): at most 4, on the first invitation
/// only — so none when that one is not sent.
List<AssistantContact> assistantCc(
  AssistantDocFacts invoice,
  Map<String, List<AssistantContact>> contacts,
) {
  final known = contacts[invoice.clientId] ?? const <AssistantContact>[];
  final first = invoice.contactIds?.firstOrNull;
  final firstSent = known.any((c) => c.id == first && _isSent(invoice, c));
  if (!firstSent) return const [];
  return [
    for (final c in known)
      if (c.ccOnly && c.canReceive) c,
  ].take(4).toList();
}

enum AssistantBulkKind {
  markPaid,
  email,

  /// An email with a reminder template (`email_type: reminderN`), one
  /// level for the whole card ([AssistantBulkPlan.reminderLevel]).
  remind,

  /// A draft marked sent without an email (`mark_sent`): it gets its number
  /// and due date (a quote's: its valid until), and an invoice's amount joins
  /// the client's balance.
  markSent,

  /// A quote turned into a new draft invoice (`convert_to_invoice`).
  convert,

  /// A task's timer started, or stopped.
  start,
  stop,

  /// A record of any type archived, or an archived one brought back.
  archive,
  restore;

  bool get isTimer => this == start || this == stop;
  bool get isArchival => this == archive || this == restore;

  /// Whether it emails the client's contacts.
  bool get sendsEmail => this == email || this == remind;

  /// Whether a plan reads the records' clients too: whom an email goes to,
  /// and that the client a new invoice is for is still there.
  bool get readsClients => sendsEmail || this == convert;
}

/// What each bulk tool does, and to which document.
const Map<String, ({AssistantDoc doc, AssistantBulkKind kind})>
kAssistantBulkTools = {
  'mark_invoices_paid': (
    doc: AssistantDoc.invoice,
    kind: AssistantBulkKind.markPaid,
  ),
  'email_invoices': (doc: AssistantDoc.invoice, kind: AssistantBulkKind.email),
  'send_invoice_reminders': (
    doc: AssistantDoc.invoice,
    kind: AssistantBulkKind.remind,
  ),
  'mark_invoices_sent': (
    doc: AssistantDoc.invoice,
    kind: AssistantBulkKind.markSent,
  ),
  'email_quotes': (doc: AssistantDoc.quote, kind: AssistantBulkKind.email),
  'mark_quotes_sent': (
    doc: AssistantDoc.quote,
    kind: AssistantBulkKind.markSent,
  ),
  'convert_quotes': (doc: AssistantDoc.quote, kind: AssistantBulkKind.convert),
  'email_payment_receipts': (
    doc: AssistantDoc.payment,
    kind: AssistantBulkKind.email,
  ),
  'start_tasks': (doc: AssistantDoc.task, kind: AssistantBulkKind.start),
  'stop_tasks': (doc: AssistantDoc.task, kind: AssistantBulkKind.stop),
};

/// The bulk tools that take every type of record, one at a time: which is in
/// the call.
const Map<String, AssistantBulkKind> kAssistantArchiveTools = {
  'archive_records': AssistantBulkKind.archive,
  'restore_records': AssistantBulkKind.restore,
};

/// What [call], which the tool [name] maps to, does to which document; null for
/// a change that is not a bulk one.
({AssistantDoc doc, AssistantBulkKind kind})? assistantBulkOf(
  String name,
  McpCall call,
) {
  if (call.operation != 'bulk') return null;
  final archive = kAssistantArchiveTools[name];
  if (archive == null) return kAssistantBulkTools[name];
  final doc = AssistantDoc.ofTool(call.tool);
  return doc == null ? null : (doc: doc, kind: archive);
}

/// What archiving or restoring some of [doc] also does that a user may not
/// expect, as a copy-deck key; null for nothing. Automatic emails stop for an
/// archived client, invoice or quote (`ReminderJob`, `QuoteReminderJob`,
/// `RecurringInvoicesCron`), and start again with it; an invoice is still owed
/// and paid in the portal all the while. An archived client's invoices are
/// still charged to its saved card (`AutoBillCron` asks only whether the
/// invoice itself is archived).
String? assistantArchiveFlag(AssistantBulkPlan plan) {
  if (plan.isEmpty) return null;
  final archives = plan.kind == AssistantBulkKind.archive;
  final sent = plan.rows.where((r) => r.isSent).map((r) => r.record);
  // Sent, or paid in part.
  bool open(AssistantDocFacts r) => r.statusId == 2 || r.statusId == 3;
  return switch (plan.doc) {
    _ when !plan.kind.isArchival => null,
    AssistantDoc.client =>
      archives ? 'assistant_archive_client_cards' : 'assistant_restore_client',
    AssistantDoc.invoice when sent.any(open) =>
      archives ? 'assistant_archive_invoice' : 'assistant_restore_invoice',
    AssistantDoc.quote when sent.any((q) => q.statusId == 2) =>
      archives ? 'assistant_archive_quote' : 'assistant_restore_invoice',
    _ => null,
  };
}

/// Whether archiving [plan]'s invoices also stops their client's saved card
/// being charged for one.
bool assistantArchiveStopsCharges(AssistantBulkPlan plan) =>
    plan.kind == AssistantBulkKind.archive &&
    plan.doc == AssistantDoc.invoice &&
    plan.rows.any((r) => r.isSent && r.record.autoBills);

/// Whether Undo may refuse to take archiving [plan]'s records back, since
/// restoring one could charge a card: an invoice that auto-bills, and any
/// client, whose invoices aren't looked through for it.
bool assistantArchiveUndoMayCharge(AssistantBulkPlan plan) =>
    assistantArchiveStopsCharges(plan) ||
    (plan.kind == AssistantBulkKind.archive && plan.doc == AssistantDoc.client);

class AssistantPlanRow {
  const AssistantPlanRow(
    this.record, {
    this.skipReasonKey,
    this.warnings = const [],
    this.notes = const [],
  });
  final AssistantDocFacts record;

  /// Why it is left out, as a copy-deck key; null when it will be sent.
  final String? skipReasonKey;

  /// What the user should look at before it goes ahead, flagged rather than
  /// skipped because it is their call (a reminder before the due date, a
  /// quote the client rejected), and what is merely worth knowing (a quote
  /// not approved yet). Copy-deck keys.
  final List<String> warnings;
  final List<String> notes;

  /// A reminder for an invoice that falls due after today.
  bool get notDue => warnings.contains('assistant_not_due_yet');

  /// Sending it lets the server charge the client's saved card once it is due.
  bool get chargesOnceDue => warnings.contains('assistant_auto_bill_on');

  bool get isSent => skipReasonKey == null;
}

class AssistantBulkPlan {
  const AssistantBulkPlan(
    this.kind,
    this.rows, {
    this.doc = AssistantDoc.invoice,
    this.missing = const [],
    this.contacts = const {},
    this.reminderLevel,
    this.now,
  });
  final AssistantBulkKind kind;

  /// When it was read: a timer's time so far is told by it.
  final DateTime? now;

  /// What its rows are.
  final AssistantDoc doc;

  /// The reminder (1 to 3) a reminder card sends every invoice: the one the
  /// user asked for, else the lowest any invoice going ahead is due next
  /// ([AssistantDocFacts.nextReminder]); one bulk call sends one
  /// template. Null for the other kinds.
  final int? reminderLevel;

  /// The `email_type` a reminder card sends.
  String? get emailType =>
      reminderLevel == null ? null : 'reminder$reminderLevel';

  /// The template its records are emailed with, where the server renders that
  /// as it will send it (`TemplateEngine`); null for what emails nobody, and
  /// for a payment's receipt (docs/ai-assistant.md § Confirm cards).
  String? get previewTemplate => switch ((doc, kind)) {
    (AssistantDoc.invoice, AssistantBulkKind.email) => 'invoice',
    (AssistantDoc.invoice, AssistantBulkKind.remind) => emailType,
    (AssistantDoc.quote, AssistantBulkKind.email) => 'quote',
    _ => null,
  };

  /// An email's clients' contacts, read fresh with the records, by client.
  final Map<String, List<AssistantContact>> contacts;

  /// In the order the model listed them.
  final List<AssistantPlanRow> rows;

  /// Ids the fresh read could not find (deleted for good, or another
  /// company's).
  final List<String> missing;

  List<String> get sendIds => [
    for (final r in rows)
      if (r.isSent) r.record.id,
  ];

  bool get isEmpty => sendIds.isEmpty;
}

/// Decides, per record, whether [kind] goes ahead.
///
/// Mark paid mirrors the server's payable rule exactly
/// (`ActionsInvoice::invoicePayable`), because one invoice failing it makes
/// the server refuse the whole request.
///
/// A reminder sends [reminderLevel] when the user named one; otherwise the
/// lowest level an invoice going ahead is due next. [today] decides which
/// are flagged not yet due, and which quotes have expired. [deletedClients]
/// are those of the clients it read that are deleted, [hiddenClients] those
/// the user may not see. [now] is when a timer starts or stops, and [userId] the
/// user, whose own it usually is. [mayCharge] are the records whose restoring
/// could charge a client's saved card.
AssistantBulkPlan planBulk(
  AssistantBulkKind kind,
  List<String> requestedIds,
  Map<String, AssistantDocFacts> fresh,
  AssistantPlanChecks checks, {
  AssistantDoc doc = AssistantDoc.invoice,
  Map<String, List<AssistantContact>> contacts = const {},
  Set<String> deletedClients = const {},
  Set<String> hiddenClients = const {},
  Set<String> mayCharge = const {},
  int? reminderLevel,
  Date? today,
  DateTime? now,
  String? userId,
}) {
  final rows = <AssistantPlanRow>[];
  final missing = <String>[];
  for (final id in requestedIds) {
    final record = fresh[id];
    if (record == null) {
      missing.add(id);
      continue;
    }
    final (:warnings, :notes) = _remarks(doc, kind, record, today, userId);
    rows.add(
      AssistantPlanRow(
        record,
        skipReasonKey:
            switch (doc) {
              _ when kind.isArchival => _skipArchive(
                kind,
                doc,
                record,
                checks,
                mayCharge,
              ),
              AssistantDoc.invoice => _skipInvoice(
                kind,
                record,
                checks,
                contacts,
              ),
              AssistantDoc.quote => _skipQuote(
                kind,
                record,
                checks,
                contacts,
                today,
              ),
              AssistantDoc.payment => _skipPayment(
                kind,
                record,
                checks,
                contacts,
              ),
              AssistantDoc.task => _skipTask(kind, record, checks, now),
              // Only added, or archived.
              AssistantDoc.recurringInvoice ||
              AssistantDoc.client ||
              AssistantDoc.product ||
              AssistantDoc.vendor ||
              AssistantDoc.expense ||
              AssistantDoc.project => doc.noEditKey,
            } ??
            _skipAny(record, checks, deletedClients, hiddenClients),
        warnings: warnings,
        notes: notes,
      ),
    );
  }
  int? level;
  if (kind == AssistantBulkKind.remind) {
    level = reminderLevel;
    if (level == null) {
      for (final r in rows) {
        if (!r.isSent) continue;
        final next = r.record.nextReminder;
        if (level == null || next < level) level = next;
      }
      level ??= 1;
    }
  }
  return AssistantBulkPlan(
    kind,
    rows,
    doc: doc,
    missing: missing,
    contacts: contacts,
    reminderLevel: level,
    now: now,
  );
}

/// Why a record is not archived, or not restored.
String? _skipArchive(
  AssistantBulkKind kind,
  AssistantDoc doc,
  AssistantDocFacts r,
  AssistantPlanChecks c,
  Set<String> mayCharge,
) {
  if (kind == AssistantBulkKind.archive) {
    if (r.isDeleted) return 'assistant_skip_deleted';
    if (r.isArchived) return 'assistant_skip_archived';
    // Its timer would run on, out of sight.
    if (doc == AssistantDoc.task && r.isRunning) {
      return 'assistant_task_stop_first';
    }
  } else {
    // The server's restore brings a deleted record back too, and undoes what
    // deleting it did: never from here.
    if (r.isDeleted) return 'assistant_restore_deleted';
    if (!r.isArchived) return 'assistant_skip_not_archived';
  }
  if (!c.mayEdit(r)) return doc.noEditKey;
  // The assistant never charges a card, nor sets off what would.
  return kind == AssistantBulkKind.restore && mayCharge.contains(r.id)
      ? 'assistant_restore_charges'
      : null;
}

/// Why a task's timer is not started, or not stopped. The server answers 200
/// for one it leaves alone, and starts one the app itself would not.
String? _skipTask(
  AssistantBulkKind kind,
  AssistantDocFacts t,
  AssistantPlanChecks c,
  DateTime? now,
) {
  if (t.isDeleted) return 'assistant_skip_deleted';
  switch (kind) {
    case AssistantBulkKind.start:
      if (t.isArchived) return 'assistant_task_archived';
      if (t.invoiceId.isNotEmpty) return 'assistant_task_invoiced';
      if (t.isRunning) return 'assistant_task_running';
      // Time booked ahead, or rounded up past now: the server would start an
      // entry over it, and then refuse every later save of the task
      // (docs/task-scheduling.md). Its own screen knows what to do with it.
      final plan = planTaskStart(
        TimeEntry.parseLog(t.timeLog),
        now: now ?? DateTime.now(),
        dueDate: t.dueDate,
        estimatedSeconds: t.estimatedSeconds,
      );
      if (plan.outcome != TaskStartOutcome.append) {
        return 'assistant_task_booked';
      }
    case AssistantBulkKind.stop:
      if (!t.isRunning) return 'assistant_task_not_running';
    default:
      return 'assistant_skip_not_found';
  }
  return c.mayEdit(t) ? null : AssistantDoc.task.noEditKey;
}

/// Why a record the server would take is left out all the same: nothing is
/// sent to or made for a deleted client, nor for one the user may not see (the
/// card can't say whom it reaches), and a change the user is making on this
/// device is never raced.
String? _skipAny(
  AssistantDocFacts record,
  AssistantPlanChecks c,
  Set<String> deletedClients,
  Set<String> hiddenClients,
) {
  if (hiddenClients.contains(record.clientId)) {
    return 'assistant_skip_client_hidden';
  }
  if (deletedClients.contains(record.clientId)) {
    return 'assistant_client_archived';
  }
  if (c.unsynced.contains(record.id)) return 'assistant_unsynced';
  if (c.openInEditor.contains(record.id)) return 'assistant_open_editor';
  return null;
}

/// What to say about a record going ahead.
({List<String> warnings, List<String> notes}) _remarks(
  AssistantDoc doc,
  AssistantBulkKind kind,
  AssistantDocFacts record,
  Date? today,
  String? userId,
) {
  // Whom a task is for, or, for nobody, who added it.
  final owner = record.assignedUserId.isEmpty
      ? record.userId
      : record.assignedUserId;
  final due = record.payableBy;
  final converts = kind == AssistantBulkKind.convert;
  final quote = doc == AssistantDoc.quote;
  return (
    warnings: [
      if (kind == AssistantBulkKind.remind &&
          today != null &&
          due != null &&
          due.compareTo(today) > 0)
        'assistant_not_due_yet',
      // A draft is never charged (`AutoBillCron`): sending it is what lets the
      // server charge it later. One already sent changes nothing.
      if (doc == AssistantDoc.invoice &&
          (kind.sendsEmail || kind == AssistantBulkKind.markSent) &&
          record.isDraft &&
          record.autoBillOn &&
          (num.tryParse(record.amount) ?? 0) > 0)
        'assistant_auto_bill_on',
      // The client turned it down, and can't accept it any more.
      if (quote && record.statusId == 5) 'assistant_quote_rejected',
      if (converts && record.hasOptionalLines) 'assistant_quote_options',
      if (doc == AssistantDoc.payment && record.statusId == 5)
        'assistant_payment_part_refunded',
      // "My timer" is never a colleague's by mistake.
      if (kind.isTimer && owner.isNotEmpty && userId != null && owner != userId)
        'assistant_task_not_yours',
    ],
    notes: [
      if (converts && record.isDraft) 'assistant_quote_never_sent',
      if (converts && record.statusId == 2) 'assistant_quote_unapproved',
      if (quote && kind.sendsEmail && record.statusId == 3)
        'assistant_quote_approved',
    ],
  );
}

/// Why a quote is left out, by the quote menu's rules, which are the
/// server's. One quote the server won't take makes it refuse the request
/// whole (`BulkActionQuoteRequest`, `ConvertableQuoteRule`).
String? _skipQuote(
  AssistantBulkKind kind,
  AssistantDocFacts q,
  AssistantPlanChecks c,
  Map<String, List<AssistantContact>> contacts,
  Date? today,
) {
  if (q.isDeleted) return 'assistant_skip_deleted';
  // Never a second invoice; and what its client is owed an email of now is
  // the invoice.
  if (q.isConverted) return 'assistant_quote_converted';
  if (q.statusId == 6) return 'assistant_skip_cancelled';
  switch (kind) {
    case AssistantBulkKind.markSent:
      // `Quote\MarkSent` changes only a draft, and answers 200 for the rest.
      if (!q.isDraft) return 'assistant_skip_already_sent';
      if (q.hasLapsed(today)) return 'assistant_quote_expired';
    case AssistantBulkKind.convert:
      // What the client approved (or rejected) can't expire any more.
      if (q.statusId != 3 && q.statusId != 5 && q.hasLapsed(today)) {
        return 'assistant_quote_expired';
      }
    default:
      // Not emailed past its date whatever its status: the server refuses it.
      if (q.hasLapsed(today)) return 'assistant_quote_expired';
  }
  if (!c.mayEdit(q)) return AssistantDoc.quote.noEditKey;
  // Nobody to send it to: the server would only mark it sent.
  if (kind.sendsEmail && (assistantRecipients(q, contacts)?.isEmpty ?? false)) {
    return 'assistant_skip_no_contact';
  }
  return null;
}

/// Why a payment is left out. The server emails the receipt of any payment the
/// user may edit, whatever became of it, so this is the app's own rule: a
/// receipt is for money received and not given back.
String? _skipPayment(
  AssistantBulkKind kind,
  AssistantDocFacts p,
  AssistantPlanChecks c,
  Map<String, List<AssistantContact>> contacts,
) {
  // Its one change.
  if (kind != AssistantBulkKind.email) return 'assistant_skip_not_found';
  if (p.isDeleted) return 'assistant_skip_deleted';
  switch (p.statusId) {
    case 4 || 5:
      break;
    case 2:
      return 'assistant_skip_cancelled';
    case 3:
      return 'assistant_payment_failed';
    case 6:
      return 'assistant_payment_refunded';
    default:
      return 'assistant_payment_pending';
  }
  if (!c.mayEdit(p)) return AssistantDoc.payment.noEditKey;
  if (assistantRecipients(p, contacts)?.isEmpty ?? false) {
    return 'assistant_receipt_no_recipient';
  }
  return null;
}

String? _skipInvoice(
  AssistantBulkKind kind,
  AssistantDocFacts i,
  AssistantPlanChecks c,
  Map<String, List<AssistantContact>> contacts,
) {
  if (i.isDeleted) return 'assistant_skip_deleted';
  if (i.statusId == 5) return 'assistant_skip_cancelled';
  if (i.statusId == 6) return 'assistant_skip_reversed';
  switch (kind) {
    case AssistantBulkKind.markPaid:
      if (i.statusId == 4) return 'assistant_skip_paid';
      if (c.isVerifactu && i.isNegative) return 'assistant_einvoice_skip';
      if (i.statusId < 1 || i.statusId > 3) return 'assistant_skip_paid';
      if (!c.mayEdit(i)) return 'assistant_skip_no_permission';
      if (i.isLocked) {
        return 'assistant_skip_locked';
      }
      // Marking a draft paid sends it without filing it.
      if (c.filesEInvoices && i.isDraft) return 'assistant_einvoice_skip';
    case AssistantBulkKind.email:
      if (!c.mayEdit(i)) return 'assistant_skip_no_permission';
      // Every email files an unfiled invoice with the tax authority.
      if (c.filesEInvoices && i.filedGuid == null) {
        return 'assistant_einvoice_skip';
      }
      // Nobody to send it to: the server would only mark it sent.
      if (assistantRecipients(i, contacts)?.isEmpty ?? false) {
        return 'assistant_skip_no_contact';
      }
    case AssistantBulkKind.remind:
      if (i.statusId == 4) return 'assistant_skip_paid';
      // Never sent: there is nothing to remind about yet (the server would
      // mark it sent and send a reminder for an invoice the client never
      // got). It is emailed instead.
      if (i.isDraft) return 'assistant_skip_reminder_draft';
      if (i.statusId < 2 || i.statusId > 3) return 'assistant_skip_paid';
      if (!c.mayEdit(i)) return 'assistant_skip_no_permission';
      if (c.filesEInvoices && i.filedGuid == null) {
        return 'assistant_einvoice_skip';
      }
      if (assistantRecipients(i, contacts)?.isEmpty ?? false) {
        return 'assistant_skip_no_contact';
      }
    case AssistantBulkKind.markSent:
      // The server changes only a draft (`MarkSent` claims `status_id = 1`)
      // and answers 200 for the rest, as the invoice menu offers it only
      // on a draft.
      if (!i.isDraft) return 'assistant_skip_already_sent';
      if (!c.mayEdit(i)) return 'assistant_skip_no_permission';
      // Marking sent files an unfiled invoice (`EVENT_SENT_INVOICE`), and
      // a draft never is.
      if (c.filesEInvoices && i.filedGuid == null) {
        return 'assistant_einvoice_skip';
      }
    // A quote's, and a task's; an archive has its own rules.
    case AssistantBulkKind.convert ||
        AssistantBulkKind.start ||
        AssistantBulkKind.stop ||
        AssistantBulkKind.archive ||
        AssistantBulkKind.restore:
      return 'assistant_skip_not_found';
  }
  return null;
}

/// How each record a bulk change sent came out.
typedef AssistantBulkSettlement = ({
  List<String> executed,
  List<String> skipped,
  List<String> unknown,
});

/// Settles the records [sent] for [plan] from how they read now
/// ([after]; a record missing from it is unknown).
///
/// [answered] is true when the server answered the request: it answers 200
/// even when it silently skipped a record the user can't edit, so one that
/// still reads unchanged was skipped. When the answer was lost, nothing
/// unchanged is called skipped (the request may still be running), and no
/// email is confirmed: a record that was already sent reads the same either
/// way, and a draft that is now sent was only marked so.
AssistantBulkSettlement settleBulk(
  AssistantBulkPlan plan,
  List<String> sent,
  Map<String, AssistantDocFacts> after, {
  required bool answered,
}) {
  final before = {for (final r in plan.rows) r.record.id: r.record};
  final executed = <String>[];
  final skipped = <String>[];
  final unknown = <String>[];
  for (final id in sent) {
    final now = after[id];
    if (now == null) {
      unknown.add(id);
      continue;
    }
    final bool done;
    final bool provable;
    switch (plan.kind) {
      case AssistantBulkKind.markPaid:
        done = now.statusId == 4;
        provable = true;
      case AssistantBulkKind.markSent:
        // Only drafts are sent, and one marked sent is no longer a draft:
        // a lost answer settles from the read too.
        done = !now.isDraft && !now.isDeleted;
        provable = true;
      case AssistantBulkKind.convert:
        // Only quotes with no invoice are sent, and one converted names its
        // invoice: a lost answer settles from the read too, and is never
        // sent again.
        done = now.isConverted;
        provable = true;
      // Only tasks not running are started, and only running ones stopped;
      // likewise what is archived and restored.
      case AssistantBulkKind.start:
        done = now.isRunning;
        provable = true;
      case AssistantBulkKind.stop:
        done = !now.isRunning;
        provable = true;
      case AssistantBulkKind.archive:
        done = now.isArchived && !now.isDeleted;
        provable = true;
      case AssistantBulkKind.restore:
        done = !now.isArchived && !now.isDeleted;
        provable = true;
      case AssistantBulkKind.email || AssistantBulkKind.remind:
        // Only the answer confirms it. A reminder sent by hand leaves no mark
        // on the invoice (the server records `reminderN_sent` only on its own
        // runs), and a draft is marked sent before its email goes out.
        final wasDraft = before[id]?.isDraft ?? false;
        done = answered && !now.isDeleted && !(wasDraft && now.isDraft);
        provable = answered;
    }
    if (done) {
      executed.add(id);
    } else if (answered && provable) {
      skipped.add(id);
    } else {
      unknown.add(id);
    }
  }
  return (executed: executed, skipped: skipped, unknown: unknown);
}
