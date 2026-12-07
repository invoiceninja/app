/// The AI assistant's curated tools and how each maps onto exactly one MCP
/// call (docs/ai-assistant.md § Curated tools).
///
/// The model never sees the server's generic MCP domain tools — their
/// compacted OpenAPI schemas lose every description and enum. It sees the
/// curated tools the proxy serves from `config/assistant.php`; the app runs a
/// call by validating the model's input here, mapping it to an [McpCall], and
/// re-checking that call against [checkMcpFloor] before anything is sent.
///
/// The same cases live in `test/domain/assistant/fixtures/tool_cases.json`,
/// which the server PR's tests load too, so the two ends cannot drift.
///
/// Every value is sent as a string: MCP's dispatcher builds the query with
/// `http_build_query`, which turns JSON `true` into `"1"`, and
/// `filter_deleted_clients` only matches the string `"true"`.
library;

import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart'
    show kAssistantCashflowDays;
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_tlds.dart';
import 'package:admin/l10n/transifex_php_parser.dart' show decodeHtmlEntities;

/// How far the rollout has got. Writes are offered only from
/// [AssistantPhase.pitchWrites]; an earlier build refuses them even if the
/// server offers them.
enum AssistantPhase { readOnly, pitchWrites }

/// [device]: the app answers it itself, from what it already knows
/// (`assistant_device_tools.dart`); the others are one MCP call each.
enum AssistantToolKind { read, write, device }

class AssistantTool {
  const AssistantTool(this.name, this.kind, this.phase);

  final String name;
  final AssistantToolKind kind;
  final AssistantPhase phase;

  bool get isWrite => kind == AssistantToolKind.write;

  /// Run on this device, never through MCP.
  bool get isDevice => kind == AssistantToolKind.device;
}

