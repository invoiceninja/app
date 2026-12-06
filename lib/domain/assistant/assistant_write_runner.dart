import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:admin/data/models/value/date.dart';

import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

/// How an MCP write call ended.
sealed class AssistantWriteCallResult {
  const AssistantWriteCallResult();
}

/// The server made the change; [body] is its REST answer.
class AssistantWriteCallDone extends AssistantWriteCallResult {
  const AssistantWriteCallDone(this.body);
  final Object? body;
}

/// The server refused or failed it: nothing changed.
class AssistantWriteCallFailed extends AssistantWriteCallResult {
  const AssistantWriteCallFailed(this.message, {this.status});
  final String message;
  final int? status;
}

/// The request may have reached the server; its answer was lost.
///
/// [entityId] is the record a create made, when the server could still name
/// it (MCP's `entity_id`): the runner reads that record to settle it.
class AssistantWriteCallUnknown extends AssistantWriteCallResult {
  const AssistantWriteCallUnknown({this.entityId});
  final String? entityId;
}

/// Runs one write through MCP with the user's token. Never retries.
abstract interface class AssistantWriteCallPort {
  Future<AssistantWriteCallResult> run(McpCall call);
}

/// The server refused to log a write, so it must not run; [code] is its
/// `error_type` (`write_disabled`, `client_too_old`, `offline`, ...).
class AssistantWriteLogRefused implements Exception {
  const AssistantWriteLogRefused(this.code);
  final String code;

  @override
  String toString() => 'AssistantWriteLogRefused($code)';
}

/// The server's log of assistant writes (`/assistant/writes`): every write
/// is logged before it runs, and its outcome after (best effort).
abstract interface class AssistantWriteLog {
  /// Returns the write's id; throws [AssistantWriteLogRefused].
  Future<String> begin({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  });

  Future<void> finish(
    String writeId, {
    required String outcome,
    List<String> executedIds,
    List<String> skippedIds,
  });
}

/// What the signed-in user may do in the company, read when a change runs.
class AssistantWriteGates {
  const AssistantWriteGates({
    this.cannotCreate = const {},
    required this.canCreatePayment,
    required this.maySendEmails,
  });

  /// Why the user can't create a document here (no permission, its module
  /// is off), as a copy-deck key; one they can create is absent.
  final Map<AssistantDoc, String> cannotCreate;

  /// The server refuses a mark paid without it.
  final bool canCreatePayment;
  final bool maySendEmails;
}

/// Runs the changes the user approves (docs/ai-assistant.md § Writes).
///
/// Each run re-checks the change against a fresh read at tap time — the card
/// the user approved may be minutes old — logs it with the server, sends
/// only what still passes, compares the server's answer with what was asked,
/// and refreshes the lists — after it has answered, so the card and the
/// session are not held for the refresh. It never retries, and never throws.
class AssistantWriteService {
  AssistantWriteService({
    required AssistantToolPort reads,
    required AssistantWriteCallPort writes,
    required AssistantWriteLog log,
    required AssistantWriteGates Function() gates,
    required Future<AssistantPlanChecks> Function(
      List<AssistantInvoiceFacts> invoices,
    )
    checks,
    required Future<void> Function(
      AssistantDoc doc,
      AssistantWriteOutcome outcome,
    )
    refresh,
    Date Function()? today,
    this.maxParallelReads = 4,
  }) : _reads = reads,
       _writes = writes,
       _log = log,
       _gates = gates,
       _checks = checks,
       _refresh = refresh,
       _today = today ?? Date.today;

  final AssistantToolPort _reads;
  final AssistantWriteCallPort _writes;
  final AssistantWriteLog _log;
  final AssistantWriteGates Function() _gates;
  final Future<AssistantPlanChecks> Function(List<AssistantInvoiceFacts>)
  _checks;
  final Future<void> Function(AssistantDoc, AssistantWriteOutcome) _refresh;

  /// The day a reminder card flags invoices not yet due against.
  final Date Function() _today;
  final int maxParallelReads;

