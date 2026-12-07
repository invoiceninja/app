import 'dart:convert';

import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

/// Billing a project (`invoice_project`): a draft invoice of its unbilled time
/// and expenses, as the project's own Invoice Project makes one.
///
/// The app builds it and stores it: the server's bulk `invoice` answers with an
/// invoice it never saves (`ProjectRepository::invoice`). Saving it links each
/// line's task or expense to it (`InvoiceService::linkEntities`), which is what
/// bills them, and what settles a lost answer.

/// The lines billing a project's work makes, as a request has them: each names
/// the task or the expense it bills.
typedef AssistantProjectLines =
    Future<List<Map<String, Object?>>> Function(
      Map<String, Object?> project,
      List<Map<String, Object?>> tasks,
      List<Map<String, Object?>> expenses,
    );

/// A task or an expense left out of the invoice, and why.
typedef AssistantUnbilledWork = ({
  AssistantDoc doc,
  String id,
  String label,
  String reasonKey,
});

/// The most lines one card bills.
const int kAssistantMaxProjectLines = 100;

class AssistantProjectInvoicePlan {
  const AssistantProjectInvoicePlan({
    required this.projectId,
    this.name = '',
    this.clientId = '',
    this.data = const {},
    this.leftOut = const [],
    this.ownOnly = const {},
    this.problem,
  });

  final String projectId;
  final String name;
  final String clientId;

  /// The `invoices.store` data, less the default taxes and the date the card
  /// adds.
  final Map<String, Object?> data;
  final List<AssistantUnbilledWork> leftOut;

  /// What the user sees only their own of (tasks, expenses), which is then all
  /// this bills.
  final Set<AssistantDoc> ownOnly;

  /// Why it can't be billed: a copy-deck key, and a sentence for the model.
  final ({String key, String text})? problem;

  bool get isBlocked => problem != null;

  /// [ownOnly], as a copy-deck key, and for the model; null and empty for
  /// none.
  String? get ownOnlyKey => ownOnly.length > 1
      ? 'assistant_project_own_work'
      : ownOnly.contains(AssistantDoc.task)
      ? 'assistant_project_own_tasks'
      : ownOnly.isEmpty
      ? null
      : 'assistant_project_own_expenses';
  String get ownOnlyText => _ownOnlyText(ownOnly);

  List<Map<Object?, Object?>> get lines => [
    for (final line in data['line_items'] as List? ?? const [])
      if (line is Map) line,
  ];

  /// The tasks or the expenses it bills.
  List<String> _ids(String key) => [
    for (final line in lines)
      if (line[key] case final String id when id.isNotEmpty) id,
  ];
  List<String> get taskIds => _ids('task_id');
  List<String> get expenseIds => _ids('expense_id');

  /// Whether this would bill exactly what [approved] showed.
  bool billsAs(AssistantProjectInvoicePlan approved) =>
      jsonEncode(data) == jsonEncode(approved.data);

  McpCall call([Map<String, Object?> added = const {}]) => McpCall(
    tool: AssistantDoc.invoice.path,
    operation: 'store',
    data: {...data, ...added},
  );
}

String _ownOnlyText(Set<AssistantDoc> docs) => docs.isEmpty
    ? ''
    : '; the user sees only their own '
          "${[for (final doc in docs) doc.path].join(' and ')}, so nobody "
          "else's were looked at";

/// The currency an expense's amount is in once it is a line of an invoice: the
/// one it is converted to (where `expenseInvoiceLineItem` converts it), else
/// its own, else the company's.
String _billedCurrency(Map<String, Object?> expense, String companyCurrencyId) {
  final to = '${expense['invoice_currency_id'] ?? ''}';
  final converted = num.tryParse('${expense['foreign_amount'] ?? ''}') ?? 0;
  if (to.isNotEmpty && converted > 0) return to;
  final own = '${expense['currency_id'] ?? ''}';
  return own.isEmpty ? companyCurrencyId : own;
}

