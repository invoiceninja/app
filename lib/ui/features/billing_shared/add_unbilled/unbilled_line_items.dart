import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_custom_fields.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/expenses/expense_line_text.dart';
import 'package:admin/domain/product_tax_categories.dart';
import 'package:admin/domain/tasks/task_invoice_notes.dart';
import 'package:admin/domain/tasks/task_rate.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/search_fold.dart';
import 'package:admin/utils/number_label.dart';

/// Pure task/expense → [LineItem] conversion for the "Add unbilled items"
/// sheet. Kept free of widgets so it's unit-testable; mirrors admin-portal's
/// `convertTaskToInvoiceItem` / `convertExpenseToInvoiceItem` semantics.

/// The three localized strings the task→line-item conversion needs.
///
/// The converters are pure so they unit-test without a `BuildContext`; every
/// call site sits behind at least one `await` (loading the company, the rate
/// cascade, the picked invoice), so the strings are read up front via
/// [TaskNoteLabels.of] and carried through instead of touching `context`
/// after the gap.
class TaskNoteLabels {
  const TaskNoteLabels({
    required this.hour,
    required this.hours,
    required this.project,
    this.noProject = 'No project',
    this.unassigned = 'Unassigned',
    this.unknownPerson = 'Unknown user',
  });

  /// Read the labels synchronously, before any `await`.
  factory TaskNoteLabels.of(BuildContext context) => TaskNoteLabels(
    hour: context.tr('hour'),
    hours: context.tr('hours'),
    project: context.tr('project'),
    noProject: context.tr('no_project'),
    unassigned: context.tr('unassigned'),
    unknownPerson: context.tr('task_lines_unknown_person'),
  );

  /// The headings of the runs with no project / nobody, when tasks are
  /// grouped by project / by person.
  final String noProject;
  final String unassigned;
  final String unknownPerson;

  final String hour;
  final String hours;

  /// Compared against the company's *task* custom-field labels — the ones a
  /// task line prints under — a field literally named "Project" gets the
  /// project's name, and the header is then suppressed. See
  /// [tasksToLineItems].
  final String project;
}

/// Billable hours for an invoice line, 3-decimal `Decimal`.
///
/// Once a task has time logged, that is what it bills, `0` included: a visit
/// logged 10:00–10:00, or a task whose time is all non-billable, is a line at
/// no hours, as React and v1 write it — not an hour nobody worked
/// (invoiceninja/app#265).
///
/// With nothing logged (no entry, or bookings alone) it falls back through
/// **the estimate** before the historical `1`, because
/// `billableDuration` counts only time *worked*: a task booked from a quote
/// line and invoiced before anyone turns up has zero worked seconds, and the
/// bare `1` silently billed one hour for a two-hour booking — quietly breaking
/// the quote → dated task → invoice round trip
/// (`line_item_task_seed.dart`, invoiceninja/app#88). Both scheduling
/// sheets seed `estimated_duration` from the booked block's own length, so
/// "nothing logged yet, bill what was budgeted" restores it exactly. The `1`
/// remains for a task with neither, where the appended row is a sane editable
/// default rather than a zero-quantity ghost.
Decimal taskBillableHours(Task task, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final seconds = task.billableDuration(at).inSeconds;
  final logged = task.timeLog.any(
    (e) =>
        e.start != null &&
        !isTimeEntryBooking(e, now: at, dueDate: task.dueDate),
  );
  if (logged || seconds > 0) return _hours(seconds);
  if (task.estimatedSeconds > 0) return _hours(task.estimatedSeconds);
  return Decimal.one;
}

Decimal _hours(int seconds) =>
    Decimal.parse((seconds / 3600).toStringAsFixed(3));