  /// The bulk change's plan from a fresh read: the card's rows, and what a
  /// run would send. Null for a change that is not a bulk one. Throws
  /// [AssistantReadFailed] when an invoice could not be read (as opposed to
  /// not found).
  Future<AssistantBulkPlan?> planFor(AssistantPendingWrite write) async {
    final kind = _bulkKind(write);
    if (kind == null) return null;
    final ids = [for (final id in write.call.data['ids'] as List) '$id'];
    final read = await _readInvoices(ids);
    if (read.failed.isNotEmpty) throw const AssistantReadFailed();
    final fresh = read.found;
    // The level the user named (`reminderN`); otherwise the plan picks it.
    final named = RegExp(
      r'^reminder([123])$',
    ).firstMatch('${write.call.data['email_type'] ?? ''}');
    return planBulk(
      kind,
      ids,
      fresh,
      await _checks(fresh.values.toList()),
      // Whom an email goes to is read fresh too, never from the device.
      contacts: kind.sendsEmail
          ? await _readContacts({for (final i in fresh.values) i.clientId})
          : const {},
      reminderLevel: named == null ? null : int.parse(named.group(1)!),
      today: _today(),
    );
  }

  /// The document a change saves; null for one that saves none.
  static AssistantDoc? _createdDoc(AssistantPendingWrite write) =>
      write.call.operation == 'store'
      ? AssistantDoc.ofTool(write.call.tool)
      : null;

  /// Why the user can't save the document [write] proposes, as a copy-deck
  /// key: the card says so, and the run checks it again.
  String? cannotCreate(AssistantPendingWrite write) =>
      _gates().cannotCreate[_createdDoc(write)];

  /// A duplicate's plan from a fresh read of the invoice it copies: what
  /// the card shows, and the copy a run would send. Null for any other
  /// change. Throws [AssistantReadFailed] when the invoice could not be read
  /// (as opposed to not found).
  Future<AssistantClonePlan?> clonePlanFor(AssistantPendingWrite write) async {
    if (write.name != 'clone_invoice' || write.call.operation != 'show') {
      return null;
    }
    final id = write.call.parameters['invoice'] ?? '';
    final AssistantToolOutcome result;
    try {
      result = await _reads.run(write.call);
    } catch (_) {
      throw const AssistantReadFailed();
    }
    switch (result) {
      case AssistantToolSucceeded(:final body):
        final data = _dataOf(body);
        if (data == null) throw const AssistantReadFailed();
        return planClone(
          data,
          canCreateInvoice: !_gates().cannotCreate.containsKey(
            AssistantDoc.invoice,
          ),
        );
      case AssistantToolFailed(:final message):
        if (message != kAssistantNoSuchRecord) {
          throw const AssistantReadFailed();
        }
        return AssistantClonePlan.notFound(id);
    }
  }

  /// The clients' contacts, by client; throws [AssistantReadFailed] when a
  /// client could not be read.
  Future<Map<String, List<AssistantContact>>> _readContacts(
    Set<String> clientIds,
  ) async {
    final out = <String, List<AssistantContact>>{};
    for (final id in clientIds..remove('')) {
      final result = await _reads.run(
        McpCall(tool: 'clients', operation: 'show', parameters: {'client': id}),
      );
      final data = result is AssistantToolSucceeded
          ? _dataOf(result.body)
          : null;
      if (data == null) throw const AssistantReadFailed();
      out[id] = [
        for (final c in data['contacts'] as List? ?? const [])
          if (c is Map) AssistantContact.fromJson(c.cast<String, Object?>()),
      ];
    }
    return out;
  }

