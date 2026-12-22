import 'package:flutter/foundation.dart';

import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';

/// A company of the user's, and whether they may make a task in it.
typedef DraftsCompany = ({String id, String name, bool mayCreate});

/// The time of a day that is surely another company's.
class DraftedElsewhere {
  const DraftedElsewhere({
    required this.companyId,
    required this.company,
    required this.spans,
  });

  final String companyId;
  final String company;

  /// Sorted, none touching another.
  final List<TimeSpan> spans;
}

/// Drafts a day for the user's other companies, for the line that says what
/// waits there (docs/automatic-timesheets.md § Another company's drafts are a
/// line, never rows). Only what that company would be sure of: a guess is no
/// reason to take the time from this one.
class OtherCompanyDrafts {
  OtherCompanyDrafts({
    required this.companies,
    required this.records,
    required this.learning,
    required this.handled,
    required this.tasksSince,
    required this.loadClients,
    required this.loadProjects,
  });

  /// All of them, the one shown included.
  final List<DraftsCompany> Function() companies;
  final ActivityRecordsDao records;
  final ValueListenable<String> learning;
  final ValueListenable<String> handled;

  /// The user's own tasks in a company, with the time they hold since a day.
  final Future<List<Task>> Function(String companyId, DateTime since)
  tasksSince;
  final Future<List<TimesheetClient>> Function(String companyId) loadClients;
  final Future<List<TimesheetProject>> Function(String companyId) loadProjects;

  /// Names change rarely and there can be thousands: read once until [forget].
  final Map<String, (List<TimesheetClient>, List<TimesheetProject>)> _names =
      {};

  void forget() => _names.clear();

  /// What each company but [except] is sure of on [day], the most time first.
  /// [meetings] are the day's, as this company's drafts take them.
  Future<List<DraftedElsewhere>> on(
    Date day, {
    required String except,
    required DateTime now,
    required int historyDays,
    Set<String> ownDomains = const {},
    List<ActivityRecord> meetings = const [],
  }) async {
    final all = companies();
    if (all.every((c) => c.id == except)) return const [];
    final since = DateTime(day.year, day.month, day.day - historyDays);
    final tasks = {for (final c in all) c.id: await tasksSince(c.id, since)};
    final store = TimesheetLearningStore.decode(learning.value);
    final dealtWith = HandledTime.decode(handled.value).near(day);
    final out = <DraftedElsewhere>[];
    for (final c in all) {
      if (c.id == except) continue;
      final rows = await records.recordsOn(day, companyId: c.id);
      if (rows.isEmpty) continue;
      final (clients, projects) = _names[c.id] ??= (
        await loadClients(c.id),
        await loadProjects(c.id),
      );
      final drafted = draftTimesheet(
        day: day,
        now: now,
        companyId: c.id,
        activity: [...rows, ...meetings],
        history: await records.retained(companyId: c.id),
        tasks: tasks[c.id]!,
        projects: projects,
        clients: clients,
        learning: store.of(c.id),
        ownDomains: ownDomains,
        loggedElsewhere: [
          for (final o in all)
            if (o.id != c.id) ...loggedSpansOf(tasks[o.id]!, now: now),
          ...dealtWith,
        ],
      );
      final spans = unionSpans([
        for (final d in drafted.drafts)
          if (d.confidence == DraftConfidence.sure &&
              (c.mayCreate || d.destination is ExistingTaskDestination))
            ...d.spans,
      ]);
      if (spans.isEmpty) continue;
      out.add(DraftedElsewhere(companyId: c.id, company: c.name, spans: spans));
    }
    return out;
  }
}
