import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/home_widgets/widget_command.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';

import '../../shell/_shell_test_helpers.dart';
import '_timer_panel_harness.dart';

/// A Stop applied from outside the app and the panel's Just stopped
/// (docs/mobile-timer-panel.md § A Stop made outside the app shows under Just
/// stopped too): the app's own wiring, a stop before the panel exists, a
/// watch's Change end time, a session running again, and a refreshed session.
class _Bridge extends HomeWidgetBridge {
  _Bridge() : super(supported: true);

  final Map<String, Object?> files = {};

  @override
  Future<List<({String fileId, WidgetCommand? command})>>
  takeCommands() async => [
    for (final e in files.entries)
      (fileId: e.key, command: WidgetCommand.tryParse(e.value)),
  ];

  @override
  Future<void> deleteCommand(String fileId) async => files.remove(fileId);
}

void main() {
  final now = DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
  );
  DateTime ago(Duration d) => now.subtract(d);

  Future<void> open(WidgetTester tester) async {
    unawaited(showTimerPanel(panelHostContext));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Map<String, Object?> stopCommand(DateTime since, DateTime at) =>
      WidgetCommand(
        id: 'siri-stop',
        kind: WidgetCommandKind.stop,
        userId: kMe,
        companyId: 'co1',
        taskId: 't1',
        runningSince: since,
        at: at,
      ).toJson();

  testWidgets("the app's own wiring: a Stop the commands apply is listed "
      'under Just stopped', (tester) async {
    phoneView(tester);
    final bridge = _Bridge();
    final f = await panelFixture(tester, homeWidgetBridge: bridge);
    final since = ago(const Duration(minutes: 40));
    await tester.runAsync(
      () => seedTask(f, id: 't1', name: 'Website redesign', start: since),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    bridge.files['f1'] = stopCommand(since, ago(const Duration(minutes: 1)));
    await tester.runAsync(() => f.services.homeWidgetCommands!.run());
    await open(tester);
    expect(find.text('Just stopped'), findsOneWidget);
    expect(find.bySemanticsLabel('Resume Website redesign'), findsOneWidget);
    await unmountPanel(tester, f);
  });

  testWidgets('a Stop applied before the panel exists waits, and is listed '
      'once the panel is built', (tester) async {
    phoneView(tester);
    final bridge = _Bridge();
    final f = await panelFixture(tester, homeWidgetBridge: bridge);
    final since = ago(const Duration(minutes: 40));
    await tester.runAsync(
      () => seedTask(f, id: 't1', name: 'Website redesign', start: since),
    );
    bridge.files['f1'] = stopCommand(since, ago(const Duration(minutes: 1)));
    // Nothing on screen reads the panel yet: a cold start, or the drain.
    await tester.runAsync(() => f.services.homeWidgetCommands!.run());
    final row = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(row!.isRunning, isFalse);

    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    await open(tester);
    expect(find.text('Just stopped'), findsOneWidget);
    await unmountPanel(tester, f);
  });

  testWidgets("a watch's Change end time leaves no card for the old end, "
      'whose Undo would bill the time since', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 90));
    final firstStop = ago(const Duration(minutes: 1));
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: since,
        stop: firstStop,
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    await tester.runAsync(
      () => f.services.timerPanel.noteStopped(
        companyId: 'co1',
        taskId: 't1',
        since: since,
        stoppedAt: firstStop,
      ),
    );
    expect(f.services.timerPanel.stoppedAt(DateTime.now()), hasLength(1));

    // Undo Stop, then a Stop at the new end, past the Undo window.
    final newEnd = ago(const Duration(minutes: 31));
    await tester.runAsync(() async {
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: since,
        stop: newEnd,
        updated: 2,
      );
      await f.services.timerPanel.noteStopped(
        companyId: 'co1',
        taskId: 't1',
        since: since,
        stoppedAt: newEnd,
      );
    });
    expect(f.services.timerPanel.stoppedAt(DateTime.now()), isEmpty);
    await open(tester);
    expect(find.text('Undo Stop'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets('a stopped session running again (undone on the Lock Screen, '
      'the Live Activity or the watch) drops its card', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 30));
    await tester.runAsync(
      () => seedTask(f, id: 't1', name: 'Website redesign', start: since),
    );
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
    await settle(tester);
    expect(find.text('Undo Stop'), findsOneWidget);

    // The same session reopened outside the panel.
    await tester.runAsync(
      () => f.services.tasks.reopenStoppedTimer(
        companyId: 'co1',
        taskId: 't1',
        runningSince: since,
      ),
    );
    await settle(tester);
    expect(find.bySemanticsLabel('Stop Website redesign'), findsOneWidget);
    expect(find.text('Undo Stop'), findsNothing);
    expect(find.text('Just stopped'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets('a Stop reported for a session already running again is not '
      'listed', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 30));
    await tester.runAsync(
      () => seedTask(f, id: 't1', name: 'Website redesign', start: since),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    await tester.runAsync(
      () => f.services.timerPanel.noteStopped(
        companyId: 'co1',
        taskId: 't1',
        since: since,
        stoppedAt: ago(const Duration(minutes: 1)),
      ),
    );
    expect(f.services.timerPanel.stoppedAt(DateTime.now()), isEmpty);
    await unmountPanel(tester, f);
  });

  Future<int> note(
    ShellFixture f,
    WidgetTester tester, {
    required DateTime since,
    required DateTime stoppedAt,
  }) async {
    await tester.runAsync(
      () => f.services.timerPanel.noteStopped(
        companyId: 'co1',
        taskId: 't1',
        since: since,
        stoppedAt: stoppedAt,
      ),
    );
    return f.services.timerPanel.stoppedAt(DateTime.now()).length;
  }

  testWidgets('a Stop reported for a session the task has moved on from (a '
      'new one running since) is not listed', (tester) async {
    final f = await panelFixture(tester);
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 5)),
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    // Stopped from the Lock Screen, then started again from Siri, and only
    // now told to the panel (a cold open replays it).
    final listed = await note(
      f,
      tester,
      since: ago(const Duration(minutes: 40)),
      stoppedAt: ago(const Duration(minutes: 10)),
    );
    expect(listed, 0);
    await unmountPanel(tester, f);
  });

  testWidgets('the session is matched to the second, as the time log keeps '
      'it: a reported start with milliseconds is still that session', (
    tester,
  ) async {
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 30));
    await tester.runAsync(
      () => seedTask(f, id: 't1', name: 'Website redesign', start: since),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    final listed = await note(
      f,
      tester,
      since: since.add(const Duration(milliseconds: 300)),
      stoppedAt: ago(const Duration(minutes: 1)),
    );
    // Running again: no card.
    expect(listed, 0);
    await unmountPanel(tester, f);
  });

  testWidgets('notes for one session landing out of order list the stop the '
      'task holds, never the older one', (tester) async {
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 90));
    final newEnd = ago(const Duration(minutes: 5));
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: since,
        stop: newEnd,
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    // The Change end time's Stop (5 min ago) is told first, the Stop it
    // replaced (1 min ago) after.
    await note(f, tester, since: since, stoppedAt: newEnd);
    final listed = await note(
      f,
      tester,
      since: since,
      stoppedAt: ago(const Duration(minutes: 1)),
    );
    expect(listed, 1);
    final card = f.services.timerPanel.stoppedAt(DateTime.now()).single;
    expect(
      card.stoppedAt.millisecondsSinceEpoch ~/ 1000,
      newEnd.millisecondsSinceEpoch ~/ 1000,
    );
    await unmountPanel(tester, f);
  });

  testWidgets("a stop the server's rounding moved later is shown, and timed, "
      'from the stop that was made', (tester) async {
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 35));
    final made = ago(const Duration(minutes: 2));
    // An hour's round-up echoed the entry's stop to the top of the hour.
    final rounded = now.add(const Duration(minutes: 25));
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: since,
        stop: rounded,
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    expect(await note(f, tester, since: since, stoppedAt: made), 1);
    final card = f.services.timerPanel.stoppedAt(DateTime.now()).single;
    expect(
      card.stoppedAt.millisecondsSinceEpoch ~/ 1000,
      made.millisecondsSinceEpoch ~/ 1000,
    );
    // Its window runs from the stop that was made: gone 15 minutes after it.
    expect(
      f.services.timerPanel.stoppedAt(made.add(const Duration(minutes: 16))),
      isEmpty,
    );
    await unmountPanel(tester, f);
  });

  testWidgets('a sign-out forgets the stops waiting for the panel: they were '
      "the outgoing user's", (tester) async {
    final bridge = _Bridge();
    final f = await panelFixture(tester, homeWidgetBridge: bridge);
    final since = ago(const Duration(minutes: 40));
    await tester.runAsync(
      () => seedTask(f, id: 't1', name: 'Website redesign', start: since),
    );
    bridge.files['f1'] = stopCommand(since, ago(const Duration(minutes: 1)));
    await tester.runAsync(() => f.services.homeWidgetCommands!.run());
    expect(f.services.stopsWaitingForPanel, 1);
    await tester.runAsync(
      () => f.services.auth.logout(data: LocalDataPolicy.keep),
    );
    expect(f.services.stopsWaitingForPanel, 0);
  });

  testWidgets(
    'a refreshed session of the same user and company keeps the stop',
    (tester) async {
      final f = await panelFixture(tester);
      final since = ago(const Duration(minutes: 30));
      final stoppedAt = ago(const Duration(minutes: 1));
      await tester.runAsync(
        () => seedTask(
          f,
          id: 't1',
          name: 'Website redesign',
          start: since,
          stop: stoppedAt,
        ),
      );
      final first = f.services.auth.session.value!;
      final session = ValueNotifier(first);
      final kept = await tester.runAsync(() async {
        final panel = TimerPanelController(
          tasks: f.services.tasks,
          clients: f.services.clients,
          projects: f.services.projects,
          session: session,
          startedHere: f.services.timerStartedHere,
          queuedStops: f.services.timerQueuedStops,
          keepGoing: f.services.timerKeepGoing,
          stillOnItAfter: f.services.timerStillOnItAfter,
          taskInForm: ValueNotifier<String?>(null),
          taskChanges: const Stream<void>.empty(),
        );
        final note = panel.noteStopped(
          companyId: 'co1',
          taskId: 't1',
          since: since,
          stoppedAt: stoppedAt,
        );
        // A /refresh lands meanwhile: a new session object, the same user
        // and company.
        session.value = first.copyWith(accountId: first.accountId);
        await note;
        final listed = panel.stoppedAt(DateTime.now()).length;
        // Its reads still in flight finish before the database closes.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        panel.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return listed;
      });
      await settle(tester);
      expect(kept, 1);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
