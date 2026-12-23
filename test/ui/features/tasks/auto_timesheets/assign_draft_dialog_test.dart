import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart' hide DraftRow;
import 'package:admin/data/models/api/user_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/assign_draft_dialog.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_builder.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

import '../../shell/_shell_test_helpers.dart';

/// docs/automatic-timesheets.md § The Drafts column: where a draft's time goes
/// when no candidate is right, and the drafts fed from the app itself.
void main() {
  const day = Date(2026, 3, 16);
  DateTime at(int h) => DateTime(2026, 3, 16, h).toUtc();

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  DraftRow row(TimesheetDestination? to) => DraftRow(
    companyId: 'co1',
    day: day,
    key: 1,
    draft: TimesheetDraft(
      spans: [(start: at(9), end: at(10))],
      candidates: const [],
      confidence: DraftConfidence.unassigned,
      evidence: const [
        DraftEvidence(
          appId: 'a',
          appName: 'Illustrator',
          title: 'logo_v4.ai',
          eventTitle: '',
          length: Duration(hours: 1),
        ),
      ],
    ),
    spans: [(start: at(9), end: at(10))],
    destination: to,
    chosen: to != null,
  );

  Future<ShellFixture> fixtureOf(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);
    // A pump first: a write waits on a database turn the fixture's own start
    // left queued in the fake zone.
    await tester.pump();
    await tester.runAsync(() async {
      await fixture.db.userSettingsDao.upsert(
        UserSettingsCompanion.insert(
          companyId: 'co1',
          userId: 'u1',
          updatedAt: 0,
        ),
      );
      await fixture.services.auth.restore();
    });
    fixture.services.refreshScheduler.stop();
    fixture.services.auth.applyUserUpdate(
      const UserApi(id: 'u1', email: 'sam@example.com'),
    );
    return fixture;
  }

  testWidgets('a new task needs a name, and Assign answers without logging', (
    tester,
  ) async {
    final fixture = await fixtureOf(tester);
    TimesheetDestination? answer;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showAssignDraftDialog(
              context,
              services: fixture.services,
              row: row(null),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    final assign = find.widgetWithText(FilledButton, 'Assign');
    expect(tester.widget<FilledButton>(assign).onPressed, isNull);
    await tester.enterText(
      find.byKey(const Key('drafts_assign_name')),
      ' Logo ',
    );
    await tester.pump();
    await tester.tap(assign);
    await settle(tester);
    expect(answer, const NewTaskDestination(clientId: '', name: 'Logo'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('for time away it says the time, and Add', (tester) async {
    final fixture = await fixtureOf(tester);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAssignDraftDialog(
              context,
              services: fixture.services,
              row: row(null),
              logs: '1:15 – 1:45 PM · 30m',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.text('1:15 – 1:45 PM · 30m'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Add'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Assign'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('a draft on a task opens on that task, and can go to a new one '
      'instead', (tester) async {
    final fixture = await fixtureOf(tester);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAssignDraftDialog(
              context,
              services: fixture.services,
              row: row(const ExistingTaskDestination('t1')),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byKey(const Key('drafts_assign_name')), findsNothing);
    await tester.tap(find.text('New Task'));
    await settle(tester);
    expect(find.byKey(const Key('drafts_assign_name')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Assign'))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('time logged here on a task that is not the user\'s is not '
      'drafted again, and may be the user\'s where it was not', (tester) async {
    final fixture = await fixtureOf(tester);
    final services = fixture.services;
    await tester.runAsync(() async {
      TimeEntry entry(int from, int to) =>
          TimeEntry(start: at(from), stop: at(to));
      Future<Task> saved(
        String id,
        String assigned,
        List<TimeEntry> log,
      ) async {
        final task = emptyTask().copyWith(
          id: id,
          description: 'Homepage redesign',
          userId: 'someone',
          assignedUserId: assigned,
          timeLog: log,
        );
        return (await services.tasks.save(companyId: 'co1', task: task)).entity;
      }

      Future<void> noted() => services.noteTimeLogged('co1', const []);

      final me = services.auth.session.value!.userId;
      await saved('mine', me, const []);
      // From before the consent, as from the phone: anyone's.
      await saved('nobodys', '', [entry(9, 10)]);
      await saved('jos', 'jo', [entry(10, 11)]);
      await noted();
      expect(services.autoTimesheetsLoggedHere.value, '');
      await services.autoTimesheetsConsent.set(
        AutoTimesheetsConsent(
          version: kAutoTimesheetsConsentVersion,
          at: DateTime.utc(2026, 3, 1),
        ).encode(),
      );
      await saved('nobodys', '', [entry(9, 10), entry(12, 13)]);
      await saved('jos', 'jo', [
        entry(10, 11),
        TimeEntry(start: at(14), stop: null),
      ]);
      await saved('jos', 'jo', [entry(10, 11), entry(14, 15)]);
      await noted();
      final since = DateTime(2026, 3, 16);
      final found = await services.loggedOnOthersSince('co1', since);
      expect(
        {for (final s in found.ours) (s.start.toUtc(), s.end.toUtc())},
        {(at(12), at(13)), (at(14), at(15))},
      );
      expect([for (final m in found.maybe) m.span.start.toUtc()], [at(9)]);
      expect([
        for (final s in await services.autoTimesheetsDealtWith(
          day,
          fetch: false,
        ))
          s.start.toUtc(),
      ], unorderedEquals([at(12), at(14)]));
      await services.db.activityRecordsDao.insertAll([
        for (final h in [9, 10, 12, 14])
          ActivityRecord(
            appId: 'a',
            appName: 'Figma',
            title: 'Homepage redesign v3',
            start: at(h),
            end: at(h + 1),
            gaps: const [],
          ),
      ]);
      final model = buildTimesheetDraftsModel(services)
        ..show(companyId: 'co1', day: day);
      for (var i = 0; i < 100 && !model.loaded && !model.failed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(
        [
          for (final r in model.rows)
            for (final s in r.spans) (s.start.toUtc(), s.end.toUtc()),
        ],
        [(at(9), at(11))],
      );
      model.dispose();
      // A record can no longer exist for a day so long ago.
      await services.pruneRecordedActivity();
      expect(services.autoTimesheetsLoggedHere.value, '');
    });
  });

  testWidgets('the app feeds the drafts from what is on the device', (
    tester,
  ) async {
    final fixture = await fixtureOf(tester);
    await tester.runAsync(() async {
      await fixture.services.tasks.create(
        companyId: 'co1',
        draft: emptyTask().copyWith(description: 'Homepage redesign'),
      );
      await fixture.services.db.activityRecordsDao.insertAll([
        ActivityRecord(
          appId: 'a',
          appName: 'Figma',
          title: 'Homepage redesign v3',
          start: at(9),
          end: at(10),
          gaps: const [],
        ),
      ]);
      final model = buildTimesheetDraftsModel(fixture.services)
        ..show(companyId: 'co1', day: day);
      for (var i = 0; i < 100 && !model.loaded && !model.failed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(model.loaded, isTrue);
      expect(model.ownDomains!(), {'example.com'});
      expect(model.rows, hasLength(1));
      model.dispose();
    });
  });
}
