import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/task_service_dates.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_sheet.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';

/// Shared "open the picker and append the result" pipeline that every
/// billing-doc edit screen calls. Centralizes these invariants:
///
///   1. Already-attached tasks/expenses are excluded so users can't
///      double-add the same row.
///   2. The sheet's chosen rows replace any trailing blank/ghost rows in
///      the draft — the new rows sit at the end of the real list.
///   3. If a picked task carries a `projectId` and the draft has none yet,
///      adopt it via the per-doc `setProjectId` callback.
///   4. If picked tasks/expenses carry a `clientId` and the draft is a
///      CREATE with no client yet, adopt the first non-blank source
///      `clientId` via `setClientId`. Mirrors admin-portal's
///      `invoice_edit_vm.dart:204-212` cascade. The picker filter (Round 2)
///      already prevents cross-client picks, so this only fires when the draft
///      is genuinely client-less. The `isCreate` half is the back door
///      invoiceninja/app#158 left open: the server freezes `client_id` on
///      UPDATE, so on a saved document — where the picker is now a locked row —
///      silently seeding one here would 422 on a field the user cannot see.
///   5. The picked tasks'/expenses' `taskId → clientId` maps are pushed
///      back to the host VM via `registerSourceClientIds` so the
///      cross-client save validator can use the cached lookup instead of
///      re-fetching every line item's source from Drift.
///   6. `productsAsTasks` (the Tasks tab is showing) makes a picked product an
///      hourly line, so it stays on the tab it was added from.
///   7. PO edits pass `showTasksAndExpenses: false` and stub all
///      client-related callbacks — the picker collapses to Products only —
///      and `vendorDoc: true`, so a product is listed and filled at its cost.
///   8. A document with a date of service passes `readEInvoice` /
///      `setEInvoice`: the period follows the tasks added
///      (docs/date-of-service.md).
///
/// VM type is intentionally not constrained: each per-entity edit VM has
/// its own `companyId` / `setProjectId` shape, so the call site supplies
/// them as plain parameters.
Future<void> openLineItemPicker(
  BuildContext context, {
  required String companyId,
  required String clientId,
  required bool showTasksAndExpenses,
  required bool invoiceInclusive,
  required List<LineItem> Function() readLineItems,
  required String Function() readProjectId,
  required String Function() readClientId,
  required bool isCreate,
  required void Function(List<LineItem> next) replaceLineItems,
  required void Function(String projectId) setProjectId,
  required void Function(String clientId) setClientId,
  required void Function(
    Map<String, String> tasks,
    Map<String, String> expenses,
  )
  registerSourceClientIds,
  Map<String, dynamic>? Function()? readEInvoice,
  void Function(Map<String, dynamic>? eInvoice)? setEInvoice,
  bool showStockQuantity = false,
  bool linksExpenses = false,
  String vendorId = '',
  bool vendorDoc = false,
  bool allowOptional = false,
  bool productsAsTasks = false,
}) async {
  final services = context.read<Services>();
  // What to exclude is decided now; what to append to is read again once the
  // sheet closes (below).
  final currentLineItems = readLineItems();
  final excludedTaskIds = currentLineItems
      .map((li) => li.taskId)
      .whereType<String>()
      .where((s) => s.isNotEmpty)
      .toSet();
  final excludedExpenseIds = currentLineItems
      .map((li) => li.expenseId)
      .whereType<String>()
      .where((s) => s.isNotEmpty)
      .toSet();
  // A line added before its expense synced still holds the `tmp_` id, and the
  // expense is listed under its real one: without this it was offered again,
  // and billed twice.
  excludedExpenseIds.addAll(
    (await services.db.idRemapDao.resolveAllAnyType(excludedExpenseIds)).values,
  );

  // Projects the doc already shows a task line for — they mustn't get a
  // second project header when more of their tasks are added.
  final headedProjectIds = <String>{
    for (final t in await services.tasks.getByIds(
      companyId: companyId,
      ids: excludedTaskIds,
    ))
      if (t.projectId.isNotEmpty) t.projectId,
  };
  // A picked product's blank tax slots stay blank for an exempt party. A
  // failed lookup must not keep the picker from opening.
  final partyTaxExempt = await billingPartyTaxExempt(
    services,
    companyId: companyId,
    clientId: clientId,
    vendorId: vendorId,
  ).catchError((Object _) => false);
  if (!context.mounted) return;

  final result = await showLineItemPickerSheet(
    context,
    companyId: companyId,
    clientId: clientId,
    showTasksAndExpenses: showTasksAndExpenses,
    invoiceInclusive: invoiceInclusive,
    excludedTaskIds: excludedTaskIds,
    excludedExpenseIds: excludedExpenseIds,
    headedProjectIds: headedProjectIds,
    formatter: services.formatterIfReady(companyId),
    showStockQuantity: showStockQuantity,
    linksExpenses: linksExpenses,
    partyTaxExempt: partyTaxExempt,
    vendorDoc: vendorDoc,
    allowOptional: allowOptional,
    productsAsTasks: productsAsTasks,
  );
  if (result == null || result.lineItems.isEmpty) return;

  // Worked out before the draft is read below, so nothing is awaited between
  // reading it and writing it.
  final serviceDates = readEInvoice == null
      ? null
      : await serviceDatesForAddedTasks(
          services,
          companyId: companyId,
          eInvoice: readEInvoice(),
          before: readLineItems(),
          added: result.lineItems,
        );

  // The draft as it is NOW, not as it was when the sheet opened: an edit that
  // landed meanwhile — a debounced cell, a client picked — must survive.
  final lineItemsNow = readLineItems();
  final currentClientId = readClientId();
  final currentProjectId = readProjectId();

  // Drop any trailing blanks / ghost rows so the new additions land at the
  // end of the real list; the line-item editor will re-add its own ghost.
  final base = lineItemsNow.where((i) => !i.isBlank).toList();
  replaceLineItems(<LineItem>[...base, ...result.lineItems]);
  if (serviceDates != null && readEInvoice != null) {
    setEInvoice?.call(eInvoiceWithServiceDates(readEInvoice(), serviceDates));
  }

  // Prime the host VM's cross-client validation cache with the picked
  // rows' source clientIds (already in memory in the picker — no extra
  // Drift round-trip needed).
  if (result.pickedTaskClientIds.isNotEmpty ||
      result.pickedExpenseClientIds.isNotEmpty) {
    registerSourceClientIds(
      result.pickedTaskClientIds,
      result.pickedExpenseClientIds,
    );
  }

  // ClientId carry-over — only on a create, and only when the draft has none.
  if (result.clientIdHint.isNotEmpty && currentClientId.isEmpty && isCreate) {
    setClientId(result.clientIdHint);
  }

  // ProjectId carry-over — only when the draft has none.
  if (result.projectIdHint.isNotEmpty && currentProjectId.isEmpty) {
    setProjectId(result.projectIdHint);
  }
}
