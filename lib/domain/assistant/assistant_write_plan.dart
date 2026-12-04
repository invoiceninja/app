/// What a bulk change (mark paid, email, reminder, mark sent) will do to
/// each invoice, decided from a fresh read (docs/ai-assistant.md § Writes).
/// Pure: the app supplies the facts and its own checks; the card shows the
/// plan and the runner sends only [AssistantBulkPlan.sendIds].
library;

import 'package:admin/data/models/value/date.dart';

/// The fields of an invoice a plan reads, from the API's JSON.
class AssistantInvoiceFacts {
  const AssistantInvoiceFacts({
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
  });

  /// Reads `invoices.show`'s `data` (or one row of an index).
  factory AssistantInvoiceFacts.fromJson(Map<String, Object?> json) {
    final backup = json['backup'];
    final guid = backup is Map ? backup['guid'] : null;
    final invitations = json['invitations'];
    return AssistantInvoiceFacts(
      id: '${json['id'] ?? ''}',
      number: '${json['number'] ?? ''}',
      clientId: '${json['client_id'] ?? ''}',
      statusId: int.tryParse('${json['status_id'] ?? ''}') ?? 0,
      amount: '${json['amount'] ?? 0}',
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
    );
  }

  final String id;
  final String number;
  final String clientId;

  /// 1 draft, 2 sent, 3 partial, 4 paid, 5 cancelled, 6 reversed.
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

  /// When it falls due: a reminder before then is flagged.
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

  /// The contacts invited to it — whom an email goes to.
  final List<String> contactIds;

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

/// The company and device facts a plan checks per invoice.
class AssistantPlanChecks {
  const AssistantPlanChecks({
    required this.mayEdit,
    required this.filesEInvoices,
    required this.isVerifactu,
    this.unsynced = const {},
    this.openInEditor = const {},
  });

  /// The server's edit rule for this user (`mayEditInvoice`); the server
  /// silently skips an invoice it fails.
  final bool Function(AssistantInvoiceFacts invoice) mayEdit;

  /// The company files e-invoices (VeriFactu, or a Peppol sender): sending
  /// files the invoice with the tax authority.
  final bool filesEInvoices;

  /// VeriFactu: the server refuses to mark a negative invoice paid.
  final bool isVerifactu;

  /// Invoices with changes on this device that haven't synced (any outbox
  /// row, a failed one included, or a queued payment that touches them).
  final Set<String> unsynced;

  /// Invoices open in an editor, or with an unsaved draft.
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
  });

  final String id;
  final String name;
  final String email;

  /// Copied on an email to the client (`Client::cc_contacts`).
  final bool ccOnly;

  /// Not locked, and has an email: the server sends to it (a deleted
  /// contact is not among a client's contacts at all).
  final bool canReceive;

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
    );
  }
}

/// Whom an email of [invoice] goes to: its invited contacts the server will
/// send to (`SendEmail`: an email, not locked, not deleted), from the
/// client's contacts read with the plan. Null when that is not known — the
/// client wasn't read, or an invited contact is not among its contacts —
/// so nothing is ever skipped on a guess.
List<AssistantContact>? assistantRecipients(
  AssistantInvoiceFacts invoice,
  Map<String, List<AssistantContact>> contacts,
) {
  final known = contacts[invoice.clientId];
  if (known == null) return null;
  final byId = {for (final c in known) c.id: c};
  if (invoice.contactIds.any((id) => !byId.containsKey(id))) return null;
  return [
    for (final id in invoice.contactIds)
      if (byId[id]!.canReceive) byId[id]!,
  ];
}

/// The client's cc-only contacts the server copies on an email of
/// [invoice] (`EmailDefaults::setCc`): at most 4, on the first invitation
/// only — so none when that one is not sent.
List<AssistantContact> assistantCc(
  AssistantInvoiceFacts invoice,
  Map<String, List<AssistantContact>> contacts,
) {
  final known = contacts[invoice.clientId] ?? const <AssistantContact>[];
  final first = invoice.contactIds.firstOrNull;
  final firstSent = known.any((c) => c.id == first && c.canReceive);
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
  /// and due date, and its amount joins the client's balance.
  markSent;

  /// Whether it emails the client's contacts.
  bool get sendsEmail => this == email || this == remind;
}

class AssistantPlanRow {
  const AssistantPlanRow(
    this.invoice, {
    this.skipReasonKey,
    this.notDue = false,
  });
  final AssistantInvoiceFacts invoice;

  /// Why it is left out, as a copy-deck key; null when it will be sent.
  final String? skipReasonKey;

  /// A reminder for an invoice that falls due after today: flagged, not
  /// skipped (a reminder before the due date is the user's call).
  final bool notDue;

