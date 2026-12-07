import 'package:admin/data/models/domain/report_definition.dart';
import 'package:admin/data/models/domain/report_payload.dart';
import 'package:admin/domain/reports/report_engine.dart';
import 'package:admin/domain/reports/report_filter_options.dart';
import 'package:admin/domain/reports/report_measures.dart';

/// What `build_report` can be asked for, in the words the model has for it
/// (the server's enums), and what each is in the app's reports.
///
/// Left out: the reports of people and files (contacts, vendors, activity,
/// documents), and Tasks, whose totals need a second run to be right
/// (docs/reports.md § The Tasks report is one row per task); Task Items
/// answers what it would. The four documents' line items that nobody asks
/// about by name are left out so that fewer names are told apart.
const List<String> kAssistantReports = [
  'invoice',
  'invoice_item',
  'payment',
  'quote',
  'credit',
  'recurring_invoice',
  'expense',
  'recurring_expense',
  'purchase_order',
  'task_item',
  'transaction',
  'client',
  'product',
  // The server only writes these as a file: the app shows them on their own
  // page.
  'profitloss',
  'aged_receivable_summary_report',
  'aged_receivable_detailed_report',
  'client_balance_report',
  'client_sales_report',
  'product_sales',
  'user_sales_report',
  'tax_summary_report',
  'tax_period_report',
  'project',
];

/// `group_by`: a period, or what the report's own ready-made view is called.
const Map<String, String> kAssistantReportGroups = {
  'day': 'day',
  'week': 'week',
  'month': 'month',
  'quarter': 'quarter',
  'year': 'year',
  'client': 'client',
  'product': 'product',
  'status': 'status',
  'payment_type': 'payment_type',
  'category': 'category',
  'vendor': 'vendor',
  'project': 'project',
  'user': 'assigned_user',
  'bank_account': 'bank_account',
  'frequency': 'frequency',
  'country': 'country',
};

/// `measure`: the last part of the column's id, or how many rows there are.
const Set<String> kAssistantReportMeasures = {
  'amount',
  'balance',
  'paid_to_date',
  'applied',
  'refunded',
  'net_amount',
  'tax_amount',
  'line_total',
  'quantity',
  'duration',
  'deposit',
  'withdrawal',
  'stock_value',
  'in_stock_quantity',
  'count',
};

/// `range`.
const Map<String, ReportDatePreset> kAssistantReportRanges = {
  'today': ReportDatePreset.today,
  'yesterday': ReportDatePreset.yesterday,
  'last_7_days': ReportDatePreset.last7,
  'last_30_days': ReportDatePreset.last30,
  'last_365_days': ReportDatePreset.last365,
  'this_month': ReportDatePreset.thisMonth,
  'last_month': ReportDatePreset.lastMonth,
  'this_quarter': ReportDatePreset.thisQuarter,
  'last_quarter': ReportDatePreset.lastQuarter,
  'this_year': ReportDatePreset.thisYear,
  'last_year': ReportDatePreset.lastYear,
  'all_time': ReportDatePreset.allTime,
};

/// `status`: every one any of the reports can be narrowed to.
const Set<String> kAssistantReportStatuses = {
  ...{'draft', 'sent', 'paid', 'unpaid', 'cancelled'},
  ...{'approved', 'expired', 'converted', 'partial', 'applied'},
  ...{'completed', 'pending', 'failed', 'partially_refunded', 'refunded'},
  ...{'logged', 'invoiced', 'uninvoiced', 'accepted', 'active', 'paused'},
  ...{'unmatched', 'matched'},
};

/// What a question about money means where it names no status: what was
/// billed (sent, partly paid or paid, so no draft and nothing cancelled), and
/// what came in (no payment that failed or is still pending). The report's own
/// default counts them all.
const Map<String, List<String>> kAssistantReportDefaultStatus = {
  'invoice': ['paid', 'unpaid'],
  'invoice_item': ['paid', 'unpaid'],
  'payment': ['completed', 'partially_refunded', 'refunded'],
};