  /// Makes the approved [write]. Never throws.
  Future<AssistantWriteOutcome> run(
    AssistantPendingWrite write, {
    AssistantCardData? card,
    String? expectedTotal,
  }) async {
    final attempt = _Attempt();
    AssistantWriteOutcome outcome;
    try {
      outcome = write.name == 'clone_invoice'
          ? await _runClone(write, card?.clone, expectedTotal, attempt)
          : switch (_bulkKind(write)) {
              final kind? => await _runBulk(write, kind, card?.plan, attempt),
              null => await _runCreate(
                write,
                card?.create,
                expectedTotal,
                attempt,
              ),
            };
    } on AssistantReadFailed {
      outcome = _notDone(
        'assistant_read_failed',
        'Not done: the invoices could not be read just now.',
      );
    } catch (_) {
      // Before the write call nothing can have changed; after it, the
      // answer may simply have been lost.
      outcome = attempt.sent
          ? const AssistantWriteOutcome(
              status: AssistantWriteStatus.unknown,
              modelText:
                  'Whether this change was made could not be confirmed. Do '
                  'not retry; ask the user to check.',
            )
          : _notDone('assistant_error', 'Not done: something went wrong.');
    }
    // A write logged but never closed (an error on the way) is closed now.
    final open = attempt.writeId;
    if (open != null && !attempt.finished) {
      await _log.finish(
        open,
        outcome: switch (outcome.status) {
          AssistantWriteStatus.done => 'done',
          AssistantWriteStatus.notDone => 'failed',
          AssistantWriteStatus.unknown => 'unknown',
        },
      );
    }
    if (outcome.status != AssistantWriteStatus.notDone) {
      // Not awaited: the outcome is known, and the card (and every session
      // change, which waits for a change in progress) must not wait up to two
      // request timeouts for the lists. The caller scopes it to the change's
      // company.
      unawaited(() async {
        try {
          await _refresh(
            AssistantDoc.ofTool(write.call.tool) ?? AssistantDoc.invoice,
            outcome,
          );
        } catch (_) {
          // The lists catch up on the next refresh; the outcome stands.
        }
      }());
    }
    return outcome;
  }

  static AssistantBulkKind? _bulkKind(AssistantPendingWrite write) =>
      write.call.operation != 'bulk'
      ? null
      : switch (write.name) {
          'mark_invoices_paid' => AssistantBulkKind.markPaid,
          'email_invoices' => AssistantBulkKind.email,
          'send_invoice_reminders' => AssistantBulkKind.remind,
          'mark_invoices_sent' => AssistantBulkKind.markSent,
          _ => null,
        };

