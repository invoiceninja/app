import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/ui/features/tasks/timer_panel/pinned_section.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

import '../../shell/_shell_test_helpers.dart';
import '_timer_panel_harness.dart';

/// The Just stopped card's Resume, a stop made outside the app listed there
/// too, the start buttons' touch height and the empty panel's start hint
/// (docs/mobile-timer-panel.md).
void main() {
  // Whole seconds: the time log stores seconds, and a session's key is its
  // start.
  final now = DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
  );
  DateTime ago(Duration d) => now.subtract(d);

  Future<void> open(WidgetTester tester) async {
    unawaited(showTimerPanel(panelHostContext));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> seedRunning(
    ShellFixture f, {
    String id = 't1',
    String name = 'Website redesign',
    Duration since = const Duration(minutes: 83),
    String company = 'co1',
    String assigned = kMe,
  }) => seedTask(
    f,
    id: id,
    name: name,
    start: ago(since),
    company: company,
    assigned: assigned,
  );

  testWidgets('Resume on the Just stopped card starts a new session, keeps '
      'the stopped entry, and the card goes', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() => seedRunning(f));
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
    await settle(tester);
    expect(find.text('Just stopped'), findsOneWidget);
    expect(find.text('Undo Stop'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    final stopped = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    final stoppedLog = stopped!.timeLog;

    await tester.tap(find.bySemanticsLabel('Resume Website redesign'));
    await settle(tester);
    final back = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(back!.isRunning, isTrue);
    // Never the old session reopened from its own start: that is Undo Stop,
    // which bills the break.
    expect(
      back.timeLog.last.start!.isAtSameMomentAs(
        ago(const Duration(minutes: 83)),
      ),
      isFalse,
    );
    expect(back.timeLog.length, stoppedLog.length + 1);
    expect(back.timeLog.first.stop, isNotNull);
    expect(find.text('Just stopped'), findsNothing);
    expect(find.text('Undo Stop'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets("the Just stopped card's tap opens its task", (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() => seedRunning(f));
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
    await settle(tester);

    await tester.tap(find.textContaining(RegExp(r' · stopped ')));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Editing t1'), findsOneWidget);
    await unmountPanel(tester, f);
  });

  testWidgets('with one timer left running the stopped card reads Switch, '
      'and the other timer stops only once the start ran', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedRunning(f, since: const Duration(minutes: 40));
      await seedRunning(
        f,
        id: 't2',
        name: 'Client call',
        since: const Duration(minutes: 10),
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    await tester.tap(find.bySemanticsLabel('Stop Client call'));
    await settle(tester);
    expect(find.bySemanticsLabel('Resume Client call'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Switch to Client call'));
    await settle(tester);

    final call = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't2').first,
    );
    final site = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(call!.isRunning, isTrue);
    expect(site!.isRunning, isFalse);
    await unmountPanel(tester, f);
  });

  testWidgets("no Resume where the panel offers no start: a teammate's task "
      'started on this device', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 5));
    await tester.runAsync(() async {
      await seedRunning(
        f,
        id: 'x2',
        name: "Ann's site visit",
        since: const Duration(minutes: 5),
        assigned: 'ann',
      );
      await f.services.timerStartedHere.set(
        recordTimerStart('', timerStartKey('co1', 'x2', since)),
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    await tester.tap(find.bySemanticsLabel("Stop Ann's site visit"));
    await settle(tester);
    expect(find.text('Undo Stop'), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets("no Resume on another company's stop, which waits for that "
      'company', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester, globex: true);
    await tester.runAsync(
      () => seedRunning(
        f,
        id: 'g1',
        name: 'Quarterly audit prep',
        company: 'co2',
        since: const Duration(minutes: 47),
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Stop Quarterly audit prep'));
    await settle(tester);
    expect(find.text('Sends when you next open Globex Ltd'), findsOneWidget);
    expect(find.text('Undo Stop'), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets('a stop made outside the app (Siri, the Control, the Live '
      'Activity) shows under Just stopped, and its Undo Stop reopens that '
      'session', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final since = ago(const Duration(minutes: 50));
    final stoppedAt = ago(const Duration(minutes: 2));
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: since,
        stop: stoppedAt,
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    await tester.runAsync(
      () => f.services.timerPanel.noteStopped(
        companyId: 'co1',
        taskId: 't1',
        since: since,
        stoppedAt: stoppedAt,
      ),
    );
    await open(tester);
    expect(find.text('Just stopped'), findsOneWidget);
    expect(find.bySemanticsLabel('Resume Website redesign'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Undo stop of Website redesign'));
    await settle(tester);
    final back = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(back!.isRunning, isTrue);
    expect(back.timeLog.last.start!.isAtSameMomentAs(since), isTrue);
    await unmountPanel(tester, f);
  });

  testWidgets('a stop made outside the app past the Undo window is not '
      'listed', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final since = ago(const Duration(hours: 2));
    final stoppedAt = ago(const Duration(minutes: 20));
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: since,
        stop: stoppedAt,
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    await tester.runAsync(
      () => f.services.timerPanel.noteStopped(
        companyId: 'co1',
        taskId: 't1',
        since: since,
        stoppedAt: stoppedAt,
      ),
    );
    await open(tester);
    expect(find.text('Just stopped'), findsNothing);
    await unmountPanel(tester, f);
  });

  // Under a pointer the desktop theme's compact density draws the 40 as 32;
  // only a finger platform is raised to the touch floor.
  for (final (platform, height) in [
    (TargetPlatform.android, 44.0),
    (TargetPlatform.iOS, 44.0),
    (TargetPlatform.macOS, 32.0),
  ]) {
    testWidgets('${platform.name}: Start and Resume are $height tall', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        phoneView(tester);
        final f = await panelFixture(tester);
        await tester.runAsync(() async {
          await seedRunning(f);
          await seedTask(
            f,
            id: 'r1',
            name: 'Logo variations',
            start: ago(const Duration(hours: 5)),
            stop: ago(const Duration(hours: 4)),
          );
        });
        await tester.pumpWidget(panelHost(f.services));
        await open(tester);
        await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
        await settle(tester);
        expect(
          tester.getSize(find.bySemanticsLabel('Start Logo variations')).height,
          height,
        );
        expect(
          tester
              .getSize(find.bySemanticsLabel('Resume Website redesign'))
              .height,
          height,
        );
        await unmountPanel(tester, f);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('the empty hint waits for the first read and the pins, so it '
      'never flashes above what they bring', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.pumpWidget(panelHost(f.services));
    // Opened before any Drift read has answered.
    unawaited(showTimerPanel(panelHostContext));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text("Type what you're working on below, or open All tasks"),
      findsNothing,
    );
    await settle(tester);
    expect(
      find.text("Type what you're working on below, or open All tasks"),
      findsOneWidget,
    );
    await unmountPanel(tester, f);
  });

  testWidgets('a pin set up for this company keeps the empty hint away, even '
      'one whose task has not loaded', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(
      () => PinnedTimersStore(
        f.services.pinnedTimersPref,
      ).pin('co1', emptyTask().copyWith(id: 'p9', description: 'Not cached')),
    );
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    expect(
      find.text("Type what you're working on below, or open All tasks"),
      findsNothing,
    );
    await unmountPanel(tester, f);
  });

  testWidgets('nothing at all to show: Start a timer says where a start '
      'comes from, with All tasks', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    expect(find.text('No timer running'), findsOneWidget);
    expect(find.text('Start a timer'), findsOneWidget);
    expect(
      find.text("Type what you're working on below, or open All tasks"),
      findsOneWidget,
    );
    expect(find.text('All tasks'), findsOneWidget);
    await unmountPanel(tester, f);
  });

  for (final (label, direction, scale) in [
    ('large text', TextDirection.ltr, 2.0),
    ('right to left', TextDirection.rtl, 1.0),
  ]) {
    testWidgets('$label: the stopped card holds Resume and Undo Stop with '
        'nothing overflowing', (tester) async {
      phoneView(tester);
      final f = await panelFixture(tester);
      await tester.runAsync(() => seedRunning(f));
      await tester.pumpWidget(
        panelHost(f.services, direction: direction, textScale: scale),
      );
      await open(tester);
      await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Resume Website redesign'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Undo stop of Website redesign'),
        findsOneWidget,
      );
      if (direction == TextDirection.rtl) {
        // Resume leads at the start edge, which is the right.
        final resume = tester.getRect(
          find.bySemanticsLabel('Resume Website redesign'),
        );
        final undo = tester.getRect(
          find.bySemanticsLabel('Undo stop of Website redesign'),
        );
        expect(resume.left, greaterThan(undo.left));
      }
      await unmountPanel(tester, f);
    });
  }
}