LineItem taskToLineItem(
  Task task, {
  DateTime? now,
  Project? project,
  Client? client,
  GroupSetting? group,
  Company? company,
  Formatter? formatter,
  bool includeProjectHeader = false,
  String hourLabel = 'hour',
  String hoursLabel = 'hours',

  /// 1–4: the task custom field labelled "Project", which gets the
  /// project's name — see [tasksToLineItems]. Null when there is none.
  int? projectCustomFieldSlot,

  /// The heading of the run this line starts (a grouping's day, person or
  /// project); see [TaskLineGrouping].
  String? heading,

  /// Puts the project in the item column whenever the company shows the
  /// project at all, not only when it chose that column: a grouping that
  /// heads its runs with something else has no project header to print.
  bool projectInServiceColumn = false,

  /// Leaves the item column empty: the run's heading already names the
  /// project (grouped by project).
  bool projectInHeading = false,
}) {
  final projectName = project?.name.trim() ?? '';
  String customValue(int slot, String own) =>
      slot == projectCustomFieldSlot && projectName.isNotEmpty
      ? projectName
      : own;
  // With every Task Setting off (the default) this collapses to the task's
  // own description — the behaviour before the notes builder existed.
  final composed = company == null
      ? [
          if (heading != null && heading.trim().isNotEmpty)
            _lineHeading(heading),
          task.description.trim(),
        ].join('\n').trim()
      : taskInvoiceNotes(
          task,
          company: company,
          formatter: formatter,
          project: project,
          includeProjectHeader: includeProjectHeader,
          heading: heading,
          now: now,
          hourLabel: hourLabel,
          hoursLabel: hoursLabel,
        );
  final notes = composed.isNotEmpty
      ? composed
      : (task.number.isNotEmpty ? numberLabel(task.number) : '');
  return emptyLineItem().copyWith(
    notes: notes,
    // "Project Location = Service" — the other half of `invoice_task_project`.
    // When the project isn't going into the description it goes here, into the
    // item/service column (`product_key`). Mirrors v1's `productKey` ternary.
    productKey:
        !projectInHeading &&
            (company?.invoiceTaskProject ?? false) &&
            (projectInServiceColumn ||
                !(company?.invoiceTaskProjectHeader ?? false))
        ? (project?.name.trim() ?? '')
        : '',
    // task → project → client → group → company rate cascade. Falls back to
    // `task.rate` when no related entities are passed (no regression).
    cost: resolveTaskRate(
      task: task,
      project: project,
      client: client,
      group: group,
      company: company,
    ),
    quantity: taskBillableHours(task, now: now),
    typeId: LineItemType.task,
    // Services, what the server gives a blank task line (`CleanLineItems`) —
    // stamped so the category picker and the payload agree.
    taxCategoryId: kServicesTaxCategoryId,
    taskId: task.id,
    // The server's own converter copies these across
    // (`ProjectRepository::invoice`), and v1 does too — without them a
    // client-built line drops whatever the task's custom fields held.
    // ...except the slot a task custom field labelled "Project" owns, which
    // v1 fills with the project's name (`convertTaskToInvoiceItem`).
    customValue1: customValue(1, task.customValue1),
    customValue2: customValue(2, task.customValue2),
    customValue3: customValue(3, task.customValue3),
    customValue4: customValue(4, task.customValue4),
  );
}