const List<AssistantTool> kAssistantTools = [
  AssistantTool(
    'find_invoices',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool('get_invoice', AssistantToolKind.read, AssistantPhase.readOnly),
  AssistantTool(
    'find_clients',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool('get_client', AssistantToolKind.read, AssistantPhase.readOnly),
  AssistantTool(
    'find_payments',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'find_products',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'list_tax_rates',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'list_payment_terms',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'get_aging_totals',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool('find_quotes', AssistantToolKind.read, AssistantPhase.readOnly),
  AssistantTool('get_quote', AssistantToolKind.read, AssistantPhase.readOnly),
  AssistantTool(
    'find_recurring_invoices',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'get_recurring_invoice',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'find_vendors',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'find_expenses',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'list_expense_categories',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'find_projects',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool('find_tasks', AssistantToolKind.read, AssistantPhase.readOnly),
  AssistantTool(
    'cashflow_outlook',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool('late_payers', AssistantToolKind.read, AssistantPhase.readOnly),
  AssistantTool(
    'explain_invoice',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'explain_quote',
    AssistantToolKind.read,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'find_setting',
    AssistantToolKind.device,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'open_screen',
    AssistantToolKind.device,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'get_settings',
    AssistantToolKind.device,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'build_report',
    AssistantToolKind.device,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'review_account',
    AssistantToolKind.device,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'feature_usage',
    AssistantToolKind.device,
    AssistantPhase.readOnly,
  ),
  AssistantTool(
    'create_invoice',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'mark_invoices_paid',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'email_invoices',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'send_invoice_reminders',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'mark_invoices_sent',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'clone_invoice',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_quote',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'email_quotes',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'mark_quotes_sent',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'convert_quotes',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_recurring_invoice',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'make_invoice_recurring',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'enter_payment',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'email_payment_receipts',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_client',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_product',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_vendor',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_expense',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_task',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'start_tasks',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'stop_tasks',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'create_project',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'invoice_project',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'archive_records',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
  AssistantTool(
    'restore_records',
    AssistantToolKind.write,
    AssistantPhase.pitchWrites,
  ),
];

AssistantTool? assistantTool(String name) {
  for (final t in kAssistantTools) {
    if (t.name == name) return t;
  }
  return null;
}

/// The tools a build at [phase] will run.
List<AssistantTool> assistantToolsFor(AssistantPhase phase) => [
  for (final t in kAssistantTools)
    if (t.phase.index <= phase.index) t,
];

/// The most ids one bulk card may carry, and the page size of every list.
/// Enforced here rather than as `maxItems`, which strict tool schemas don't
/// support.
const int kAssistantMaxIds = 25;
const String kAssistantPageSize = '25';

/// One MCP `tools/call`: the domain tool and its
/// `{operation, parameters, query, data}` arguments.
class McpCall {
  const McpCall({
    required this.tool,
    required this.operation,
    this.parameters = const {},
    this.query = const {},
    this.data = const {},
    this.onlyClient,
  });

  /// The one client the answer is about, where the call itself can't be
  /// narrowed: picked out on this device, never sent.
  final String? onlyClient;

  final String tool;
  final String operation;
  final Map<String, String> parameters;
  final Map<String, String> query;
  final Map<String, Object?> data;

  /// The JSON-RPC `params` of `tools/call`.
  Map<String, Object?> toToolsCallParams() => {
    'name': tool,
    'arguments': {
      'operation': operation,
      if (parameters.isNotEmpty) 'parameters': parameters,
      if (query.isNotEmpty) 'query': query,
      if (data.isNotEmpty) 'data': data,
    },
  };

  Map<String, Object?> toJson() => {
    'tool': tool,
    'operation': operation,
    'parameters': parameters,
    'query': query,
    'data': data,
  };

  @override
  String toString() => 'McpCall(${toJson()})';
}

enum AssistantRefusalCode {
  /// The model named a tool this app doesn't know — a newer server. The UI
  /// says "Update the app to do this here".
  unknownTool,

  /// A tool this build's phase doesn't run yet.
  notInPhase,

  /// The input failed validation; [AssistantToolRefusal.message] tells the
  /// model what to fix.
  invalidInput,

  /// The mapped call fell outside the floor allowlist — a mapping bug.
  floor,
}

class AssistantToolRefusal implements Exception {
  const AssistantToolRefusal(this.code, this.message);
  final AssistantRefusalCode code;

  /// English text for the `tool_result` the model reads.
  final String message;

  @override
  String toString() => 'AssistantToolRefusal(${code.name}: $message)';
}

/// Validates [input] for the curated tool [name] and maps it to the one MCP
/// call it stands for. Throws [AssistantToolRefusal].
///
/// [today] is this device's day: a new quote that would already have expired
/// is turned back to the model, since the server refuses to save one, and so
/// is a payment dated in the future or a recurring invoice whose first is in
/// the past. [paymentTypes] are the ways a payment is
/// made, by name, and [codes] the currencies and countries.
McpCall mapAssistantToolCall(
  String name,
  Object? input, {
  required AssistantPhase phase,
  Date? today,
  AssistantPaymentTypes paymentTypes = AssistantPaymentTypes.none,
  AssistantCodes codes = AssistantCodes.none,
}) {
  final tool = assistantTool(name);
  if (tool == null) {
    throw AssistantToolRefusal(
      AssistantRefusalCode.unknownTool,
      'Unknown tool "$name". This app version cannot run it.',
    );
  }
  if (tool.phase.index > phase.index) {
    throw AssistantToolRefusal(
      AssistantRefusalCode.notInPhase,
      'The tool "$name" is not available yet.',
    );
  }
  if (input is! Map) {
    throw const AssistantToolRefusal(
      AssistantRefusalCode.invalidInput,
      'Tool input must be an object.',
    );
  }
  final args = _Args(name, Map<String, Object?>.from(input));
  final record = kAssistantRecords[name];
  final call = switch (name) {
    _ when record != null => McpCall(
      tool: record.doc.path,
      operation: 'store',
      data: record.read(
        args,
        AssistantRecordContext(
          today: today,
          codes: codes,
          paymentTypes: paymentTypes,
        ),
      ),
    ),
    'find_invoices' => _findInvoices(args),
    'get_invoice' => assistantShowCall(
      AssistantDoc.invoice,
      args.requiredId('id'),
    ),
    'find_quotes' => _findQuotes(args),
    'get_quote' => assistantShowCall(AssistantDoc.quote, args.requiredId('id')),
    'find_recurring_invoices' => _findRecurringInvoices(args),
    'get_recurring_invoice' => assistantShowCall(
      AssistantDoc.recurringInvoice,
      args.requiredId('id'),
    ),
    'find_clients' => _findClients(args),
    'get_client' => McpCall(
      tool: 'clients',
      operation: 'show',
      parameters: {'client': args.requiredId('id')},
    ),
    'find_payments' => _findPayments(args),
    'find_products' => _findProducts(args),
    'find_vendors' => _findVendors(args),
    'find_expenses' => _findExpenses(args),
    'find_projects' => _findProjects(args),
    'find_tasks' => _findTasks(args),
    'list_expense_categories' => _listExpenseCategories(args),
    'list_tax_rates' => _simpleList(args, 'tax_rates'),
    'list_payment_terms' => _simpleList(args, 'payment_terms'),
    'get_aging_totals' => _aging(args),
    'cashflow_outlook' => _cashflow(today ?? Date.today()),
    'late_payers' => McpCall(
      tool: 'charts',
      operation: 'client_payment_analytics',
      onlyClient: args.optionalId('client_id'),
    ),
    'explain_invoice' => assistantShowCall(
      AssistantDoc.invoice,
      args.requiredId('id'),
    ),
    'explain_quote' => assistantShowCall(
      AssistantDoc.quote,
      args.requiredId('id'),
    ),
    'create_invoice' => _createDocument(args, AssistantDoc.invoice),
    'create_quote' => _createDocument(args, AssistantDoc.quote, today: today),
    'create_recurring_invoice' => _createDocument(
      args,
      AssistantDoc.recurringInvoice,
      today: today,
    ),
    'make_invoice_recurring' => _makeRecurring(args, today),
    'mark_invoices_paid' => _bulk(args, 'mark_paid'),
    'email_invoices' => _bulk(args, 'email', emailType: 'invoice'),
    'send_invoice_reminders' => _reminders(args),
    'mark_invoices_sent' => _bulk(args, 'mark_sent'),
    'email_quotes' => _bulk(
      args,
      'email',
      doc: AssistantDoc.quote,
      emailType: 'quote',
    ),
    'mark_quotes_sent' => _bulk(args, 'mark_sent', doc: AssistantDoc.quote),
    'convert_quotes' => _bulk(
      args,
      'convert_to_invoice',
      doc: AssistantDoc.quote,
    ),
    'enter_payment' => _enterPayment(args, today: today, types: paymentTypes),
    'email_payment_receipts' => _bulk(args, 'email', doc: AssistantDoc.payment),
    'start_tasks' => _bulk(args, 'start', doc: AssistantDoc.task),
    'stop_tasks' => _bulk(args, 'stop', doc: AssistantDoc.task),
    'archive_records' => _archive(args, 'archive'),
    'restore_records' => _archive(args, 'restore'),
    // The project to bill: the card reads it and its work, and the invoice the
    // app builds from those reads is what is sent (`invoices.store`).
    'invoice_project' => assistantShowCall(
      AssistantDoc.project,
      args.requiredId('project_id'),
    ),
    // The invoice to copy: the card reads it, and the copy the app builds
    // from that read is what is sent (`invoices.store`, [assistantCloneData]).
    'clone_invoice' => assistantShowCall(
      AssistantDoc.invoice,
      args.requiredId('invoice_id'),
    ),
    _ => throw StateError('unmapped tool $name'),
  };
  args.rejectUnknownKeys();

  // A proposal: a reminder whose level the model left to the app gets it
  // on the card, and a copy is built from the invoice the card reads; the
  // call that is sent is checked again.
  final floor = checkMcpFloor(call, tool: name, proposal: true);
  if (floor != null) {
    throw AssistantToolRefusal(AssistantRefusalCode.floor, floor);
  }
  return call;
}

// ---------------------------------------------------------------------------
// Reads

/// The read of one document; with [schedule], an invoice's payment schedule
/// too.
McpCall assistantShowCall(
  AssistantDoc doc,
  String id, {
  bool schedule = false,
}) => McpCall(
  tool: doc.path,
  operation: 'show',
  parameters: {doc.type: id},
  query: {if (schedule) 'show_schedule': 'true'},
);

const _invoiceStatuses = {'draft', 'unpaid', 'overdue', 'paid', 'cancelled'};
const _invoiceSorts = {
  'date_desc': 'date|desc',
  'due_date_asc': 'due_date|asc',
  'balance_desc': 'balance|desc',
};

/// What `QuoteFilters::client_status` answers, less `upcoming` (a part of
/// `sent`): `sent` leaves out the expired ones, `approved` the converted.
const _quoteStatuses = {
  'draft',
  'sent',
  'approved',
  'rejected',
  'expired',
  'converted',
  'cancelled',
};
const _quoteSorts = {
  'date_desc': 'date|desc',
  'valid_until_asc': 'due_date|asc',
  'amount_desc': 'amount|desc',
};
const _clientSorts = {
  'balance_desc': 'balance|desc',
  'name_asc': 'name|asc',
  'paid_to_date_desc': 'paid_to_date|desc',
};

Map<String, String> _listDefaults({String status = 'active'}) => {
  'per_page': kAssistantPageSize,
  'status': status,
};

McpCall _findInvoices(_Args a) {
  final query = _listDefaults(status: 'active,archived')
    ..['filter_deleted_clients'] = 'true';
  final status = a.optionalEnum('status', _invoiceStatuses);
  if (status == 'overdue') {
    query['overdue'] = 'true';
  } else if (status != null) {
    query['client_status'] = status;
  }
  _documentFilters(a, query, dueField: 'due_date');
  final sort = a.optionalEnum('sort', _invoiceSorts.keys.toSet());
  // `overdue`'s own ordering is ignored server-side, so it is always explicit.
  query['sort'] = sort != null
      ? _invoiceSorts[sort]!
      : (status == 'overdue' ? 'due_date|asc' : 'date|desc');
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'invoices', operation: 'index', query: query);
}

McpCall _findQuotes(_Args a) {
  final query = _listDefaults(status: 'active,archived')
    ..['filter_deleted_clients'] = 'true';
  final status = a.optionalEnum('status', _quoteStatuses);
  if (status != null) query['client_status'] = status;
  _documentFilters(a, query, dueField: 'valid_until');
  final sort = a.optionalEnum('sort', _quoteSorts.keys.toSet());
  query['sort'] = _quoteSorts[sort ?? 'date_desc']!;
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'quotes', operation: 'index', query: query);
}

/// What `RecurringInvoiceFilters::client_status` answers.
const _recurringStatuses = {'draft', 'active', 'paused', 'completed'};
const _recurringSorts = {
  'next_send_date_asc': 'next_send_date_client|asc',
  'amount_desc': 'amount|desc',
};

McpCall _findRecurringInvoices(_Args a) {
  // Not the archived ones, which make no invoices.
  final query = _listDefaults()..['filter_deleted_clients'] = 'true';
  final status = a.optionalEnum('status', _recurringStatuses);
  if (status != null) query['client_status'] = status;
  final clientId = a.optionalId('client_id');
  if (clientId != null) query['client_id'] = clientId;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  final frequency = a.optionalEnum(
    'frequency',
    kAssistantFrequencies.keys.toSet(),
  );
  if (frequency != null) {
    query['frequency_id'] = kAssistantFrequencies[frequency]!;
  }
  final range = a.optionalDateRange(from: 'next_send_from', to: 'next_send_to');
  if (range != null) {
    // Any other keeps the day it would have gone out, and won't.
    if (status != null && status != 'active') {
      throw a.invalid('next_send_from and next_send_to are for active ones.');
    }
    query['client_status'] = 'active';
    query['date_range'] = 'next_send_date_client,${range.$1},${range.$2}';
  }
  final sort = a.optionalEnum('sort', _recurringSorts.keys.toSet());
  query['sort'] = _recurringSorts[sort ?? 'next_send_date_asc']!;
  a.archived(query);
  a.page(query);
  // One that is over keeps its last day for ever, and would come first. What
  // goes out next is only ever an active one.
  if (!query.containsKey('client_status') && query['status'] != 'archived') {
    if (sort == 'next_send_date_asc') {
      query['client_status'] = 'active';
    } else if (number == null && search == null) {
      query['client_status'] = 'draft,active,paused';
    }
  }
  return McpCall(tool: 'recurring_invoices', operation: 'index', query: query);
}

/// The filters every document's list takes. [dueField] is what the model
/// calls its `due_date` (a quote's is when it expires).
void _documentFilters(
  _Args a,
  Map<String, String> query, {
  required String dueField,
}) {
  final clientId = a.optionalId('client_id');
  if (clientId != null) query['client_id'] = clientId;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  final field = a.optionalEnum('date_field', {'date', dueField}) ?? 'date';
  final column = field == dueField ? 'due_date' : 'date';
  final range = a.optionalDateRange();
  if (range != null) query['date_range'] = '$column,${range.$1},${range.$2}';
}

McpCall _findClients(_Args a) {
  final query = _listDefaults(status: 'active,archived');
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  final sort = a.optionalEnum('sort', _clientSorts.keys.toSet());
  query['sort'] = _clientSorts[sort ?? 'name_asc']!;
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'clients', operation: 'index', query: query);
}

McpCall _findPayments(_Args a) {
  // Archived payments are money received too: without them a month's
  // total would be short while claiming to be complete.
  final query = _listDefaults(status: 'active,archived');
  final clientId = a.optionalId('client_id');
  if (clientId != null) query['client_id'] = clientId;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  final range = a.optionalDateRange();
  if (range != null) query['date_range'] = 'date,${range.$1},${range.$2}';
  query['sort'] = 'date|desc';
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'payments', operation: 'index', query: query);
}

McpCall _findProducts(_Args a) {
  final query = _listDefaults();
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  final key = a.optionalText('product_key', max: 255);
  if (key != null) query['product_key'] = key;
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'products', operation: 'index', query: query);
}

/// What `ExpenseFilters::client_status` answers, by what the model calls it.
/// Never `paid`: the server counts any expense whose reference isn't null, and
/// saves a blank one on most.
const _expenseStatuses = {
  'unpaid': 'unpaid',
  'to_invoice': 'pending',
  'invoiced': 'invoiced',
};
const _expenseSorts = {'date_desc': 'date|desc', 'amount_desc': 'amount|desc'};

McpCall _findVendors(_Args a) {
  final query = _listDefaults(status: 'active,archived');
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  query['sort'] = 'name|asc';
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'vendors', operation: 'index', query: query);
}

McpCall _findExpenses(_Args a) {
  final query = _listDefaults(status: 'active,archived');
  final status = a.optionalEnum('status', _expenseStatuses.keys.toSet());
  if (status != null) query['client_status'] = _expenseStatuses[status]!;
  final vendor = a.optionalId('vendor_id');
  if (vendor != null) query['vendor_id'] = vendor;
  final client = a.optionalId('client_id');
  if (client != null) query['client_id'] = client;
  final project = a.optionalId('project_id');
  if (project != null) query['project_id'] = project;
  final category = a.optionalId('category_id');
  if (category != null) query['categories'] = category;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  final range = a.optionalDateRange();
  if (range != null) query['date_range'] = 'date,${range.$1},${range.$2}';
  final sort = a.optionalEnum('sort', _expenseSorts.keys.toSet());
  query['sort'] = _expenseSorts[sort ?? 'date_desc']!;
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'expenses', operation: 'index', query: query);
}

