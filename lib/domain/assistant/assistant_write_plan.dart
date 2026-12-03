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
    required this.isLocked,
  });

  /// Reads `invoices.show`'s `data` (or one row of an index).
  factory AssistantInvoiceFacts.fromJson(Map<String, Object?> json) {
    final backup = json['backup'];
    final guid = backup is Map ? backup['guid'] : null;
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
      isLocked: json['is_locked'] == true,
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

  /// VeriFactu lock: no edits (a mark paid's payment is one).
  final bool isLocked;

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
      if (i.isLocked) return 'assistant_skip_locked';
      // Marking a draft paid sends it without filing it.
      if (c.filesEInvoices && i.isDraft) return 'assistant_einvoice_skip';
    case AssistantBulkKind.email:
      if (!c.mayEdit(i)) return 'assistant_skip_no_permission';
      // Every email files an unfiled invoice with the tax authority.
      if (c.filesEInvoices && i.filedGuid == null) {
        return 'assistant_einvoice_skip';
      }
  }
  if (c.unsynced.contains(i.id)) return 'assistant_unsynced';
  if (c.openInEditor.contains(i.id)) return 'assistant_open_editor';
  return null;
}

/// After the server answered a bulk [plan]: the invoices it changed, read
/// from the invoices it returned. The server answers 200 even when it
/// skipped an invoice the user can't edit, so each is checked.
({List<String> executed, List<String> skipped}) settleBulk(
  AssistantBulkPlan plan,
  Map<String, AssistantInvoiceFacts> returned,
) {
  final executed = <String>[];
  final skipped = <String>[];
  for (final id in plan.sendIds) {
    final after = returned[id];
    final done = switch (plan.kind) {
      AssistantBulkKind.markPaid => after?.statusId == 4,
      // An email marks a draft sent first; a sent invoice keeps its status.
      AssistantBulkKind.email =>
        after != null && !after.isDraft && !after.isDeleted,
    };
    (done ? executed : skipped).add(id);
  }
  return (executed: executed, skipped: skipped);
}