/// Convert a set of tasks that may span **several projects** into line items,
/// grouped so a shared invoice can tell the projects apart.
///
/// An invoice carries one `project_id` and a line item carries none, so the
/// only place the project can be recorded is the first line of each project's
/// run — see [taskInvoiceNotes]. That requires the tasks be clustered by
/// project first, which is what the sort here does (project, then
/// chronologically within it, matching admin-portal's
/// `task_actions.dart:415-435`).
///
/// [alreadyHeadedProjectIds] suppresses the header for projects the target
/// invoice already shows — otherwise appending more of a project's tasks to an
/// invoice that already has some prints a second header mid-document.
List<LineItem> tasksToLineItems(
  List<Task> tasks, {
  Map<String, Project> projectsById = const {},

  /// Used when [projectsById] has no entry for a task's `projectId` — the
  /// single-project callers (Invoice Project / Add project to invoice) already
  /// hold the one project and shouldn't have to depend on the tasks' own FK
  /// being populated.
  Project? fallbackProject,
  Company? company,
  Formatter? formatter,
  Client? client,
  GroupSetting? group,
  DateTime? now,
  Set<String> alreadyHeadedProjectIds = const {},
  String hourLabel = 'hour',
  String hoursLabel = 'hours',
  String projectFieldLabel = 'Project',

  /// How the tasks become lines. Anything but [TaskLineGrouping.perTask]
  /// heads its runs itself; see [TaskLineGrouping].
  TaskLineGrouping grouping = TaskLineGrouping.perTask,

  /// User id → name, for [TaskLineGrouping.byPerson]'s headings.
  Map<String, String> personNames = const {},

  /// The heading of the project-less run under [TaskLineGrouping.byProject].
  String noProjectLabel = 'No project',

  /// The heading of the run nobody is assigned to (and nobody created) under
  /// [TaskLineGrouping.byPerson].
  String unassignedLabel = 'Unassigned',

  /// The heading of a person the user list doesn't name.
  String unknownPersonLabel = 'Unknown user',
}) {
  if (grouping != TaskLineGrouping.perTask) {
    return _groupedTaskLines(
      tasks,
      grouping: grouping,
      projectsById: projectsById,
      fallbackProject: fallbackProject,
      company: company,
      formatter: formatter,
      client: client,
      group: group,
      now: now ?? DateTime.now(),
      hourLabel: hourLabel,
      hoursLabel: hoursLabel,
      projectFieldLabel: projectFieldLabel,
      personNames: personNames,
      noProjectLabel: noProjectLabel,
      unassignedLabel: unassignedLabel,
      unknownPersonLabel: unknownPersonLabel,
    );
  }
  // Cluster by project, then run chronologically inside each. Ordered by
  // project *name*, not id: the id is a hash, so sorting on it puts the
  // projects in an order that looks random — and disagrees with the Add-items
  // picker, which groups its rows by name. Same selection, same order, whether
  // the user is looking at the picker or the finished document.
  String projectSortKey(Task t) {
    final project = projectsById[t.projectId] ?? fallbackProject;
    final name = project?.name.trim() ?? '';
    // Leading digit orders the buckets: named projects first, then anything
    // unresolved, then the project-less tail — matching the picker, which
    // renders its "No project" group last. The id suffix keeps two projects
    // sharing a name in separate clusters.
    if (name.isNotEmpty) return '0${name.toLowerCase()} ${project!.id}';
    return t.projectId.isEmpty ? '2' : '1${t.projectId}';
  }

  final sorted = [...tasks]
    ..sort((a, b) {
      final byProject = projectSortKey(a).compareTo(projectSortKey(b));
      if (byProject != 0) return byProject;
      return _firstStart(a).compareTo(_firstStart(b));
    });

  // A *task* custom field literally labelled "Project" carries the project
  // name on every line (v1 fills it whatever Task Settings say), so the header
  // is skipped — it would print the name twice. Task, not product: a task line
  // is labelled from `task1..4` (`lineItemUsesTaskFields`, as the server's PDF
  // task table is). v1 skipped the header on a *product* field so labelled
  // while filling the task one, and with only the product field set the
  // project vanished from the invoice altogether.
  final projectSlot = _projectLabelledTaskFieldSlot(company, projectFieldLabel);
  final headersEnabled =
      (company?.invoiceTaskProject ?? false) && projectSlot == null;

  final seenProjectIds = <String>{...alreadyHeadedProjectIds};
  return <LineItem>[
    for (final task in sorted)
      () {
        final project = projectsById[task.projectId] ?? fallbackProject;
        final headerKey = project?.id ?? task.projectId;
        return taskToLineItem(
          task,
          now: now,
          project: project,
          client: client,
          group: group,
          company: company,
          formatter: formatter,
          hourLabel: hourLabel,
          hoursLabel: hoursLabel,
          projectCustomFieldSlot: projectSlot,
          includeProjectHeader:
              headersEnabled &&
              project != null &&
              seenProjectIds.add(headerKey),
        );
      }(),
  ];
}

/// How many lines [tasks] become under [grouping], without building them:
/// what the Task lines choice shows beside each option.
int taskLineCount(
  List<Task> tasks,
  TaskLineGrouping grouping, {
  DateTime? now,
}) => grouping == TaskLineGrouping.perDay
    ? tasks.fold(
        0,
        (sum, t) => sum + _daySlices(t, now ?? DateTime.now()).length,
      )
    : tasks.length;