McpCall _findProjects(_Args a) {
  final query = _listDefaults();
  final client = a.optionalId('client_id');
  if (client != null) query['client_id'] = client;
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  query['sort'] = 'name|asc';
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'projects', operation: 'index', query: query);
}

/// What finds a task whose timer is on: its last entry's end is zero, and the
/// entry's note a string (`[1733400000,0,"",true]`). Not the server's
/// `client_status=is_running`, whose flag the first start of a task with no
/// time yet leaves off (`TaskRepository::start`).
const String _runningEntry = ',0,"';

McpCall _findTasks(_Args a) {
  final query = _listDefaults();
  final status = a.optionalEnum('status', {'running', 'unbilled', 'billed'});
  final search = a.optionalText('search', max: 100);
  if (status == 'running') {
    if (search != null) {
      throw a.invalid('search can not be used with status running.');
    }
    query['filter'] = _runningEntry;
  } else if (status != null) {
    query['client_status'] = status == 'billed' ? 'invoiced' : 'uninvoiced';
  }
  if (search != null) query['filter'] = search;
  final client = a.optionalId('client_id');
  if (client != null) query['client_id'] = client;
  final project = a.optionalId('project_id');
  if (project != null) query['project_id'] = project;
  final number = a.optionalText('number', max: 64);
  if (number != null) query['number'] = number;
  query['sort'] = 'date|desc';
  a.archived(query);
  a.page(query);
  return McpCall(tool: 'tasks', operation: 'index', query: query);
}

McpCall _listExpenseCategories(_Args a) {
  final query = _listDefaults();
  final search = a.optionalText('search', max: 100);
  if (search != null) query['filter'] = search;
  query['sort'] = 'name|asc';
  a.page(query);
  return McpCall(tool: 'expense_categories', operation: 'index', query: query);
}

McpCall _simpleList(_Args a, String tool) {
  final query = _listDefaults();
  a.page(query);
  return McpCall(tool: tool, operation: 'index', query: query);
}

McpCall _aging(_Args a) =>
    const McpCall(tool: 'charts', operation: 'analytics_totals');

/// The server's forecast, a day at a time (its weeks and months can lose the
/// last one), from yesterday: overdue money lands on the server's day, which
/// can be behind this device's.
McpCall _cashflow(Date today) => McpCall(
  tool: 'charts',
  operation: 'cashflow_forecast',
  data: {
    'start_date': today.addDays(-1).toIso(),
    'end_date': today.addDays(kAssistantCashflowDays).toIso(),
    'bucket_type': 'daily',
  },
);

// ---------------------------------------------------------------------------
// Writes

const _lineItemKeys = {
  'product_key',
  'notes',
  'cost',
  'quantity',
  'discount',
  'type_id',
  'tax_name1',
  'tax_rate1',
  'tax_name2',
  'tax_rate2',
  'tax_name3',
  'tax_rate3',
};

/// A new draft [doc]. A quote's `due_date` is the day it expires, which the
/// model knows as `valid_until`; a recurring invoice has a schedule, not dates.
McpCall _createDocument(_Args a, AssistantDoc doc, {Date? today}) {
  final data = <String, Object?>{'client_id': a.requiredId('client_id')};
  // Read first: it decides how every line's discount is read.
  // Always sent: a new document defaults to amount discounts on the server
  // (`InvoiceFactory`, `QuoteFactory`), so a percentage the card showed would
  // otherwise be taken as money.
  final amountDiscount = a.optionalBool('is_amount_discount') ?? false;
  data['is_amount_discount'] = amountDiscount;
  final rawLines = a.take('line_items');
  if (rawLines is! List || rawLines.isEmpty || rawLines.length > 50) {
    throw a.invalid('line_items must list 1 to 50 lines.');
  }
  data['line_items'] = [
    for (final (i, raw) in rawLines.indexed)
      _lineItem(a, raw, i, amountDiscount: amountDiscount),
  ];
  final po = a.optionalText('po_number', max: 100);
  if (po != null) data['po_number'] = po;
  final notes = a.optionalText('public_notes', max: 5000, multiline: true);
  if (notes != null) data['public_notes'] = notes;
  final discount = a.optionalNumber(
    'discount',
    min: 0,
    max: amountDiscount ? null : 100,
  );
  if (discount != null) data['discount'] = discount;
  if (doc == AssistantDoc.recurringInvoice) {
    data.addAll(AssistantSchedule.read(a, needsFirst: true, today: today).data);
    return McpCall(tool: doc.path, operation: 'store', data: data);
  }
  final date = a.optionalDate('date');
  if (date != null) data['date'] = date;
  final dueKey = doc == AssistantDoc.quote ? 'valid_until' : 'due_date';
  final due = a.optionalDate(dueKey);
  if (due != null) data['due_date'] = due;
  if (date != null && due != null && due.compareTo(date) < 0) {
    throw a.invalid('$dueKey must not be before date.');
  }
  // The server refuses one that already expired (`IsExpiredRule`), by the
  // client's own day: yesterday's is its to judge.
  if (doc == AssistantDoc.quote &&
      due != null &&
      today != null &&
      due.compareTo(today.addDays(-1).toIso()) < 0) {
    throw a.invalid('$dueKey is in the past.');
  }
  return McpCall(tool: doc.path, operation: 'store', data: data);
}

/// The invoice to make recurring: the card reads it, and the draft the app
/// builds from that read and the schedule asked for, which is only checked
/// here, is what is sent (`recurring_invoices.store`, [planRecurring]).
McpCall _makeRecurring(_Args a, Date? today) {
  AssistantSchedule.read(a, needsFirst: false, today: today);
  return assistantShowCall(AssistantDoc.invoice, a.requiredId('invoice_id'));
}

Map<String, Object?> _lineItem(
  _Args a,
  Object? raw,
  int index, {
  required bool amountDiscount,
}) {
  if (raw is! Map) throw a.invalid('line_items[$index] must be an object.');
  final line = _Args('${a.tool}.line_items[$index]', Map.from(raw));
  final out = <String, Object?>{};
  final key = line.optionalText('product_key', max: 255);
  if (key != null) out['product_key'] = key;
  final notes = line.optionalText('notes', max: 2000, multiline: true);
  if (notes != null) out['notes'] = notes;
  final cost = line.optionalNumber('cost');
  if (cost == null) throw line.invalid('cost is required.');
  out['cost'] = cost;
  final qty = line.optionalNumber('quantity');
  if (qty == null || qty == 0) throw line.invalid('quantity must be non-zero.');
  out['quantity'] = qty;
  // A line has no discount kind of its own: the server applies the
  // invoice's `is_amount_discount` to every line (`InvoiceItemSum`), so a
  // percentage is capped at 100 unless the invoice says amounts.
  final discount = line.optionalNumber(
    'discount',
    min: 0,
    max: amountDiscount ? null : 100,
  );
  if (discount != null) out['discount'] = discount;
  final type = line.optionalEnum('type_id', {'1', '2'});
  out['type_id'] = type ?? '1';
  for (final n in [1, 2, 3]) {
    final name = line.optionalText('tax_name$n', max: 100);
    final rate = line.optionalNumber('tax_rate$n', min: 0, max: 100);
    if ((name == null) != (rate == null)) {
      throw line.invalid('tax_name$n and tax_rate$n go together.');
    }
    if (name != null) {
      out['tax_name$n'] = name;
      out['tax_rate$n'] = rate;
    }
  }
  line.rejectUnknownKeys();
  return out;
}

/// A reminder: `email_type: reminderN` when the user named the level; left
/// out when not, and the card picks it from the invoices it reads
/// ([AssistantBulkPlan.reminderLevel]) before anything is sent.
McpCall _reminders(_Args a) {
  final level = a.optionalNumber('reminder', min: 1, max: 3);
  if (level != null && level != level.roundToDouble()) {
    throw a.invalid('reminder must be 1, 2 or 3.');
  }
  return _bulk(
    a,
    'email',
    emailType: level == null ? null : 'reminder${level.toInt()}',
  );
}

/// The ways a payment is made, by the names the user may call them.
class AssistantPaymentTypes {
  /// [types] gives each type's id every name it goes by, the one to show
  /// first. Two types that share a name: the one it is shown as has it.
  factory AssistantPaymentTypes(Map<String, List<String>> types) {
    final ids = <String, String>{};
    for (var i = 0; types.values.any((names) => i < names.length); i++) {
      for (final MapEntry(key: id, value: names) in types.entries) {
        if (i < names.length) ids.putIfAbsent(_key(names[i]), () => id);
      }
    }
    return AssistantPaymentTypes._(ids..remove(''), [
      for (final MapEntry(key: id, value: names) in types.entries)
        if (names.isNotEmpty && id != kCreditPaymentTypeId) names.first,
    ]);
  }

  const AssistantPaymentTypes._(this._ids, this.names);

  static const none = AssistantPaymentTypes._({}, []);

  final Map<String, String> _ids;

  /// What each is called.
  final List<String> names;

  /// The id of the type called [name]; null for none.
  String? idOf(String name) => _ids[_key(name)];

  static String _key(String name) => name.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true),
    '',
  );
}

