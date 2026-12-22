import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';

/// Pages of clients and projects read from the device to match names against:
/// ten thousand of each. Nothing is fetched.
const _namePages = 200;

/// The Day view's drafts, fed from this device alone
/// (docs/automatic-timesheets.md). The calendar's meetings are not fed yet.
TimesheetDraftsModel buildTimesheetDraftsModel(Services services) {
  String userId() => services.auth.session.value?.userId ?? '';
  return TimesheetDraftsModel(
    records: services.db.activityRecordsDao,
    approvals: TimesheetApprovals(
      tasks: services.tasks,
      firstStatusId: (companyId) async {
        final all = await services.taskStatuses
            .watchAll(companyId: companyId)
            .first;
        return all.isEmpty ? '' : all.first.id;
      },
      roundingSeconds: (companyId) async =>
          (await services.company.get(
            companyId,
          ))?.settings.taskRoundToNearest?.toInt() ??
          0,
    ),
    learning: services.autoTimesheetsLearning,
    setLearning: services.autoTimesheetsLearning.set,
    handled: services.autoTimesheetsHandled,
    setHandled: services.autoTimesheetsHandled.set,
    watchTasks: (companyId, since) => services.tasks.watchWorkedSince(
      companyId: companyId,
      since: since,
      userId: userId(),
    ),
    loadClients: (companyId) async => [
      for (final c
          in await services.clients
              .watchPage(companyId: companyId, loadedPages: _namePages)
              .first)
        TimesheetClient.of(c),
    ],
    loadProjects: (companyId) async => [
      for (final p
          in await services.projects
              .watchPage(companyId: companyId, loadedPages: _namePages)
              .first)
        TimesheetProject.of(p),
    ],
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
    loadLoggedElsewhere: (companyId, day) async {
      final since = DateTime(day.year, day.month, day.day);
      return [
        for (final c
            in services.auth.session.value?.companies ?? const <AuthCompany>[])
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
            ),
      ];
    },
  );
}