/// [tasksToLineItems] for every grouping but one line per task.
List<LineItem> _groupedTaskLines(
  List<Task> tasks, {
  required TaskLineGrouping grouping,
  required Map<String, Project> projectsById,
  required Project? fallbackProject,
  required Company? company,
  required Formatter? formatter,
  required Client? client,
  required GroupSetting? group,
  required DateTime now,
  required String hourLabel,
  required String hoursLabel,
  required String projectFieldLabel,
  required Map<String, String> personNames,
  required String noProjectLabel,
  required String unassignedLabel,
  required String unknownPersonLabel,
}) {
  Project? projectOf(Task t) => projectsById[t.projectId] ?? fallbackProject;
  // As [tasksToLineItems] orders its projects: named first by name, then
  // unresolved, then none.
  String projectKey(Task t) {
    final project = projectOf(t);
    final name = project?.name.trim() ?? '';
    if (name.isNotEmpty) return '0${name.toLowerCase()} ${project!.id}';
    return t.projectId.isEmpty ? '2' : '1${t.projectId}';
  }

  // Inside a run: by project, then by when the work started.
  int byProjectThenStart(_TaskSlice a, _TaskSlice b) {
    final c = projectKey(a.task).compareTo(projectKey(b.task));
    return c != 0 ? c : _firstStart(a.task).compareTo(_firstStart(b.task));
  }

  final slices = <_TaskSlice>[
    for (final task in tasks)
      if (grouping == TaskLineGrouping.perDay)
        ..._daySlices(task, now)
      else
        _TaskSlice(task, null),
  ]..sort(byProjectThenStart);

  String personOf(Task t) =>
      t.assignedUserId.isNotEmpty ? t.assignedUserId : t.userId;
  String personName(String id) => (personNames[id] ?? '').trim();

  final runs = clusterIntoRuns<_TaskSlice>(
    slices,
    keyOf: (s) => switch (grouping) {
      TaskLineGrouping.perDay => s.day?.toIso() ?? '',
      TaskLineGrouping.byProject => projectKey(s.task),
      TaskLineGrouping.byPerson => personOf(s.task),
      TaskLineGrouping.perTask => '',
    },
    headingOf: (key) {
      switch (grouping) {
        // Every line of a day carries its date (below), which reads better
        // than a heading over the first of them.
        case TaskLineGrouping.perDay:
          return null;
        case TaskLineGrouping.byProject:
          final first = slices.firstWhere((s) => projectKey(s.task) == key);
          final name = projectOf(first.task)?.name.trim() ?? '';
          if (name.isNotEmpty) return name;
          // "No project" only for tasks that have none; one whose project
          // couldn't be loaded is not "no project", so it gets no heading.
          return first.task.projectId.isEmpty ? noProjectLabel : null;
        case TaskLineGrouping.byPerson:
          if (key.isEmpty) return unassignedLabel;
          final name = personName(key);
          // Someone not in the user list (removed, or not loaded) still
          // heads their run, or it would print under the previous person.
          return name.isNotEmpty ? name : unknownPersonLabel;
        case TaskLineGrouping.perTask:
          return null;
      }
    },
    runOrder: (key) => switch (grouping) {
      // Days in order; a task with no worked day (billed on its estimate)
      // after them.
      TaskLineGrouping.perDay => key.isEmpty ? '~' : key,
      TaskLineGrouping.byProject => key,
      // Named people by name, then anyone unnamed, then nobody.
      TaskLineGrouping.byPerson =>
        key.isEmpty
            ? '2'
            : personName(key).isNotEmpty
            ? '0${personName(key).toLowerCase()} $key'
            : '1$key',
      TaskLineGrouping.perTask => '',
    },
  );

  final projectSlot = _projectLabelledTaskFieldSlot(company, projectFieldLabel);
  // One per day dates every line: the company's own date log, switched on
  // for these lines, prints the day (and its times, if the company shows
  // them) in the line's time details.
  final lineCompany = grouping == TaskLineGrouping.perDay
      ? company?.copyWith(invoiceTaskDatelog: true)
      : company;
  LineItem dated(LineItem line, Date? day) {
    if (company != null || day == null) return line;
    final text = formatter?.date(day.toIso()) ?? day.toIso();
    return line.copyWith(
      notes: '${line.notes}\n<div class="task-time-details">$text</div>'.trim(),
    );
  }

  final lines = <LineItem>[
    for (final run in runs)
      for (var i = 0; i < run.items.length; i++)
        dated(
          taskToLineItem(
            run.items[i].task,
            now: now,
            project: projectOf(run.items[i].task),
            client: client,
            group: group,
            company: lineCompany,
            formatter: formatter,
            hourLabel: hourLabel,
            hoursLabel: hoursLabel,
            projectCustomFieldSlot: projectSlot,
            heading: i == 0 ? run.heading : null,
            // A project heading already names it; any other heading takes the
            // project header's place, so the project moves to the item column.
            projectInServiceColumn: grouping != TaskLineGrouping.byProject,
            projectInHeading: grouping == TaskLineGrouping.byProject,
          ),
          run.items[i].day,
        ),
  ];
  if (grouping == TaskLineGrouping.perDay) _keepTaskTotals(lines, tasks, now);
  return lines;
}

/// A task split into days bills exactly what it bills as one line: each day
/// is rounded to three decimals on its own, so the task's last day takes the
/// difference.
void _keepTaskTotals(List<LineItem> lines, List<Task> tasks, DateTime now) {
  final lastIndex = <String, int>{};
  final counted = <String, Decimal>{};
  for (var i = 0; i < lines.length; i++) {
    final id = lines[i].taskId ?? '';
    if (id.isEmpty) continue;
    final previous = lastIndex[id];
    counted[id] = previous == null
        ? Decimal.zero
        : counted[id]! + lines[previous].quantity;
    lastIndex[id] = i;
  }
  for (final task in tasks) {
    final i = lastIndex[task.id];
    if (i == null || counted[task.id] == Decimal.zero) continue;
    final rest = taskBillableHours(task, now: now) - counted[task.id]!;
    if (rest > Decimal.zero) lines[i] = lines[i].copyWith(quantity: rest);
  }
}