/// A payment the user received (`payments.store`): money recorded, never
/// charged. What it leaves out (today's date, the client's usual type) the
/// card fills in before it is sent.
McpCall _enterPayment(
  _Args a, {
  required Date? today,
  required AssistantPaymentTypes types,
}) {
  final amount = a.requiredMoney('amount');
  final data = <String, Object?>{
    'client_id': a.requiredId('client_id'),
    'amount': amount.value,
  };
  final raw = a.take('invoices');
  if (raw != null && raw is! List) throw a.invalid('invoices must be a list.');
  final invoices = raw as List? ?? const [];
  if (invoices.length > kAssistantMaxIds) {
    throw a.invalid('At most $kAssistantMaxIds invoices at a time.');
  }
  var applied = Decimal.zero;
  final seen = <String>{};
  final lines = <Map<String, Object?>>[];
  for (final (i, entry) in invoices.indexed) {
    if (entry is! Map) throw a.invalid('invoices[$i] must be an object.');
    final line = _Args('${a.tool}.invoices[$i]', Map.from(entry));
    final id = line.requiredId('invoice_id');
    final part = line.requiredMoney('amount');
    line.rejectUnknownKeys();
    if (!seen.add(id)) throw a.invalid('invoices lists $id twice.');
    applied += part.decimal;
    lines.add({'invoice_id': id, 'amount': part.value});
  }
  // The server's rule too (`PaymentAmountsBalanceRule`).
  if (applied > amount.decimal) {
    throw a.invalid(
      'the invoices add up to $applied, more than the amount received '
      '(${amount.decimal}).',
    );
  }
  if (lines.isNotEmpty) data['invoices'] = lines;
  final date = a.optionalDate('date');
  // Money already received. A day's grace: the user's day can be ahead.
  if (date != null &&
      today != null &&
      date.compareTo(today.addDays(1).toIso()) > 0) {
    throw a.invalid('date is in the future.');
  }
  if (date != null) data['date'] = date;
  final type = a.optionalPaymentType('payment_type', types);
  if (type != null) data['type_id'] = type;
  final reference = a.optionalText('transaction_reference', max: 100);
  if (reference != null) data['transaction_reference'] = reference;
  // Checked against the client's on the card, never sent.
  a.optionalText('currency', max: 10);
  // Always stated: left out, the server follows the client's settings, which
  // may email a receipt nobody asked for.
  data['email_receipt'] = '${a.optionalBool('email_receipt') ?? false}';
  return McpCall(
    tool: AssistantDoc.payment.path,
    operation: 'store',
    data: data,
  );
}

/// A bulk change to one or more of [doc].
McpCall _bulk(
  _Args a,
  String action, {
  AssistantDoc doc = AssistantDoc.invoice,
  String? emailType,
  String? idsKey,
}) {
  final key = idsKey ?? '${doc.type}_ids';
  final raw = a.take(key);
  if (raw is! List || raw.isEmpty) {
    throw a.invalid('$key must list at least one ${doc.type}.');
  }
  final ids = <String>[];
  for (final id in raw) {
    if (id is! String || !_hashedId.hasMatch(id)) {
      throw a.invalid('$key must be ${doc.type} ids from a lookup.');
    }
    if (!ids.contains(id)) ids.add(id);
  }
  if (ids.length > kAssistantMaxIds) {
    throw a.invalid('At most $kAssistantMaxIds ${doc.path} at a time.');
  }
  return McpCall(
    tool: doc.path,
    operation: 'bulk',
    data: {
      'action': action,
      'ids': ids,
      // Always named when sent: without it the server picks a template
      // from the reminder schedule (`calculateTemplate`).
      'email_type': ?emailType,
    },
  );
}

/// An archive or a restore of one type of record.
McpCall _archive(_Args a, String action) {
  final type = a.optionalEnum('record_type', {
    for (final doc in AssistantDoc.values)
      if (doc.isArchivable) doc.type,
  });
  if (type == null) throw a.invalid('record_type is required.');
  return _bulk(
    a,
    action,
    doc: AssistantDoc.values.firstWhere((doc) => doc.type == type),
    idsKey: 'record_ids',
  );
}

// ---------------------------------------------------------------------------
// The floor: what any MCP call from the assistant may look like, whatever
// the mapping above produced.

const Set<String> _floorDocumentQueryKeys = {
  'per_page',
  'status',
  'filter_deleted_clients',
  'client_status',
  'client_id',
  'number',
  'filter',
  'date_range',
  'sort',
  'page',
};

const Map<String, Set<String>> _floorQueryKeys = {
  'invoices.index': {..._floorDocumentQueryKeys, 'overdue'},
  'quotes.index': _floorDocumentQueryKeys,
  'clients.index': {'per_page', 'status', 'filter', 'number', 'sort', 'page'},
  'payments.index': {
    'per_page',
    'status',
    'client_id',
    'number',
    'date_range',
    'sort',
    'page',
  },
  'products.index': {'per_page', 'status', 'filter', 'product_key', 'page'},
  'vendors.index': {'per_page', 'status', 'filter', 'number', 'sort', 'page'},
  'expenses.index': {
    'per_page',
    'status',
    'client_status',
    'vendor_id',
    'client_id',
    'project_id',
    'categories',
    'number',
    // Only the app's own, to find an expense entered twice.
    'amount',
    'filter',
    'date_range',
    'sort',
    'page',
  },
  'projects.index': {
    'per_page',
    'status',
    'client_id',
    'filter',
    'sort',
    'page',
  },
  'tasks.index': {
    'per_page',
    'status',
    'client_status',
    'client_id',
    'project_id',
    'number',
    'filter',
    'sort',
    'page',
  },
  'expense_categories.index': {'per_page', 'status', 'filter', 'sort', 'page'},
  'recurring_invoices.index': {..._floorDocumentQueryKeys, 'frequency_id'},
  'tax_rates.index': {'per_page', 'status', 'page'},
  'payment_terms.index': {'per_page', 'status', 'page'},
  // Its payment schedule, which can charge its client's card.
  'invoices.show': {'show_schedule'},
  'quotes.show': {},
  'recurring_invoices.show': {},
  'payments.show': {},
  'clients.show': {},
  'products.show': {},
  'vendors.show': {},
  'expenses.show': {},
  'projects.show': {},
  'tasks.show': {},
  'expense_categories.show': {},
  'charts.analytics_totals': {},
  'charts.cashflow_forecast': {},
  'charts.client_payment_analytics': {},
  'invoices.store': {},
  'quotes.store': {},
  // No `start`, no `send_now`.
  'recurring_invoices.store': {},
  'payments.store': {},
  'clients.store': {},
  'products.store': {},
  'vendors.store': {},
  'expenses.store': {},
  'tasks.store': {},
  'projects.store': {},
  'invoices.bulk': {},
  'quotes.bulk': {},
  'payments.bulk': {},
  'clients.bulk': {},
  'products.bulk': {},
  'vendors.bulk': {},
  'expenses.bulk': {},
  'tasks.bulk': {},
  'projects.bulk': {},
};

/// What a new document may send (`create_invoice`, `create_quote`).
const Set<String> _createKeys = {
  'client_id',
  'line_items',
  'date',
  'due_date',
  'po_number',
  'public_notes',
  'discount',
  'is_amount_discount',
  // The company's default tax tiers, which the app adds (as its own New
  // Invoice and New Quote do); never from the model.
  'tax_name1',
  'tax_rate1',
  'tax_name2',
  'tax_rate2',
  'tax_name3',
  'tax_rate3',
};

/// What a new recurring invoice may send: when it is made rather than dated,
/// and never anything that would start it.
final Set<String> _createRecurringKeys = {
  ..._createKeys.difference(const {'due_date'}),
  ...kAssistantScheduleKeys,
};

/// What a copy of an invoice carries (`clone_invoice`), read by the app
/// from the invoice it copies, never written by the model: what the invoice
/// menu's Clone keeps. Never its number, dates, partial, status, payments,
/// project, subscription, auto-bill flag, exchange rate (the server sets
/// it), surcharge tax flags (the company's), documents or e-invoice.
const Set<String> kAssistantCloneKeys = {
  'client_id',
  'line_items',
  'public_notes',
  'private_notes',
  'terms',
  'footer',
  'po_number',
  'discount',
  'is_amount_discount',
  'uses_inclusive_taxes',
  'tax_name1',
  'tax_rate1',
  'tax_name2',
  'tax_rate2',
  'tax_name3',
  'tax_rate3',
  'custom_value1',
  'custom_value2',
  'custom_value3',
  'custom_value4',
  'custom_surcharge1',
  'custom_surcharge2',
  'custom_surcharge3',
  'custom_surcharge4',
  'design_id',
  'assigned_user_id',
  'location_id',
  // The contacts the invoice was for: `{client_contact_id}` each.
  'invitations',
};

/// A copied line's keys: never its link to a task or expense (the server
/// would link that record to the copy), nor anything the server computes.
const Set<String> kAssistantCloneLineKeys = {
  ..._lineItemKeys,
  'product_cost',
  'tax_id',
  'custom_value1',
  'custom_value2',
  'custom_value3',
  'custom_value4',
  'unit_code',
};

/// What billing a project sends, all of it read by the app from the project's
/// tasks and expenses: the model names only the project.
const Set<String> kAssistantProjectInvoiceKeys = {
  'client_id',
  'project_id',
  'line_items',
  'is_amount_discount',
  'tax_name1',
  'tax_rate1',
  'tax_name2',
  'tax_rate2',
  'tax_name3',
  'tax_rate3',
};

/// One of its lines': the task or the expense it bills, which the server then
/// marks as billed.
const Set<String> kAssistantProjectInvoiceLineKeys = {
  ..._lineItemKeys,
  'tax_id',
  'custom_value1',
  'custom_value2',
  'custom_value3',
  'custom_value4',
  'task_id',
  'expense_id',
};

/// What recording a payment may send: never a gateway or a token (a charge),
/// a credit, an idempotency key, a number, a status or a currency (the server
/// saves it in the client's own).
const Set<String> _paymentKeys = {
  'client_id',
  'amount',
  'date',
  'type_id',
  'transaction_reference',
  'invoices',
  'email_receipt',
};

// Not const: a constant set may not repeat an element, and the two share
// keys.
final Map<String, Set<String>> _floorDataKeys = {
  'invoices.store': {
    ..._createKeys,
    ...kAssistantCloneKeys,
    ...kAssistantProjectInvoiceKeys,
  },
  'quotes.store': _createKeys,
  'recurring_invoices.store': {..._createRecurringKeys, ...kAssistantCloneKeys},
  'payments.store': _paymentKeys,
  for (final r in kAssistantRecords.values) '${r.doc.path}.store': r.keys,
  'invoices.bulk': {'action', 'ids', 'email_type'},
  'quotes.bulk': {'action', 'ids', 'email_type'},
  for (final doc in AssistantDoc.values)
    if (doc.isArchivable &&
        doc != AssistantDoc.invoice &&
        doc != AssistantDoc.quote)
      '${doc.path}.bulk': {'action', 'ids'},
  'charts.cashflow_forecast': {'start_date', 'end_date', 'bucket_type'},
};