  Future<AssistantWriteOutcome> _runBulk(
    AssistantPendingWrite write,
    AssistantBulkKind kind,
    AssistantBulkPlan? approvedPlan,
    _Attempt attempt,
  ) async {
    if (approvedPlan == null) {
      return _notDone(
        'assistant_read_failed',
        'Not done: the invoices could not be read, so nothing was approved.',
      );
    }
    final gates = _gates();
    if (kind == AssistantBulkKind.markPaid && !gates.canCreatePayment) {
      return _notDone(
        'assistant_skip_no_permission',
        'Not done: the user is not allowed to record payments.',
      );
    }
    if (kind.sendsEmail && !gates.maySendEmails) {
      return _notDone(
        'assistant_emails_disabled',
        'Not done: emails are turned off for this company.',
      );
    }

    final plan = (await planFor(write))!;
    // Only what the approved card showed going ahead, still passing, and
    // still as the card showed it: an invoice whose balance, status or
    // recipients changed since is not what the user approved.
    final approved = {for (final r in approvedPlan.rows) r.invoice.id: r};
    String? changed(AssistantPlanRow now) {
      final then = approved[now.invoice.id];
      if (then == null || !then.isSent) return 'assistant_skip_not_approved';
      final a = then.invoice;
      final b = now.invoice;
      if (a.statusId != b.statusId ||
          a.balance != b.balance ||
          a.amount != b.amount) {
        return 'assistant_skip_changed';
      }
      if (kind.sendsEmail && !_sameRecipients(a, approvedPlan, b, plan)) {
        return 'assistant_skip_changed';
      }
      // A reminder the server's own run sent since: the card's count of
      // what this invoice had is out of date.
      if (kind == AssistantBulkKind.remind &&
          a.nextReminder != b.nextReminder) {
        return 'assistant_skip_changed';
      }
      return null;
    }

    final skipped = <String, String>{
      for (final id in plan.missing) id: 'assistant_skip_not_found',
    };
    final send = <String>[];
    for (final r in plan.rows) {
      final reason = r.isSent ? changed(r) : r.skipReasonKey;
      if (reason == null) {
        send.add(r.invoice.id);
      } else {
        skipped[r.invoice.id] = reason;
      }
    }
    final numbers = {for (final r in plan.rows) r.invoice.id: r.invoice.number};
    if (send.isEmpty) {
      return AssistantWriteOutcome(
        status: AssistantWriteStatus.notDone,
        reasonKey: 'assistant_nothing_left',
        skipped: skipped,
        modelText: 'Nothing was done: ${_describe(skipped, numbers)}.',
      );
    }

    final call = McpCall(
      tool: write.call.tool,
      operation: write.call.operation,
      data: {
        ...write.call.data,
        'ids': send,
        // The reminder the approved card showed, for every invoice.
        if (kind == AssistantBulkKind.remind)
          'email_type': ?approvedPlan.emailType,
      },
    );
    // The call this tool may make, and no other (an email's `email_type`
    // decides whether it is the invoice or a reminder).
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');

    final String writeId;
    try {
      writeId = await _log.begin(
        tool: write.name,
        ids: send,
        toolUseId: write.toolUseId,
        // What is sent — the approved ids still sendable — not the model's
        // call.
        argsHash: _hash(call),
      );
    } on AssistantWriteLogRefused catch (e) {
      return _refusedByLog(e.code);
    }
    attempt.writeId = writeId;
    attempt.sent = true;
    final result = await _writes.run(call);
    final AssistantBulkSettlement settled;
    final Map<String, AssistantInvoiceFacts> after;
    switch (result) {
      case AssistantWriteCallFailed(:final message):
        attempt.finished = true;
        await _log.finish(writeId, outcome: 'failed');
        return _refusedByServer(message, kind: kind);
      case AssistantWriteCallUnknown():
        // The answer was lost: read the invoices again to settle it.
        after = (await _readInvoices(send)).found;
        settled = settleBulk(plan, send, after, answered: false);
      case AssistantWriteCallDone(:final body):
        // The answer lists one page (20) of the invoices: read the rest.
        final returned = _invoicesIn(body);
        final absent = [
          for (final id in send)
            if (!returned.containsKey(id)) id,
        ];
        // A failed read (it never throws) leaves those invoices unknown;
        // the ones the answer confirmed stay settled.
        if (absent.isNotEmpty) {
          returned.addAll((await _readInvoices(absent)).found);
        }
        after = returned;
        settled = settleBulk(plan, send, returned, answered: true);
    }
    // A draft marked sent (or paid) gets its number now: the receipt and the
    // model name it by that one.
    for (final e in after.entries) {
      if (e.value.number.isNotEmpty) numbers[e.key] = e.value.number;
    }
    return _bulkOutcome(
      writeId,
      attempt,
      plan,
      settled,
      skipped,
      numbers,
      level: approvedPlan.reminderLevel,
    );
  }

  Future<AssistantWriteOutcome> _bulkOutcome(
    String writeId,
    _Attempt attempt,
    AssistantBulkPlan plan,
    AssistantBulkSettlement settled,
    Map<String, String> skipped,
    Map<String, String> numbers, {
    int? level,
  }) async {
    final all = {
      ...skipped,
      for (final id in settled.skipped) id: 'assistant_skip_no_permission',
    };
    final status = settled.unknown.isNotEmpty
        ? AssistantWriteStatus.unknown
        : settled.executed.isEmpty
        ? AssistantWriteStatus.notDone
        : AssistantWriteStatus.done;
    attempt.finished = true;
    await _log.finish(
      writeId,
      outcome: switch (status) {
        AssistantWriteStatus.done => 'done',
        AssistantWriteStatus.notDone => 'failed',
        AssistantWriteStatus.unknown => 'unknown',
      },
      executedIds: settled.executed,
      skippedIds: all.keys.toList(),
    );
    final verb = switch (plan.kind) {
      AssistantBulkKind.markPaid => 'Marked paid',
      AssistantBulkKind.email => 'Emailed',
      AssistantBulkKind.remind => 'Sent the ${_levelName(level)} for',
      AssistantBulkKind.markSent => 'Marked sent (no email)',
    };
    // A draft may have no number yet: the model then reads its id.
    String list(List<String> ids) =>
        ids.map((id) => _name(numbers, id)).join(', ');
    return AssistantWriteOutcome(
      status: status,
      reasonKey: status == AssistantWriteStatus.notDone
          ? 'assistant_nothing_left'
          : null,
      recordIds: settled.executed,
      unknownIds: settled.unknown,
      skipped: all,
      numbers: {
        for (final id in [...settled.executed, ...settled.unknown])
          if (numbers[id]?.isNotEmpty ?? false) id: numbers[id]!,
      },
      modelText: [
        if (settled.executed.isNotEmpty) '$verb: ${list(settled.executed)}.',
        if (settled.unknown.isNotEmpty)
          'Not confirmed (the server\'s answer was lost; do not retry, ask '
              'the user to check): ${list(settled.unknown)}.',
        if (all.isNotEmpty) 'Not done: ${_describe(all, numbers)}.',
      ].join(' '),
    );
  }

