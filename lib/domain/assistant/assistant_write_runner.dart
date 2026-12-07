import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';

import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/entity_type.dart';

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
    this.modulesOff = const {},
    this.ownOnly = const {},
    required this.canCreatePayment,
    required this.maySendEmails,
    this.userId,
  });

  /// The user themselves: what they record is told from what others do.
  final String? userId;

  /// Why the user can't create a document here (no permission, its module
  /// is off), as a copy-deck key; one they can create is absent.
  final Map<AssistantDoc, String> cannotCreate;

  /// The documents whose module is off for the company: the app shows none
  /// of them.
  final Set<AssistantDoc> modulesOff;

  /// What the user may not see all of: the server lists only what they added
  /// or are assigned, and doesn't say there is more.
  final Set<EntityType> ownOnly;

  /// The server refuses a mark paid without it.
  final bool canCreatePayment;
  final bool maySendEmails;
}

/// What a user who [can] do only so much sees only their own of, of what a
/// change reads the list of ([AssistantWriteGates.ownOnly]).
Set<EntityType> assistantOwnOnly(bool Function(String permission) can) => {
  if (!can('view_invoice')) EntityType.invoice,
  if (!can('view_recurring_invoice')) EntityType.recurringInvoice,
  if (!can('view_task')) EntityType.task,
  if (!can('view_expense')) EntityType.expense,
};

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
      AssistantDoc doc,
      List<AssistantDocFacts> records,
    )
    checks,
    required Future<void> Function(
      AssistantDoc doc,
      AssistantWriteOutcome outcome,
    )
    refresh,
    Future<AssistantPaymentDefaults> Function(String clientId, Date date)?
    paymentDefaults,
    Future<Set<String>> Function(Set<String> clientIds)? receiptsToAll,
    Future<Set<String>> Function(Set<String> clientIds)? markPaidReceipts,
    Future<AssistantRecordDefaults> Function(AssistantDoc doc)? recordDefaults,
    Future<AssistantTaskDefaults> Function(String clientId)? taskDefaults,
    AssistantProjectLines? projectLines,
    Date Function()? today,
    DateTime Function()? now,
    this.maxParallelReads = 4,
  }) : _reads = reads,
       _taskDefaults = taskDefaults,
       _projectLines = projectLines,
       _now = now ?? DateTime.now,
       _paymentDefaults = paymentDefaults,
       _receiptsToAll = receiptsToAll,
       _markPaidReceipts = markPaidReceipts,
       _recordDefaults = recordDefaults,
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
  final Future<AssistantPlanChecks> Function(
    AssistantDoc,
    List<AssistantDocFacts>,
  )
  _checks;
  final Future<void> Function(AssistantDoc, AssistantWriteOutcome) _refresh;

  /// What this device knows that recording a client's payment needs.
  final Future<AssistantPaymentDefaults> Function(String, Date)?
  _paymentDefaults;

  /// Those of some clients whose receipts go to all their contacts
  /// (`payment_email_all_contacts`).
  final Future<Set<String>> Function(Set<String>)? _receiptsToAll;

  /// Those of some clients who are, or may be, emailed a receipt when an
  /// invoice of theirs is marked paid ([AssistantCardData.receiptClientIds]).
  final Future<Set<String>> Function(Set<String>)? _markPaidReceipts;

  /// What this device knows that adding a record of a kind needs.
  final Future<AssistantRecordDefaults> Function(AssistantDoc)? _recordDefaults;

  /// What adding a task for a client needs from it, and the lines billing a
  /// project's work makes, by the app's own rules.
  final Future<AssistantTaskDefaults> Function(String)? _taskDefaults;
  final AssistantProjectLines? _projectLines;

  /// The records this conversation's own cards added (`task:id`): the next of
  /// several is no second one of them.
  final Set<String> _added = {};

  /// When a timer starts, and what its time so far is told by.
  final DateTime Function() _now;

  /// The day a reminder card flags invoices not yet due against, a quote has
  /// expired by, and a payment is dated.
  final Date Function() _today;
  final int maxParallelReads;

  /// The bulk change's plan from a fresh read: the card's rows, and what a
  /// run would send. Null for a change that is not a bulk one. Throws
  /// [AssistantReadFailed] when a record could not be read (as opposed to
  /// not found).
  Future<AssistantBulkPlan?> planFor(AssistantPendingWrite write) async {
    final bulk = _bulkOf(write);
    if (bulk == null) return null;
    final (:doc, :kind) = bulk;
    final ids = [for (final id in write.call.data['ids'] as List) '$id'];
    final read = await _readDocs(doc, ids, schedule: kind.isArchival);
    if (read.failed.isNotEmpty) throw const AssistantReadFailed();
    // Whom an email goes to is read fresh too, never from the device.
    final clients = kind.readsClients
        ? await _readClients({for (final i in read.found.values) i.clientId})
        : null;
    final fresh = doc == AssistantDoc.payment && kind.sendsEmail
        ? await _withReceipts(read.found, clients?.contacts ?? const {})
        : read.found;
    // The level the user named (`reminderN`); otherwise the plan picks it.
    final named = RegExp(
      r'^reminder([123])$',
    ).firstMatch('${write.call.data['email_type'] ?? ''}');
    return planBulk(
      kind,
      ids,
      fresh,
      await _checks(doc, fresh.values.toList()),
      doc: doc,
      contacts: clients?.contacts ?? const {},
      deletedClients: {...?clients?.deleted, ...?clients?.missing},
      hiddenClients: clients?.hidden ?? const {},
      mayCharge: kind == AssistantBulkKind.restore
          ? await _chargedIfRestored(doc, fresh.values)
          : const {},
      reminderLevel: named == null ? null : int.parse(named.group(1)!),
      today: _today(),
      now: _now(),
      userId: _gates().userId,
    );
  }

  /// Those of [ids], records of [doc], that restoring could charge a client's
  /// saved card for, or that can't be told. Never throws.
  Future<Set<String>> mayCharge(AssistantDoc doc, List<String> ids) async {
    if (doc != AssistantDoc.invoice && doc != AssistantDoc.client) {
      return const {};
    }
    final read = await _readDocs(doc, ids, schedule: true);
    return {
      ...read.failed,
      ...read.hidden,
      ...await _chargedIfRestored(doc, read.found.values),
    };
  }

  /// Those of [records] whose restoring could charge a client's saved card,
  /// which the assistant never does: an invoice the server bills on its own
  /// ([AssistantDocFacts.autoBills]), and a client it bills one for.
  Future<Set<String>> _chargedIfRestored(
    AssistantDoc doc,
    Iterable<AssistantDocFacts> records,
  ) async => {
    for (final r in records)
      if (r.isArchived &&
          !r.isDeleted &&
          (doc == AssistantDoc.invoice
              ? r.autoBills
              : doc == AssistantDoc.client && await _autoBilled(r.id)))
        r.id,
  };

  /// Whether a client has an active recurring invoice that bills its card
  /// (none is sent while the client is archived), or an unpaid invoice that
  /// does; true too where that can't be told.
  Future<bool> _autoBilled(String clientId) async {
    const needs = {EntityType.recurringInvoice, EntityType.invoice};
    if (needs.any(_gates().ownOnly.contains)) return true;
    Future<bool> any(
      String tool,
      String status,
      bool Function(Map<String, Object?> row) bills,
    ) async {
      final read = await _allRows(tool, {
        'client_id': clientId,
        'client_status': status,
        'status': 'active',
      });
      return read == null || read.denied || read.more || read.rows.any(bills);
    }

    return await any('recurring_invoices', 'active', (r) {
          // As `SendRecurring` bills the invoice it makes.
          final how = '${r['auto_bill'] ?? ''}';
          return how == 'always' ||
              (how != 'off' && assistantIsOn(r['auto_bill_enabled']));
        }) ||
        await any(
          'invoices',
          'unpaid',
          (r) => AssistantDocFacts.fromJson(r).autoBills,
        );
  }

  /// [payments], each with whom its receipt goes to.
  Future<Map<String, AssistantDocFacts>> _withReceipts(
    Map<String, AssistantDocFacts> payments,
    Map<String, List<AssistantContact>> contacts,
  ) async {
    final toAll =
        await _receiptsToAll?.call(contacts.keys.toSet()) ?? const <String>{};
    final invoices = (await _readDocs(
      AssistantDoc.invoice,
      {
        for (final p in payments.values)
          if (toAll.contains(p.clientId)) ...p.paidInvoiceIds,
      }.toList(),
    )).found;
    return {
      for (final MapEntry(key: id, value: p) in payments.entries)
        id: p.withContacts(
          assistantReceiptContacts(
            contacts[p.clientId] ?? const [],
            toAll: toAll.contains(p.clientId),
            invited: [
              for (final i in p.paidInvoiceIds) invoices[i]?.contactIds,
            ],
          ),
        ),
    };
  }

  /// A payment's plan from a fresh read of its client, the invoices it pays
  /// and the client's payments of that day: what the card shows, and what a
  /// run would send. [date] is the day a card already shows. Null for any
  /// other change. Throws [AssistantReadFailed] when one could not be read.
  Future<AssistantPaymentPlan?> paymentPlanFor(
    AssistantPendingWrite write, {
    Date? date,
  }) async {
    if (_createdDoc(write) != AssistantDoc.payment) return null;
    final data = write.call.data;
    final clientId = '${data['client_id']}';
    final day = date ?? Date.tryParse('${data['date'] ?? ''}') ?? _today();
    final clients = await _readClients({clientId});
    final missing = clients.missing.contains(clientId);
    final hidden = missing || clients.hidden.contains(clientId);
    final read = await _readDocs(AssistantDoc.invoice, [
      for (final line in data['invoices'] as List? ?? const [])
        '${(line as Map)['invoice_id']}',
    ]);
    if (read.failed.isNotEmpty) throw const AssistantReadFailed();
    final sameDay = hidden
        ? (rows: const <Map<Object?, Object?>>[], full: false)
        : await _paymentsOn(clientId, day);
    if (sameDay == null) throw const AssistantReadFailed();
    return planPayment(
      data,
      date: day,
      invoices: read.found,
      hidden: read.hidden,
      checks: await _checks(AssistantDoc.invoice, read.found.values.toList()),
      defaults: hidden || _paymentDefaults == null
          ? const AssistantPaymentDefaults()
          : await _paymentDefaults(clientId, day),
      contacts: clients.contacts[clientId],
      clientDeleted: clients.deleted.contains(clientId),
      clientHidden: hidden,
      clientMissing: missing,
      sameDay: sameDay.rows,
      currency: write.input['currency'] as String?,
    );
  }

  /// The client's payments of [day] (one page), and whether the page was full;
  /// null when they could not be read.
  Future<({List<Map<Object?, Object?>> rows, bool full})?> _paymentsOn(
    String clientId,
    Date day,
  ) async {
    final AssistantToolOutcome result;
    try {
      result = await _reads.run(
        McpCall(
          tool: AssistantDoc.payment.path,
          operation: 'index',
          query: {
            'client_id': clientId,
            'date_range': 'date,${day.toIso()},${day.toIso()} 23:59:59',
            'status': 'active,archived',
            'sort': 'date|desc',
            'per_page': '$_page',
          },
        ),
      );
    } catch (_) {
      return null;
    }
    final body = result is AssistantToolSucceeded ? result.body : null;
    final rows = body is Map ? body['data'] : null;
    if (rows is! List) return null;
    return (
      rows: [...rows.whereType<Map<Object?, Object?>>()],
      full: rows.length >= _page,
    );
  }

  /// The plan for adding a client, a product, a vendor, an expense, a task or a
  /// project, from a fresh read of the records it names and of those like it:
  /// what the card shows, and what a run would send. [date] is the day a card
  /// already shows, and [now] the moment it was drawn.
  /// Null for any other change. Throws [AssistantReadFailed] when one could
  /// not be read (as opposed to not found).
  Future<AssistantRecordPlan?> recordPlanFor(
    AssistantPendingWrite write, {
    Date? date,
    DateTime? now,
  }) async {
    final spec = kAssistantRecords[write.name];
    if (spec == null) return null;
    final defaults =
        await _recordDefaults?.call(spec.doc) ??
        const AssistantRecordDefaults();
    final data = {...write.call.data};
    final refs = <String, Map<Object?, Object?>>{};
    final derived = <String>{};
    for (final ref in spec.refs) {
      if (ref.from case final from?) {
        final id = '${refs[from.key]?[from.field] ?? ''}';
        if (id.isNotEmpty && !data.containsKey(ref.key)) {
          data[ref.key] = id;
          derived.add(ref.key);
        }
      }
      final id = data[ref.key];
      if (id is! String) continue;
      final found = await _readRef(ref, id, defaults);
      if (found != null) refs[ref.key] = found;
    }
    final inputs = AssistantRecordInputs(
      data: data,
      today: date ?? _today(),
      defaults: defaults,
      refs: refs,
      derived: derived,
      now: now ?? _now(),
      task: spec.doc == AssistantDoc.task
          ? await _taskDefaults?.call('${data['client_id'] ?? ''}') ??
                const AssistantTaskDefaults()
          : const AssistantTaskDefaults(),
    );
    final rows = <Map<Object?, Object?>>[];
    // By the record as it will be saved, its date filled in.
    for (final call in spec.lookups(spec.draft(inputs).data)) {
      final listed = await _rowsOf(call);
      if (listed == null) throw const AssistantReadFailed();
      rows.addAll(listed);
    }
    return planRecord(spec, inputs, rows: rows);
  }

  /// The plan for billing a project, from a fresh read of it and of its
  /// unbilled tasks and expenses: the invoice the card shows, and a run would
  /// save. Null for any other change. Throws [AssistantReadFailed] when one
  /// could not be read (as opposed to not found).
  Future<AssistantProjectInvoicePlan?> projectPlanFor(
    AssistantPendingWrite write,
  ) async {
    if (write.name != 'invoice_project') return null;
    final id = write.call.parameters['project'] ?? '';
    final project = await _readRef(
      const AssistantRecordRefSpec('project_id', 'projects', 'project'),
      id,
      const AssistantRecordDefaults(),
    );
    if (project == null) {
      return assistantProjectRefused(
        id,
        key: 'assistant_project_missing',
        text:
            "the project was not found, is deleted, or is not the user's to "
            'see: look it up again',
      );
    }
    final tasks = await _allRows('tasks', {
      'project_id': id,
      'client_status': 'uninvoiced',
      'status': 'active',
      'sort': 'date|desc',
    });
    final expenses = await _allRows('expenses', {
      'project_id': id,
      'client_status': 'pending',
      'status': 'active',
      'sort': 'date|desc',
    });
    if (tasks == null || expenses == null) throw const AssistantReadFailed();
    const tooMuch = 'assistant_project_too_much';
    if (tasks.more || expenses.more) {
      return assistantProjectRefused(
        id,
        key: tooMuch,
        text:
            'it has too much to bill for one card: the user does it from the '
            "project's own menu (Invoice Project)",
      );
    }
    Future<AssistantPlanChecks> checks(
      AssistantDoc doc,
      List<Map<String, Object?>> rows,
    ) => _checks(doc, [for (final r in rows) AssistantDocFacts.fromJson(r)]);
    final json = project.cast<String, Object?>();
    final clientId = '${json['client_id'] ?? ''}';
    // What an expense that names no currency is in, the company's, and what
    // the client is billed in.
    final company = expenses.rows.isEmpty
        ? null
        : (await _recordDefaults?.call(AssistantDoc.expense))?.currencyId;
    final client = expenses.rows.isEmpty || clientId.isEmpty
        ? null
        : (await _taskDefaults?.call(clientId))?.currencyId;
    final work = assistantBillableWork(
      clientId: clientId,
      currencyId: client == null || client.isEmpty ? company ?? '' : client,
      companyCurrencyId: company ?? '',
      tasks: tasks.rows,
      expenses: expenses.rows,
      taskChecks: await checks(AssistantDoc.task, tasks.rows),
      expenseChecks: await checks(AssistantDoc.expense, expenses.rows),
      now: _now(),
    );
    final lines = work.tasks.isEmpty && work.expenses.isEmpty
        ? const <Map<String, Object?>>[]
        : await _projectLines!(json, work.tasks, work.expenses);
    final ownOnly = _gates().ownOnly;
    return planProjectInvoice(
      json,
      lines: lines,
      leftOut: work.leftOut,
      ownOnly: {
        if (tasks.denied || ownOnly.contains(EntityType.task))
          AssistantDoc.task,
        if (expenses.denied || ownOnly.contains(EntityType.expense))
          AssistantDoc.expense,
      },
    );
  }

  /// Every row of a list, up to [kAssistantMaxProjectLines], whether there are
  /// more, and whether the user may not list them at all; null when it could
  /// not be read.
  Future<({List<Map<String, Object?>> rows, bool more, bool denied})?> _allRows(
    String tool,
    Map<String, String> query,
  ) async {
    final out = <String, Map<String, Object?>>{};
    var denied = false;
    for (var page = 1; out.length <= kAssistantMaxProjectLines; page++) {
      final rows = await _rowsOf(
        McpCall(
          tool: tool,
          operation: 'index',
          query: {
            ...query,
            'per_page': '$_page',
            if (page > 1) 'page': '$page',
          },
        ),
        onDenied: () => denied = true,
      );
      if (rows == null) return null;
      // A list that changes as it is read can repeat a row; billed once.
      final before = out.length;
      for (final r in rows) {
        out['${r['id']}'] = r.cast<String, Object?>();
      }
      if (rows.length < _page || out.length == before) {
        return (rows: [...out.values], more: false, denied: denied);
      }
    }
    return (rows: [...out.values], more: true, denied: denied);
  }

  /// The record a new one names; null when it isn't there for this user.
  Future<Map<Object?, Object?>?> _readRef(
    AssistantRecordRefSpec ref,
    String id,
    AssistantRecordDefaults defaults,
  ) async {
    if (ref.type == 'expense_category') {
      final name = defaults.categoryNames[id];
      if (name != null) return {'id': id, 'name': name};
    }
    final AssistantToolOutcome result;
    try {
      result = await _reads.run(ref.show(id));
    } catch (_) {
      throw const AssistantReadFailed();
    }
    switch (result) {
      case AssistantToolSucceeded(:final body):
        final data = _dataOf(body);
        if (data == null) throw const AssistantReadFailed();
        return data['is_deleted'] == true ? null : data;
      case AssistantToolFailed(:final message, :final denied):
        if (denied || message == kAssistantNoSuchRecord) return null;
        throw const AssistantReadFailed();
    }
  }

  /// The rows a list read answers; none where the user may not list them
  /// ([onDenied]), and null when it could not be read.
  Future<List<Map<Object?, Object?>>?> _rowsOf(
    McpCall call, {
    void Function()? onDenied,
  }) async {
    final AssistantToolOutcome result;
    try {
      result = await _reads.run(call);
    } catch (_) {
      return null;
    }
    switch (result) {
      case AssistantToolFailed(:final denied):
        if (denied) onDenied?.call();
        return denied ? const [] : null;
      case AssistantToolSucceeded(:final body):
        final rows = body is Map ? body['data'] : null;
        return rows is List
            ? [...rows.whereType<Map<Object?, Object?>>()]
            : null;
    }
  }

  /// The document a change saves; null for one that saves none.
  static AssistantDoc? _createdDoc(AssistantPendingWrite write) =>
      write.call.operation == 'store'
      ? AssistantDoc.ofTool(write.call.tool)
      : null;

  /// Why the user can't make the change [write] proposes at all, as a
  /// copy-deck key: they may not create what it saves, or the module of what
  /// it changes (or makes) is off. The card says so, and the run checks it
  /// again.
  String? blockedKey(AssistantPendingWrite write) {
    final gates = _gates();
    if (_createdDoc(write) case final doc?) {
      if (gates.cannotCreate[doc] case final key?) return key;
      return write.call.data['email_receipt'] == 'true' && !gates.maySendEmails
          ? 'assistant_emails_disabled'
          : null;
    }
    if (write.name == 'make_invoice_recurring') {
      return gates.cannotCreate[AssistantDoc.recurringInvoice];
    }
    if (write.name == 'invoice_project') {
      return gates.modulesOff.contains(AssistantDoc.project)
          ? 'assistant_module_off'
          : gates.cannotCreate[AssistantDoc.invoice];
    }
    final bulk = _bulkOf(write);
    if (bulk == null) return null;
    return {
          bulk.doc,
          if (bulk.kind == AssistantBulkKind.convert) AssistantDoc.invoice,
        }.any(gates.modulesOff.contains)
        ? 'assistant_module_off'
        : null;
  }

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

  /// A recurring invoice's plan: when it goes out, and what its client has
  /// already; for an invoice made recurring, from a fresh read of it too.
  /// [first] is the first day a card already shows. Null for any other change.
  /// Throws [AssistantReadFailed] when one could not be read (as opposed to not
  /// found).
  Future<AssistantRecurringPlan?> recurringPlanFor(
    AssistantPendingWrite write, {
    Date? first,
  }) async {
    if (write.name == 'create_recurring_invoice') {
      final data = write.call.data;
      final clientId = '${data['client_id']}';
      final client = await _readClients({clientId});
      return AssistantRecurringPlan(
        schedule: AssistantSchedule.of(data),
        existing: await _recurringOf(clientId),
        clientArchived: client.archived.contains(clientId),
        contacts: client.contacts[clientId],
      );
    }
    if (write.name != 'make_invoice_recurring') return null;
    var schedule = AssistantSchedule.read(
      AssistantToolArgs(write.name, write.input),
      needsFirst: false,
    );
    if (first != null) schedule = schedule.startingOn(first);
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
        final clientId = '${data['client_id'] ?? ''}';
        final client = await _readClients({clientId});
        return planRecurring(
          data,
          schedule,
          today: _today(),
          existing: await _recurringOf(clientId),
          clientArchived: client.archived.contains(clientId),
          contacts: client.contacts[clientId],
        );
      case AssistantToolFailed(:final message):
        if (message != kAssistantNoSuchRecord) {
          throw const AssistantReadFailed();
        }
        return AssistantRecurringPlan.notFound(
          write.call.parameters['invoice'] ?? '',
          schedule,
        );
    }
  }

  /// The recurring invoices [clientId] has that are not over (a page of them):
  /// none where the user may not list them.
  Future<List<AssistantRecurringRef>> _recurringOf(String clientId) async {
    if (clientId.isEmpty) return const [];
    final rows = await _rowsOf(
      McpCall(
        tool: AssistantDoc.recurringInvoice.path,
        operation: 'index',
        query: {
          'client_id': clientId,
          'client_status': 'draft,active,paused',
          'status': 'active',
          'per_page': '$_page',
        },
      ),
    );
    if (rows == null) throw const AssistantReadFailed();
    return [
      for (final r in rows)
        (
          id: '${r['id'] ?? ''}',
          number: '${r['number'] ?? ''}',
          frequencyId: '${r['frequency_id'] ?? ''}',
        ),
    ];
  }

  /// Whether there is no such client: a card that can't be drawn without it is
  /// then one to refuse, not to read again.
  Future<bool> clientMissing(String clientId) async {
    try {
      return (await _readClients({clientId})).missing.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// The clients' contacts, by client, which of them are deleted, which only
  /// archived, which the user may not see, and which don't exist; throws [AssistantReadFailed] when
  /// a client could not be read.
  Future<
    ({
      Map<String, List<AssistantContact>> contacts,
      Set<String> deleted,
      Set<String> archived,
      Set<String> hidden,
      Set<String> missing,
    })
  >
  _readClients(Set<String> clientIds) async {
    final out = <String, List<AssistantContact>>{};
    final deleted = <String>{};
    final archived = <String>{};
    final hidden = <String>{};
    final missing = <String>{};
    for (final id in clientIds..remove('')) {
      final result = await _reads.run(
        McpCall(tool: 'clients', operation: 'show', parameters: {'client': id}),
      );
      if (result is AssistantToolFailed && result.denied) {
        hidden.add(id);
        continue;
      }
      if (result is AssistantToolFailed &&
          result.message == kAssistantNoSuchRecord) {
        missing.add(id);
        continue;
      }
      final data = result is AssistantToolSucceeded
          ? _dataOf(result.body)
          : null;
      if (data == null) throw const AssistantReadFailed();
      if (data['is_deleted'] == true) {
        deleted.add(id);
      } else if (AssistantDocFacts.fromJson(data).isArchived) {
        archived.add(id);
      }
      out[id] = [
        for (final c in data['contacts'] as List? ?? const [])
          if (c is Map) AssistantContact.fromJson(c.cast<String, Object?>()),
      ];
    }
    return (
      contacts: out,
      deleted: deleted,
      archived: archived,
      hidden: hidden,
      missing: missing,
    );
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
          ? await _runClone(
              write,
              card?.clone,
              card?.date,
              expectedTotal,
              attempt,
            )
          : write.name == 'make_invoice_recurring'
          ? await _runRecurring(
              write,
              card?.recurring,
              card?.date,
              expectedTotal,
              attempt,
            )
          : write.name == 'invoice_project'
          ? await _runProject(
              write,
              card?.project,
              card?.create,
              card?.date,
              expectedTotal,
              attempt,
            )
          : _createdDoc(write) == AssistantDoc.payment
          ? await _runPayment(write, card?.payment, attempt)
          : kAssistantRecords.containsKey(write.name)
          ? await _runRecord(write, card?.record, attempt)
          : switch (_bulkOf(write)) {
              (:final doc, :final kind) => await _runBulk(
                write,
                doc,
                kind,
                card?.plan,
                attempt,
                receipts: card?.receiptClientIds ?? const {},
              ),
              null => await _runCreate(
                write,
                card?.create,
                card?.date,
                expectedTotal,
                attempt,
              ),
            };
    } on AssistantReadFailed {
      final doc = AssistantDoc.ofTool(write.call.tool) ?? AssistantDoc.invoice;
      outcome = _notDone(
        doc.readFailedKey,
        'Not done: the ${doc.many} could not be read just now.',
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
            AssistantDoc.ofChange(write.name, write.call.tool) ??
                AssistantDoc.invoice,
            outcome,
          );
        } catch (_) {
          // The lists catch up on the next refresh; the outcome stands.
        }
      }());
    }
    return outcome;
  }

  static ({AssistantDoc doc, AssistantBulkKind kind})? _bulkOf(
    AssistantPendingWrite write,
  ) => assistantBulkOf(write.name, write.call);

  Future<AssistantWriteOutcome> _runBulk(
    AssistantPendingWrite write,
    AssistantDoc doc,
    AssistantBulkKind kind,
    AssistantBulkPlan? approvedPlan,
    _Attempt attempt, {
    required Set<String> receipts,
  }) async {
    if (approvedPlan == null) {
      return _notDone(
        doc.readFailedKey,
        'Not done: the ${doc.path} could not be read, so nothing was approved.',
      );
    }
    if (blockedKey(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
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
    // Whose mark paid emails a receipt the approved card said nothing of.
    final receiptsSince = kind != AssistantBulkKind.markPaid
        ? const <String>{}
        : (await _markPaidReceipts?.call({
                    for (final r in plan.rows)
                      if (r.isSent) r.record.clientId,
                  }) ??
                  const <String>{})
              .difference(receipts);
    // Only what the approved card showed going ahead, still passing, and
    // still as the card showed it: a record whose amounts, status or
    // recipients changed since is not what the user approved.
    final approved = {for (final r in approvedPlan.rows) r.record.id: r};
    String? changed(AssistantPlanRow now) {
      final then = approved[now.record.id];
      if (then == null || !then.isSent) return 'assistant_skip_not_approved';
      final a = then.record;
      final b = now.record;
      if (a.statusId != b.statusId ||
          a.balance != b.balance ||
          a.amount != b.amount) {
        return 'assistant_skip_changed';
      }
      if (kind.sendsEmail && !_sameRecipients(a, approvedPlan, b, plan)) {
        return 'assistant_skip_changed';
      }
      if (receiptsSince.contains(b.clientId)) return 'assistant_skip_changed';
      // Set to auto-bill since, which the card didn't say.
      if (now.chargesOnceDue && !then.chargesOnceDue) {
        return 'assistant_skip_changed';
      }
      // A reminder the server's own run sent since: the card's count of
      // what this invoice had is out of date.
      if (kind == AssistantBulkKind.remind &&
          a.nextReminder != b.nextReminder) {
        return 'assistant_skip_changed';
      }
      // Someone stopped it, or logged time on it.
      if (kind.isTimer && a.timeLog != b.timeLog) {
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
        send.add(r.record.id);
      } else {
        skipped[r.record.id] = reason;
      }
    }
    final numbers = {
      for (final r in plan.rows) r.record.id: r.record.label(doc),
    };
    // The same, as the model reads it.
    final names = {
      for (final r in plan.rows) r.record.id: r.record.modelLabel(doc),
    };
    if (send.isEmpty) {
      return AssistantWriteOutcome(
        status: AssistantWriteStatus.notDone,
        reasonKey: 'assistant_nothing_left',
        skipped: skipped,
        modelText: 'Nothing was done: ${_describe(skipped, names)}.',
      );
    }

    final call = McpCall(
      tool: write.call.tool,
      operation: write.call.operation,
      data: {
        ...write.call.data,
        'ids': send,
        // The reminder the approved card showed, for every one of them.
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
        ids: _logged(doc, kind, send),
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
    final Map<String, AssistantDocFacts> after;
    switch (result) {
      case AssistantWriteCallFailed(:final message, :final status):
        attempt.finished = true;
        await _log.finish(writeId, outcome: 'failed');
        return _refusedByServer(message, doc: doc, kind: kind, status: status);
      case AssistantWriteCallUnknown():
        // The answer was lost: read the records again to settle it.
        after = (await _readDocs(doc, send)).found;
        settled = settleBulk(plan, send, after, answered: false);
      case AssistantWriteCallDone(:final body):
        // The answer lists one page (20) of the records: read the rest.
        final returned = _docsIn(body);
        final absent = [
          for (final id in send)
            if (!returned.containsKey(id)) id,
        ];
        // A failed read (it never throws) leaves those unknown;
        // the ones the answer confirmed stay settled.
        if (absent.isNotEmpty) {
          returned.addAll((await _readDocs(doc, absent)).found);
        }
        after = returned;
        settled = settleBulk(plan, send, returned, answered: true);
    }
    // A draft marked sent (or paid) gets its number now: the receipt and the
    // model name it by that one.
    for (final e in after.entries) {
      final label = e.value.label(doc);
      if (label.isNotEmpty) numbers[e.key] = label;
      final name = e.value.modelLabel(doc);
      if (name.isNotEmpty) names[e.key] = name;
    }
    return _bulkOutcome(
      writeId,
      attempt,
      plan,
      settled,
      skipped,
      numbers,
      names,
      after: after,
      level: approvedPlan.reminderLevel,
    );
  }

  /// The invoice each of [ids], quotes now converted, became: what it names
  /// as its invoice, read for its number and total. One that couldn't be read
  /// is still linked.
  Future<Map<String, AssistantCreatedRecord>> _invoicesMade(
    AssistantBulkPlan plan,
    List<String> ids,
    Map<String, AssistantDocFacts> after,
  ) async {
    final quoted = {for (final r in plan.rows) r.record.id: r.record.amount};
    final made = {
      for (final id in ids)
        if (after[id]?.invoiceId case final invoice? when invoice.isNotEmpty)
          id: invoice,
    };
    final read = (await _readDocs(
      AssistantDoc.invoice,
      made.values.toSet().toList(),
    )).found;
    return {
      for (final MapEntry(key: id, value: invoiceId) in made.entries)
        id: switch (read[invoiceId]) {
          null => AssistantCreatedRecord(AssistantDoc.invoice, invoiceId),
          final invoice => AssistantCreatedRecord(
            AssistantDoc.invoice,
            invoiceId,
            number: invoice.number,
            amount: invoice.amount,
            expectedAmount: _sameAmount(invoice.amount, quoted[id])
                ? null
                : quoted[id],
          ),
        },
    };
  }

  /// [ids] as the server logs them: an archive's say what each is, since the
  /// ids of two types can be equal and the tool doesn't tell.
  static List<String> _logged(
    AssistantDoc doc,
    AssistantBulkKind kind,
    Iterable<String> ids,
  ) => [for (final id in ids) kind.isArchival ? '${doc.type}:$id' : id];

  static bool _sameAmount(String a, String? b) =>
      (num.tryParse(a) ?? 0) == (num.tryParse(b ?? '') ?? 0);

  Future<AssistantWriteOutcome> _bulkOutcome(
    String writeId,
    _Attempt attempt,
    AssistantBulkPlan plan,
    AssistantBulkSettlement settled,
    Map<String, String> skipped,
    Map<String, String> numbers,
    Map<String, String> names, {
    required Map<String, AssistantDocFacts> after,
    int? level,
  }) async {
    final all = {
      ...skipped,
      for (final id in settled.skipped) id: plan.doc.noEditKey,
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
      executedIds: _logged(plan.doc, plan.kind, settled.executed),
      skippedIds: _logged(plan.doc, plan.kind, all.keys),
    );
    final times = {
      if (plan.kind == AssistantBulkKind.stop)
        for (final id in settled.executed)
          if (after[id] case final task?) id: task.runningBy(_now()),
    };
    final created = plan.kind == AssistantBulkKind.convert
        ? await _invoicesMade(plan, settled.executed, after)
        : const <String, AssistantCreatedRecord>{};
    final verb = switch (plan.kind) {
      AssistantBulkKind.markPaid => 'Marked paid',
      AssistantBulkKind.email when plan.doc == AssistantDoc.payment =>
        'Emailed the receipt for payment',
      AssistantBulkKind.email => 'Emailed',
      AssistantBulkKind.remind => 'Sent the ${_levelName(level)} for',
      AssistantBulkKind.markSent => 'Marked sent (no email)',
      AssistantBulkKind.convert => 'Converted',
      AssistantBulkKind.start => 'Started the timer of task',
      AssistantBulkKind.stop => 'Stopped the timer of task',
      AssistantBulkKind.archive => 'Archived ${plan.doc.type}',
      AssistantBulkKind.restore => 'Restored ${plan.doc.type}',
    };
    // A draft may have no number yet: the model then reads its id. A record
    // made out of one is named with its id, which the next change needs.
    String list(List<String> ids) => ids
        .map(
          (id) => switch (created[id]) {
            null when times.containsKey(id) =>
              '${_name(names, id)} (${assistantHours(times[id]!)} logged)',
            null => _name(names, id),
            final made =>
              '${plan.doc.type} ${_name(names, id)} is now draft '
                  '${made.doc.type} '
                  '${made.number.isEmpty ? 'with no number yet' : made.number} '
                  '(${made.doc.type} id ${made.id})',
          },
        )
        .join(', ');
    return AssistantWriteOutcome(
      status: status,
      reasonKey: status == AssistantWriteStatus.notDone
          ? 'assistant_nothing_left'
          : null,
      recordIds: settled.executed,
      unknownIds: settled.unknown,
      created: created,
      times: times,
      skipped: all,
      numbers: {
        for (final id in [...settled.executed, ...settled.unknown])
          if (numbers[id]?.isNotEmpty ?? false) id: numbers[id]!,
      },
      modelText: [
        if (settled.executed.isNotEmpty) '$verb: ${list(settled.executed)}.',
        if (settled.unknown.isNotEmpty)
          'Not confirmed (the server\'s answer was lost; do not retry, ask '
              'the user to check): ${list(settled.unknown)}.'
              '${plan.kind.sendsEmail ? ' A sent status does not show that the email went.' : ''}',
        if (all.isNotEmpty) 'Not done: ${_describe(all, names)}.',
      ].join(' '),
    );
  }

  Future<AssistantWriteOutcome> _runCreate(
    AssistantPendingWrite write,
    AssistantCreateDefaults? defaults,
    Date? date,
    String? expectedTotal,
    _Attempt attempt,
  ) async {
    final doc = _createdDoc(write);
    if (doc == null) {
      return _notDone('assistant_update_app', 'Not done: unknown change.');
    }
    if (blockedKey(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    final recurring = doc == AssistantDoc.recurringInvoice;
    if (recurring && AssistantSchedule.of(write.call.data).isPast(_today())) {
      return _firstPast();
    }
    final clientId = '${write.call.data['client_id']}';
    final clientRefused = await _clientRefused(clientId, recurring: recurring);
    if (clientRefused != null) return clientRefused;

    // The day and the company's default taxes, as the card showed them: what
    // is sent, and hashed.
    final call = McpCall(
      tool: write.call.tool,
      operation: write.call.operation,
      data: {'date': ?date?.toIso(), ...write.call.data, ...?defaults?.taxData},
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
      describe: (id, number, total) => recurring
          ? _savedRecurring(id, number, total)
          : 'Created draft ${doc.type} $id (number $number, total $total)',
    );
  }

  /// A recurring invoice as the model reads it was saved.
  static String _savedRecurring(String id, String number, String total) =>
      'Saved a draft recurring invoice $id (number $number, each invoice '
      '$total); nothing is sent until the user presses Start on it themselves';

  /// The first day of a recurring invoice went by while its card waited: once
  /// started it would go out at once, or the missed ones one after another.
  static AssistantWriteOutcome _firstPast() => _notDone(
    'assistant_recurring_past',
    'Not done: the day of its first invoice has passed. Nothing was saved; ask '
        'for a new one.',
  );

  /// An invoice made recurring: the draft the approved card showed, saved only
  /// while the invoice still reads the same.
  Future<AssistantWriteOutcome> _runRecurring(
    AssistantPendingWrite write,
    AssistantRecurringPlan? approved,
    Date? date,
    String? expectedTotal,
    _Attempt attempt,
  ) async {
    if (approved == null || approved.isSkipped) {
      return _notDone(
        'assistant_read_failed',
        'Not done: the invoice could not be read, so nothing was approved.',
      );
    }
    if (blockedKey(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    if (approved.schedule.isPast(_today())) return _firstPast();
    final now = (await recurringPlanFor(
      write,
      first: approved.schedule.first,
    ))!;
    if (now.skipReasonKey case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    if (!now.savesAs(approved)) {
      return _notDone(
        'assistant_skip_changed',
        'Not done: the invoice changed after the user approved it. Nothing was '
            'saved; ask them to look at it again.',
      );
    }
    final source = now.source!;
    final clientRefused = await _clientRefused(
      source.clientId,
      recurring: true,
    );
    if (clientRefused != null) return clientRefused;

    final call = now.callOn(date);
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');
    return _store(
      write,
      AssistantDoc.recurringInvoice,
      call,
      clientId: source.clientId,
      // The invoice it is made from.
      logIds: [source.id],
      expectedTotal: expectedTotal,
      attempt: attempt,
      describe: _savedRecurring,
    );
  }

  /// A duplicate: the copy the approved card showed, sent only while the
  /// invoice it copies still reads the same (a copy of anything else is not
  /// what the user approved).
  Future<AssistantWriteOutcome> _runClone(
    AssistantPendingWrite write,
    AssistantClonePlan? approved,
    Date? date,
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

    final call = now.callOn(date);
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

  /// A payment: the one the approved card showed, sent only while its client
  /// and invoices still read as it showed them, and none like it was recorded
  /// since.
  Future<AssistantWriteOutcome> _runPayment(
    AssistantPendingWrite write,
    AssistantPaymentPlan? approved,
    _Attempt attempt,
  ) async {
    if (approved == null || approved.isBlocked) {
      return _notDone(
        AssistantDoc.payment.readFailedKey,
        'Not done: nothing was approved.',
      );
    }
    if (blockedKey(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    final now = (await paymentPlanFor(write, date: approved.date))!;
    final changed = now.balancesChangedSince(approved);
    if (changed.isNotEmpty) {
      return AssistantWriteOutcome(
        status: AssistantWriteStatus.notDone,
        reasonKey: 'assistant_payment_changed',
        balances: changed,
        modelText:
            'Not done: what the invoices owe changed after the user approved '
            'it. Nothing was recorded. Now: ${[for (final l in now.lines)
              if (changed.containsKey(l.invoiceId)) 'invoice ${l.invoice!.number} owes ${l.invoice!.balance}'].join(', ')}.',
      );
    }
    if (now.recordedSince(approved)) {
      return _notDone(
        'assistant_payment_recorded_since',
        'Not done: a payment of the same client, amount and date was recorded '
            'meanwhile. Ask the user to check it is not the same one.',
      );
    }
    if (now.problemKey case final key?) {
      return _notDone(key, 'Not done: ${now.problemText}.');
    }
    if (!now.sendsAs(approved)) {
      return _notDone(
        'assistant_skip_changed',
        'Not done: it changed after the user approved it. Nothing was '
            'recorded; ask them to look at it again.',
      );
    }
    final call = now.call;
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');

    final userId = _gates().userId;
    return _store(
      write,
      AssistantDoc.payment,
      call,
      clientId: now.clientId,
      logIds: [now.clientId],
      expectedTotal: '${now.amount}',
      attempt: attempt,
      invoiceIds: [for (final l in now.lines) l.invoiceId],
      // That day's payments like this one: the one that is new after a lost
      // answer is the one it made.
      list: () async {
        final day = await _paymentsOn(now.clientId, now.date);
        return day == null
            ? null
            : (
                ids: {
                  for (final p in day.rows)
                    if (now.made(p, userId: userId)) '${p['id']}',
                },
                full: day.full,
              );
      },
      isOurs: (id) async {
        try {
          final result = await _reads.run(
            assistantShowCall(AssistantDoc.payment, id),
          );
          final data = result is AssistantToolSucceeded
              ? _dataOf(result.body)
              : null;
          return data != null && now.made(data, userId: userId);
        } catch (_) {
          return false;
        }
      },
      describe: (id, number, total) => [
        'Recorded payment $id (number $number, amount $total)',
        if (now.unapplied > Decimal.zero)
          '${now.unapplied} of it is not applied to any invoice',
        now.emailsReceipt ? 'a receipt was emailed' : 'no receipt was emailed',
      ].join('; '),
    );
  }

  /// A project billed: the invoice the approved card showed, saved only while
  /// its work still reads as it showed it. Work billed since is no longer
  /// listed, so it is never billed twice.
  Future<AssistantWriteOutcome> _runProject(
    AssistantPendingWrite write,
    AssistantProjectInvoicePlan? approved,
    AssistantCreateDefaults? defaults,
    Date? date,
    String? expectedTotal,
    _Attempt attempt,
  ) async {
    if (approved == null || approved.isBlocked) {
      return _notDone(
        AssistantDoc.project.readFailedKey,
        'Not done: nothing was approved.',
      );
    }
    if (blockedKey(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    final now = (await projectPlanFor(write))!;
    if (now.problem case final problem?) {
      return _notDone(problem.key, 'Not done: ${problem.text}.');
    }
    if (!now.billsAs(approved)) {
      return _notDone(
        'assistant_skip_changed',
        "Not done: the project's unbilled work changed after the user approved "
            'it. Nothing was saved; ask them to look at it again.',
      );
    }
    final clientRefused = await _clientRefused(now.clientId);
    if (clientRefused != null) return clientRefused;
    final call = now.call({...?defaults?.taxData, 'date': ?date?.toIso()});
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');

    // The invoice its work is on now: what saving it changes about it.
    Future<Set<String>> billedOn() async {
      final tasks = await _readDocs(
        AssistantDoc.task,
        now.taskIds.take(3).toList(),
      );
      final expenses = await _readDocs(
        AssistantDoc.expense,
        now.expenseIds.take(3).toList(),
      );
      return {
        for (final r in [...tasks.found.values, ...expenses.found.values])
          if (r.invoiceId.isNotEmpty) r.invoiceId,
      };
    }

    final outcome = await _store(
      write,
      AssistantDoc.invoice,
      call,
      clientId: now.clientId,
      logIds: [now.projectId],
      expectedTotal: expectedTotal,
      attempt: attempt,
      list: () async => (ids: await billedOn(), full: false),
      isOurs: (id) async => (await billedOn()).contains(id),
      describe: (id, number, total) =>
          'Billed the project on a new draft invoice $id (number $number, '
          'total $total): ${now.taskIds.length} tasks and '
          '${now.expenseIds.length} expenses now read as billed; nothing was '
          'sent${now.ownOnlyText}',
    );
    return outcome.status == AssistantWriteStatus.notDone
        ? outcome
        : outcome.withTouched({
            AssistantDoc.task: now.taskIds,
            AssistantDoc.expense: now.expenseIds,
            AssistantDoc.project: [now.projectId],
          });
  }

  /// A client, a product, a vendor, an expense, a task or a project: the one
  /// the approved card showed, sent only while what it names still reads as it showed it, and
  /// none like it was added since.
  Future<AssistantWriteOutcome> _runRecord(
    AssistantPendingWrite write,
    AssistantRecordPlan? approved,
    _Attempt attempt,
  ) async {
    final spec = kAssistantRecords[write.name]!;
    final doc = spec.doc;
    if (approved == null || approved.isBlocked) {
      return _notDone(doc.readFailedKey, 'Not done: nothing was approved.');
    }
    if (blockedKey(write) case final key?) {
      return _notDone(key, 'Not done: ${_english(key)}.');
    }
    final now = (await recordPlanFor(
      write,
      date: Date.tryParse('${approved.draft.data['date'] ?? ''}'),
      now: approved.now,
    ))!;
    if (now.problem case final problem?) {
      return _notDone('assistant_skip_changed', 'Not done: ${problem.text}.');
    }
    if (!now.sendsAs(approved)) {
      return _notDone(
        'assistant_skip_changed',
        'Not done: it changed after the user approved it. Nothing was saved; '
            'ask them to look at it again.',
      );
    }
    final ours = {
      for (final added in _added)
        if (added.startsWith('${doc.type}:'))
          added.substring(doc.type.length + 1),
    };
    if (now.addedSince(approved, ours: ours)) {
      return _notDone(
        'assistant_record_since',
        'Not done: a ${doc.type} like it was added meanwhile. Ask the user to '
            'check it is not the same one.',
      );
    }
    final call = now.callAt(_now());
    final floor = checkMcpFloor(call, tool: write.name);
    if (floor != null) return _notDone('assistant_error', 'Not done: $floor');

    final userId = _gates().userId;
    bool isOurs(Map<Object?, Object?> row) =>
        row['is_deleted'] != true &&
        (userId == null || '${row['user_id']}' == userId) &&
        spec.made(row, call.data);
    final outcome = await _store(
      write,
      doc,
      call,
      clientId: '',
      logIds: const [],
      expectedTotal: null,
      attempt: attempt,
      // An expense is told by its number, which the server gives it.
      name: doc == AssistantDoc.expense ? '' : now.name,
      // The server's newest first: the one like it that is new after a lost
      // answer is the one it made.
      list: () async {
        final rows = await _rowsOf(
          McpCall(
            tool: doc.path,
            operation: 'index',
            query: {'status': 'active', 'per_page': '$_page'},
          ),
        );
        return rows == null
            ? null
            : (
                ids: {
                  for (final r in rows)
                    if (isOurs(r)) '${r['id']}',
                },
                full: false,
              );
      },
      isOurs: (id) async {
        try {
          final result = await _reads.run(assistantShowCall(doc, id));
          final data = result is AssistantToolSucceeded
              ? _dataOf(result.body)
              : null;
          return data != null && isOurs(data);
        } catch (_) {
          return false;
        }
      },
      describe: (id, number, total) =>
          // An expense goes by its vendor, whose name may be a contact's.
          'Added the ${doc.type}'
          '${doc == AssistantDoc.expense
              ? ' (number $number, '
              : now.name.isEmpty
              ? ' ('
              : ' "${now.name}" ('}'
          '${doc.type} id $id)'
          '${doc != AssistantDoc.task
              ? ''
              : now.draft.startsTimer
              ? '; its timer is running'
              : '; no timer is running'}',
    );
    _added.addAll(outcome.recordIds.map((id) => '${doc.type}:$id'));
    // Its hours go into the project's.
    final project = call.data['project_id'];
    return doc == AssistantDoc.task && project is String
        ? outcome.withTouched({
            AssistantDoc.project: [project],
          })
        : outcome;
  }

  /// Why a new document for [clientId] can't be saved: the client is deleted
  /// or gone, or could not be read, or for a [recurring] one is archived. Null
  /// when it can.
  Future<AssistantWriteOutcome?> _clientRefused(
    String clientId, {
    bool recurring = false,
  }) async {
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
    if (recurring && AssistantDocFacts.fromJson(data).isArchived) {
      return _notDone(
        'assistant_recurring_client_archived',
        'Not done: $kAssistantClientArchived.',
      );
    }
    return null;
  }

  /// Saves a new [doc] (a draft for [clientId], a payment, or another record)
  /// with [call], and settles it: from the answer, or after a lost one from the
  /// record the server named, when [isOurs], or the one new one [list] has (the
  /// client's drafts by the user, of the card's total, or the ones like it).
  /// [describe] words a saved one for the model; [invoiceIds] are the invoices
  /// it changes too, and [name] is what to call one that has a name rather than
  /// a number.
  Future<AssistantWriteOutcome> _store(
    AssistantPendingWrite write,
    AssistantDoc doc,
    McpCall call, {
    required String clientId,
    required List<String> logIds,
    required String? expectedTotal,
    required _Attempt attempt,
    required String Function(String id, String number, String total) describe,
    List<String> invoiceIds = const [],
    String name = '',
    Future<({Set<String> ids, bool full})?> Function()? list,
    Future<bool> Function(String id)? isOurs,
  }) async {
    // Those there before the create: a lost answer is settled by the one that
    // is new afterwards.
    final draftsBefore = await (list?.call() ?? _clientDrafts(doc, clientId));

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
            await (isOurs?.call(entityId) ??
                _isClients(doc, entityId, clientId))) {
          await _log.finish(writeId, outcome: 'done', executedIds: [entityId]);
          return AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            recordIds: [entityId],
            invoiceIds: invoiceIds,
            numbers: {if (name.isNotEmpty) entityId: name},
            modelText:
                'The server\'s answer was lost, but it named the '
                '${doc.one} it created ($entityId), which reads as '
                '${clientId.isEmpty ? 'this one' : 'this client\'s'}: it was '
                'created. Do not create it again.',
          );
        }
        // Otherwise look for the one it would have made. Only a page that
        // held every one before (fewer than a full page) can show which is
        // new: from a full page, an older one past it would read as new.
        final before = draftsBefore == null || draftsBefore.full
            ? null
            : draftsBefore.ids;
        // A colleague may be drafting for this client too: a draft is the
        // user's own, of the total the card showed (none where the server
        // works it out).
        final userId = _gates().userId;
        final after = before == null
            ? null
            : await (list?.call() ??
                  _clientDrafts(
                    doc,
                    clientId,
                    ours: (draft) =>
                        expectedTotal != null &&
                        draft.userId == userId &&
                        _sameAmount(draft.amount, expectedTotal),
                  ));
        final fresh = after?.ids.difference(before!).toList() ?? const [];
        if (fresh.length == 1) {
          await _log.finish(writeId, outcome: 'done', executedIds: fresh);
          return AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            recordIds: fresh,
            invoiceIds: invoiceIds,
            numbers: {if (name.isNotEmpty) fresh.single: name},
            modelText:
                'The server\'s answer was lost, but a new ${switch (doc) {
                  _ when clientId.isEmpty => '${doc.one} like it',
                  AssistantDoc.payment => '${doc.one} for this client',
                  _ => 'draft ${doc.one} for this client',
                }} appeared right after it '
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
          invoiceIds: invoiceIds,
          modelText:
              'The server\'s answer was lost, so whether the ${doc.one} '
              'was created is not confirmed. Do not retry; ask the user to '
              'check ${clientId.isEmpty ? 'their' : 'the client\'s'} '
              '${doc.many}.',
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
          invoiceIds: invoiceIds,
          numbers: {
            if (id is String && name.isNotEmpty)
              id: name
            else if (id is String && '${created?['number'] ?? ''}'.isNotEmpty)
              id: '${created!['number']}',
          },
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
    AssistantDocFacts then,
    AssistantBulkPlan thenPlan,
    AssistantDocFacts now,
    AssistantBulkPlan nowPlan,
  ) {
    List<String>? who(AssistantDocFacts i, AssistantBulkPlan p) {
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

  /// Reads [ids]: those found, those the user may not see (which read as not
  /// there), and those whose read failed for any reason but not existing
  /// (offline, a server error) — never taken as deleted. [schedule]: an
  /// invoice with its payment schedule.
  Future<
    ({
      Map<String, AssistantDocFacts> found,
      Set<String> hidden,
      Set<String> failed,
    })
  >
  _readDocs(AssistantDoc doc, List<String> ids, {bool schedule = false}) async {
    final out = <String, AssistantDocFacts>{};
    final hidden = <String>{};
    final failed = <String>{};
    var next = 0;
    Future<void> worker() async {
      while (next < ids.length) {
        final id = ids[next++];
        final AssistantToolOutcome result;
        try {
          result = await _reads.run(
            assistantShowCall(
              doc,
              id,
              schedule: schedule && doc == AssistantDoc.invoice,
            ),
          );
        } catch (_) {
          // An exception the port lets through (an app too old, a session
          // ended, a server error) is a failed read, never "deleted" — and
          // after a write it leaves only this record unknown.
          failed.add(id);
          continue;
        }
        switch (result) {
          case AssistantToolSucceeded(:final body):
            final data = _dataOf(body);
            if (data == null) {
              failed.add(id);
            } else {
              out[id] = AssistantDocFacts.fromJson(data);
            }
          case AssistantToolFailed(denied: true):
            hidden.add(id);
          case AssistantToolFailed(:final message):
            if (message != kAssistantNoSuchRecord) failed.add(id);
        }
      }
    }

    await Future.wait([
      for (var w = 0; w < maxParallelReads && w < ids.length; w++) worker(),
    ]);
    return (found: out, hidden: hidden, failed: failed);
  }

  /// Whether document [id] reads as [clientId]'s and not deleted.
  Future<bool> _isClients(AssistantDoc doc, String id, String clientId) async {
    final read = (await _readDocs(doc, [id])).found[id];
    return read != null && read.clientId == clientId && !read.isDeleted;
  }

  static const _page = 25;

  /// The client's newest drafts of [doc] (one page of [_page]; only those that
  /// are [ours], where that is asked), and whether the page was full; null when
  /// they could not be read, and then a lost answer stays unknown.
  Future<({Set<String> ids, bool full})?> _clientDrafts(
    AssistantDoc doc,
    String clientId, {
    bool Function(AssistantDocFacts draft)? ours,
  }) async {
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
            'per_page': '$_page',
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
      ids: {
        for (final draft in _docsIn(body).values)
          if (ours?.call(draft) ?? true) draft.id,
      },
      full: rows is List && rows.length >= _page,
    );
  }

  static Map<String, AssistantDocFacts> _docsIn(Object? body) {
    final data = body is Map ? body['data'] : null;
    return {
      if (data is List)
        for (final row in data)
          if (row is Map)
            '${row['id']}': AssistantDocFacts.fromJson(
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
  /// hosted refusals by their message (`InvoiceController::bulk`). A quote
  /// refused (422) stopped qualifying between the re-read and the request, or
  /// expires on its client's day, which may not be this device's; the server's
  /// words for it are the client's ("contact the merchant") or name no quote.
  static AssistantWriteOutcome _refusedByServer(
    String message, {
    AssistantDoc? doc,
    AssistantBulkKind? kind,
    int? status,
  }) {
    final m = message.toLowerCase();
    final quotes = doc == AssistantDoc.quote && status == 422;
    final key = quotes && kind == AssistantBulkKind.convert
        ? 'assistant_convert_refused'
        : quotes
        ? 'assistant_quote_refused'
        // Every bulk change to a quote is refused once the quota is spent.
        : m.contains('email quota')
        ? 'assistant_email_quota'
        : !(kind?.sendsEmail ?? false)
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

  /// A document as the model reads it: its number, or its id while it has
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
    'assistant_skip_no_permission' ||
    'assistant_skip_no_edit' => 'the user cannot edit it',
    'assistant_client_archived' => 'its client is deleted',
    'assistant_skip_client_hidden' =>
      'the user is not allowed to see its client',
    'assistant_payment_pending' => 'a payment that has not gone through yet',
    'assistant_payment_failed' => 'a payment that failed',
    'assistant_payment_refunded' => 'a payment that was refunded',
    'assistant_receipt_no_recipient' =>
      'nobody to send it to: the client has no contact with an email',
    'assistant_no_create_payments' =>
      'the user is not allowed to record payments',
    'assistant_emails_disabled' => 'emails are turned off for this company',
    'assistant_quote_converted' =>
      'already converted to an invoice (its invoice_id)',
    'assistant_quote_expired' => 'past its valid-until date',
    'assistant_einvoice_skip' =>
      'it files an e-invoice, so the user must send it from the invoice '
          'screen',
    'assistant_unsynced' => 'it has unsynced changes on this device',
    'assistant_open_editor' => 'it is open in an editor',
    'assistant_skip_not_found' => 'not found',
    'assistant_skip_changed' =>
      'it changed after the user approved it (balance, status or '
          'recipients)',
    'assistant_skip_no_contact' =>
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
    'assistant_no_create_recurring' =>
      'the user is not allowed to create recurring invoices',
    'assistant_no_create_clients' => 'the user is not allowed to add clients',
    'assistant_no_create_products' => 'the user is not allowed to add products',
    'assistant_no_create_vendors' => 'the user is not allowed to add vendors',
    'assistant_no_create_expenses' => 'the user is not allowed to add expenses',
    'assistant_no_create_tasks' => 'the user is not allowed to add tasks',
    'assistant_no_create_projects' => 'the user is not allowed to add projects',
    'assistant_skip_archived' => 'already archived',
    'assistant_skip_not_archived' => 'not archived',
    'assistant_restore_deleted' =>
      'deleted, not archived: the user restores it from its own screen',
    'assistant_restore_charges' =>
      "restoring it could charge its client's saved card, so the user does it "
          'from its own screen',
    'assistant_task_archived' => 'archived: restore it first',
    'assistant_task_invoiced' => 'already on an invoice',
    'assistant_task_running' => 'its timer is already running',
    'assistant_task_not_running' => 'its timer is not running',
    'assistant_task_stop_first' => 'its timer is running: stop it first',
    'assistant_task_booked' =>
      'it has time booked or logged past now, so the user starts it from its '
          'own screen',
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

/// A record could not be read (offline, a server error): a change is
/// never planned on a guess.
class AssistantReadFailed implements Exception {
  const AssistantReadFailed();
}