/// The line keys of each create, whichever tool it is for.
final Map<String, Set<String>> _floorLineKeys = {
  'invoices.store': {
    ..._lineItemKeys,
    ...kAssistantCloneLineKeys,
    ...kAssistantProjectInvoiceLineKeys,
  },
  'quotes.store': _lineItemKeys,
  'recurring_invoices.store': kAssistantCloneLineKeys,
};

/// The keys each tool's create may send, and its lines': a new document
/// only what the model may say, a copy what the app read.
final Map<String, (Set<String>, Set<String>)> _floorStoreKeys = {
  'create_invoice': (_createKeys, _lineItemKeys),
  'create_quote': (_createKeys, _lineItemKeys),
  'create_recurring_invoice': (_createRecurringKeys, _lineItemKeys),
  'make_invoice_recurring': (
    {...kAssistantCloneKeys, 'date', ...kAssistantScheduleKeys},
    kAssistantCloneLineKeys,
  ),
  // And the day its card shows: never the invoice's own.
  'clone_invoice': ({...kAssistantCloneKeys, 'date'}, kAssistantCloneLineKeys),
  'invoice_project': (
    {...kAssistantProjectInvoiceKeys, 'date'},
    kAssistantProjectInvoiceLineKeys,
  ),
};

/// The values a few keys may take, whatever the mapping produced.
const Set<String> _floorStatuses = {'active', 'active,archived', 'archived'};
const Set<String> _floorSorts = {
  'date|desc',
  'due_date|asc',
  'balance|desc',
  'amount|desc',
  'name|asc',
  'paid_to_date|desc',
  'next_send_date_client|asc',
};

const Map<String, Set<String>> _floorParameters = {
  'invoices.show': {'invoice'},
  'quotes.show': {'quote'},
  'recurring_invoices.show': {'recurring_invoice'},
  'payments.show': {'payment'},
  'clients.show': {'client'},
  'products.show': {'product'},
  'vendors.show': {'vendor'},
  'expenses.show': {'expense'},
  'projects.show': {'project'},
  'tasks.show': {'task'},
  'expense_categories.show': {'expense_category'},
};

/// The bulk actions the assistant may run, by document, and the email
/// templates it may send: the invoice or quote email, and an invoice's three
/// reminders. Never the endless reminder, a custom template, or none (the
/// server would then pick one from the reminder schedule). A payment's receipt
/// has only its own template, and names none.
const Map<String, ({Set<String> actions, Set<String> emailTypes})>
_floorBulk = {
  'invoices.bulk': (
    actions: {'mark_paid', 'email', 'mark_sent', 'archive', 'restore'},
    emailTypes: {'invoice', 'reminder1', 'reminder2', 'reminder3'},
  ),
  'quotes.bulk': (
    actions: {'email', 'mark_sent', 'convert_to_invoice', 'archive', 'restore'},
    emailTypes: {'quote'},
  ),
  'payments.bulk': (actions: {'email', 'archive', 'restore'}, emailTypes: {}),
  'tasks.bulk': (
    actions: {'start', 'stop', 'archive', 'restore'},
    emailTypes: {},
  ),
  'clients.bulk': (actions: {'archive', 'restore'}, emailTypes: {}),
  'products.bulk': (actions: {'archive', 'restore'}, emailTypes: {}),
  'vendors.bulk': (actions: {'archive', 'restore'}, emailTypes: {}),
  'expenses.bulk': (actions: {'archive', 'restore'}, emailTypes: {}),
  'projects.bulk': (actions: {'archive', 'restore'}, emailTypes: {}),
};

/// The one MCP call each curated tool may make: `(tool.operation, bulk
/// action, email_type)`. An email's template is pinned per tool, so the
/// invoice email and a reminder can't stand in for each other.
const Map<String, (String, String?, Set<String>?)> _floorToolCalls = {
  'find_invoices': ('invoices.index', null, null),
  'get_invoice': ('invoices.show', null, null),
  'find_quotes': ('quotes.index', null, null),
  'get_quote': ('quotes.show', null, null),
  'find_recurring_invoices': ('recurring_invoices.index', null, null),
  'get_recurring_invoice': ('recurring_invoices.show', null, null),
  'find_clients': ('clients.index', null, null),
  'get_client': ('clients.show', null, null),
  'find_payments': ('payments.index', null, null),
  'find_products': ('products.index', null, null),
  'find_vendors': ('vendors.index', null, null),
  'find_expenses': ('expenses.index', null, null),
  'find_projects': ('projects.index', null, null),
  'find_tasks': ('tasks.index', null, null),
  'list_expense_categories': ('expense_categories.index', null, null),
  'list_tax_rates': ('tax_rates.index', null, null),
  'list_payment_terms': ('payment_terms.index', null, null),
  'get_aging_totals': ('charts.analytics_totals', null, null),
  'cashflow_outlook': ('charts.cashflow_forecast', null, null),
  'late_payers': ('charts.client_payment_analytics', null, null),
  'explain_invoice': ('invoices.show', null, null),
  'explain_quote': ('quotes.show', null, null),
  'create_invoice': ('invoices.store', null, null),
  'create_quote': ('quotes.store', null, null),
  'create_recurring_invoice': ('recurring_invoices.store', null, null),
  'make_invoice_recurring': ('recurring_invoices.store', null, null),
  'mark_invoices_paid': ('invoices.bulk', 'mark_paid', null),
  'email_invoices': ('invoices.bulk', 'email', {'invoice'}),
  'send_invoice_reminders': (
    'invoices.bulk',
    'email',
    {'reminder1', 'reminder2', 'reminder3'},
  ),
  'mark_invoices_sent': ('invoices.bulk', 'mark_sent', null),
  'email_quotes': ('quotes.bulk', 'email', {'quote'}),
  'mark_quotes_sent': ('quotes.bulk', 'mark_sent', null),
  'convert_quotes': ('quotes.bulk', 'convert_to_invoice', null),
  'clone_invoice': ('invoices.store', null, null),
  'enter_payment': ('payments.store', null, null),
  'email_payment_receipts': ('payments.bulk', 'email', null),
  'create_client': ('clients.store', null, null),
  'create_product': ('products.store', null, null),
  'create_vendor': ('vendors.store', null, null),
  'create_expense': ('expenses.store', null, null),
  'create_task': ('tasks.store', null, null),
  'start_tasks': ('tasks.bulk', 'start', null),
  'stop_tasks': ('tasks.bulk', 'stop', null),
  'create_project': ('projects.store', null, null),
  'invoice_project': ('invoices.store', null, null),
  'archive_records': (_anyBulk, 'archive', null),
  'restore_records': (_anyBulk, 'restore', null),
};

/// The bulk call of any document, for a change that takes every type: which
/// actions each allows is [_floorBulk]'s.
const String _anyBulk = '*.bulk';

/// A tool whose sent call the app builds from a read: its proposal is only
/// that read (a copy is built from the invoice it copies).
const Map<String, String> _floorProposalCalls = {
  'clone_invoice': 'invoices.show',
  'make_invoice_recurring': 'invoices.show',
  'invoice_project': 'projects.show',
};

