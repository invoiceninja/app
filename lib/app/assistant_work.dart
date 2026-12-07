import 'package:flutter/widgets.dart' show BuildContext;

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/services/assistant/assistant_device_records.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/assignable_users.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';

/// What the assistant's changes to tasks and projects need from the app: what a
/// new task is saved with, the lines a project is billed with, and the way back
/// from an archive (docs/ai-assistant.md § Writes).

/// What a new task for [clientId] (blank: for nobody) needs.
Future<AssistantTaskDefaults> assistantTaskDefaults(
  Services services, {
  required String companyId,
  required String clientId,
}) async {
  final settings = await services.settings.resolved(
    companyId: companyId,
    clientId: clientId.isEmpty ? null : clientId,
  );
  final userId = services.auth.session.value?.userId ?? '';
  final statuses = await services.db.taskStatusDao
      .watchAll(companyId: companyId)
      .first;
  final users = assignableUsers(
    await services.user.watchAllForPicker(companyId: companyId).first,
    hideUnverified: false,
    signedInUserId: userId,
  );
  bool? flag(Object? value) => switch (value) {
    true || 1 || '1' || 'true' => true,
    false || 0 || '0' || 'false' => false,
    _ => null,
  };
  return AssistantTaskDefaults(
    userId: userId,
    statuses: {
      for (final s in statuses)
        if (!s.id.startsWith('tmp_')) s.id: s.name,
    },
    people: {for (final u in users) u.id: u.displayName},
    rate: '${settings['default_task_rate'] ?? ''}',
    currencyId: '${settings['currency_id'] ?? ''}',
    // The server's own defaults (`CompanySettings`).
    roundSeconds:
        num.tryParse('${settings['task_round_to_nearest'] ?? ''}')?.toInt() ??
        1,
    roundUp: flag(settings['task_round_up']) ?? true,
  );
}

/// The lines billing [project]'s [tasks] and [expenses] makes: the ones its own
/// Invoice Project puts on an invoice, from what the server holds now.
Future<List<Map<String, Object?>>> assistantProjectLines(
  Services services, {
  required String companyId,
  required Map<String, Object?> project,
  required List<Map<String, Object?>> tasks,
  required List<Map<String, Object?>> expenses,
  BuildContext? context,
}) async {
  // Before any await: the words its lines are written with.
  final labels = context != null && context.mounted
      ? TaskNoteLabels.of(context)
      : null;
  final of = Project.fromApi(ProjectApi.fromJson(project));
  final client = (await services.clients.getByIds(
    companyId: companyId,
    ids: {of.clientId},
  )).firstOrNull;
  // Its rates and taxes would be a guess: the card says so, and offers Retry.
  if (client == null) throw const AssistantReadFailed();
  final GroupSetting? group = client.groupSettingsId.isEmpty
      ? null
      : await services.groupSettings
            .watchByRealId(companyId: companyId, id: client.groupSettingsId)
            .first;
  if (client.groupSettingsId.isNotEmpty && group == null) {
    throw const AssistantReadFailed();
  }
  final company = await services.company.get(companyId);
  if (company == null) throw const AssistantReadFailed();
  return [
    for (final line in projectInvoiceLineItems(
      tasks: [for (final t in tasks) Task.fromApi(TaskApi.fromJson(t))],
      expenses: [
        for (final e in expenses) Expense.fromApi(ExpenseApi.fromJson(e)),
      ],
      invoiceInclusive: await resolveCreateInclusiveTaxes(
        services.settings,
        companyId: companyId,
        clientId: of.clientId,
      ),
      project: of,
      client: client,
      group: group,
      company: company,
      formatter: await services.formatterFor(companyId),
      hourLabel: labels?.hour ?? 'hour',
      hoursLabel: labels?.hours ?? 'hours',
      projectFieldLabel: labels?.project ?? 'Project',
    ))
      line.toApiJson(),
  ];
}

