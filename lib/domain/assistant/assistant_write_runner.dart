import 'dart:convert';

import 'package:crypto/crypto.dart';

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
class AssistantWriteCallUnknown extends AssistantWriteCallResult {
  const AssistantWriteCallUnknown();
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
    required this.canCreateInvoice,
    required this.canCreatePayment,
    required this.maySendEmails,
  });

  final bool canCreateInvoice;

  /// The server refuses a mark paid without it.
  final bool canCreatePayment;
  final bool maySendEmails;
}

/// Runs the changes the user approves (docs/ai-assistant.md § Writes).
///
/// Each run re-checks the change against a fresh read at tap time — the card
/// the user approved may be minutes old — logs it with the server, sends
/// only what still passes, compares the server's answer with what was asked,
/// and refreshes the lists. It never retries, and never throws.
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
    required Future<void> Function(AssistantWriteOutcome outcome) refresh,
    this.maxParallelReads = 4,
  }) : _reads = reads,
       _writes = writes,
       _log = log,
       _gates = gates,
       _checks = checks,
       _refresh = refresh;

  final AssistantToolPort _reads;
  final AssistantWriteCallPort _writes;
  final AssistantWriteLog _log;
  final AssistantWriteGates Function() _gates;
  final Future<AssistantPlanChecks> Function(List<AssistantInvoiceFacts>)
  _checks;
  final Future<void> Function(AssistantWriteOutcome) _refresh;
  final int maxParallelReads;

  /// The bulk change's plan from a fresh read: the card's rows, and what a
  /// run would send. Null for a change that is not a bulk one.
  Future<AssistantBulkPlan?> planFor(AssistantPendingWrite write) async {
    final kind = _bulkKind(write);
    if (kind == null) return null;
    final ids = [for (final id in write.call.data['ids'] as List) '$id'];
    final fresh = await _readInvoices(ids);
    return planBulk(kind, ids, fresh, await _checks(fresh.values.toList()));
  }

  /// Makes the approved [write]. Never throws.
  Future<AssistantWriteOutcome> run(AssistantPendingWrite write) async {
    final attempt = _Attempt();
    AssistantWriteOutcome outcome;
    try {
      outcome = switch (_bulkKind(write)) {
        final kind? => await _runBulk(write, kind, attempt),
        null => await _runCreate(write, attempt),
      };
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
    if (outcome.status != AssistantWriteStatus.notDone) {
      try {
        await _refresh(outcome);
      } catch (_) {
        // The lists catch up on the next refresh; the outcome stands.
      }
    }
    return outcome;
  }

  static AssistantBulkKind? _bulkKind(AssistantPendingWrite write) =>
      switch (write.call.data['action']) {
        'mark_paid' when write.call.operation == 'bulk' =>
          AssistantBulkKind.markPaid,
        'email' when write.call.operation == 'bulk' => AssistantBulkKind.email,
        _ => null,
      };

  Future<AssistantWriteOutcome> _runBulk(
    AssistantPendingWrite write,
    AssistantBulkKind kind,
    _Attempt attempt,
  ) async {
    final gates = _gates();
    if (kind == AssistantBulkKind.markPaid && !gates.canCreatePayment) {
      return _notDone(
        'assistant_skip_no_permission',
        'Not done: the user is not allowed to record payments.',
      );
    }
    if (kind == AssistantBulkKind.email && !gates.maySendEmails) {
      return _notDone(
        'assistant_emails_disabled',
        'Not done: emails are turned off for this company.',
      );
    }

    final plan = (await planFor(write))!;
    final skipped = {
      for (final r in plan.rows)
        if (!r.isSent) r.invoice.id: r.skipReasonKey!,
      for (final id in plan.missing) id: 'assistant_skip_deleted',
    };
    if (plan.isEmpty) {
      return AssistantWriteOutcome(
        status: AssistantWriteStatus.notDone,
        reasonKey: 'assistant_nothing_left',
        skipped: skipped,
        modelText: 'Nothing was done: ${_describeSkips(plan)}.',
      );
    }

    final String writeId;
    try {
      writeId = await _log.begin(
        tool: write.name,
        ids: plan.sendIds,
        toolUseId: write.toolUseId,
        argsHash: _hash(write.call),
      );
    } on AssistantWriteLogRefused catch (e) {
      return _refusedByLog(e.code);
    }

    final call = McpCall(
      tool: write.call.tool,
      operation: write.call.operation,
      data: {...write.call.data, 'ids': plan.sendIds},
    );
    attempt.sent = true;
    final result = await _writes.run(call);
    switch (result) {
      case AssistantWriteCallFailed(:final message):
        await _log.finish(writeId, outcome: 'failed');
        return _notDone(_reasonFor(message), 'Not done: $message');
      case AssistantWriteCallUnknown():
        // The answer was lost: read the invoices again to settle it.
        final settled = settleBulk(plan, await _readInvoices(plan.sendIds));
        if (settled.skipped.isEmpty) {
          return _bulkDone(writeId, plan, settled, skipped);
        }
        await _log.finish(writeId, outcome: 'unknown');
        return AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          recordIds: plan.sendIds,
          skipped: skipped,
          modelText:
              'The server\'s answer was lost, so whether this change was '
              'made is not confirmed. Do not retry; ask the user to check '
              'the invoices.',
        );
      case AssistantWriteCallDone(:final body):
        return _bulkDone(
          writeId,
          plan,
          settleBulk(plan, _invoicesIn(body)),
          skipped,
        );
    }
  }

  Future<AssistantWriteOutcome> _bulkDone(
    String writeId,
    AssistantBulkPlan plan,
    ({List<String> executed, List<String> skipped}) settled,
    Map<String, String> skipped,
  ) async {
    final all = {
      ...skipped,
      for (final id in settled.skipped) id: 'assistant_skip_no_permission',
    };
    await _log.finish(
      writeId,
      outcome: settled.executed.isEmpty ? 'failed' : 'done',
      executedIds: settled.executed,
      skippedIds: all.keys.toList(),
    );
    final numbers = {for (final r in plan.rows) r.invoice.id: r.invoice.number};
    final verb = plan.kind == AssistantBulkKind.markPaid
        ? 'Marked paid'
        : 'Emailed';
    final done = settled.executed.map((id) => numbers[id] ?? id).join(', ');
    final left = all.entries
        .map((e) => '${numbers[e.key] ?? e.key} (${_english(e.value)})')
        .join(', ');
    return AssistantWriteOutcome(
      status: settled.executed.isEmpty
          ? AssistantWriteStatus.notDone
          : AssistantWriteStatus.done,
      reasonKey: settled.executed.isEmpty ? 'assistant_nothing_left' : null,
      recordIds: settled.executed,
      skipped: all,
      modelText: [
        if (done.isNotEmpty) '$verb: $done.',
        if (left.isNotEmpty) 'Not done: $left.',
      ].join(' '),
    );
  }

  Future<AssistantWriteOutcome> _runCreate(
    AssistantPendingWrite write,
    _Attempt attempt,
  ) async {
    if (write.call.operation != 'store' || write.call.tool != 'invoices') {
      return _notDone('assistant_update_app', 'Not done: unknown change.');
    }
    if (!_gates().canCreateInvoice) {
      return _notDone(
        'assistant_skip_no_permission',
        'Not done: the user is not allowed to create invoices.',
      );
    }
    final clientId = '${write.call.data['client_id']}';
    final client = await _reads.run(
      McpCall(
        tool: 'clients',
        operation: 'show',
        parameters: {'client': clientId},
      ),
    );
    final data = client is AssistantToolSucceeded ? _dataOf(client.body) : null;
    if (data == null ||
        data['is_deleted'] == true ||
        (num.tryParse('${data['archived_at'] ?? 0}') ?? 0) > 0) {
      return _notDone(
        'assistant_client_archived',
        'Not done: the client is archived, deleted or could not be found.',
      );
    }

    final String writeId;
    try {
      writeId = await _log.begin(
        tool: write.name,
        ids: [clientId],
        toolUseId: write.toolUseId,
        argsHash: _hash(write.call),
      );
    } on AssistantWriteLogRefused catch (e) {
      return _refusedByLog(e.code);
    }

    attempt.sent = true;
    final result = await _writes.run(write.call);
    switch (result) {
      case AssistantWriteCallFailed(:final message):
        await _log.finish(writeId, outcome: 'failed');
        return _notDone(_reasonFor(message), 'Not created: $message');
      case AssistantWriteCallUnknown():
        await _log.finish(writeId, outcome: 'unknown');
        return const AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          modelText:
              'The server\'s answer was lost, so whether the invoice was '
              'created is not confirmed. Do not retry; ask the user to check '
              'the client\'s invoices.',
        );
      case AssistantWriteCallDone(:final body):
        final created = _dataOf(body);
        final id = created?['id'];
        await _log.finish(
          writeId,
          outcome: 'done',
          executedIds: [if (id is String) id],
        );
        return AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          recordIds: [if (id is String) id],
          modelText:
              'Created draft invoice ${created?['id'] ?? ''} '
              '(number ${created?['number'] ?? 'assigned later'}).',
        );
    }
  }

  Future<Map<String, AssistantInvoiceFacts>> _readInvoices(
    List<String> ids,
  ) async {
    final out = <String, AssistantInvoiceFacts>{};
    var next = 0;
    Future<void> worker() async {
      while (next < ids.length) {
        final id = ids[next++];
        final result = await _reads.run(
          McpCall(
            tool: 'invoices',
            operation: 'show',
            parameters: {'invoice': id},
          ),
        );
        final data = result is AssistantToolSucceeded
            ? _dataOf(result.body)
            : null;
        if (data != null) out[id] = AssistantInvoiceFacts.fromJson(data);
      }
    }

    await Future.wait([
      for (var w = 0; w < maxParallelReads && w < ids.length; w++) worker(),
    ]);
    return out;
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

  /// The hosted email refusals, by the server's message.
  static String _reasonFor(String message) {
    final m = message.toLowerCase();
    if (m.contains('verify') && m.contains('phone')) {
      return 'assistant_phone_unverified';
    }
    if (m.contains('quota') || m.contains('limit')) {
      return 'assistant_email_quota';
    }
    if (m.contains('disabled')) return 'assistant_emails_disabled';
    return 'assistant_error';
  }

  static String _describeSkips(AssistantBulkPlan plan) => [
    for (final r in plan.rows)
      '${r.invoice.number} (${_english(r.skipReasonKey!)})',
    for (final id in plan.missing) '$id (not found)',
  ].join(', ');

  /// The model reads English; the card shows the translated key.
  static String _english(String key) => switch (key) {
    'assistant_skip_paid' => 'already paid',
    'assistant_skip_cancelled' => 'cancelled',
    'assistant_skip_reversed' => 'reversed',
    'assistant_skip_deleted' => 'deleted',
    'assistant_skip_no_permission' => 'the user cannot edit it',
    'assistant_skip_locked' => 'locked',
    'assistant_einvoice_skip' =>
      'it files an e-invoice, so the user must send it from the invoice '
          'screen',
    'assistant_unsynced' => 'it has unsynced changes on this device',
    'assistant_open_editor' => 'it is open in an editor',
    _ => 'skipped',
  };
}

/// Whether one run's write call has been made: an error after it is an
/// unknown outcome, never a failure.
class _Attempt {
  bool sent = false;
}