/// A task, or the part of it worked on one [day].
class _TaskSlice {
  const _TaskSlice(this.task, this.day);
  final Task task;
  final Date? day;
}

/// [task] split by the local day each worked entry starts on, keeping the
/// days with billable time. A booking is no day's work (it bills nothing),
/// and a task with no billable worked time stays whole: one line, at the hours
/// [taskBillableHours] gives it (its estimate, or none once time is logged).
List<_TaskSlice> _daySlices(Task task, DateTime now) {
  final byDay = <Date, List<TimeEntry>>{};
  for (final entry in task.timeLog) {
    final start = entry.start;
    if (start == null) continue;
    if (isTimeEntryBooking(entry, now: now, dueDate: task.dueDate)) continue;
    final local = start.toLocal();
    (byDay[Date(local.year, local.month, local.day)] ??= []).add(entry);
  }
  final slices = <_TaskSlice>[
    for (final MapEntry(key: day, value: entries) in byDay.entries)
      // A day whose time rounds to no hours (a stray second) is no line: it
      // would print 0.000 at 0.00; the task's last day keeps its total.
      if (_hours(
            task.copyWith(timeLog: entries).billableDuration(now).inSeconds,
          ) >
          Decimal.zero)
        _TaskSlice(task.copyWith(timeLog: entries), day),
  ];
  return slices.isEmpty ? [_TaskSlice(task, null)] : slices;
}

/// The local days [task] bills time on: the days "One per day" makes a line
/// for. None for a task billed on its estimate, which names no day.
Iterable<Date> taskBilledDays(Task task, {DateTime? now}) => [
  for (final slice in _daySlices(task, now ?? DateTime.now())) ?slice.day,
];

/// Sort key inside a project: the first logged start, falling back to the
/// task's creation time when it has no time entries yet.
DateTime _firstStart(Task task) {
  for (final entry in task.timeLog) {
    final start = entry.start;
    if (start != null) return start;
  }
  return task.createdAt;
}

int? _projectLabelledTaskFieldSlot(Company? company, String projectLabel) {
  if (company == null) return null;
  final needle = projectLabel.trim().toLowerCase();
  if (needle.isEmpty) return null;
  for (var i = 1; i <= 4; i++) {
    if (company.customFieldLabel('task$i').trim().toLowerCase() == needle) {
      return i;
    }
  }
  return null;
}

/// One expense as an invoice line; see [expenseInvoiceLineItem] for the
/// money ([markupPercent], [precision]). The notes are [description] as it is
/// when there is one, blank included (the user typed it, or cleared it), else
/// the public notes, else [suggested] ([suggestedExpenseLine]), else the
/// expense's `#number`; a [heading] goes above them, as a task line's does
/// ([expensesToLineItems]).
LineItem expenseToLineItem(
  Expense expense, {
  required bool invoiceInclusive,
  Decimal? markupPercent,
  int precision = 2,
  String? heading,
  String? description,
  String suggested = '',
}) {
  final own =
      description?.trim() ??
      [
        expense.publicNotes.trim(),
        suggested,
        if (expense.number.isNotEmpty) numberLabel(expense.number),
      ].firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final notes = heading != null && heading.trim().isNotEmpty
      ? [_lineHeading(heading), own].join('\n').trim()
      : own;
  // Delegate the money math to the canonical converter so the billed cost
  // honors the TARGET DOC's inclusive/exclusive tax mode (gross when the
  // doc extracts tax from the line, net when it adds tax on top) plus the
  // currency conversion and by-amount-tax rules. Billing the raw amount
  // with the raw rates overbilled an inclusive-tax expense by its full VAT
  // on an exclusive invoice (and underbilled the reverse) — diverging from
  // the Expense "Add to invoice" action, which already used the canonical
  // path.
  return expenseInvoiceLineItem(
    expense,
    invoiceInclusive: invoiceInclusive,
    markupPercent: markupPercent,
    precision: precision,
  ).copyWith(notes: notes);
}

