import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart' show Listenable;

import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/logged_here.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/other_company_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/task_round_up_lookup.dart';

/// Pages of clients and projects read from the device to match names against:
/// ten thousand of each. Nothing is fetched.
const _namePages = 200;

/// The Day view's drafts, drafted on this device alone
/// (docs/automatic-timesheets.md). [meetingEvents] is the calendar's part of a
/// day, which [meetingsChanged] tells to read again; an approval of one is recorded through [markLogged] and an Undo
/// through [unmarkLogged].
TimesheetDraftsModel buildTimesheetDraftsModel(
  Services services, {
  List<DeviceEvent> Function(Date day)? meetingEvents,
  Listenable? meetingsChanged,
  Future<void> Function(String companyId, String key, String taskId)?
  markLogged,
  Future<void> Function(String companyId, String key)? unmarkLogged,
}) {
  String userId() => services.auth.session.value?.userId ?? '';
  Future<List<TimesheetClient>> loadClients(String companyId) async => [
    for (final c
        in await services.clients
            .watchPage(companyId: companyId, loadedPages: _namePages)
            .first)
      TimesheetClient.of(c),
  ];
  Future<List<TimesheetProject>> loadProjects(String companyId) async => [
    for (final p
        in await services.projects
            .watchPage(companyId: companyId, loadedPages: _namePages)
            .first)
      TimesheetProject.of(p),
  ];
  return TimesheetDraftsModel(
    records: services.db.activityRecordsDao,
    approvals: TimesheetApprovals(
      tasks: services.tasks,
      markMeetingLogged: markLogged,
      unmarkMeetingLogged: unmarkLogged,
      firstStatusId: (companyId) async {
        final all = await services.taskStatuses
            .watchAll(companyId: companyId)
            .first;
        return all.isEmpty ? '' : all.first.id;
      },
      // The client is fetched where it isn't here: it can have a rounding of
      // its own. Offline, by what is known.
      rounding: (companyId, clientId) async =>
          await lookupTaskRounding(
            services,
            companyId: companyId,
            clientId: clientId,
          ).timeout(const Duration(seconds: 5), onTimeout: () => null) ??
          await lookupLocalTaskRounding(
            services,
            companyId: companyId,
            clientId: clientId,
          ),
    ),
    meetingEvents: meetingEvents,
    meetings: meetingsChanged,
    ownDomains: () => {
      ?emailDomain(services.auth.session.value?.userEmail ?? ''),
    },
    learning: services.autoTimesheetsLearning,
    setLearning: services.autoTimesheetsLearning.set,
    handled: services.autoTimesheetsHandled,
    setHandled: services.autoTimesheetsHandled.set,
    watchTasks: (companyId, since) => services.tasks.watchWorkedSince(
      companyId: companyId,
      since: since,
      userId: userId(),
    ),
    queue: services.draftApprovals,
    identity: () => (
      services.auth.session.value?.userId,
      services.auth.session.value?.currentCompanyId,
      services.db.dataGeneration,
    ),
    refreshTasks: (companyId, since) =>
        services.tasks.fetchWorkedSince(companyId: companyId, since: since),
    loadClients: loadClients,
    loadProjects: loadProjects,
    namesChanged: services.db.tableUpdates(
      TableUpdateQuery.onAllTables([services.db.clients, services.db.projects]),
    ),
    others: OtherCompanyDrafts(
      companies: () => [
        for (final c in services.autoTimesheetsCompanies)
          (id: c.id, name: c.displayName, mayCreate: c.can('create_task')),
      ],
      // Opening a company reads the first page of each kind of record.
      openedHere: (companyId) => _openedHere(services, companyId),
      records: services.db.activityRecordsDao,
      learning: services.autoTimesheetsLearning,
      handled: services.autoTimesheetsHandled,
      tasksSince: (companyId, since) => services.tasks
          .watchWorkedSince(
            companyId: companyId,
            since: since,
            userId: userId(),
          )
          .first,
      loggedOnOthers: services.loggedOnOthersSince,
      loadClients: loadClients,
      loadProjects: loadProjects,
    ),
    resolveTaskId: services.tasks.resolveId,
    mayCreate: (companyId) {
      final session = services.auth.session.value;
      return session?.currentCompanyId == companyId &&
          (session?.currentCompany?.can('create_task') ?? false);
    },
    clientName: (companyId, id) async {
      final client = await services.clients
          .watch(companyId: companyId, id: id)
          .first;
      return client == null ? '' : TimesheetClient.of(client).name;
    },
    loggedHere: services.autoTimesheetsLoggedHere,
    tasksById: (companyId, ids) =>
        services.tasks.getByIds(companyId: companyId, ids: ids),
    loadLoggedElsewhere: (companyId, day) async {
      final since = DateTime(day.year, day.month, day.day);
      final companies =
          services.auth.session.value?.companies ?? const <AuthCompany>[];
      // Tasks that aren't the user's own, in the company shown too.
      final others = [
        for (final c in companies)
          await services.loggedOnOthersSince(c.id, since),
      ];
      return LoggedOnOthers(
        maybe: [for (final o in others) ...o.maybe],
        ours: [
          for (final o in others) ...o.ours,
          for (final c in companies)
            if (c.id != companyId)
              ...loggedSpansOf(
                await services.tasks
                    .watchWorkedSince(
                      companyId: c.id,
                      since: since,
                      userId: userId(),
                    )
                    .first,
                now: DateTime.now(),
                rounded: HandledTime.decode(
                  services.autoTimesheetsHandled.value,
                ).roundedUp,
              ),
        ],
      );
    },
  );
}

Future<bool> _openedHere(Services services, String companyId) async {
  final clients = await services.db.syncStateDao.read(
    companyId: companyId,
    entityType: EntityType.client.name,
  );
  return !clients.isEmpty || clients.lastFullAt != null;
}

/// How much of what was recorded on [day] is still to be reviewed, and where:
/// the open company while it waits there, else the first that has not reviewed
/// it. Null once every company the user can review it in has. What counts is
/// the time worked that is neither dealt with nor logged, by hand or by draft,
/// in any company.
Future<TimeToReview?> timesheetsLeftToReview(
  Services services,
  Date day,
) async {
  final records = services.db.activityRecordsDao;
  final open = services.auth.session.value?.currentCompanyId ?? '';
  final ids = [for (final c in services.autoTimesheetsCompanies) c.id]
    ..sort((a, b) => (a == open ? 0 : 1) - (b == open ? 0 : 1));
  String? waiting;
  for (final id in ids) {
    if (await records.reviewedAt(companyId: id, day: day) == null &&
        await _openedHere(services, id)) {
      waiting = id;
      break;
    }
  }
  if (waiting == null) return null;
  final rows = await records.recordsOn(day, companyId: waiting);
  if (rows.isEmpty) return null;
  return (
    day: day,
    time: timeLeftToReview(
      rows,
      await services.autoTimesheetsDealtWith(day, fetch: true),
    ),
    companyId: waiting,
    goes: false,
  );
}
