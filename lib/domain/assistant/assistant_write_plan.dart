/// What a bulk change (mark paid, email) will do to each invoice, decided
/// from a fresh read (docs/ai-assistant.md § Writes). Pure: the app supplies
/// the facts and its own checks; the card shows the plan and the runner
/// sends only [AssistantBulkPlan.sendIds].
library;

import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/invoice_lock.dart';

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

  /// The server said it is locked against edits. It says so only when asked
  /// (`?is_locked=true`), so this is usually false; the plan's
  /// [AssistantPlanChecks.locked] carries the device's own answer.
  final bool isLocked;

  /// The invoice date, which `lock_invoices = end_of_month` reads.
  final Date? date;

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
    this.locked = const {},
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

  /// Invoices locked against edits by this device's rule
  /// ([assistantLockedAmong]): the app's own Mark paid refuses them, since
  /// the payment it records is an edit.
  final Set<String> locked;
}

/// Whether [invoice] is locked against edits, by the rule the invoice screen
/// applies (`invoiceLockReason`): the resolved `lock_invoices` setting, with
/// VeriFactu locking sent invoices when it is off, ORed with the server's
/// own flag.
bool assistantInvoiceLocked(
  AssistantInvoiceFacts invoice, {
  required String? lockInvoices,
  required bool veriFactu,
  Date? today,
}) =>
    invoice.isLocked ||
    isInvoiceLockedBy(
      invoice: Invoice.fromApi(
        InvoiceApi(
          id: invoice.id,
          clientId: invoice.clientId,
          statusId: '${invoice.statusId}',
          date: invoice.date?.toIso() ?? '',
        ),
      ),
      lockInvoicesSetting: lockInvoices,
      veriFactuActive: veriFactu,
      today: today,
    );

/// The ids among [invoices] that are locked against edits, each by its
/// client's resolved settings ([resolve]: client → group → company, read
/// once per client) — the same two keys `resolveInvoiceLockReason` reads.
Future<Set<String>> assistantLockedAmong(
  List<AssistantInvoiceFacts> invoices,
  Future<Map<String, dynamic>> Function(String? clientId) resolve, {
  Date? today,
}) async {
  final settings = <String, Map<String, dynamic>>{};
  final out = <String>{};
  for (final i in invoices) {
    final s = settings[i.clientId] ??= await resolve(
      i.clientId.isEmpty ? null : i.clientId,
    );
    final lock = s['lock_invoices'];
    if (assistantInvoiceLocked(
      i,
      lockInvoices: lock is String ? lock : null,
      veriFactu: s['e_invoice_type'] == 'VERIFACTU',
      today: today,
    )) {
      out.add(i.id);
    }
  }
  return out;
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

enum AssistantBulkKind { markPaid, email }

class AssistantPlanRow {
  const AssistantPlanRow(this.invoice, {this.skipReasonKey});
  final AssistantInvoiceFacts invoice;

  /// Why it is left out, as a copy-deck key; null when it will be sent.
  final String? skipReasonKey;

  bool get isSent => skipReasonKey == null;
}

class AssistantBulkPlan {
  const AssistantBulkPlan(
    this.kind,
    this.rows, {
    this.missing = const [],
    this.contacts = const {},
  });
  final AssistantBulkKind kind;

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
AssistantBulkPlan planBulk(
  AssistantBulkKind kind,
  List<String> requestedIds,
  Map<String, AssistantInvoiceFacts> fresh,
  AssistantPlanChecks checks, {
  Map<String, List<AssistantContact>> contacts = const {},
}) {
  final rows = <AssistantPlanRow>[];
  final missing = <String>[];
  for (final id in requestedIds) {
    final invoice = fresh[id];
    if (invoice == null) {
      missing.add(id);
      continue;
    }
    rows.add(
      AssistantPlanRow(
        invoice,
        skipReasonKey: _skip(kind, invoice, checks, contacts),
      ),
    );
  }
  return AssistantBulkPlan(kind, rows, missing: missing, contacts: contacts);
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
      if (i.isLocked || c.locked.contains(i.id)) {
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