/// The view of [report] that groups it by [groupBy]; null when it has none.
ReportStarterView? assistantReportView(
  ReportDefinition report,
  String groupBy,
) {
  final period = ReportSubgroup.values
      .where((s) => s.name == groupBy)
      .firstOrNull;
  for (final view in report.starterViews) {
    if (period != null && view.subgroup != null) {
      return ReportStarterView(
        labelKey: period.labelKey,
        group: view.group,
        subgroup: period,
      );
    }
    if (period == null && view.labelKey == kAssistantReportGroups[groupBy]) {
      return view;
    }
  }
  return null;
}

/// What [report] can be grouped by.
List<String> assistantReportGroups(ReportDefinition report) => [
  for (final id in kAssistantReportGroups.keys)
    if (assistantReportView(report, id) != null) id,
];

/// The column (or the row count) [report] has for [measure]; null when it has
/// none.
String? assistantReportMeasure(ReportDefinition report, String measure) =>
    measure == 'count'
    ? kReportCountSeriesId
    : report.headlineMeasureIds
          .where((id) => id.split('.').last == measure)
          .firstOrNull;

/// What [report] can add up, or count.
List<String> assistantReportMeasures(ReportDefinition report) => [
  for (final id in kAssistantReportMeasures)
    if (assistantReportMeasure(report, id) != null) id,
];

/// The statuses [report] can be narrowed to. Never `overdue`: the server's
/// filter also takes in what is due today, and anything, paid or not, whose
/// deposit was due (BACKEND.md § R, R20).
List<String> assistantReportStatuses(ReportDefinition report) => [
  for (final o
      in reportStatusOptions(report.identifier) ?? const <ReportFilterOption>[])
    if (kAssistantReportStatuses.contains(o.id)) o.id,
];

/// Whether what names a report's lines is only for the user's screen: the
/// company's people, a bank account (often called by its number), and, of an
/// ungrouped one ([ofRows]), whatever its rows say (a task's description).
bool assistantReportNamesStayOnScreen({
  required String? groupBy,
  required bool ofRows,
}) => ofRows || const {'user', 'bank_account'}.contains(groupBy);

/// Whether a period of [report] (clients, products) would only be when each
/// record was added.
bool assistantReportDatesAreWhenAdded(ReportDefinition report) =>
    const {'client', 'product'}.contains(report.identifier);

/// Whether [report] can be narrowed to a client.
bool assistantReportHasClient(ReportDefinition report) => const {
  ReportFilterField.clientIdsMulti,
  ReportFilterField.clientSingle,
  ReportFilterField.clientsMulti,
}.any(report.filterFields.contains);

/// Why [report] can't be cut as [input] (`build_report`'s) asks, with what it
/// can; null when it can.
String? assistantReportProblem(
  ReportDefinition report,
  Map<String, Object?> input,
) {
  final id = report.identifier;
  String only(List<String> allowed) =>
      allowed.isEmpty ? 'nothing' : allowed.join(', ');
  // A file is shown as the server writes it, whatever was asked.
  if (report.supportsPreview) {
    final groupBy = input['group_by'];
    if (groupBy is String && assistantReportView(report, groupBy) == null) {
      return 'The $id report can be grouped by: '
          '${only(assistantReportGroups(report))}.';
    }
    final measure = input['measure'];
    if (measure is String && assistantReportMeasure(report, measure) == null) {
      return 'The measures of the $id report are: '
          '${only(assistantReportMeasures(report))}.';
    }
    final status = input['status'];
    final statuses = assistantReportStatuses(report);
    if (status is List && status.contains('overdue')) {
      return 'A report can not be narrowed to what is overdue. For what is '
          'overdue, use find_invoices with status overdue, or '
          'get_aging_totals for how much.';
    }
    if (status is List && status.any((s) => !statuses.contains(s))) {
      return 'The statuses of the $id report are: ${only(statuses)}.';
    }
  }
  // Its dates are when each record was added to the app: "client balances
  // this year" would be those of this year's new clients.
  if (assistantReportDatesAreWhenAdded(report) &&
      (input['range'] ?? input['date_from']) != null &&
      input['range'] != 'all_time') {
    return 'The $id report is how things stand now: it has no period.';
  }
  if (input['client_id'] != null && !assistantReportHasClient(report)) {
    return 'The $id report can not be narrowed to one client.';
  }
  return null;
}