/// Which of a project's unbilled [tasks] and [expenses] go on an invoice, and
/// what is left out. [currencyId] is what the client is billed in: an expense
/// whose amount is in any other would be billed at the wrong one.
({
  List<Map<String, Object?>> tasks,
  List<Map<String, Object?>> expenses,
  List<AssistantUnbilledWork> leftOut,
})
assistantBillableWork({
  required String clientId,
  required List<Map<String, Object?>> tasks,
  required List<Map<String, Object?>> expenses,
  String currencyId = '',
  String companyCurrencyId = '',
  required AssistantPlanChecks taskChecks,
  required AssistantPlanChecks expenseChecks,
  required DateTime now,
}) {
  final leftOut = <AssistantUnbilledWork>[];
  List<Map<String, Object?>> keep(
    AssistantDoc doc,
    List<Map<String, Object?>> rows,
    AssistantPlanChecks checks,
  ) {
    final out = <Map<String, Object?>>[];
    for (final json in rows) {
      final r = AssistantDocFacts.fromJson(json);
      // The server's own list says so too.
      if (r.id.isEmpty || r.isDeleted || r.isArchived) continue;
      if (r.invoiceId.isNotEmpty) continue;
      final task = doc == AssistantDoc.task;
      // Nothing to bill, and nothing to say about it.
      if (task && !r.isRunning && r.billableBy(now) <= Duration.zero) continue;
      final reason = task && r.isRunning
          ? 'assistant_task_stop_first'
          : r.clientId.isNotEmpty && r.clientId != clientId
          ? 'assistant_project_other_client'
          : !task && _billedCurrency(json, companyCurrencyId) != currencyId
          ? 'assistant_project_currency'
          : checks.unsynced.contains(r.id)
          ? 'assistant_unsynced'
          : checks.openInEditor.contains(r.id)
          ? 'assistant_open_editor'
          : null;
      if (reason == null) {
        out.add(json);
      } else {
        leftOut.add((
          doc: doc,
          id: r.id,
          label: r.number.isEmpty ? r.name : r.number,
          reasonKey: reason,
        ));
      }
    }
    return out;
  }

  return (
    tasks: keep(AssistantDoc.task, tasks, taskChecks),
    expenses: keep(AssistantDoc.expense, expenses, expenseChecks),
    leftOut: leftOut,
  );
}

/// The plan for billing [project] with [lines].
AssistantProjectInvoicePlan planProjectInvoice(
  Map<String, Object?> project, {
  required List<Map<String, Object?>> lines,
  List<AssistantUnbilledWork> leftOut = const [],
  Set<AssistantDoc> ownOnly = const {},
}) {
  final facts = AssistantDocFacts.fromJson(project);
  bool some(String key) => leftOut.any((w) => w.reasonKey == key);
  return AssistantProjectInvoicePlan(
    projectId: facts.id,
    name: facts.name,
    clientId: facts.clientId,
    data: {
      'client_id': facts.clientId,
      'project_id': facts.id,
      'is_amount_discount': false,
      'line_items': [
        for (final line in lines)
          {
            for (final e in line.entries)
              if (kAssistantProjectInvoiceLineKeys.contains(e.key) &&
                  e.value != null &&
                  e.value != '')
                e.key: e.value,
          },
      ],
    },
    leftOut: leftOut,
    ownOnly: ownOnly,
    problem: facts.clientId.isEmpty
        ? (
            key: 'assistant_project_no_client',
            text: 'the project has no client to bill',
          )
        : lines.isEmpty
        ? (
            key: leftOut.isEmpty
                ? 'assistant_project_nothing'
                : 'assistant_project_none_ready',
            text: some('assistant_task_stop_first')
                ? 'nothing can be billed while its timers are running: offer '
                      'to stop them first'
                : some('assistant_project_currency')
                ? 'its expenses are in another currency than the client is '
                      'billed in: the user converts them on their own screens'
                : leftOut.isNotEmpty
                ? 'what it has to bill is another client\'s, or being edited or '
                      'not synced on this device'
                : 'the project has nothing to bill: no unbilled task with '
                      'billable time, and no expense marked to be billed'
                      '${_ownOnlyText(ownOnly)}',
          )
        : lines.length > kAssistantMaxProjectLines
        ? (
            key: 'assistant_project_too_much',
            text:
                'it has too much to bill for one card: the user does it from '
                "the project's own menu (Invoice Project)",
          )
        : null,
  );
}

/// One that can't be billed at all.
AssistantProjectInvoicePlan assistantProjectRefused(
  String projectId, {
  required String key,
  required String text,
}) => AssistantProjectInvoicePlan(
  projectId: projectId,
  problem: (key: key, text: text),
);