/// What [expense]'s line says when it has no public notes
/// ([suggestedExpenseLineText]), less what a [grouping]'s heading above it
/// already says: under "Parking", "City Parking, Dec 12, 2026", and the date
/// alone when there is no vendor, since the heading says what it was.
String suggestedExpenseLine(
  Expense expense, {
  ExpenseLineGrouping grouping = ExpenseLineGrouping.perExpense,
  Map<String, String> categoryNames = const {},
  Map<String, String> vendorNames = const {},
  Formatter? formatter,
}) {
  final category = (categoryNames[expense.categoryId] ?? '').trim();
  final vendor = (vendorNames[expense.vendorId] ?? '').trim();
  final date = expense.date == null
      ? ''
      : formatter?.date(expense.date!.toIso()) ?? '';
  final heading = switch (grouping) {
    ExpenseLineGrouping.byCategory => category,
    ExpenseLineGrouping.byVendor => vendor,
    ExpenseLineGrouping.byDate || ExpenseLineGrouping.perExpense => '',
  };
  bool said(String name) =>
      heading.isNotEmpty && name.toLowerCase() == heading.toLowerCase();
  final text = suggestedExpenseLineText(
    category: said(category) ? '' : category,
    vendor: said(vendor) ? '' : vendor,
    date: grouping == ExpenseLineGrouping.byDate ? '' : date,
  );
  return text.isEmpty && heading.isNotEmpty ? date : text;
}

/// How a run's heading opens its first line's notes, for tasks and expenses.
const String _kLineHeadingMarkup = '<div class="project-header">';

/// A run's heading as it opens its first line's notes — the markup a task
/// line's heading uses (`taskToLineItem`), HTML-escaped.
String _lineHeading(String heading) =>
    '$_kLineHeadingMarkup'
    '${const HtmlEscape(HtmlEscapeMode.element).convert(heading.trim())}'
    '</div>';

/// Convert expenses into invoice lines, laid out by [grouping].
///
/// A line never stands for two expenses (`invoice_line_grouping.dart`), so
/// every grouping keeps one line per expense, each with its own `expense_id`:
/// a grouping only orders the lines into runs and heads the first line of
/// each run. [ExpenseLineGrouping.perExpense] is exactly [expenseToLineItem]
/// over [expenses], in their order.
///
/// **Every run is headed**, so every line sits under the heading of its own
/// run; an unheaded run would read as part of the run above it.
///
/// * [ExpenseLineGrouping.byCategory] / [ExpenseLineGrouping.byVendor]: runs
///   by name (case-insensitive, then id, so two of one name stay apart), then
///   one run of every category or vendor [categoryNames] / [vendorNames] can't
///   name (a blank name, one the device doesn't have) under
///   [unnamedCategoryLabel] / [unnamedVendorLabel], then the run with none
///   ([noCategoryLabel] / [noVendorLabel]). Never an id: the names are the
///   caller's, blank where the record has none.
/// * [ExpenseLineGrouping.byDate]: a run per expense date, in date order,
///   headed by the date ([Formatter.date], ISO without a [formatter]); the
///   undated last, under [noDateLabel].
///
/// Inside a run, by expense date (undated last), then input order.
List<LineItem> expensesToLineItems(
  List<Expense> expenses, {
  required bool invoiceInclusive,
  Decimal? markupPercent,
  int precision = 2,
  ExpenseLineGrouping grouping = ExpenseLineGrouping.perExpense,

  /// Category id → name, for [ExpenseLineGrouping.byCategory]'s headings.
  Map<String, String> categoryNames = const {},

  /// Vendor id → name, for [ExpenseLineGrouping.byVendor]'s headings.
  Map<String, String> vendorNames = const {},
  Formatter? formatter,
  String noCategoryLabel = 'No category',
  String noVendorLabel = 'No vendor',
  String unnamedCategoryLabel = 'Unnamed category',
  String unnamedVendorLabel = 'Unnamed vendor',
  String noDateLabel = 'No date',

  /// expense id → the line text the user typed, blank included.
  Map<String, String> descriptions = const {},
}) {
  LineItem line(Expense e, String? heading) => expenseToLineItem(
    e,
    invoiceInclusive: invoiceInclusive,
    markupPercent: markupPercent,
    precision: precision,
    heading: heading,
    description: descriptions[e.id],
    suggested: suggestedExpenseLine(
      e,
      grouping: grouping,
      categoryNames: categoryNames,
      vendorNames: vendorNames,
      formatter: formatter,
    ),
  );
  if (grouping == ExpenseLineGrouping.perExpense) {
    return [for (final e in expenses) line(e, null)];
  }
  return [
    for (final run in _expenseRuns(
      expenses,
      grouping: grouping,
      categoryNames: categoryNames,
      vendorNames: vendorNames,
      formatter: formatter,
      noCategoryLabel: noCategoryLabel,
      noVendorLabel: noVendorLabel,
      unnamedCategoryLabel: unnamedCategoryLabel,
      unnamedVendorLabel: unnamedVendorLabel,
      noDateLabel: noDateLabel,
    ))
      for (var i = 0; i < run.items.length; i++)
        line(run.items[i], i == 0 ? run.heading : null),
  ];
}