/// Null when [call] is inside the allowlist; otherwise why not. Never trust a
/// mapping alone — this is the second, independent gate.
///
/// With [tool], the curated tool the call stands for, it must also be that
/// tool's one call ([_floorToolCalls]); without it (the MCP ports, which
/// see only the call) any allowed call passes.
///
/// [proposal] is the model's call before its card: a reminder may leave its
/// level out there, and a payment its date, for the card to pick. Nothing is
/// sent without one.
String? checkMcpFloor(McpCall call, {String? tool, bool proposal = false}) {
  final key = '${call.tool}.${call.operation}';
  final queryKeys = _floorQueryKeys[key];
  if (queryKeys == null) return 'MCP call $key is not allowed.';
  final levelPending =
      proposal &&
      tool == 'send_invoice_reminders' &&
      !call.data.containsKey('email_type');
  if (tool != null) {
    final pinned = _floorToolCalls[tool];
    if (pinned == null) return 'Tool $tool has no allowed call.';
    final (sentKey, action, emailTypes) = pinned;
    final pinnedKey = proposal ? _floorProposalCalls[tool] ?? sentKey : sentKey;
    if (pinnedKey == _anyBulk ? call.operation != 'bulk' : key != pinnedKey) {
      return '$tool may only call $pinnedKey.';
    }
    if (action != null && call.data['action'] != action) {
      return '$tool may only run the bulk action $action.';
    }
    final emailType = call.data['email_type'];
    if (emailTypes == null && call.data.containsKey('email_type')) {
      return '$tool must not send an email_type.';
    }
    if (emailTypes != null &&
        !levelPending &&
        !emailTypes.contains(emailType)) {
      return '$tool must send email_type ${emailTypes.join(' or ')}.';
    }
  }

  final badQuery = call.query.keys.where((k) => !queryKeys.contains(k));
  if (badQuery.isNotEmpty) {
    return 'Query keys not allowed: ${badQuery.join(', ')}';
  }
  final perPage = call.query['per_page'];
  if (perPage != null) {
    final n = int.tryParse(perPage);
    if (n == null || n < 1 || n > kAssistantMaxIds) {
      return 'per_page must be 1 to $kAssistantMaxIds.';
    }
  }
  final page = call.query['page'];
  if (page != null && ((int.tryParse(page) ?? 0) < 1)) {
    return 'page must be a positive number.';
  }
  final status = call.query['status'];
  if (status != null && !_floorStatuses.contains(status)) {
    return 'status $status is not allowed.';
  }
  final deleted = call.query['filter_deleted_clients'];
  if (deleted != null && deleted != 'true') {
    return 'filter_deleted_clients must be "true".';
  }
  final schedule = call.query['show_schedule'];
  if (schedule != null && schedule != 'true') {
    return 'show_schedule must be "true".';
  }
  final sort = call.query['sort'];
  if (sort != null && !_floorSorts.contains(sort)) {
    return 'sort $sort is not allowed.';
  }
  final frequency = call.query['frequency_id'];
  if (frequency != null && assistantFrequency(frequency) == null) {
    return 'frequency_id must be 1 to 12.';
  }
  for (final key in const [
    'client_id',
    'vendor_id',
    'project_id',
    'categories',
  ]) {
    final id = call.query[key];
    if (id != null && !_hashedId.hasMatch(id)) return '$key must be an id.';
  }

  final params = _floorParameters[key] ?? const <String>{};
  if (call.parameters.keys.toSet().difference(params).isNotEmpty ||
      params.difference(call.parameters.keys.toSet()).isNotEmpty) {
    return 'Path parameters must be exactly: ${params.join(', ')}';
  }
  if (call.parameters.values.any((v) => !_hashedId.hasMatch(v))) {
    return 'Path parameters must be ids.';
  }

  final isStore = call.operation == 'store';
  final storeKeys = isStore ? _floorStoreKeys[tool] : null;
  final dataKeys = storeKeys?.$1 ?? _floorDataKeys[key] ?? const <String>{};
  final badData = call.data.keys.where((k) => !dataKeys.contains(k));
  if (badData.isNotEmpty) return 'Data keys not allowed: ${badData.join(', ')}';

  if (key == 'charts.cashflow_forecast') {
    final from = Date.tryParse('${call.data['start_date']}');
    final to = Date.tryParse('${call.data['end_date']}');
    final days = from == null ? null : to?.differenceInDays(from);
    // A bucket a day: no more of them than the outlook shows.
    if (days == null || days < 0 || days > kAssistantCashflowDays + 1) {
      return 'A forecast must run at most ${kAssistantCashflowDays + 1} days.';
    }
    if (call.data['bucket_type'] != 'daily') {
      return 'A forecast must be daily.';
    }
  }

  if (_floorBulk[key] case (:final actions, :final emailTypes)?) {
    if (!actions.contains(call.data['action'])) {
      return 'Bulk action ${call.data['action']} is not allowed.';
    }
    final ids = call.data['ids'];
    if (ids is! List || ids.isEmpty || ids.length > kAssistantMaxIds) {
      return 'Bulk ids must list 1 to $kAssistantMaxIds records.';
    }
    if (ids.any((id) => id is! String || !_hashedId.hasMatch(id))) {
      return 'Bulk ids must be ids.';
    }
    final isEmail = call.data['action'] == 'email';
    final emailType = call.data['email_type'];
    if (!isEmail && call.data.containsKey('email_type')) {
      return 'email_type goes only on an email action.';
    }
    if (isEmail &&
        emailTypes.isNotEmpty &&
        !levelPending &&
        !emailTypes.contains(emailType)) {
      return 'An email must name its template: ${emailTypes.join(', ')}.';
    }
  }
  if (isStore) {
    if (assistantRecordOf(call.tool) case final record?) {
      return record.check(call.data, proposal: proposal);
    }
    final client = call.data['client_id'];
    if (client is! String || !_hashedId.hasMatch(client)) {
      return 'client_id must be an id.';
    }
    if (call.tool == AssistantDoc.payment.path) {
      return _checkPayment(call.data, proposal: proposal);
    }
    if (call.data.containsKey('date') && !assistantIsDate(call.data['date'])) {
      return 'date must be YYYY-MM-DD.';
    }
    if (call.tool == AssistantDoc.recurringInvoice.path) {
      final schedule = checkAssistantSchedule(call.data);
      if (schedule != null) return schedule;
    }
    final lines = call.data['line_items'];
    if (lines is! List) return 'line_items missing.';
    final lineKeys = storeKeys?.$2 ?? _floorLineKeys[key] ?? const <String>{};
    final project = call.data['project_id'];
    if (project != null &&
        (project is! String || !_hashedId.hasMatch(project))) {
      return 'project_id must be an id.';
    }
    for (final line in lines) {
      if (line is! Map) return 'line_items entries must be objects.';
      final bad = line.keys.where((k) => !lineKeys.contains(k));
      if (bad.isNotEmpty) {
        return 'Line item keys not allowed: ${bad.join(', ')}';
      }
      for (final link in const ['task_id', 'expense_id']) {
        final id = line[link];
        if (id != null && (id is! String || !_hashedId.hasMatch(id))) {
          return '$link must be an id.';
        }
      }
    }
    // A contact to invite, by id, and nothing else about it.
    final invitations = call.data['invitations'];
    if (invitations != null) {
      if (invitations is! List) return 'invitations must be a list.';
      for (final i in invitations) {
        if (i is! Map ||
            i.length != 1 ||
            i['client_contact_id'] is! String ||
            !_hashedId.hasMatch(i['client_contact_id'] as String)) {
          return 'invitations entries must be {client_contact_id: id}.';
        }
      }
    }
  }
  return null;
}

/// The floor of a payment's values: money received, what of it each invoice
/// gets and no more than all of it, and whether a receipt is emailed, which
/// is never left to the server.
String? _checkPayment(Map<String, Object?> data, {required bool proposal}) {
  Decimal? money(Object? v) {
    final d = v is num && v.isFinite ? Decimal.tryParse('$v') : null;
    return d != null && d > Decimal.zero ? d : null;
  }

  final amount = money(data['amount']);
  if (amount == null) return "A payment's amount must be more than zero.";
  final receipt = data['email_receipt'];
  if (receipt != 'true' && receipt != 'false') {
    return 'A payment must say whether a receipt is emailed.';
  }
  final date = data['date'];
  if (date == null ? !proposal : date is! String || !_isoDate.hasMatch(date)) {
    return 'A payment must be dated YYYY-MM-DD.';
  }
  final type = data['type_id'];
  if (type != null &&
      (type is! String ||
          int.tryParse(type) == null ||
          type == kCreditPaymentTypeId)) {
    return 'Payment type $type is not allowed.';
  }
  final reference = data['transaction_reference'];
  if (reference != null && reference is! String) {
    return 'transaction_reference must be text.';
  }
  if (!data.containsKey('invoices')) return null;
  final invoices = data['invoices'];
  if (invoices is! List ||
      invoices.isEmpty ||
      invoices.length > kAssistantMaxIds) {
    return "A payment's invoices must list 1 to $kAssistantMaxIds.";
  }
  var applied = Decimal.zero;
  final ids = <Object?>{};
  for (final line in invoices) {
    final part = line is Map && line.length == 2 ? money(line['amount']) : null;
    final id = line is Map ? line['invoice_id'] : null;
    if (part == null || id is! String || !_hashedId.hasMatch(id)) {
      return "A payment's invoices must be {invoice_id, amount} each.";
    }
    if (!ids.add(id)) return 'A payment lists each invoice once.';
    applied += part;
  }
  return applied > amount
      ? "A payment can't pay invoices more than its amount."
      : null;
}

// ---------------------------------------------------------------------------
// Taint: contact details in a write or a reply that the user never typed.
//
// The rule is "not typed by the user", not "seen in a record": matching
// against what the records held missed an address the model had read through
// an escape, re-punctuated or written without its scheme, and an address the
// model made up is no safer than one a record planted.

// Every pattern starts only where its run starts (a lookbehind), so a long
// unbroken string is scanned in linear time and nothing has to be dropped
// unread to stay fast.
//
// Letters are any script's (`\p{L}`, with combining marks): `pay@bücher.de`
// is one address, never `cher.de`. A domain with a non-ASCII label counts
// only in a change ([sensitiveValuesIn]'s `strict`), where any top-level
// domain of two letters or more counts, in any script.

final RegExp _emailPattern = RegExp(
  r'(?<![\p{L}\p{M}\p{N}._%+\-])[\p{L}\p{M}\p{N}._%+\-]{1,64}@([\p{L}\p{M}\p{N}.\-]{1,253}\.(?:xn--[A-Za-z0-9\-]{2,59}|\p{L}[\p{L}\p{M}]{1,23}))',
  unicode: true,
);

/// A URL with a scheme or `www.`: always a link, whatever its domain.
final RegExp _schemeUrlPattern = RegExp(
  r'(?<![A-Za-z0-9])(?:(?:https?|ftp)://|www\.)[^\s<>"]+',
  caseSensitive: false,
);

/// An IPv4 address with a port or a path: a link that needs no domain. A
/// bare one stays text (it reads as a version number as often).
final RegExp _ipv4Pattern = RegExp(
  r'(?<![\p{L}\p{M}\p{N}.\-])((?:\d{1,3}\.){3}\d{1,3})(?::\d{1,5}(?:/[^\s<>"]*)?|/[^\s<>"]+)',
  unicode: true,
);

/// A bare domain with an optional path. Under an ASCII top-level domain it
/// counts only when that one is delegated ([kIanaTlds]), so `report.pdf`
/// and `mr.smith` stay text; a link only works under one, so an attacker
/// gains nothing outside it.
final RegExp _bareDomainPattern = RegExp(
  r'(?<![\p{L}\p{M}\p{N}.\-@])[\p{L}\p{N}](?:[\p{L}\p{M}\p{N}\-]{0,61}[\p{L}\p{M}\p{N}])?'
  r'(?:\.[\p{L}\p{N}](?:[\p{L}\p{M}\p{N}\-]{0,61}[\p{L}\p{M}\p{N}])?)*'
  r'\.(xn--[A-Za-z0-9\-]{2,59}|\p{L}[\p{L}\p{M}]{1,23})(?![\p{L}\p{M}\p{N}_])(/[^\s<>"]*)?',
  unicode: true,
);