  Future<AssistantWriteOutcome> _runCreate(
    AssistantPendingWrite write,
    AssistantCreateDefaults? defaults,
    String? expectedTotal,
    _Attempt attempt,
  ) async {
    final doc = _createdDoc(write);
    if (doc == null) {
      return _notDone('assistant_update_app', 'Not done: unknown change.');
    }
    if (cannotCreate(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    final clientId = '${write.call.data['client_id']}';
    final clientRefused = await _clientRefused(clientId);
    if (clientRefused != null) return clientRefused;

    // The company's default taxes, as the card showed them: what is sent,
    // and hashed.
    final call = McpCall(
      tool: write.call.tool,
      operation: write.call.operation,
      data: {...write.call.data, ...?defaults?.taxData},
    );
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');
    return _store(
      write,
      doc,
      call,
      clientId: clientId,
      logIds: [clientId],
      expectedTotal: expectedTotal,
      attempt: attempt,
      describe: (id, number, total) =>
          'Created draft ${doc.type} $id (number $number, total $total)',
    );
  }

  /// A duplicate: the copy the approved card showed, sent only while the
  /// invoice it copies still reads the same (a copy of anything else is not
  /// what the user approved).
  Future<AssistantWriteOutcome> _runClone(
    AssistantPendingWrite write,
    AssistantClonePlan? approved,
    String? expectedTotal,
    _Attempt attempt,
  ) async {
    if (approved == null || approved.isSkipped) {
      return _notDone(
        'assistant_read_failed',
        'Not done: the invoice could not be read, so nothing was approved.',
      );
    }
    if (_gates().cannotCreate[AssistantDoc.invoice] case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    final now = await clonePlanFor(write);
    if (now == null) {
      return _notDone('assistant_update_app', 'Not done: unknown change.');
    }
    if (now.skipReasonKey case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    if (now.source.id != approved.source.id || !now.sameCopyAs(approved)) {
      return _notDone(
        'assistant_skip_changed',
        'Not done: the invoice changed after the user approved the copy. '
            'Nothing was saved; ask them to look at it again.',
      );
    }
    final clientId = now.source.clientId;
    final clientRefused = await _clientRefused(clientId);
    if (clientRefused != null) return clientRefused;

    final call = now.call;
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');
    final source = now.source.number.isEmpty
        ? 'the draft ${now.source.id}'
        : 'invoice ${now.source.number}';
    return _store(
      write,
      AssistantDoc.invoice,
      call,
      clientId: clientId,
      // The invoice it copies.
      logIds: [now.source.id],
      expectedTotal: expectedTotal,
      attempt: attempt,
      describe: (id, number, total) =>
          'Duplicated $source as a new draft invoice $id (number $number, '
          'total $total); the original is unchanged',
    );
  }

  /// Why a new document for [clientId] can't be saved: the client is deleted
  /// or gone, or could not be read. Null when it can.
  Future<AssistantWriteOutcome?> _clientRefused(String clientId) async {
    final client = await _reads.run(
      McpCall(
        tool: 'clients',
        operation: 'show',
        parameters: {'client': clientId},
      ),
    );
    if (client is AssistantToolFailed &&
        client.message != kAssistantNoSuchRecord) {
      return _notDone(
        'assistant_client_unread',
        'Not done: the client could not be read just now.',
      );
    }
    final data = client is AssistantToolSucceeded ? _dataOf(client.body) : null;
    // An archived client may still be billed, as the server allows.
    if (data == null || data['is_deleted'] == true) {
      return _notDone(
        'assistant_client_archived',
        'Not done: the client is deleted or could not be found.',
      );
    }
    return null;
  }

  /// Saves a new draft [doc] for [clientId] with [call], and settles it:
  /// from the answer, or after a lost one from the document the server named
  /// or the one new draft the client has. [describe] words a saved one for
  /// the model.
  Future<AssistantWriteOutcome> _store(
    AssistantPendingWrite write,
    AssistantDoc doc,
    McpCall call, {
    required String clientId,
    required List<String> logIds,
    required String? expectedTotal,
    required _Attempt attempt,
    required String Function(String id, String number, String total) describe,
  }) async {
    // The client's drafts before the create: a lost answer is settled by
    // the one that is new afterwards.
    final draftsBefore = await _clientDrafts(doc, clientId);

    final String writeId;
    try {
      writeId = await _log.begin(
        tool: write.name,
        ids: logIds,
        toolUseId: write.toolUseId,
        argsHash: _hash(call),
      );
    } on AssistantWriteLogRefused catch (e) {
      return _refusedByLog(e.code);
    }
    attempt.writeId = writeId;
    attempt.sent = true;
    final result = await _writes.run(call);
    attempt.finished = true;
    switch (result) {
      case AssistantWriteCallFailed(:final message):
        await _log.finish(writeId, outcome: 'failed');
        return _refusedByServer(message);
      case AssistantWriteCallUnknown(:final entityId):
        // The server named the document it made: it settles it when it
        // reads as this client's.
        if (entityId != null &&
            entityId.isNotEmpty &&
            await _isClients(doc, entityId, clientId)) {
          await _log.finish(writeId, outcome: 'done', executedIds: [entityId]);
          return AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            recordIds: [entityId],
            modelText:
                'The server\'s answer was lost, but it named the '
                '${doc.type} it created ($entityId), which reads as this '
                'client\'s: it was created. Do not create it again.',
          );
        }
        // Otherwise look for the draft it would have made. Only a page that
        // held every draft before (fewer than a full page) can show which
        // one is new: from a full page, an older draft past it would read
        // as new.
        final before = draftsBefore == null || draftsBefore.full
            ? null
            : draftsBefore.ids;
        final after = before == null
            ? null
            : await _clientDrafts(doc, clientId);
        final fresh = after?.ids.difference(before!).toList() ?? const [];
        if (fresh.length == 1) {
          await _log.finish(writeId, outcome: 'done', executedIds: fresh);
          return AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            recordIds: fresh,
            modelText:
                'The server\'s answer was lost, but a new draft '
                '${doc.type} for this client appeared right after it '
                '(${fresh.single}): it was created. Do not create it again.',
          );
        }
        await _log.finish(writeId, outcome: 'unknown');
        return AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          // More than one new draft: someone else is making them for this
          // client too, so the user picks which is theirs.
          unknownIds: fresh,
          reasonKey: 'assistant_unknown_create',
          modelText:
              'The server\'s answer was lost, so whether the ${doc.type} '
              'was created is not confirmed. Do not retry; ask the user to '
              'check the client\'s ${doc.path}.',
        );
      case AssistantWriteCallDone(:final body):
        final created = _dataOf(body);
        final id = created?['id'];
        final amount = created?['amount'];
        final saved = amount == null ? null : '$amount';
        // The server's own total against the card's: a server rule the card
        // didn't model shows up here, not in a surprised client.
        final differs =
            saved != null &&
            expectedTotal != null &&
            (num.tryParse(saved) ?? 0) != (num.tryParse(expectedTotal) ?? 0);
        await _log.finish(
          writeId,
          outcome: 'done',
          executedIds: [if (id is String) id],
        );
        return AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          recordIds: [if (id is String) id],
          createdAmount: saved,
          expectedAmount: differs ? expectedTotal : null,
          modelText:
              '${describe('${created?['id'] ?? ''}', _numberOf(created), saved ?? 'unknown')}'
              '${differs ? '; the card showed $expectedTotal' : ''}.',
        );
    }
  }

