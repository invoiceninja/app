import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/api/task_status_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

import '../shell/_shell_test_helpers.dart';

/// A pinned timer's Android launcher shortcut starts its task from outside
/// the app, so the start always says so — "Started (name)" with Undo, even on
/// a phone, where a start made in the app is quiet — and, as a pin's ▶ in the
/// timer panel, it switches from the one other timer running, saying both
/// (docs/pinned-timers.md).
void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<ShellFixture> setUp(
    WidgetTester tester, {
    bool otherRunning = false,
  }) async {
    // A phone: a start made in the app says nothing in a toast here.
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
    );
    final services = fixture.services;
    // A signed-in user, whose own timers a switch stops. A pump first: a
    // write waits on a database turn the fixture's own start left queued.
    await tester.pump();
    await tester.runAsync(() async {
      await fixture.db.userSettingsDao.upsert(
        UserSettingsCompanion.insert(
          companyId: 'co1',
          userId: 'u1',
          updatedAt: 0,
        ),
      );
      await services.auth.restore();
    });
    await tester.runAsync(
      () => services.taskStatuses.applyBundle(
        companyId: 'co1',
        bundle: const [
          TaskStatusApi(id: 'st3', name: 'In progress', statusOrder: 3),
        ],
      ),
    );
    await tester.runAsync(
      () => services.tasks.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: const TaskApi(
          id: 't1',
          description: 'Fix the gate',
          statusId: 'st3',
        ),
      ),
    );
    if (otherRunning) {
      final began =
          DateTime.now()
              .subtract(const Duration(minutes: 20))
              .millisecondsSinceEpoch ~/
          1000;
      await tester.runAsync(
        () => services.tasks.applyUpdateResponse(
          companyId: 'co1',
          serverResponse: TaskApi(
            id: 't0',
            description: 'Paint the fence',
            statusId: 'st3',
            timeLog: '[[$began,0,"",true]]',
          ),
        ),
      );
    }
    return fixture;
  }

  Future<void> start(
    WidgetTester tester,
    ShellFixture fixture, {
    required bool announce,
  }) async {
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => TaskActions.startFromWidget(
                context,
                companyId: 'co1',
                taskId: 't1',
                announce: announce,
                label: 'Standup',
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await settle(tester);
  }

  Future<Task> stored(WidgetTester tester, ShellFixture f, String id) async =>
      (await tester.runAsync(
        () => f.services.tasks.getByIds(companyId: 'co1', ids: [id]),
      ))!.single;

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('a start in the app is quiet on a phone', (tester) async {
    final fixture = await setUp(tester);
    addTearDown(fixture.dispose);
    await start(tester, fixture, announce: false);
    expect((await stored(tester, fixture, 't1')).isRunning, isTrue);
    expect(fixture.services.toasts.toasts, isEmpty);
    await done(tester);
  });

  testWidgets('a shortcut start says Started <name>, with Undo', (
    tester,
  ) async {
    final fixture = await setUp(tester);
    addTearDown(fixture.dispose);
    await start(tester, fixture, announce: true);
    expect((await stored(tester, fixture, 't1')).isRunning, isTrue);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, 'Started Standup');
    expect(toast.action?.label, 'Undo');
    toast.action!.onPressed();
    await settle(tester);
    final now = await stored(tester, fixture, 't1');
    expect(now.isRunning, isFalse);
    expect(now.timeLog, isEmpty);
    await done(tester);
  });

  testWidgets('a shortcut start switches from the one timer running and '
      'says both; Undo puts both back', (tester) async {
    final fixture = await setUp(tester, otherRunning: true);
    addTearDown(fixture.dispose);
    final before = await stored(tester, fixture, 't0');
    await start(tester, fixture, announce: true);
    expect((await stored(tester, fixture, 't1')).isRunning, isTrue);
    expect((await stored(tester, fixture, 't0')).isRunning, isFalse);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, 'Stopped Paint the fence, started Standup');
    toast.action!.onPressed();
    await settle(tester);
    expect((await stored(tester, fixture, 't1')).isRunning, isFalse);
    final other = await stored(tester, fixture, 't0');
    expect(other.isRunning, isTrue);
    expect(other.timeLog, before.timeLog);
    await done(tester);
  });

  testWidgets("teammates' newer timers never hide the user's own from the "
      'switch', (tester) async {
    final fixture = await setUp(tester, otherRunning: true);
    addTearDown(fixture.dispose);
    final began =
        DateTime.now()
            .subtract(const Duration(minutes: 5))
            .millisecondsSinceEpoch ~/
        1000;
    for (final id in ['x1', 'x2', 'x3']) {
      await tester.runAsync(
        () => fixture.services.tasks.applyUpdateResponse(
          companyId: 'co1',
          serverResponse: TaskApi(
            id: id,
            description: 'Theirs',
            statusId: 'st3',
            assignedUserId: 'someone',
            updatedAt: 2000000000,
            timeLog: '[[$began,0,"",true]]',
          ),
        ),
      );
    }
    await start(tester, fixture, announce: true);
    expect((await stored(tester, fixture, 't0')).isRunning, isFalse);
    expect((await stored(tester, fixture, 'x1')).isRunning, isTrue);
    await done(tester);
  });
}