  bool get isSent => skipReasonKey == null;
}

class AssistantBulkPlan {
  const AssistantBulkPlan(
    this.kind,
    this.rows, {
    this.missing = const [],
    this.contacts = const {},
    this.reminderLevel,
  });
  final AssistantBulkKind kind;

  /// The reminder (1 to 3) a reminder card sends every invoice: the one the
  /// user asked for, else the lowest any invoice going ahead is due next
  /// ([AssistantInvoiceFacts.nextReminder]); one bulk call sends one
  /// template. Null for the other kinds.
  final int? reminderLevel;

  /// The `email_type` a reminder card sends.
  String? get emailType =>
      reminderLevel == null ? null : 'reminder$reminderLevel';

  /// An email's clients' contacts, read fresh with the invoices, by client.
  final Map<String, List<AssistantContact>> contacts;

  /// In the order the model listed them.
  final List<AssistantPlanRow> rows;

  /// Ids the fresh read could not find (deleted for good, or another
  /// company's).
  final List<String> missing;

  List<String> get sendIds => [
    for (final r in rows)
      if (r.isSent) r.invoice.id,
  ];

  bool get isEmpty => sendIds.isEmpty;
}

/// Decides, per invoice, whether [kind] goes ahead.
///
/// Mark paid mirrors the server's payable rule exactly
/// (`ActionsInvoice::invoicePayable`), because one invoice failing it makes
/// the server refuse the whole request.
///
/// A reminder sends [reminderLevel] when the user named one; otherwise the
/// lowest level an invoice going ahead is due next. [today] decides which
/// are flagged not yet due.
AssistantBulkPlan planBulk(
  AssistantBulkKind kind,
  List<String> requestedIds,
  Map<String, AssistantInvoiceFacts> fresh,
  AssistantPlanChecks checks, {
  Map<String, List<AssistantContact>> contacts = const {},
  int? reminderLevel,
  Date? today,
}) {
  final rows = <AssistantPlanRow>[];
  final missing = <String>[];
  for (final id in requestedIds) {
    final invoice = fresh[id];
    if (invoice == null) {
      missing.add(id);
      continue;
    }
    final due = invoice.payableBy;
    rows.add(
      AssistantPlanRow(
        invoice,
        skipReasonKey: _skip(kind, invoice, checks, contacts),
        notDue:
            kind == AssistantBulkKind.remind &&
            today != null &&
            due != null &&
            due.compareTo(today) > 0,
      ),
    );
  }
  int? level;
  if (kind == AssistantBulkKind.remind) {
    level = reminderLevel;
    if (level == null) {
      for (final r in rows) {
        if (!r.isSent) continue;
        final next = r.invoice.nextReminder;
        if (level == null || next < level) level = next;
      }
      level ??= 1;
    }
  }
  return AssistantBulkPlan(
    kind,
    rows,
    missing: missing,
    contacts: contacts,
    reminderLevel: level,
  );
}

String? _skip(
  AssistantBulkKind kind,
  AssistantInvoiceFacts i,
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
        return 'assistant_skip_no_recipient';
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
        return 'assistant_skip_no_recipient';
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
  }
  if (c.unsynced.contains(i.id)) return 'assistant_unsynced';
  if (c.openInEditor.contains(i.id)) return 'assistant_open_editor';
  return null;
}

/// How each invoice a bulk change sent came out.
typedef AssistantBulkSettlement = ({
  List<String> executed,
  List<String> skipped,
  List<String> unknown,
});

/// Settles the invoices [sent] for [plan] from how they read now
/// ([after]; an invoice missing from it is unknown).
///
/// [answered] is true when the server answered the request: it answers 200
/// even when it silently skipped an invoice the user can't edit, so one that
/// still reads unchanged was skipped. When the answer was lost, nothing
/// unchanged is called skipped (the request may still be running), and an
/// email is confirmed only where it left a mark — a draft that is now sent;
/// an invoice that was already sent reads the same either way.
AssistantBulkSettlement settleBulk(
  AssistantBulkPlan plan,
  List<String> sent,
  Map<String, AssistantInvoiceFacts> after, {
  required bool answered,
}) {
  final before = {for (final r in plan.rows) r.invoice.id: r.invoice};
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
      case AssistantBulkKind.email || AssistantBulkKind.remind:
        // A reminder sent by hand leaves no mark on the invoice (the server
        // records `reminderN_sent` only on its own runs), and none goes to
        // a draft: only the answer confirms it.
        final wasDraft = before[id]?.isDraft ?? false;
        // An email marks a draft sent first.
        done = !now.isDeleted && (wasDraft ? !now.isDraft : answered);
        provable = wasDraft || answered;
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