  /// Whether an email of an invoice goes to the same people now as on the
  /// card the user approved.
  static bool _sameRecipients(
    AssistantInvoiceFacts then,
    AssistantBulkPlan thenPlan,
    AssistantInvoiceFacts now,
    AssistantBulkPlan nowPlan,
  ) {
    List<String>? who(AssistantInvoiceFacts i, AssistantBulkPlan p) {
      final to = assistantRecipients(i, p.contacts);
      if (to == null) return null;
      return [
        for (final c in to) 'to:${c.email}',
        for (final c in assistantCc(i, p.contacts)) 'cc:${c.email}',
      ]..sort();
    }

    final a = who(then, thenPlan);
    final b = who(now, nowPlan);
    if (a == null || b == null) return a == null && b == null;
    return a.join('|') == b.join('|');
  }

  /// Reads [ids]: those found, and those whose read failed for any reason
  /// but not existing (offline, a server error) — never taken as deleted.
  Future<({Map<String, AssistantInvoiceFacts> found, Set<String> failed})>
  _readInvoices(
    List<String> ids, {
    AssistantDoc doc = AssistantDoc.invoice,
  }) async {
    final out = <String, AssistantInvoiceFacts>{};
    final failed = <String>{};
    var next = 0;
    Future<void> worker() async {
      while (next < ids.length) {
        final id = ids[next++];
        final AssistantToolOutcome result;
        try {
          result = await _reads.run(assistantShowCall(doc, id));
        } catch (_) {
          // An exception the port lets through (an app too old, a session
          // ended, a server error) is a failed read, never "deleted" — and
          // after a write it leaves only this invoice unknown.
          failed.add(id);
          continue;
        }
        switch (result) {
          case AssistantToolSucceeded(:final body):
            final data = _dataOf(body);
            if (data == null) {
              failed.add(id);
            } else {
              out[id] = AssistantInvoiceFacts.fromJson(data);
            }
          case AssistantToolFailed(:final message):
            if (message != kAssistantNoSuchRecord) failed.add(id);
        }
      }
    }

    await Future.wait([
      for (var w = 0; w < maxParallelReads && w < ids.length; w++) worker(),
    ]);
    return (found: out, failed: failed);
  }

