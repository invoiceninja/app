// A hang here (a pill left mounted over a closed database) must not hold the
// shared machine for ten minutes per test.
@Timeout(Duration(seconds: 90))
library;

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/features/tasks/widgets/running_duration_label.dart';
import 'package:admin/ui/features/tasks/widgets/running_timer_pill.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

/// A beta tester's desktop editor had the floating timer over its side pane's
/// last field, and the only way to reach it was to stop the timer. The pill
/// now minimizes and moves to the content's other bottom corner, both kept as
/// device preferences (docs/tasks-views.md).
/// A real-time ceiling on each async step, so a hang fails fast and names
/// its step instead of holding the shared machine for ten minutes.
const _guard = Duration(seconds: 20);

void main() {
  final theme = ThemeData.light().copyWith(
    extensions: <ThemeExtension<dynamic>>[InTheme.light],
  );

  group('the corner it sits in', () {
    test('the start corner has no FAB to clear, whatever the width', () {
      expect(
        runningTimerPillBottom(paneWidth: 468, isPhone: true, atStart: true),
        16,
      );
      expect(
        runningTimerPillBottom(
          paneWidth: 1368,
          isPhone: false,
          screenAlwaysHasFab: true,
          atStart: true,
        ),
        16,
      );
    });

    test('but still clears a bar pinned to the bottom', () {
      expect(
        runningTimerPillBottom(
          paneWidth: 1368,
          isPhone: false,
          bottomBar: 60,
          atStart: true,
        ),
        76,
      );
    });
  });

  group('RunningTimerPill over the real task streams', () {
    // The fixture's session names no user, so no task is anyone's own: each
    // timer shows because it was started on this device.
    Future<void> upsertRunning(
      ShellFixture f,
      int i, {
      required bool newest,
    }) async {
      await f.services.timerStartedHere.set(
        recordTimerStart(
          f.services.timerStartedHere.value,
          timerStartKey(
            'co1',
            't$i',
            DateTime.fromMillisecondsSinceEpoch((1700000000 + i) * 1000),
          ),
        ),
      );
      await f.db.taskDao.upsert(
        TasksCompanion.insert(
          id: 't$i',
          companyId: 'co1',
          updatedAt: i,
          isRunning: const Value(true),
          payload: jsonEncode({
            'id': 't$i',
            'number': '004$i',
            'description': newest ? 'Kitchen refit' : 'Task $i',
            'time_log': jsonEncode([
              [1700000000 + i, 0, '', true],
            ]),
          }),
        ),
      );
    }

    // The timer panel's model reads several queries per change, each one
    // answered on a real-async turn and delivered on a pump.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(
            const Duration(milliseconds: 10),
          ).timeout(_guard),
        );
        await tester.pump();
      }
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }

    /// The shell's corner preference, when [pump] was asked to pass one.
    DevicePref<bool>? shellCorner;

    Future<ShellFixture> pump(
      WidgetTester tester, {
      int count = 1,
      bool sharedCorner = false,
      double maxWidth = double.infinity,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Acme')],
        closeStreamsSynchronously: true,
      ).timeout(_guard);
      addTearDown(f.dispose);
      // Registered after the fixture's, so it runs first: the pill's streams
      // and ticker go before the database does, even when a test fails.
      addTearDown(() => unmount(tester));
      // A pump first: the started-here write waits on a database turn the
      // fixture's own start left queued in the fake zone.
      await tester.pump();
      for (var i = 1; i <= count; i++) {
        await tester.runAsync(
          () => upsertRunning(f, i, newest: i == count).timeout(_guard),
        );
      }
      shellCorner = sharedCorner
          ? DevicePref<bool>(
              f.services.devicePrefs,
              DevicePrefKeys.timerPillAtStart,
              fallback: false,
            )
          : null;
      if (shellCorner case final corner?) addTearDown(corner.dispose);
      await tester.pumpWidget(
        Provider<Services>.value(
          value: f.services,
          child: MaterialApp(
            localizationsDelegates: kTestLocalizationsDelegates,
            theme: theme,
            home: Scaffold(
              body: Stack(
                children: [
                  PositionedDirectional(
                    end: 16,
                    bottom: 16,
                    // As the shell bounds it, to the pane less its margins.
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: RunningTimerPill(atStart: shellCorner),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      // Twice: the count stream is opened only once the running task has
      // answered.
      await settle(tester);
      await settle(tester);
      return f;
    }

    testWidgets('minimized: the duration and Stop stay, the name goes, and '
        'the choice is kept', (tester) async {
      final semantics = tester.ensureSemantics();
      final f = await pump(tester);
      expect(find.text('Kitchen refit'), findsOneWidget);

      await tester.tap(find.byTooltip('Minimize'));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsNothing);
      expect(find.byType(RunningDurationLabel), findsOneWidget);
      expect(find.byTooltip('Stop'), findsOneWidget);
      expect(
        f.services.devicePrefs.read(DevicePrefKeys.timerPillMinimized),
        true,
      );
      // A screen reader still hears which task the pill names.
      expect(find.bySemanticsLabel(RegExp('Kitchen refit')), findsWidgets);

      await tester.tap(find.byTooltip('Expand'));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsOneWidget);
      expect(
        f.services.devicePrefs.read(DevicePrefKeys.timerPillMinimized),
        false,
      );
      semantics.dispose();
    });

    testWidgets('in a narrow pane the name gives up its room: the grip, Stop '
        'and Minimize all stay', (tester) async {
      await pump(tester, maxWidth: 368);
      expect(tester.takeException(), isNull);
      final pill = tester.getRect(find.byType(RunningTimerPill));
      expect(pill.width, lessThanOrEqualTo(368));
      for (final tooltip in ['Stop', 'Minimize']) {
        final button = tester.getRect(find.byTooltip(tooltip));
        expect(button.left, greaterThanOrEqualTo(pill.left), reason: tooltip);
        expect(button.right, lessThanOrEqualTo(pill.right), reason: tooltip);
      }
    });

    testWidgets('several timers: the newest, the count and no Stop (Stop '
        'all is in the panel); minimized keeps the count', (tester) async {
      await pump(tester, count: 3);
      expect(find.text('Kitchen refit'), findsOneWidget);
      expect(find.text('3 timers'), findsOneWidget);
      expect(find.byTooltip('Stop'), findsNothing);
      expect(find.textContaining('Stop all'), findsNothing);
      await tester.tap(find.byTooltip('Minimize'));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsNothing);
      expect(find.text('3 timers'), findsOneWidget);
    });

    testWidgets('a tap on the grip sends it to the other corner and back', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final f = await pump(tester);
      final grip = find.bySemanticsLabel('Move to the other side');
      await tester.tap(grip);
      await settle(tester);
      expect(
        f.services.devicePrefs.read(DevicePrefKeys.timerPillAtStart),
        true,
      );
      await tester.tap(grip);
      await settle(tester);
      expect(
        f.services.devicePrefs.read(DevicePrefKeys.timerPillAtStart),
        false,
      );
      semantics.dispose();
    });

    testWidgets('a move reaches the preference the shell places the pill by, '
        'so it is redrawn at once — a store write notifies no other '
        'DevicePref', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, sharedCorner: true);
      expect(shellCorner!.value, isFalse);
      await tester.tap(find.bySemanticsLabel('Move to the other side'));
      await settle(tester);
      expect(shellCorner!.value, isTrue);
      semantics.dispose();
    });

    testWidgets('dragging the grip far enough toward the other corner moves '
        'it on release; a nudge does not', (tester) async {
      final semantics = tester.ensureSemantics();
      final f = await pump(tester);
      final grip = find.bySemanticsLabel('Move to the other side');
      // From the end corner, left-to-right, the other corner is to the left.
      await tester.timedDrag(
        grip,
        const Offset(-20, 0),
        const Duration(milliseconds: 400),
      );
      await settle(tester);
      expect(
        f.services.devicePrefs.read(DevicePrefKeys.timerPillAtStart),
        isNull,
      );

      await tester.timedDrag(
        grip,
        const Offset(-200, 0),
        const Duration(milliseconds: 400),
      );
      await settle(tester);
      expect(
        f.services.devicePrefs.read(DevicePrefKeys.timerPillAtStart),
        true,
      );
      semantics.dispose();
    });
  });
}