/// The most records brought up to date one request each.
const int kAssistantRefreshOneByOne = 10;

/// Brings [ids], records a change touched, up to date on this device: a few one
/// by one ([byId]), and more by the pages of a list that begins with them
/// ([page], which answers whether there are more), since a request each would
/// soon be too many for the server's rate limit.
Future<void> assistantRefresh(
  List<String> ids, {
  required Future<Object?> Function(List<String> ids) byId,
  Future<bool> Function(int page)? page,
  int pageSize = 50,
}) async {
  if (ids.isEmpty) return;
  if (ids.length <= kAssistantRefreshOneByOne || page == null) {
    await byId(ids.take(kAssistantRefreshOneByOne).toList());
    return;
  }
  try {
    for (var p = 1; (p - 1) * pageSize < ids.length; p++) {
      if (!await page(p)) return;
    }
  } catch (_) {
    // The next refresh brings the rest.
  }
}

/// Takes back an archive (or, with [restore] false, a restore) of some of
/// [doc], as the record's own menu would: queued, and only where it still is
/// what the assistant left it, and not those to [keep] as they are (to restore
/// them could charge their client's card).
Future<AssistantUndone> undoAssistantArchive(
  Services services,
  AssistantDeviceRecords records, {
  required String companyId,
  required AssistantDoc doc,
  required List<String> ids,
  required bool restore,
  Set<String> keep = const {},
}) async {
  final (_Refresh, _Change, _Change) changes = switch (doc) {
    AssistantDoc.invoice => (
      services.invoices.refreshByIds,
      services.invoices.archive,
      services.invoices.restore,
    ),
    AssistantDoc.quote => (
      services.quotes.refreshByIds,
      services.quotes.archive,
      services.quotes.restore,
    ),
    // Never archived from here: restoring one could resume its billing.
    AssistantDoc.recurringInvoice => throw ArgumentError.value(doc),
    AssistantDoc.payment => (
      services.payments.refreshByIds,
      services.payments.archive,
      services.payments.restore,
    ),
    AssistantDoc.client => (
      services.clients.refreshByIds,
      services.clients.archive,
      services.clients.restore,
    ),
    AssistantDoc.product => (
      services.products.refreshByIds,
      services.products.archive,
      services.products.restore,
    ),
    AssistantDoc.vendor => (
      services.vendors.refreshByIds,
      services.vendors.archive,
      services.vendors.restore,
    ),
    AssistantDoc.expense => (
      services.expenses.refreshByIds,
      services.expenses.archive,
      services.expenses.restore,
    ),
    AssistantDoc.task => (
      services.tasks.refreshByIds,
      services.tasks.archive,
      services.tasks.restore,
    ),
    AssistantDoc.project => (
      services.projects.refreshByIds,
      services.projects.archive,
      services.projects.restore,
    ),
  };
  final (refresh, archive, bringBack) = changes;
  try {
    await RequestScope(
      companyId,
    ).run(() => refresh(companyId: companyId, ids: ids));
  } catch (_) {
    // What this device holds decides.
  }
  final states = await records.states(companyId, doc, ids);
  final undone = <String>[];
  final left = <String, String>{};
  for (final id in ids) {
    final state = states[id];
    final reason = state == null
        ? 'assistant_skip_not_found'
        // Restoring it would bring that back too.
        : state.deleted
        ? 'assistant_skip_deleted'
        : state.archived != restore
        ? (restore ? 'assistant_skip_not_archived' : 'assistant_skip_archived')
        : keep.contains(id)
        ? 'assistant_restore_charges'
        : null;
    if (reason != null) {
      left[id] = reason;
      continue;
    }
    await (restore ? bringBack : archive)(companyId: companyId, id: id);
    undone.add(id);
  }
  return (ids: undone, left: left);
}

typedef _Refresh =
    Future<Object?> Function({
      required String companyId,
      required Iterable<String> ids,
    });

typedef _Change =
    Future<void> Function({required String companyId, required String id});