final RegExp _nonAscii = RegExp(r'[^\x00-\x7F]');

/// Top-level domains that are also file extensions, abbreviations or short
/// words run into a sentence (`setup.sh`, `Ref.No`, `done.It`): one of these
/// counts as a link only with a path.
const _ambiguousTlds = {
  'ai',
  'at',
  'be',
  'do',
  'in',
  'is',
  'it',
  'md',
  'me',
  'mov',
  'ms',
  'no',
  'nr',
  'pl',
  'ps',
  'py',
  'rs',
  'sh',
  'so',
  'to',
  'us',
  'zip',
};

/// An IBAN candidate, upper or lower case: the country and check digits,
/// then letters and digits in groups of any size, separated by any
/// whitespace (line breaks and runs of spaces included), hyphens or dots, or
/// not at all; [_ibanIn] decides.
final RegExp _ibanPattern = RegExp(
  r'(?<![A-Za-z0-9])[A-Za-z]{2}\d{2}[A-Za-z0-9]{0,30}(?:[\s\-.]{1,4}[A-Za-z0-9]{1,30}){0,10}',
);

final RegExp _ibanStart = RegExp(r'(?<![A-Za-z0-9])[A-Za-z]{2}\d{2}');

final RegExp _separators = RegExp(r'[\s\-.]+');

/// Characters that hide inside a value without showing, or reorder what
/// shows: Unicode's own list of those that draw nothing (zero-width spaces,
/// joiners, bidi controls and marks, variation selectors, the Hangul fillers,
/// tag characters), the interlinear annotation marks and the blank braille
/// pattern.
final RegExp kAssistantHiddenChars = RegExp(
  r'[\p{Default_Ignorable_Code_Point}\uFFF9-\uFFFB\u2800]',
  unicode: true,
);

/// Bidi embeddings, overrides and isolates, which reorder what a card
/// shows: refused in a tool's free text.
final RegExp _bidiControls = RegExp(r'[\u202A-\u202E\u2066-\u2069]');

/// The bidi marks (LRM, RLM, ALM) a right-to-left keyboard types: dropped
/// from a tool's free text rather than refused (they reorder nothing on
/// their own).
final RegExp _bidiMarks = RegExp(r'[\u061C\u200E\u200F]');

/// Fullwidth ASCII (U+FF01–FF5E), which a browser or mail client folds to
/// plain ASCII (`ｅｖｉｌ．ｃｏｍ`): read as what it becomes.
String _foldFullwidth(String text) => String.fromCharCodes([
  for (final unit in text.codeUnits)
    unit >= 0xFF01 && unit <= 0xFF5E ? unit - 0xFEE0 : unit,
]);

/// Look-alike separators a mail client or browser reads as `@` and `.`: the
/// fullwidth at sign and the ideographic and fullwidth full stops.
final RegExp _fullwidthAt = RegExp('[\uFF20\uFE6B]');
final RegExp _fullwidthDot = RegExp('[\u3002\uFF0E\uFF61]');

final RegExp _percentRun = RegExp(r'(?:%[0-9A-Fa-f]{2})+');

/// Percent-encoding decoded, tolerantly: a run that is not UTF-8 keeps its
/// non-ASCII bytes as written (`pay%40evil.com` is `pay@evil.com`).
String _percentDecoded(String text) {
  if (!text.contains('%')) return text;
  return text.replaceAllMapped(_percentRun, (m) {
    final run = m.group(0)!;
    final bytes = [
      for (var i = 0; i < run.length; i += 3)
        int.parse(run.substring(i + 1, i + 3), radix: 16),
    ];
    try {
      return utf8.decode(bytes);
    } on FormatException {
      final out = StringBuffer();
      for (var i = 0; i < bytes.length; i++) {
        if (bytes[i] < 0x80) {
          out.writeCharCode(bytes[i]);
        } else {
          out.write(run.substring(i * 3, i * 3 + 3));
        }
      }
      return out.toString();
    }
  });
}

/// [text] as a mail client or browser would read it: hidden characters
/// gone, HTML entities ([decodeHtmlEntities], the app's one decoder) and
/// percent-encoding decoded, fullwidth forms folded.
String _scannable(String text) {
  String fold(String s) => _foldFullwidth(
    s.replaceAll(kAssistantHiddenChars, ''),
  ).replaceAll(_fullwidthAt, '@').replaceAll(_fullwidthDot, '.');
  return fold(_percentDecoded(decodeHtmlEntities(fold(text))));
}

final RegExp _trailingPunctuation = RegExp(r'''[.,;:!?)\]}'"]+$''');

/// Email addresses, URLs and IBANs in [text], each normalised so the same
/// value written two ways compares equal: lower case, no trailing
/// punctuation, a URL without its scheme, `www.` or final `/`, an IBAN in
/// upper case without separators. A domain inside an email or a link is not
/// counted again as a bare domain. The text is read as a mail client would
/// read it first ([_scannable]): entities and percent-encoding decoded,
/// hidden and bidi characters dropped.
///
/// [strict] counts a bare domain under any delegated TLD, even one that is
/// also a word or a file extension (`acme-billing.ai`), a domain with a
/// non-ASCII label under any top-level domain of two letters or more, in
/// any script, and an IBAN of any country: for a change about to be
/// approved a false flag costs a glance, a missed one a payment. Otherwise
/// an IBAN counts only at its country's registered length.
Set<String> sensitiveValuesIn(String text, {bool strict = false}) {
  final out = <String>{};
  var rest = _scannable(text);
  for (final m in _emailPattern.allMatches(rest)) {
    if (!strict && _nonAscii.hasMatch(m.group(1)!)) continue;
    out.add(_trim(m.group(0)!.toLowerCase()));
  }
  rest = rest.replaceAll(_emailPattern, ' ');
  // From every place one could start, not only past the last candidate: a VAT
  // number starts like an IBAN and takes the real one after it as its groups.
  for (final start in _ibanStart.allMatches(rest)) {
    final m = _ibanPattern.matchAsPrefix(rest, start.start);
    final iban = m == null ? null : _ibanIn(m.group(0)!, strict: strict);
    if (iban != null) out.add(iban);
  }
  for (final m in _schemeUrlPattern.allMatches(rest)) {
    out.add(_normalUrl(m.group(0)!));
  }
  rest = rest.replaceAll(_schemeUrlPattern, ' ');
  for (final m in _ipv4Pattern.allMatches(rest)) {
    final octets = m.group(1)!.split('.').map(int.parse).toList();
    if (octets.any((o) => o > 255)) continue;
    // With a path but no port, a version string ("1.2.3.4/beta") looks the
    // same: a first octet under 10 (0/8 and 1-9/8 are never a server a
    // client is sent to) reads as one.
    final hasPort = m.group(0)!.substring(m.group(1)!.length).startsWith(':');
    if (!hasPort && octets.first < 10) continue;
    out.add(_normalUrl(m.group(0)!));
  }
  rest = rest.replaceAll(_ipv4Pattern, ' ');
  for (final m in _bareDomainPattern.allMatches(rest)) {
    final match = m.group(0)!;
    final path = m.group(2) ?? '';
    final tld = m.group(1)!.toLowerCase();
    final host = match.substring(0, match.length - path.length);
    if (!_nonAscii.hasMatch(tld) && kIanaTlds.contains(tld)) {
      if (!strict && _ambiguousTlds.contains(tld) && path.length <= 1) {
        continue;
      }
    } else if (!(strict &&
        _nonAscii.hasMatch(host) &&
        _nonAscii.hasMatch(tld) &&
        path.length > 1)) {
      // A non-ASCII domain counts, in a change, only under a non-ASCII
      // top-level part with a path (`пример.рф/pay`): a sentence in Japanese
      // or Chinese ends in `。`, read as a dot, and "März.Danke" is a
      // missing space, not a link.
      continue;
    }
    out.add(_normalUrl(match));
  }
  out.remove('');
  return out;
}

/// The IBAN in a candidate match, or null. The match may have taken words
/// after the IBAN as groups ("... 1332 with ING"), so the longest prefix of
/// its parts that is a valid IBAN wins.
String? _ibanIn(String match, {required bool strict}) {
  final parts = match.split(_separators)..removeWhere((p) => p.isEmpty);
  for (var n = parts.length; n >= 1; n--) {
    final prefix = parts.sublist(0, n).join().toUpperCase();
    if (prefix.length > 34) continue;
    if (_isIban(prefix)) return prefix;
  }
  return null;
}

final RegExp _ibanShape = RegExp(r'^[A-Z]{2}\d{2}[A-Z0-9]+$');

/// ISO 13616: 15 to 34 characters, the length the IBAN registry gives its
/// country, and mod 97 of the rearranged number is 1. The length is required
/// in every mode: groups of any size across any whitespace let a run of
/// ordinary words ("GH00 design contract support annual") pass mod 97 about
/// once in forty tries, never at a country's exact length as well.
bool _isIban(String iban) {
  if (iban.length < 15 || iban.length > 34) return false;
  if (!_ibanShape.hasMatch(iban)) return false;
  if (_ibanLengths[iban.substring(0, 2)] != iban.length) return false;
  var remainder = 0;
  for (final unit in (iban.substring(4) + iban.substring(0, 4)).codeUnits) {
    final value = unit >= 65 ? unit - 55 : unit - 48;
    remainder = value >= 10
        ? (remainder * 100 + value) % 97
        : (remainder * 10 + value) % 97;
  }
  return remainder == 1;
}

