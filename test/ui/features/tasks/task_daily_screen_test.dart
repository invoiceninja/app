// The Daily view's `+` was gated on `create_task`, but two more of its
// controls create tasks too: Log time (`TaskDailyActions.logTime` opens the
// quick-log dialog, which creates a task when no existing one is picked — in
// the header and on an empty day) and Duplicate yesterday
// (`duplicateYesterday` clones yesterday's tasks). A view-only user was handed
// both, and the server would refuse the save.
//
// Mounts the real screen against a real `Services` graph, like
// `entity_list_fab_clearance_test.dart` does for the list view; the empty day
// is the point, since it is where the third Log time lives.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/core/widgets/content_panel.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/features/tasks/views/task_calendar_screen.dart';
import 'package:admin/ui/features/tasks/views/task_daily_screen.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';

import '../shell/_shell_test_helpers.dart';

void main() {
  const admin = FakeCompany(id: 'co1', name: 'Acme');
  const viewOnly = FakeCompany(
    id: 'co1',
    name: 'Acme',
    isAdmin: false,
    isOwner: false,
    permissions: 'view_task',
  );

  Future<void> pumpDaily(
    WidgetTester tester, {
    required FakeCompany company,
    required Size window,
    String? layouts = 'daily:list',
    Widget screen = const TaskDailyScreen(),
  }) async {
    // `tester.view`, not `setSurfaceSize`: the latter leaves `MediaQuery` at
    // 800x600, and the header's wide / narrow branch is the thing measured.
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fixture = await buildFixture(companies: [company]);
    addTearDown(fixture.dispose);
    // The list unless a test asks otherwise: these pin the list's empty day.
    if (layouts != null) {
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        layouts,
      );
    }

    await tester.pumpWidget(wrapWithShell(fixture.services, screen));
    await _pumpFrames(tester);
  }

  testWidgets('unset, a wide Day view opens on the timeline and a narrow '
      'one on the list', (tester) async {
    await pumpDaily(
      tester,
      company: admin,
      window: const Size(1400, 900),
      layouts: null,
    );
    expect(find.byType(TimelineLane), findsOneWidget);
    expect(find.byType(EmptyState), findsNothing);
    await _disposeTree(tester);
    await pumpDaily(
      tester,
      company: admin,
      window: const Size(400, 800),
      layouts: null,
    );
    expect(find.byType(TimelineLane), findsNothing);
    expect(find.byType(EmptyState), findsOneWidget);
    await _disposeTree(tester);
  });

  Finder segment(String label) => find.descendant(
    of: find.byType(InSegmented<bool>),
    matching: find.text(label),
  );

  String? stored(WidgetTester tester) => tester
      .element(find.byType(TaskDailyScreen))
      .read<Services>()
      .devicePrefs
      .read(DevicePrefKeys.timeViewLayouts);

  testWidgets('List | Timeline changes the view at once, and is kept', (
    tester,
  ) async {
    await pumpDaily(tester, company: admin, window: const Size(1400, 900));
    expect(find.byType(TimelineLane), findsNothing);
    await tester.tap(segment('Timeline'));
    await _pumpFrames(tester);
    expect(find.byType(TimelineLane), findsOneWidget);
    expect(stored(tester), 'daily:timeline');
    await tester.tap(segment('List'));
    await _pumpFrames(tester);
    expect(find.byType(TimelineLane), findsNothing);
    expect(stored(tester), 'daily:list');
    await _disposeTree(tester);
  });

  testWidgets('on a phone its button does too', (tester) async {
    await pumpDaily(tester, company: admin, window: const Size(400, 800));
    await tester.tap(find.byTooltip('Timeline'));
    await _pumpFrames(tester);
    expect(find.byType(TimelineLane), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('the Calendar\'s Month | Week changes the view at once', (
    tester,
  ) async {
    await pumpDaily(
      tester,
      company: admin,
      window: const Size(1400, 900),
      layouts: 'calendar:month',
      screen: const TaskCalendarScreen(),
    );
    expect(find.byType(TimelineLane), findsNothing);
    await tester.tap(segment('Week'));
    await _pumpFrames(tester);
    expect(find.byType(TimelineLane), findsOneWidget);
    await tester.tap(segment('Month'));
    await _pumpFrames(tester);
    expect(find.byType(TimelineLane), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('a view_task-only user can\'t draw on the timeline', (
    tester,
  ) async {
    await pumpDaily(
      tester,
      company: viewOnly,
      window: const Size(1400, 900),
      layouts: 'daily:timeline',
    );
    final lane = tester.widget<TimelineLane>(find.byType(TimelineLane));
    expect(lane.onCreate, isNull);
    await _disposeTree(tester);
  });

  for (final (label, window) in const [
    ('narrow', Size(400, 800)),
    ('wide', Size(1400, 900)),
  ]) {
    group('on a $label Daily view (an empty today)', () {
      testWidgets('a view_task-only user gets no Log time and no Duplicate '
          'yesterday', (tester) async {
        await pumpDaily(tester, company: viewOnly, window: window);

        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.text('Log Time'), findsNothing);
        expect(find.byTooltip('Log Time'), findsNothing);
        expect(find.byTooltip('Duplicate Yesterday'), findsNothing);
        await _disposeTree(tester);
      });

      testWidgets('an empty day keeps its bare state, with no panel', (
        tester,
      ) async {
        // The rows sit in the white panel a standalone list draws them in;
        // an empty day is an `EmptyState` on the page, as an empty list is.
        await pumpDaily(tester, company: admin, window: window);
        expect(find.byType(EmptyState), findsOneWidget);
        expect(find.byType(ContentPanelCard), findsNothing);
        await _disposeTree(tester);
      });

      testWidgets('(control) an admin gets both', (tester) async {
        await pumpDaily(tester, company: admin, window: window);

        expect(find.byType(FloatingActionButton), findsOneWidget);
        expect(find.byTooltip('Duplicate Yesterday'), findsOneWidget);
        // The empty day's button, plus the header's: a labelled button when
        // wide, an icon-only one (named by its tooltip) when narrow.
        if (label == 'wide') {
          expect(find.text('Log Time'), findsNWidgets(2));
        } else {
          expect(find.text('Log Time'), findsOneWidget);
          expect(find.byTooltip('Log Time'), findsOneWidget);
        }
        await _disposeTree(tester);
      });
    });
  }
}

/// `pumpAndSettle` never returns here: the view model holds a live Drift
/// watch over the tasks table, so the tree is never "settled".
Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Tear the subtree down inside the test body so the Drift watches' close
/// timers fire before the binding's end-of-test `!timersPending` check.
Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
