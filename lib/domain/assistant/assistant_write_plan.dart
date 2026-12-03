/// What a bulk change (mark paid, email) will do to each invoice, decided
/// from a fresh read (docs/ai-assistant.md § Writes). Pure: the app supplies
/// the facts and its own checks; the card shows the plan and the runner
/// sends only [AssistantBulkPlan.sendIds].
library;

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

  /// The e-invoice filing's guid; null until the invoice was filed.
  final String? filedGuid;
  final String userId;
  final String assignedUserId;

  /// The contacts invited to it — whom an email goes to.
  final List<String> contactIds;

  bool get isDraft => statusId == 1;
  bool get isNegative => amount.trimLeft().startsWith('-');
}

/// The company and device facts a plan checks per invoice.
class AssistantPlanChecks {
  const AssistantPlanChecks({
    required this.mayEdit,
    required this.filesEInvoices,
    required this.isVerifactu,
    this.unsynced = const {},
    this.openInEditor = const {},
    this.contacts = const {},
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

  /// The clients' contacts, by client id, from this device's records; a
  /// client missing here is not checked for recipients.
  final Map<String, List<AssistantContact>> contacts;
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

  /// Copied on every email to the client (hosted Pro, or self-hosted).
  final bool ccOnly;

  /// Not deleted, not locked, and has an email: the server sends to it.
  final bool canReceive;

  String get label => name.isEmpty ? email : '$name <$email>';
}

/// Whom an email of [invoice] goes to: its invited contacts the server will
/// send to (`SendEmail`: an email, not locked, not deleted). Null when this
/// device doesn't have the client's contacts.
List<AssistantContact>? assistantRecipients(
  AssistantInvoiceFacts invoice,
  Map<String, List<AssistantContact>> contacts,
) {
  final known = contacts[invoice.clientId];
  if (known == null) return null;
  final invited = invoice.contactIds.toSet();
  return [
    for (final c in known)
      if (c.canReceive && invited.contains(c.id)) c,
  ];
}

/// The client's cc-only contacts the server copies on an email.
List<AssistantContact> assistantCc(
  String clientId,
  Map<String, List<AssistantContact>> contacts,
) => [
  for (final c in contacts[clientId] ?? const <AssistantContact>[])
    if (c.ccOnly && c.canReceive) c,
];

enum AssistantBulkKind { markPaid, email }

class AssistantPlanRow {
  const AssistantPlanRow(this.invoice, {this.skipReasonKey});
  final AssistantInvoiceFacts invoice;

  /// Why it is left out, as a copy-deck key; null when it will be sent.
  final String? skipReasonKey;

  bool get isSent => skipReasonKey == null;
}

class AssistantBulkPlan {
  const AssistantBulkPlan(this.kind, this.rows, {this.missing = const []});
  final AssistantBulkKind kind;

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
AssistantBulkPlan planBulk(
  AssistantBulkKind kind,
  List<String> requestedIds,
  Map<String, AssistantInvoiceFacts> fresh,
  AssistantPlanChecks checks,
) {
  final rows = <AssistantPlanRow>[];
  final missing = <String>[];
  for (final id in requestedIds) {
    final invoice = fresh[id];
    if (invoice == null) {
      missing.add(id);
      continue;
    }
    rows.add(
      AssistantPlanRow(invoice, skipReasonKey: _skip(kind, invoice, checks)),
    );
  }
  return AssistantBulkPlan(kind, rows, missing: missing);
}

String? _skip(
  AssistantBulkKind kind,
  AssistantInvoiceFacts i,
  AssistantPlanChecks c,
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
      // Marking a draft paid sends it without filing it.
      if (c.filesEInvoices && i.isDraft) return 'assistant_einvoice_skip';
    case AssistantBulkKind.email:
      if (!c.mayEdit(i)) return 'assistant_skip_no_permission';
      // Every email files an unfiled invoice with the tax authority.
      if (c.filesEInvoices && i.filedGuid == null) {
        return 'assistant_einvoice_skip';
      }
      // Nobody to send it to: the server would only mark it sent.
      if (assistantRecipients(i, c.contacts)?.isEmpty ?? false) {
        return 'assistant_skip_no_recipient';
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
      case AssistantBulkKind.email:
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