  /// Whether document [id] reads as [clientId]'s and not deleted.
  Future<bool> _isClients(AssistantDoc doc, String id, String clientId) async {
    final read = (await _readInvoices([id], doc: doc)).found[id];
    return read != null && read.clientId == clientId && !read.isDeleted;
  }

  static const _draftPage = 25;

  /// The client's newest drafts of [doc] (one page of [_draftPage]), and
  /// whether the page was full; null when they could not be read, and then a
  /// lost answer stays unknown.
  Future<({Set<String> ids, bool full})?> _clientDrafts(
    AssistantDoc doc,
    String clientId,
  ) async {
    final AssistantToolOutcome result;
    try {
      result = await _reads.run(
        McpCall(
          tool: doc.path,
          operation: 'index',
          query: {
            'client_id': clientId,
            'client_status': 'draft',
            'status': 'active',
            'filter_deleted_clients': 'true',
            'sort': 'date|desc',
            'per_page': '$_draftPage',
          },
        ),
      );
    } catch (_) {
      return null;
    }
    if (result is! AssistantToolSucceeded) return null;
    final body = result.body;
    final rows = body is Map ? body['data'] : null;
    return (
      ids: _invoicesIn(body).keys.toSet(),
      full: rows is List && rows.length >= _draftPage,
    );
  }

  static Map<String, AssistantInvoiceFacts> _invoicesIn(Object? body) {
    final data = body is Map ? body['data'] : null;
    return {
      if (data is List)
        for (final row in data)
          if (row is Map)
            '${row['id']}': AssistantInvoiceFacts.fromJson(
              Map<String, Object?>.from(row),
            ),
    };
  }

  /// A saved document's number for the model; a draft numbered when sent
  /// has none yet.
  static String _numberOf(Map<String, Object?>? saved) {
    final number = '${saved?['number'] ?? ''}';
    return number.isEmpty ? 'assigned later' : number;
  }

