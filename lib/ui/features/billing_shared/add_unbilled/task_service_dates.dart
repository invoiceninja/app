import 'package:logging/logging.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/e_invoice_tab.dart';
import 'package:admin/domain/billing/service_dates.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';

final _log = Logger('TaskServiceDates');

/// The first and last day [tasks] bill time on, as a date of service
/// (invoiceninja/app#274). Empty when none has logged billable time.
ServiceDates serviceDatesOfTasks(Iterable<Task> tasks, {DateTime? now}) {
  Date? first;
  Date? last;
  for (final task in tasks) {
    for (final day in taskBilledDays(task, now: now)) {
      if (first == null || day.compareTo(first) < 0) first = day;
      if (last == null || day.compareTo(last) > 0) last = day;
    }
  }
  return ServiceDates(from: first, to: last).normalized;
}

/// The date of service an invoice gets when [added] joins [before], or null
/// to leave it alone. [stored] is what it has now.
///
/// It covers every task on the invoice, not only the new ones: December's
/// tasks added to November's would otherwise state December alone. A date
/// that isn't the one the tasks already there give was typed, and stays; and
/// when one of those tasks can't be read ([before] null), nothing is claimed.
ServiceDates? nextServiceDates({
  required ServiceDates stored,
  required List<Task>? before,
  required List<Task> added,
  DateTime? now,
}) {
  if (before == null || added.isEmpty) return null;
  if (!stored.isEmpty &&
      stored.normalized != serviceDatesOfTasks(before, now: now)) {
    return null;
  }
  final next = serviceDatesOfTasks([...before, ...added], now: now);
  return next.isEmpty || next == stored.normalized ? null : next;
}

/// [nextServiceDates] for the task lines [added] to a document that holds the
/// lines [before], when its company is offered a date of service at all
/// ([offersServiceDates]). Never a reason not to add the lines: a failure is
/// logged and leaves the dates as they are.
Future<ServiceDates?> serviceDatesForAddedTasks(
  Services services, {
  required String companyId,
  required Map<String, dynamic>? eInvoice,
  required List<LineItem> before,
  required List<LineItem> added,
}) async {
  final addedIds = _taskIds(added);
  if (addedIds.isEmpty) return null;
  try {
    final formatter = await services.formatterFor(companyId);
    final offered = offersServiceDates(
      eInvoicing: eInvoiceTabVisible(
        await services.settings.resolved(companyId: companyId),
      ),
      countryId: formatter.settings.countryId,
    );
    if (!offered) return null;
    final beforeIds = _taskIds(before);
    final tasks = {
      for (final t in await services.tasks.getByIds(
        companyId: companyId,
        ids: {...beforeIds, ...addedIds},
      ))
        t.id: t,
    };
    if (!addedIds.every(tasks.containsKey)) return null;
    return nextServiceDates(
      stored: readServiceDates(eInvoice),
      before: beforeIds.every(tasks.containsKey)
          ? [for (final id in beforeIds) tasks[id]!]
          : null,
      added: [for (final id in addedIds) tasks[id]!],
    );
  } catch (e, st) {
    _log.warning('date of service from tasks failed', e, st);
    return null;
  }
}

/// The `e_invoice` of a draft made with [added]: [eInvoice], with the date of
/// service [serviceDatesForAddedTasks] gives.
Future<Map<String, dynamic>?> eInvoiceForAddedTasks(
  Services services, {
  required String companyId,
  required Map<String, dynamic>? eInvoice,
  required List<LineItem> before,
  required List<LineItem> added,
}) async {
  final dates = await serviceDatesForAddedTasks(
    services,
    companyId: companyId,
    eInvoice: eInvoice,
    before: before,
    added: added,
  );
  return dates == null ? eInvoice : eInvoiceWithServiceDates(eInvoice, dates);
}

/// [eInvoice] storing [dates], as the Details card's own fields store them.
Map<String, dynamic>? eInvoiceWithServiceDates(
  Map<String, dynamic>? eInvoice,
  ServiceDates dates,
) {
  var out = eInvoice;
  for (final (path, value) in [
    ...serviceDateWrites(dates),
    for (final key in kLegacyServiceDateKeys) (<Object>[key], null),
  ]) {
    out = GenericBillingDocEditViewModel.eInvoiceWithPath(out, path, value);
  }
  return out;
}

Set<String> _taskIds(List<LineItem> lines) => {
  for (final l in lines)
    if ((l.taskId ?? '').isNotEmpty) l.taskId!,
};
