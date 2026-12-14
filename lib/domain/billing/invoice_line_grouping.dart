/// How billable records (tasks and expenses) are laid out as invoice
/// lines, and the clustering every layout shares.
///
/// **A line never merges two records.** The server ties a task (or expense)
/// to its invoice only through a line's own `task_id` (`expense_id`):
/// `InvoiceService::linkEntities` clears the link for every record on the
/// invoice and sets it again from the lines, on every save. A line has one
/// such id, so a line standing for three tasks would leave two of them
/// uninvoiced: still in the uninvoiced list, unlocked, and billable a second
/// time. So a grouping here either *splits* a record into several lines (each
/// keeps the record's id, which links it as well as one line does) or
/// *gathers* whole-record lines under a heading. Combined lines need the
/// server to link several records to one line.
library;

/// How the tasks added to an invoice become lines.
enum TaskLineGrouping {
  /// One line per task: what the app always did.
  perTask('per_task'),

  /// Each task's time split by the day it was worked: one dated line per task
  /// per day, in day order.
  perDay('per_day'),

  /// One line per task, under a heading per project.
  byProject('by_project'),

  /// One line per task, under a heading per person (who the task is
  /// assigned to, else who created it).
  byPerson('by_person');

  const TaskLineGrouping(this.id);

  /// The stored value. Never rename one: a remembered choice is keyed on it.
  final String id;

  static TaskLineGrouping fromId(String? id) => values.firstWhere(
    (g) => g.id == id,
    orElse: () => TaskLineGrouping.perTask,
  );
}

/// How the expenses added to an invoice become lines. Every layout keeps one
/// line per expense (see the library comment); the groupings only order the
/// lines into runs and head the first line of each.
enum ExpenseLineGrouping {
  /// One line per expense, in the order given: what the app always did.
  perExpense('per_expense'),

  /// Under a heading per expense category, categories by name.
  byCategory('by_category'),

  /// Under a heading per vendor, vendors by name.
  byVendor('by_vendor'),

  /// Under a heading per expense date, in date order.
  byDate('by_date');

  const ExpenseLineGrouping(this.id);

  /// The stored value. Never rename one: a remembered choice is keyed on it.
  final String id;

  static ExpenseLineGrouping fromId(String? id) => values.firstWhere(
    (g) => g.id == id,
    orElse: () => ExpenseLineGrouping.perExpense,
  );
}

/// A run of lines that share a heading.
class LineRun<T> {
  const LineRun({
    required this.key,
    required this.heading,
    required this.items,
  });

  /// What the run was clustered on (a project id, a user id, a day).
  final String key;

  /// What the run's first line is headed with; null prints no heading.
  final String? heading;

  final List<T> items;
}

/// Clusters [items] into runs by [keyOf], ordered by the string [runOrder]
/// gives each run's key, keeping [items]' own order inside each run.
///
/// Stable: two runs whose [runOrder] values are equal keep the order their
/// first items had.
List<LineRun<T>> clusterIntoRuns<T>(
  List<T> items, {
  required String Function(T item) keyOf,
  required String? Function(String key) headingOf,
  required String Function(String key) runOrder,
}) {
  final byKey = <String, List<T>>{};
  for (final item in items) {
    (byKey[keyOf(item)] ??= <T>[]).add(item);
  }
  final keys = byKey.keys.toList();
  final firstSeen = {for (var i = 0; i < keys.length; i++) keys[i]: i};
  keys.sort((a, b) {
    final c = runOrder(a).compareTo(runOrder(b));
    return c != 0 ? c : firstSeen[a]!.compareTo(firstSeen[b]!);
  });
  return [
    for (final k in keys)
      LineRun<T>(key: k, heading: headingOf(k), items: byKey[k]!),
  ];
}
