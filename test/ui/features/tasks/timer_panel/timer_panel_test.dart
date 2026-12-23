import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_create_fab.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';

import '../../shell/_shell_test_helpers.dart';
import '_timer_panel_harness.dart';

/// The running-timer panel (docs/mobile-timer-panel.md), over real Drift rows:
/// one timer, several, Due now, Still on it?, a Stop and its Undo Stop, nothing
/// running, find-or-make, another company's timer, only your own, large text,
/// right-to-left, and the doors that open it.
void main() {
  final now = DateTime.now();
  DateTime ago(Duration d) => now.subtract(d);

  Future<void> open(WidgetTester tester) async {
    unawaited(showTimerPanel(panelHostContext));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> seedRecent(ShellFixture f) async {
    await seedTask(
      f,
      id: 'r1',
      name: 'Logo variations',
      start: ago(const Duration(hours: 5)),
      stop: ago(const Duration(hours: 4)),
    );
    await seedTask(
      f,
      id: 'r2',
      name: 'Monthly report',
      start: ago(const Duration(days: 1, hours: 2)),
      stop: ago(const Duration(days: 1, hours: 1)),
    );
  }

  testWidgets('one timer: its card, then Stop leaves Undo Stop in place, and '
      'Undo Stop runs the same session again', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedClient(f, 'c1', 'Acme Corporation');
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 83)),
        client: 'c1',
        estimate: 3 * 3600,
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    expect(find.text('Timers'), findsOneWidget);
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('Website redesign'), findsWidgets);
    expect(find.text('Acme Corporation'), findsWidgets);
    expect(find.textContaining('left of 3h'), findsOneWidget);
    // One timer: no Stop all.
    expect(find.text('Stop all'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
    await settle(tester);
    // The last one: Just stopped, under No timer running.
    expect(find.text('No timer running'), findsOneWidget);
    expect(find.text('Just stopped'), findsOneWidget);
    expect(find.text('Undo Stop'), findsOneWidget);
    final stopped = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(stopped!.isRunning, isFalse);

    await tester.tap(find.bySemanticsLabel('Undo stop of Website redesign'));
    await settle(tester);
    final back = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(back!.isRunning, isTrue);
    // The same session, from its own start.
    expect(
      back.timeLog.last.start!.millisecondsSinceEpoch ~/ 1000,
      ago(const Duration(minutes: 83)).millisecondsSinceEpoch ~/ 1000,
    );
    await unmountPanel(tester, f);
  });

  testWidgets('one timer: every start is a Switch, and a switch stops the old '
      'timer only once the new one runs', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 30)),
      );
      await seedRecent(f);
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    expect(find.text('Switch To'), findsOneWidget);
    expect(find.text('Starts it, then stops Website redesign'), findsOneWidget);
    expect(find.text('Switch'), findsNWidgets(2));
    expect(find.text('Start'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Switch to Logo variations'));
    await settle(tester);
    final logo = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 'r1').first,
    );
    final old = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co1', id: 't1').first,
    );
    expect(logo!.isRunning, isTrue);
    expect(old!.isRunning, isFalse);
    await unmountPanel(tester, f);
  });

  testWidgets('one timer the panel cannot stop (not synced yet): a start is '
      'a plain Start, never a Switch that leaves both running', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedTask(
        f,
        id: 'tmp_new',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 30)),
      );
      await seedRecent(f);
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    expect(find.text('Switch To'), findsNothing);
    expect(find.text('Switch'), findsNothing);
    expect(find.textContaining('then stops'), findsNothing);
    expect(find.text('Start'), findsNWidgets(2));
    await unmountPanel(tester, f);
  });

  testWidgets('several timers: newest first, Running · 2 with Stop all, and '
      'starts go alongside', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 83)),
      );
      await seedTask(
        f,
        id: 't2',
        name: 'Bug triage',
        start: ago(const Duration(minutes: 12)),
      );
      await seedRecent(f);
    });
    await tester.pumpWidget(panelHost(f.services));
    // The bar: the newest, and the count instead of a Stop.
    await settle(tester);
    expect(find.text('2 timers'), findsOneWidget);

    await open(tester);
    expect(find.text('Running · 2'), findsOneWidget);
    expect(find.text('Starts alongside your 2 timers'), findsOneWidget);
    expect(find.text('Start'), findsNWidgets(2));
    final bug = tester.getTopLeft(find.text('Bug triage').last);
    final web = tester.getTopLeft(find.text('Website redesign').last);
    expect(bug.dy, lessThan(web.dy));

    await tester.tap(find.text('Stop all'));
    await settle(tester);
    for (final id in ['t1', 't2']) {
      final t = await tester.runAsync(
        () => f.services.tasks.watch(companyId: 'co1', id: id).first,
      );
      expect(t!.isRunning, isFalse, reason: id);
    }
    expect(find.text('No timer running'), findsOneWidget);
    expect(find.text('Just stopped'), findsOneWidget);
    expect(
      find.text('Undo Stop brings a session back for 15 minutes'),
      findsOneWidget,
    );
    expect(find.text('Undo Stop'), findsNWidgets(2));
    await unmountPanel(tester, f);
  });

  testWidgets('nothing running: opened from the Tasks button, a booking due '
      'now leads Start a timer', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    // The booking's day is its start's, whatever the clock: a live block
    // counts as a booking only with the due date on its start day.
    final start = now.subtract(const Duration(minutes: 20));
    final today = start;
    await tester.runAsync(() async {
      await seedTask(
        f,
        id: 'd1',
        name: 'Client call',
        start: start,
        stop: start.add(const Duration(hours: 1)),
        dueDate:
            '${today.year.toString().padLeft(4, '0')}-'
            '${today.month.toString().padLeft(2, '0')}-'
            '${today.day.toString().padLeft(2, '0')}',
      );
      await seedRecent(f);
    });
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    // The bar's Due now.
    expect(find.text('Due now'), findsOneWidget);

    await tester.tap(find.byTooltip('Timers'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('No timer running'), findsOneWidget);
    expect(find.text('Start a timer'), findsOneWidget);
    expect(find.text('Client call'), findsWidgets);
    expect(find.text('Due now'), findsNWidgets(2));
    expect(find.text('Logo variations'), findsOneWidget);
    await unmountPanel(tester, f);
  });

  testWidgets('Still on it?: the question, Stop now and Keep going, which '
      'moves it on', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await f.services.timerStillOnItAfter.set('2');
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(hours: 6)),
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await settle(tester);
    // The bar asks too.
    expect(find.text('Still on it?'), findsOneWidget);

    await open(tester);
    expect(find.textContaining('Still on it? · Since'), findsOneWidget);
    expect(find.text('Stop now'), findsOneWidget);
    expect(find.text('Keep going'), findsOneWidget);
    expect(find.text('Stopped earlier? Pick the time'), findsOneWidget);

    await tester.tap(find.text('Keep going'));
    await settle(tester);
    expect(f.services.timerKeepGoing.value, isNotEmpty);
    expect(find.text('Keep going'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets('find or make: typing lists your matching tasks, then New task '
      '"…", which starts a new one', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() => seedRecent(f));
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    await tester.enterText(find.byType(TextField), 'Logo');
    await settle(tester);
    expect(find.text('Your tasks'), findsOneWidget);
    expect(find.bySemanticsLabel('Start Logo variations'), findsOneWidget);
    expect(find.text('Monthly report'), findsNothing);
    expect(find.text('New task “Logo”'), findsOneWidget);

    await tester.tap(find.text('New task “Logo”'));
    await settle(tester);
    final made = await tester.runAsync(
      () => f.services.tasks.watchRunningList(companyId: 'co1', limit: 5).first,
    );
    expect(made!.single.description, 'Logo');
    await unmountPanel(tester, f);
  });

  testWidgets('New task tapped twice while it is being made makes one task', (
    tester,
  ) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() => seedRecent(f));
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    await tester.enterText(find.byType(TextField), 'Logo');
    await settle(tester);
    await tester.tap(find.text('New task “Logo”'));
    await tester.tap(find.text('New task “Logo”'));
    await settle(tester);
    final made = await tester.runAsync(
      () => f.services.tasks.watchRunningList(companyId: 'co1', limit: 5).first,
    );
    expect(made!.length, 1);
    await unmountPanel(tester, f);
  });

  testWidgets("another company's timer stops in place, queued until that "
      'company is opened; its Undo Stop takes the stop back', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester, globex: true);
    await tester.runAsync(
      () => seedTask(
        f,
        id: 'g1',
        company: 'co2',
        name: 'Quarterly audit prep',
        start: ago(const Duration(minutes: 47)),
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    expect(find.text('In Globex Ltd'), findsOneWidget);
    expect(find.text('Quarterly audit prep'), findsWidgets);

    await tester.tap(find.bySemanticsLabel('Stop Quarterly audit prep'));
    await settle(tester);
    expect(find.text('Sends when you next open Globex Ltd'), findsOneWidget);
    final queued = parseQueuedStops(
      f.services.devicePrefs.read(DevicePrefKeys.timerQueuedStops) ?? '',
    );
    expect(queued.single.companyId, 'co2');
    // Not through the active company's outbox: the row still runs.
    final row = await tester.runAsync(
      () => f.services.tasks.watch(companyId: 'co2', id: 'g1').first,
    );
    expect(row!.isRunning, isTrue);

    await tester.tap(find.text('Undo Stop').first);
    await settle(tester);
    expect(f.services.timerQueuedStops.value, '[]');
    expect(find.text('Sends when you next open Globex Ltd'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets('a stop sent through a company no longer open offers no Undo '
      'Stop, which could only fail', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester, globex: true);
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 30)),
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Stop Website redesign'));
    await settle(tester);
    expect(find.text('Undo Stop'), findsOneWidget);

    await tester.runAsync(() => f.services.auth.switchCompany('co2'));
    await settle(tester);
    expect(find.text('Website redesign'), findsWidgets);
    expect(find.text('Undo Stop'), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets("only your own timers: a teammate's is left out, one started on "
      'this device is shown', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final theirs = ago(const Duration(minutes: 10));
    final startedHere = ago(const Duration(minutes: 5));
    await tester.runAsync(() async {
      await seedTask(
        f,
        id: 'x1',
        name: "Ann's design review",
        start: theirs,
        assigned: 'ann',
      );
      await seedTask(
        f,
        id: 'x2',
        name: "Ann's site visit",
        start: startedHere,
        assigned: 'ann',
      );
      await f.services.timerStartedHere.set(
        recordTimerStart('', timerStartKey('co1', 'x2', startedHere)),
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    expect(find.text("Ann's design review"), findsNothing);
    expect(find.text("Ann's site visit"), findsWidgets);
    await unmountPanel(tester, f);
  });

  // The computer asks "You were away" about these alone (docs/idle-detection.md).
  testWidgets('each timer says whether it was started here, one made with its '
      'task too once that has synced', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    final phone = ago(const Duration(minutes: 30));
    final here = ago(const Duration(minutes: 20));
    final made = ago(const Duration(minutes: 10));
    await tester.runAsync(() async {
      await seedTask(f, id: 'p1', name: 'On the phone', start: phone);
      await seedTask(f, id: 'h1', name: 'On this computer', start: here);
      await seedTask(f, id: 'm1', name: 'Made here', start: made);
      await f.db.idRemapDao.remember(
        entityType: 'task',
        tempId: 'tmp_m1',
        realId: 'm1',
        now: 0,
      );
      var starts = recordTimerStart('', timerStartKey('co1', 'h1', here));
      starts = recordTimerStart(starts, timerStartKey('co1', 'tmp_m1', made));
      // An earlier session of the phone's task, started here.
      starts = recordTimerStart(
        starts,
        timerStartKey('co1', 'p1', ago(const Duration(hours: 3))),
      );
      await f.services.timerStartedHere.set(starts);
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    expect(
      {for (final t in f.services.timerPanel.running) t.taskId: t.startedHere},
      {'p1': false, 'h1': true, 'm1': true},
    );
    await unmountPanel(tester, f);
  });

  testWidgets("the header's menu sits at its end, with Today beside it", (
    tester,
  ) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 83)),
      ),
    );
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    final titleRow = tester.getCenter(find.text('Timers')).dy;
    final menus = find.byIcon(Icons.more_vert);
    final menu = [
      for (var i = 0; i < menus.evaluate().length; i++)
        tester.getRect(menus.at(i)),
    ].firstWhere((r) => (r.center.dy - titleRow).abs() < 12);
    // The header's end padding is 8, and the icon is centred in its button.
    expect(menu.center.dx, greaterThan(390 - 8 - 25));
    final today = tester.getRect(find.text('Today').first);
    final texts = find.byType(Text);
    final total =
        [
          for (var i = 0; i < texts.evaluate().length; i++)
            tester.getRect(texts.at(i)),
        ].singleWhere(
          (r) => r.left >= today.right && (r.center.dy - titleRow).abs() < 12,
        );
    // Nothing between the total and the menu but the button's own inset.
    expect(menu.left - total.right, inInclusiveRange(0, 20));
    await unmountPanel(tester, f);
  });

  testWidgets('large text: the card stacks and Stop spans it, with nothing '
      'overflowing', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 83)),
        estimate: 3 * 3600,
      ),
    );
    await tester.pumpWidget(panelHost(f.services, textScale: 2));
    await open(tester);
    expect(tester.takeException(), isNull);
    final stop = tester.getSize(find.bySemanticsLabel('Stop Website redesign'));
    expect(stop.width, greaterThan(250));
    expect(stop.height, greaterThanOrEqualTo(48));
    await unmountPanel(tester, f);
  });

  testWidgets('right to left: Stop sits at the start of the clock row, the '
      'clock at the end', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(
      () => seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(minutes: 83)),
      ),
    );
    await tester.pumpWidget(
      panelHost(f.services, direction: TextDirection.rtl),
    );
    await open(tester);
    expect(tester.takeException(), isNull);
    final stop = tester.getCenter(
      find.bySemanticsLabel('Stop Website redesign'),
    );
    final clock = tester.getCenter(find.textContaining('1:23:').last);
    expect(stop.dx, lessThan(clock.dx));
    await unmountPanel(tester, f);
  });

  testWidgets('a tablet opens it as a popover beside its anchor, and a tap '
      'outside closes it', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await panelFixture(tester);
    await tester.runAsync(() => seedRecent(f));
    await tester.pumpWidget(panelHost(f.services, dock: false));
    await settle(tester);
    await tester.tap(find.byTooltip('Timers'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 300));
    final panel = tester.getSize(find.byType(TimerPanelContent));
    expect(panel.width, 392);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tapAt(const Offset(40, 700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TimerPanelContent), findsNothing);
    await unmountPanel(tester, f);
  });

  testWidgets("a tablet's popover stays above the soft keyboard, so the "
      'field typed in is seen', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await panelFixture(tester);
    await tester.runAsync(() => seedRecent(f));
    await tester.pumpWidget(panelHost(f.services, dock: false));
    await settle(tester);
    await tester.tap(find.byTooltip('Timers'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 300));
    tester.view.viewInsets = const FakeViewPadding(bottom: 560);
    await tester.pump();
    final field = tester.getRect(
      find.descendant(
        of: find.byType(TimerPanelContent),
        matching: find.byType(TextField),
      ),
    );
    expect(field.bottom, lessThanOrEqualTo(800 - 560));
    tester.view.resetViewInsets();
    await unmountPanel(tester, f);
  });

  test('the + sheet has Start a timer, which is a task', () {
    const option = QuickCreateOption.startTimer();
    expect(option.labelKey, 'start_a_timer');
    expect(option.action, QuickCreateAction.startTimer);
  });
}