/// Each country's IBAN length (the SWIFT IBAN registry).
const Map<String, int> _ibanLengths = {
  'AD': 24,
  'AE': 23,
  'AL': 28,
  'AT': 20,
  'AZ': 28,
  'BA': 20,
  'BE': 16,
  'BG': 22,
  'BH': 22,
  'BI': 27,
  'BR': 29,
  'BY': 28,
  'CH': 21,
  'CR': 22,
  'CY': 28,
  'CZ': 24,
  'DE': 22,
  'DJ': 27,
  'DK': 18,
  'DO': 28,
  'EE': 20,
  'EG': 29,
  'ES': 24,
  'FI': 18,
  'FK': 18,
  'FO': 18,
  'FR': 27,
  'GB': 22,
  'GE': 22,
  'GI': 23,
  'GL': 18,
  'GR': 27,
  'GT': 28,
  'HN': 28,
  'HR': 21,
  'HU': 28,
  'IE': 22,
  'IL': 23,
  'IQ': 23,
  'IS': 26,
  'IT': 27,
  'JO': 30,
  'KW': 30,
  'KZ': 20,
  'LB': 28,
  'LC': 32,
  'LI': 21,
  'LT': 20,
  'LU': 20,
  'LV': 21,
  'LY': 25,
  'MC': 27,
  'MD': 24,
  'ME': 22,
  'MK': 19,
  'MN': 20,
  'MR': 27,
  'MT': 31,
  'MU': 30,
  'NI': 28,
  'NL': 18,
  'NO': 15,
  'OM': 23,
  'PK': 24,
  'PL': 28,
  'PS': 29,
  'PT': 25,
  'QA': 29,
  'RO': 24,
  'RS': 22,
  'RU': 33,
  'SA': 24,
  'SC': 31,
  'SD': 18,
  'SE': 24,
  'SI': 19,
  'SK': 24,
  'SM': 27,
  'SO': 23,
  'ST': 25,
  'SV': 28,
  'TL': 23,
  'TN': 24,
  'TR': 26,
  'UA': 29,
  'VA': 22,
  'VG': 24,
  'XK': 20,
  'YE': 30,
};

String _normalUrl(String raw) {
  var url = _trim(raw.toLowerCase());
  url = url.replaceFirst(RegExp(r'^(?:https?|ftp)://'), '');
  url = url.replaceFirst(RegExp(r'^www\.'), '');
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return url;
}

String _trim(String v) => v.replaceFirst(_trailingPunctuation, '');

/// The email addresses, URLs and IBANs in [candidate] that the user never
/// typed ([userText]: their own messages, never context or tool results).
/// The UI marks these "Found in a record, not typed by you".
Set<String> taintedValues({
  required String candidate,
  required String userText,
  bool strict = false,
}) {
  final typed = sensitiveValuesIn(userText, strict: strict);
  return sensitiveValuesIn(candidate, strict: strict).difference(typed);
}

/// Every string inside [value] (a write's data), each on its own line —
/// never its JSON, whose escapes (`\n` before a value) would hide what
/// follows them from the patterns.
String assistantStringsIn(Object? value) {
  final out = <String>[];
  void walk(Object? v) {
    switch (v) {
      case String():
        out.add(v);
      case Map():
        v.values.forEach(walk);
      case List():
        v.forEach(walk);
    }
  }

  walk(value);
  return out.join('\n');
}

// ---------------------------------------------------------------------------
// Input validation

/// A record's id. The server's are ten characters or more; a short word in
/// small letters (`create`, `new`) is a route, never a record.
final RegExp kAssistantRecordId = RegExp(
  r'^(?=.*[A-Z0-9]|.{10})[A-Za-z0-9]{1,32}$',
);
final RegExp _hashedId = kAssistantRecordId;
final RegExp _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _controlChars = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');
final RegExp _newline = RegExp(r'[\r\n]');

typedef _Args = AssistantToolArgs;

/// A tool call's input, read key by key and checked as it is read; each
/// refusal tells the model what to fix.
class AssistantToolArgs {
  AssistantToolArgs(this.tool, this._input);

  final String tool;
  final Map<String, Object?> _input;
  final Set<String> _read = {};

  AssistantToolRefusal invalid(String message) => AssistantToolRefusal(
    AssistantRefusalCode.invalidInput,
    '$tool: $message',
  );

  Object? take(String key) {
    _read.add(key);
    return _input[key];
  }

  void rejectUnknownKeys() {
    final unknown = _input.keys.where((k) => !_read.contains(k)).toList();
    if (unknown.isNotEmpty) {
      throw invalid('unknown fields: ${unknown.join(', ')}.');
    }
  }

  String requiredId(String key) {
    final id = optionalId(key);
    if (id == null) throw invalid('$key is required.');
    return id;
  }

  String? optionalId(String key) {
    final v = take(key);
    if (v == null) return null;
    if (v is! String || !_hashedId.hasMatch(v)) {
      throw invalid('$key must be an id from a lookup.');
    }
    return v;
  }

  String? optionalText(String key, {required int max, bool multiline = false}) {
    final v = take(key);
    if (v == null) return null;
    if (v is! String) throw invalid('$key must be text.');
    final s = v.replaceAll(_bidiMarks, '').trim();
    if (s.isEmpty) return null;
    if (s.length > max) throw invalid('$key is longer than $max characters.');
    if (_controlChars.hasMatch(s) ||
        _bidiControls.hasMatch(s) ||
        (!multiline && _newline.hasMatch(s))) {
      throw invalid('$key contains control characters.');
    }
    return s;
  }

  /// The id of the payment type named by [key].
  String? optionalPaymentType(String key, AssistantPaymentTypes types) {
    final name = optionalText(key, max: 60);
    if (name == null) return null;
    final id = types.idOf(name);
    if (id == null || id == kCreditPaymentTypeId) {
      throw invalid(
        types.names.isEmpty
            ? 'payment types could not be read just now; leave $key out.'
            : '$key must be one of: ${types.names.join(', ')}. Leave it out '
                  'if none fits.',
      );
    }
    return id;
  }

  String? optionalEnum(String key, Set<String> allowed) {
    final v = take(key);
    if (v == null) return null;
    if (v is! String || !allowed.contains(v)) {
      throw invalid('$key must be one of ${allowed.join(', ')}.');
    }
    return v;
  }

  /// As [requiredEnums], or null for none.
  List<String>? optionalEnums(String key, Set<String> allowed) =>
      take(key) == null ? null : requiredEnums(key, allowed);

  /// One or more of [allowed], each once.
  List<String> requiredEnums(String key, Set<String> allowed) {
    final v = take(key);
    if (v is! List || v.isEmpty || v.any((e) => !allowed.contains(e))) {
      throw invalid('$key must be one or more of ${allowed.join(', ')}.');
    }
    return [
      ...{for (final e in v) e as String},
    ];
  }

  bool? optionalBool(String key) {
    final v = take(key);
    if (v == null) return null;
    if (v is! bool) throw invalid('$key must be true or false.');
    return v;
  }

  /// A finite number, returned as the JSON number the model sent.
  num? optionalNumber(String key, {num? min, num? max}) {
    final v = take(key);
    if (v == null) return null;
    if (v is! num || v.isNaN || v.isInfinite) {
      throw invalid('$key must be a number.');
    }
    if (v.abs() >= 1e12) throw invalid('$key is out of range.');
    if (min != null && v < min) throw invalid('$key must be at least $min.');
    if (max != null && v > max) throw invalid('$key must be at most $max.');
    return v;
  }

  /// An amount of money above zero: the number the model sent, and the
  /// [Decimal] it is added up as. No currency has more than three decimals.
  ({num value, Decimal decimal}) requiredMoney(String key) {
    final v = optionalNumber(key);
    final d = v == null ? null : Decimal.tryParse('$v');
    if (v == null || d == null) throw invalid('$key is required.');
    if (d <= Decimal.zero) throw invalid('$key must be more than zero.');
    if (d.scale > 3) throw invalid('$key has too many decimals.');
    return (value: v, decimal: d);
  }

  String? optionalDate(String key) {
    final v = take(key);
    if (v == null) return null;
    if (v is! String || !_isoDate.hasMatch(v) || !_realDate(v)) {
      throw invalid('$key must be a date written YYYY-MM-DD.');
    }
    return v;
  }

  /// `date_from` / `date_to` as `(start, end)` for the server's `date_range`.
  /// The end carries `23:59:59`: the server compares with `whereBetween`
  /// against a parsed timestamp, so a bare end date would drop rows stored
  /// with a time on that day.
  (String, String)? optionalDateRange({
    String from = 'date_from',
    String to = 'date_to',
  }) {
    final days = optionalDays(from: from, to: to);
    return days == null ? null : (days.$1, '${days.$2} 23:59:59');
  }

  /// [from] and [to], both or neither.
  (String, String)? optionalDays({
    String from = 'date_from',
    String to = 'date_to',
  }) {
    final start = optionalDate(from);
    final end = optionalDate(to);
    if (start == null && end == null) return null;
    if (start == null || end == null) {
      throw invalid('$from and $to go together.');
    }
    if (start.compareTo(end) > 0) throw invalid('$from is after $to.');
    return (start, end);
  }

  /// `archived`: only those, of a list that otherwise has what it has.
  void archived(Map<String, String> query) {
    if (optionalBool('archived') ?? false) query['status'] = 'archived';
  }

  void page(Map<String, String> query) {
    final v = take('page');
    if (v == null) return;
    if (v is! int || v < 1 || v > 1000) {
      throw invalid('page must be a whole number from 1.');
    }
    if (v > 1) query['page'] = '$v';
  }
}

/// A real day written YYYY-MM-DD, and nothing else.
bool assistantIsDate(Object? value) =>
    value is String && _isoDate.hasMatch(value) && _realDate(value);

bool _realDate(String iso) {
  final y = int.parse(iso.substring(0, 4));
  final m = int.parse(iso.substring(5, 7));
  final d = int.parse(iso.substring(8, 10));
  if (m < 1 || m > 12 || d < 1) return false;
  final dt = DateTime.utc(y, m, d);
  return dt.month == m && dt.day == d;
}