/// How many headings [expensesToLineItems] prints for [expenses] under
/// [grouping] (one per run) — the line count never changes (one per
/// expense), so this is what a grouping choice can show beside itself.
int expenseLineHeadingCount(
  List<Expense> expenses,
  ExpenseLineGrouping grouping, {
  Map<String, String> categoryNames = const {},
  Map<String, String> vendorNames = const {},
}) {
  if (grouping == ExpenseLineGrouping.perExpense) return 0;
  return _expenseRuns(
    expenses,
    grouping: grouping,
    categoryNames: categoryNames,
    vendorNames: vendorNames,
    formatter: null,
    noCategoryLabel: 'none',
    noVendorLabel: 'none',
    unnamedCategoryLabel: 'unnamed',
    unnamedVendorLabel: 'unnamed',
    noDateLabel: 'none',
  ).length;
}

/// The runs of every [ExpenseLineGrouping] but one line per expense.
List<LineRun<Expense>> _expenseRuns(
  List<Expense> expenses, {
  required ExpenseLineGrouping grouping,
  required Map<String, String> categoryNames,
  required Map<String, String> vendorNames,
  required Formatter? formatter,
  required String noCategoryLabel,
  required String noVendorLabel,
  required String unnamedCategoryLabel,
  required String unnamedVendorLabel,
  required String noDateLabel,
}) {
  // Inside a run: by date, the undated last, then the order given (the sort
  // is stable on the index).
  final indexed = [for (var i = 0; i < expenses.length; i++) (i, expenses[i])]
    ..sort((a, b) {
      final da = a.$2.date;
      final db = b.$2.date;
      final c = da == null
          ? (db == null ? 0 : 1)
          : (db == null ? -1 : da.compareTo(db));
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  final sorted = [for (final (_, e) in indexed) e];

  String nameOf(String id) => switch (grouping) {
    ExpenseLineGrouping.byCategory => (categoryNames[id] ?? '').trim(),
    ExpenseLineGrouping.byVendor => (vendorNames[id] ?? '').trim(),
    _ => '',
  };
  // A category or vendor the names can't name joins the one unnamed run.
  String named(String id) =>
      id.isEmpty || nameOf(id).isNotEmpty ? id : _kUnnamedRun;
  String keyOf(Expense e) => switch (grouping) {
    ExpenseLineGrouping.byCategory => named(e.categoryId),
    ExpenseLineGrouping.byVendor => named(e.vendorId),
    ExpenseLineGrouping.byDate => e.date?.toIso() ?? '',
    ExpenseLineGrouping.perExpense => '',
  };

  return clusterIntoRuns<Expense>(
    sorted,
    keyOf: keyOf,
    headingOf: (key) {
      final byCategory = grouping == ExpenseLineGrouping.byCategory;
      switch (grouping) {
        case ExpenseLineGrouping.byCategory:
        case ExpenseLineGrouping.byVendor:
          if (key.isEmpty) return byCategory ? noCategoryLabel : noVendorLabel;
          if (key == _kUnnamedRun) {
            return byCategory ? unnamedCategoryLabel : unnamedVendorLabel;
          }
          return nameOf(key);
        case ExpenseLineGrouping.byDate:
          if (key.isEmpty) return noDateLabel;
          return formatter?.date(key) ?? key;
        case ExpenseLineGrouping.perExpense:
          return null;
      }
    },
    runOrder: (key) {
      switch (grouping) {
        case ExpenseLineGrouping.byCategory:
        case ExpenseLineGrouping.byVendor:
          // Named by name, then the unnamed, then none.
          if (key.isEmpty) return '2';
          if (key == _kUnnamedRun) return '1';
          // Folded, so an accented name sorts with its letters ("Été"
          // with the e's); the id after a separator below every character,
          // so a name that begins another ("Travel", "Travel Air") sorts
          // first whatever the ids, and two runs of one name keep apart.
          return '0${foldSearchText(nameOf(key))}\u0000$key';
        case ExpenseLineGrouping.byDate:
          // ISO dates sort as dates; the undated after them.
          return key.isEmpty ? '~' : key;
        case ExpenseLineGrouping.perExpense:
          return '';
      }
    },
  );
}

/// The run key of every category or vendor the names can't name: not an id
/// (no id holds a NUL), so it never meets a real one.
const String _kUnnamedRun = '\u0000unnamed';

/// Line items for the "Invoice Project" action: pending (uninvoiced, billable)
/// project expenses first, then stopped + uninvoiced tasks that have logged
/// billable time — mirroring admin-portal's project→invoice conversion. Skips
/// unsynced (`tmp_`) rows. Callers pass the project's tasks/expenses, archived
/// included and deleted left out (`ProjectActions.projectWork`), as the
/// server's project invoice reads them.
///
/// [excludedTaskIds] / [excludedExpenseIds] drop rows already present on the
/// target document — required when appending to an *existing* invoice, where
/// re-running the action would otherwise bill the same task twice.
List<LineItem> projectInvoiceLineItems({
  required List<Task> tasks,
  required List<Expense> expenses,
  required bool invoiceInclusive,
  DateTime? now,
  Project? project,
  Client? client,
  GroupSetting? group,
  Company? company,
  Formatter? formatter,
  Set<String> excludedTaskIds = const {},
  Set<String> excludedExpenseIds = const {},
  Set<String> alreadyHeadedProjectIds = const {},
  String hourLabel = 'hour',
  String hoursLabel = 'hours',
  String projectFieldLabel = 'Project',
  TaskLineGrouping grouping = TaskLineGrouping.perTask,
  Map<String, String> personNames = const {},
  String noProjectLabel = 'No project',
  String unassignedLabel = 'Unassigned',
  String unknownPersonLabel = 'Unknown user',

  /// The markup the expenses are billed at; see [expenseInvoiceLineItem].
  Decimal? markupPercent,

  /// The invoice currency's decimal places, which a marked-up cost is
  /// rounded to.
  int precision = 2,

  /// How the expenses become lines; see [expensesToLineItems].
  ExpenseLineGrouping expenseGrouping = ExpenseLineGrouping.perExpense,
  Map<String, String> categoryNames = const {},
  Map<String, String> vendorNames = const {},
  String noCategoryLabel = 'No category',
  String noVendorLabel = 'No vendor',
  String unnamedCategoryLabel = 'Unnamed category',
  String unnamedVendorLabel = 'Unnamed vendor',
  String noDateLabel = 'No date',
}) {
  final billableTasks = [
    for (final t in tasks)
      if (!t.id.startsWith('tmp_') &&
          !t.isRunning &&
          !t.isInvoiced &&
          !excludedTaskIds.contains(t.id) &&
          t.billableDuration(now).inSeconds > 0)
        t,
  ];
  final expenseLines = expensesToLineItems(
    [
      for (final e in expenses)
        if (!e.id.startsWith('tmp_') &&
            e.isPending &&
            !excludedExpenseIds.contains(e.id))
          e,
    ],
    invoiceInclusive: invoiceInclusive,
    markupPercent: markupPercent,
    precision: precision,
    grouping: expenseGrouping,
    categoryNames: categoryNames,
    vendorNames: vendorNames,
    formatter: formatter,
    noCategoryLabel: noCategoryLabel,
    noVendorLabel: noVendorLabel,
    unnamedCategoryLabel: unnamedCategoryLabel,
    unnamedVendorLabel: unnamedVendorLabel,
    noDateLabel: noDateLabel,
  );
  final taskLines = tasksToLineItems(
    billableTasks,
    fallbackProject: project,
    company: company,
    formatter: formatter,
    client: client,
    // Client's group tier of the rate cascade (was omitted, so
    // group-configured clients billed at the company rate).
    group: group,
    now: now,
    alreadyHeadedProjectIds: alreadyHeadedProjectIds,
    hourLabel: hourLabel,
    hoursLabel: hoursLabel,
    projectFieldLabel: projectFieldLabel,
    grouping: grouping,
    personNames: personNames,
    noProjectLabel: noProjectLabel,
    unassignedLabel: unassignedLabel,
    unknownPersonLabel: unknownPersonLabel,
  );
  // Grouped expenses end on a heading's run. Task lines with no heading of
  // their own would print under it, as that run's: put them first then. With
  // one line per expense nothing is headed, and the order is as it was.
  final tasksUnheaded =
      taskLines.isNotEmpty &&
      !taskLines.first.notes.trimLeft().startsWith(_kLineHeadingMarkup);
  return expenseGrouping != ExpenseLineGrouping.perExpense && tasksUnheaded
      ? [...taskLines, ...expenseLines]
      : [...expenseLines, ...taskLines];
}
