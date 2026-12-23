import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/logged_here.dart';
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

/// The most companies that get a line: there is no room for more, and time
/// with no line must not be taken from the company shown.
const kOtherCompanyLines = 3;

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
    this.openedHere,
    this.loggedOnOthers,
  });

  /// All of them, the one shown included.
  final List<DraftsCompany> Function() companies;
  final ActivityRecordsDao records;
  final ValueListenable<String> learning;
  final ValueListenable<String> handled;

  /// The user's own tasks in a company, with the time they hold since a day.
  final Future<List<Task>> Function(String companyId, DateTime since)
  tasksSince;

  /// What the tasks there that aren't theirs hold of their time.
  final Future<LoggedOnOthers> Function(String companyId, DateTime since)?
  loggedOnOthers;
  final Future<List<TimesheetClient>> Function(String companyId) loadClients;
  final Future<List<TimesheetProject>> Function(String companyId) loadProjects;

  /// Whether a company's records were ever read on this device. Null: all.
  final Future<bool> Function(String companyId)? openedHere;

  /// The companies [on] can say something of. In one never opened here
  /// nothing matches, which is not the same as nothing waiting.
  Future<Set<String>> known() async => {
    for (final c in companies())
      if (await openedHere?.call(c.id) ?? true) c.id,
  };

  /// Names change rarely and there can be thousands: read again only after a
  /// while, or once a company is switched ([forget]).
  final Map<
    String,
    ({
      DateTime at,
      List<TimesheetClient> clients,
      List<TimesheetProject> projects,
    })
  >
  _names = {};
  static const _namesFor = Duration(minutes: 10);

  /// The past, read once for each day looked at: only the day itself changes.
  Map<String, List<ActivityRecord>> _history = {};
  Date? _historyOf;

  void forget() {
    forgetNames();
    forgetRecords();
  }

  /// A client or project has changed since.
  void forgetNames() => _names.clear();

  /// What was read of the record goes; names have nothing to do with it.
  void forgetRecords() {
    // A new one: a look under way fills the old.
    _history = {};
  }

  /// What the companies but [except] are sure of on [day]. [meetings] are the
  /// day's, as this company's drafts take them. Given up once no longer
  /// [wanted].
  Future<List<DraftedElsewhere>> on(
    Date day, {
    required String except,
    required DateTime now,
    required int historyDays,
    Set<String> ownDomains = const {},
    List<ActivityRecord> meetings = const [],
    bool Function()? wanted,
  }) async {
    if (_historyOf != day) _history = {};
    _historyOf = day;
    final history = _history;
    final all = companies();
    if (all.every((c) => c.id == except)) return const [];
    final since = DateTime(day.year, day.month, day.day - historyDays);
    final tasks = {for (final c in all) c.id: await tasksSince(c.id, since)};
    final others = [
      for (final c in all)
        ?await loggedOnOthers?.call(
          c.id,
          DateTime(day.year, day.month, day.day),
        ),
    ];
    final maybe = [for (final o in others) ...o.maybe];
    String clientOf(String company, TimesheetDestination? to) => switch (to) {
      NewTaskDestination(:final clientId) => clientId,
      ExistingTaskDestination(:final taskId) =>
        tasks[company]!.firstWhereOrNull((t) => t.id == taskId)?.clientId ?? '',
      null => '',
    };
    final store = TimesheetLearningStore.decode(learning.value);
    final HandledTime(:roundedUp, :near) = HandledTime.decode(handled.value);
    final dealtWith = near(day);
    final out = <DraftedElsewhere>[];
    for (final c in all) {
      if (c.id == except) continue;
      if (!(wanted?.call() ?? true)) return const [];
      final rows = await records.recordsOn(day, companyId: c.id);
      if (rows.isEmpty) continue;
      var names = _names[c.id];
      if (names == null || now.difference(names.at).abs() > _namesFor) {
        names = _names[c.id] = (
          at: now,
          clients: await loadClients(c.id),
          projects: await loadProjects(c.id),
        );
      }
      final drafted = draftTimesheet(
        day: day,
        now: now,
        companyId: c.id,
        activity: [...rows, ...meetings],
        history: history[c.id] ??= await records.retained(companyId: c.id),
        tasks: tasks[c.id]!,
        projects: names.projects,
        clients: names.clients,
        learning: store.of(c.id),
        ownDomains: ownDomains,
        loggedElsewhere: [
          for (final o in all)
            if (o.id != c.id)
              ...loggedSpansOf(tasks[o.id]!, now: now, rounded: roundedUp),
          for (final o in others) ...o.ours,
          ...dealtWith,
        ],
        rounded: roundedUp,
      );
      final spans = unionSpans([
        for (final d in drafted.drafts)
          if (d.confidence == DraftConfidence.sure &&
              (c.mayCreate || d.destination is ExistingTaskDestination) &&
              perhapsLogged(
                    maybe,
                    d.spans,
                    clientIds: {clientOf(c.id, d.destination)},
                  ) ==
                  null)
            ...d.spans,
      ]);
      if (spans.isEmpty) continue;
      out.add(DraftedElsewhere(companyId: c.id, company: c.name, spans: spans));
    }
    return out;
  }
}