  static Map<String, Object?>? _dataOf(Object? body) {
    final data = body is Map ? body['data'] : null;
    return data is Map ? Map<String, Object?>.from(data) : null;
  }

  static String _hash(McpCall call) =>
      sha256.convert(utf8.encode(jsonEncode(call.toJson()))).toString();

  static AssistantWriteOutcome _notDone(String key, String text) =>
      AssistantWriteOutcome(
        status: AssistantWriteStatus.notDone,
        reasonKey: key,
        modelText: text,
      );

  static AssistantWriteOutcome _refusedByLog(String code) =>
      _notDone(switch (code) {
        'write_disabled' => 'assistant_action_off',
        'client_too_old' => 'assistant_update_app',
        'offline' => 'assistant_offline',
        _ => 'assistant_error',
      }, 'Not done: this change is not available right now.');

  /// The server refused the change: its own words, and for an email the
  /// hosted refusals by their message (`InvoiceController::bulk`).
  static AssistantWriteOutcome _refusedByServer(
    String message, {
    AssistantBulkKind? kind,
  }) {
    final m = message.toLowerCase();
    final key = !(kind?.sendsEmail ?? false)
        ? null
        : m.contains('verify your account')
        ? 'assistant_phone_unverified'
        : m.contains('not authorized to send emails')
        ? 'assistant_emails_disabled'
        : m.contains('quota') || m.contains('limit')
        ? 'assistant_email_quota'
        : null;
    return AssistantWriteOutcome(
      status: AssistantWriteStatus.notDone,
      reasonKey: key,
      serverMessage: key == null ? message : null,
      modelText: 'Not done: $message',
    );
  }

  static String _describe(Map<String, String> skipped, Map<String, String> n) =>
      skipped.entries
          .map((e) => '${_name(n, e.key)} (${_english(e.value)})')
          .join(', ');

  /// An invoice as the model reads it: its number, or its id while it has
  /// none (a draft whose number is assigned when sent).
  static String _name(Map<String, String> numbers, String id) {
    final number = numbers[id] ?? '';
    return number.isEmpty ? id : number;
  }

  /// The model reads English; the card shows the translated key.
  static String _english(String key) => switch (key) {
    'assistant_skip_paid' => 'already paid',
    'assistant_skip_cancelled' => 'cancelled',
    'assistant_skip_reversed' => 'reversed',
    'assistant_skip_deleted' => 'deleted',
    'assistant_skip_no_permission' => 'the user cannot edit it',
    'assistant_einvoice_skip' =>
      'it files an e-invoice, so the user must send it from the invoice '
          'screen',
    'assistant_unsynced' => 'it has unsynced changes on this device',
    'assistant_open_editor' => 'it is open in an editor',
    'assistant_skip_not_found' => 'not found',
    'assistant_skip_changed' =>
      'it changed after the user approved it (balance, status or '
          'recipients)',
    'assistant_skip_no_recipient' =>
      'nobody to send it to: no invited contact with an email who can '
          'receive it',
    'assistant_skip_not_approved' => 'it was not on the card the user approved',
    'assistant_skip_reminder_draft' =>
      'a draft that was never sent; send it with email_invoices',
    'assistant_skip_already_sent' =>
      'already sent; only a draft is marked sent',
    'assistant_no_create_permission' =>
      'the user is not allowed to create invoices',
    'assistant_no_create_quotes' => 'the user is not allowed to create quotes',
    'assistant_module_off' =>
      'this part of the app is turned off for the company (Settings > Account '
          'Management > Enabled Modules)',
    _ => 'skipped',
  };

  /// A reminder level as the model reads it.
  static String _levelName(int? level) => switch (level) {
    1 => 'first reminder',
    2 => 'second reminder',
    _ => 'third reminder',
  };
}

/// Whether one run's write call has been made: an error after it is an
/// unknown outcome, never a failure.
class _Attempt {
  bool sent = false;

  /// The logged write, and whether its outcome was recorded.
  String? writeId;
  bool finished = false;
}

/// An invoice could not be read (offline, a server error): a change is
/// never planned on a guess.
class AssistantReadFailed implements Exception {
  const AssistantReadFailed();
}
