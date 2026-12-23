import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/tasks/widgets/running_duration_label.dart';
import 'package:admin/ui/features/tasks/widgets/running_timer_pill.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

/// The phone shell docks the running timer as a full-width bar UNDER the
/// content (`RunningTimerDock`). The floating pill it replaced sat 112 px up,
/// above every screen's FAB clearance, so it covered a field or a row on most
/// phone screens and no scrollable paid for it.
///
/// What makes the dock work with no per-screen code is all in
/// `RunningTimerDockLayout`, pumped here without `Services`: the bar owns the
/// bottom safe inset (the content sees none while it shows), it hides while
/// the keyboard is up, it lifts toasts above itself, and the content never
/// remounts as a timer starts or stops.

const _window = Size(390, 844);
const _inset = 34.0;

final _theme = ThemeData.light().copyWith(
  extensions: <ThemeExtension<dynamic>>[InTheme.light],
);

RunningTimerDockSurface _running({
  VoidCallback? onOpen,
  VoidCallback? onStop,
  int count = 1,
}) => RunningTimerDockSurface.running(
  label: 'Kitchen refit',
  start: DateTime.now().subtract(const Duration(minutes: 30)),
  runningCount: count,
  onOpen: onOpen ?? () {},
  // With several the bar has no Stop: it would have to say which.
  onStop: count > 1 ? null : (onStop ?? () {}),
);

/// Records the MediaQuery the content is handed, and keeps a counter so a
/// remount (which would reset it) is visible.
class _Probe extends StatefulWidget {
  const _Probe();

  static MediaQueryData? seen;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int taps = 0;

  @override
  Widget build(BuildContext context) {
    _Probe.seen = MediaQuery.of(context);
    return Scaffold(
      body: GestureDetector(
        onTap: () => setState(() => taps++),
        child: Center(child: Text('taps $taps')),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {},
        child: const Icon(Icons.add),
      ),
    );
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required RunningTimerDockSurface? surface,
  double keyboard = 0,
  ToastController? toasts,
}) async {
  tester.view.physicalSize = _window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme,
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            // Flutter's own derivation: `padding` is the safe inset less
            // whatever the keyboard already covers.
            viewPadding: const EdgeInsets.only(bottom: _inset),
            padding: EdgeInsets.only(bottom: keyboard > 0 ? 0 : _inset),
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: RunningTimerDockLayout(
            surface: surface,
            toasts: toasts,
            child: const _Probe(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('no timer: the content keeps the whole window and the inset', (
    tester,
  ) async {
    await _pump(tester, surface: null);
    expect(tester.getSize(find.byType(_Probe)).height, _window.height);
    expect(_Probe.seen!.padding.bottom, _inset);
    expect(find.text('Kitchen refit'), findsNothing);
  });

  testWidgets('docked: the bar sits under the content and owns the inset', (
    tester,
  ) async {
    await _pump(tester, surface: _running());
    final bar = tester.getRect(
      find.byWidgetPredicate(
        (w) => w is Material && w.color == InTheme.light.inverseSurface,
      ),
    );
    // 56 px of bar (a grabber over a 48 px row) plus the safe inset it
    // paints beneath itself, flush with the bottom of the window.
    expect(bar.height, kRunningTimerDockHeight + _inset);
    expect(bar.bottom, _window.height);
    // The content ends where the bar begins, and is told there is no inset
    // left to pay — so no SafeArea, list or FAB above pays it twice.
    final content = tester.getRect(find.byType(_Probe));
    expect(content.bottom, bar.top);
    expect(_Probe.seen!.padding.bottom, 0);
    expect(_Probe.seen!.viewPadding.bottom, 0);
  });

  testWidgets('a FAB on the screen above sits clear of the bar', (
    tester,
  ) async {
    await _pump(tester, surface: _running());
    final fab = tester.getRect(find.byType(FloatingActionButton));
    final content = tester.getRect(find.byType(_Probe));
    // Material's own 16 px margin above the content's bottom edge, with no
    // inset added (the bar paid it).
    expect(fab.bottom, content.bottom - kFloatingActionButtonMargin);
  });

  testWidgets('the keyboard hides the bar and hands the content back', (
    tester,
  ) async {
    await _pump(tester, surface: _running(), keyboard: 300);
    expect(find.text('Kitchen refit'), findsNothing);
    expect(tester.getSize(find.byType(_Probe)).height, _window.height);
    // Nothing removed: the screen's Scaffold resizes for the keyboard itself.
    expect(_Probe.seen!.viewPadding.bottom, _inset);
    expect(_Probe.seen!.viewInsets.bottom, 300);
  });

  testWidgets('a timer starting or stopping never remounts the content', (
    tester,
  ) async {
    await _pump(tester, surface: null);
    await tester.tap(find.text('taps 0'));
    await tester.pump();
    expect(find.text('taps 1'), findsOneWidget);

    await _pump(tester, surface: _running());
    expect(find.text('taps 1'), findsOneWidget);

    await _pump(tester, surface: _running(), keyboard: 300);
    expect(find.text('taps 1'), findsOneWidget);

    await _pump(tester, surface: null);
    expect(find.text('taps 1'), findsOneWidget);
  });

  testWidgets('a bottom toast is lifted above the bar, not the inset twice', (
    tester,
  ) async {
    final toasts = ToastController();
    addTearDown(toasts.dispose);
    await _pump(tester, surface: _running(), toasts: toasts);
    await tester.pump();
    // The toast host adds the safe inset on its own, so the bar reports only
    // its row.
    expect(toasts.bottomInset.value, kRunningTimerDockHeight);

    await _pump(tester, surface: null, toasts: toasts);
    await tester.pump();
    expect(toasts.bottomInset.value, 0);
  });

  testWidgets('stop is a full touch target; the body opens the panel', (
    tester,
  ) async {
    var opened = 0;
    var stopped = 0;
    await _pump(
      tester,
      surface: _running(onOpen: () => opened++, onStop: () => stopped++),
    );
    final stop = find.byTooltip('Stop');
    expect(tester.getSize(stop), Size.square(InSizes.touchTarget));
    await tester.tap(stop);
    await tester.tap(find.text('Kitchen refit'));
    expect(stopped, 1);
    expect(opened, 1);
  });

  testWidgets('several timers: the count, no Stop, and the tap opens the '
      'panel (Stop all lives there)', (tester) async {
    var opened = 0;
    await _pump(tester, surface: _running(count: 3, onOpen: () => opened++));
    expect(find.text('3 timers'), findsOneWidget);
    expect(find.byTooltip('Stop'), findsNothing);
    expect(find.textContaining('Stop all'), findsNothing);
    await tester.tap(find.text('3 timers'));
    expect(opened, 1);
  });

  testWidgets('a flick up opens the panel, as a tap does', (tester) async {
    var opened = 0;
    await _pump(tester, surface: _running(onOpen: () => opened++));
    await tester.fling(find.text('Kitchen refit'), const Offset(0, -80), 1000);
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, 1);
  });

  testWidgets('Still on it?: the question and the clock in amber', (
    tester,
  ) async {
    await _pump(
      tester,
      surface: RunningTimerDockSurface.running(
        label: 'Kitchen refit',
        start: DateTime.now().subtract(const Duration(hours: 7)),
        stillOnIt: true,
        onOpen: () {},
        onStop: () {},
      ),
    );
    const t = InTheme.light;
    expect(
      tester.widget<Text>(find.text('Still on it?')).style?.color,
      t.warningOnInverse,
    );
    final clock = tester.widget<RunningDurationLabel>(
      find.byType(RunningDurationLabel),
    );
    expect(clock.style?.color, t.warningOnInverse);
    expect(find.byTooltip('Stop'), findsOneWidget);
  });

  testWidgets('stopped from the bar: Stopped, the session, and a 44 px Undo '
      'Stop', (tester) async {
    var undone = 0;
    await _pump(
      tester,
      surface: RunningTimerDockSurface.stopped(
        label: 'Kitchen refit',
        session: const Duration(hours: 1, minutes: 23, seconds: 45),
        onOpen: () {},
        onUndo: () => undone++,
      ),
    );
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.text('1:23:45'), findsOneWidget);
    final undo = find.bySemanticsLabel('Undo stop of Kitchen refit');
    expect(tester.getSize(undo).height, greaterThanOrEqualTo(44));
    await tester.tap(find.text('Undo Stop'));
    expect(undone, 1);
  });

  testWidgets('a booked block that is due now offers Start', (tester) async {
    var started = 0;
    await _pump(
      tester,
      surface: RunningTimerDockSurface.dueNow(
        label: 'Boiler service',
        onOpen: () {},
        onStart: () => started++,
      ),
    );
    expect(find.text('Boiler service'), findsOneWidget);
    expect(find.byTooltip('Stop'), findsNothing);
    await tester.tap(find.byTooltip('Start'));
    expect(started, 1);
  });

  testWidgets('the bar is inverted: ink fill, light text, a mono duration', (
    tester,
  ) async {
    await _pump(tester, surface: _running());
    const t = InTheme.light;
    expect(
      find.byWidgetPredicate(
        (w) => w is Material && w.color == t.inverseSurface,
      ),
      findsOneWidget,
    );
    // The name in the light ink, bold; the client after it, muted.
    final label = tester.widget<RichText>(
      find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == 'Kitchen refit',
      ),
    );
    TextStyle? nameStyle;
    label.text.visitChildren((span) {
      if (span is TextSpan && span.text == 'Kitchen refit') {
        nameStyle = span.style;
      }
      return true;
    });
    expect(nameStyle?.color, t.onInverse);
    // The clock and its dot are the fixed brand blue, never the accent.
    final duration = tester.widget<RunningDurationLabel>(
      find.byType(RunningDurationLabel),
    );
    expect(duration.style?.fontFamily, kMonoFontFamily);
    expect(duration.style?.color, t.runningOnInverse);
    expect(duration.dotColor, t.runningOnInverse);
    expect(t.runningOnInverse, const Color(0xFF7AB4E8));
    expect(InTheme.dark.runningOnInverse, const Color(0xFF2F7DC3));
    // Stop: a tonal square on the fill.
    expect(
      find.descendant(
        of: find.byTooltip('Stop'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              (w.decoration as BoxDecoration?)?.color == t.onInverseTonal,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('due now keeps its warning cue on the inverted bar', (
    tester,
  ) async {
    await _pump(
      tester,
      surface: RunningTimerDockSurface.dueNow(
        label: 'Boiler service',
        onOpen: () {},
        onStart: () {},
      ),
    );
    const t = InTheme.light;
    // A booked block is not a running timer: no ticking duration, and the
    // label and the Start button take the caution colour, not the light ink.
    expect(find.byType(RunningDurationLabel), findsNothing);
    final due = tester.widget<Text>(find.text('Due now'));
    expect(due.style?.color, t.warningOnInverse);
    final start = tester.widget<Icon>(
      find.descendant(of: find.byTooltip('Start'), matching: find.byType(Icon)),
    );
    expect(start.color, t.warningOnInverse);
  });

  testWidgets('no edit permission: no Stop, the bar still opens the task', (
    tester,
  ) async {
    await _pump(
      tester,
      surface: RunningTimerDockSurface.running(
        label: 'Teammate task',
        start: DateTime.now(),
        onOpen: () {},
      ),
    );
    expect(find.text('Teammate task'), findsOneWidget);
    expect(find.byTooltip('Stop'), findsNothing);
  });

  group('the last button sits at the end of the bar', () {
    // The bar's own end padding; the start is 16.
    const endMargin = 6.0;
    const long = 'Kitchen refit and the second floor bathroom for the client';

    for (final asking in const [false, true]) {
      testWidgets('Stop${asking ? ', Still on it? showing' : ''}, and the name '
          'has all the room before it', (tester) async {
        await _pump(
          tester,
          surface: RunningTimerDockSurface.running(
            label: long,
            detail: 'Acme Corporation',
            start: DateTime.now().subtract(const Duration(minutes: 30)),
            stillOnIt: asking,
            onOpen: () {},
            onStop: () {},
          ),
        );
        final stop = tester.getRect(find.byTooltip('Stop'));
        expect(stop.right, _window.width - endMargin);
        final name = tester.getRect(find.textContaining(long));
        expect(name.right, moreOrLessEquals(stop.left, epsilon: 0.5));
      });
    }

    testWidgets('Undo Stop', (tester) async {
      await _pump(
        tester,
        surface: RunningTimerDockSurface.stopped(
          label: 'Kitchen refit',
          session: const Duration(minutes: 3),
          onOpen: () {},
          onUndo: () {},
        ),
      );
      expect(
        tester.getRect(find.widgetWithText(TextButton, 'Undo Stop')).right,
        _window.width - endMargin,
      );
    });
  });

  group('a tight phone bar at 2x text', () {
    // Real metrics, not the test font (a square per glyph): the overflow is a
    // question of how wide the mono duration and "Stop all (N)" really are.
    setUpAll(() async {
      for (final font in const [
        (kSansFontFamily, 'assets/fonts/InterTight.ttf'),
        (kMonoFontFamily, 'assets/fonts/JetBrainsMono.ttf'),
      ]) {
        await (FontLoader(font.$1)..addFont(
              Future.value(File(font.$2).readAsBytesSync().buffer.asByteData()),
            ))
            .load();
      }
    });

    Future<void> pumpTight(
      WidgetTester tester, {
      required double width,
      required Duration elapsed,
      int count = 1,
      VoidCallback? onStop,
    }) async {
      final size = Size(width, 700);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: RunningTimerDockLayout(
                surface: RunningTimerDockSurface.running(
                  label: 'Kitchen refit',
                  detail: 'Acme Corporation',
                  start: DateTime.now().subtract(elapsed),
                  runningCount: count,
                  onOpen: () {},
                  onStop: count > 1 ? null : (onStop ?? () {}),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    for (final width in const [320.0, 360.0]) {
      for (final elapsed in const [Duration(hours: 30), Duration(hours: 2)]) {
        testWidgets('${width.toInt()} px, a ${elapsed.inHours} h timer: '
            'Stop stays on screen and tappable', (tester) async {
          var stopped = 0;
          await pumpTight(
            tester,
            width: width,
            elapsed: elapsed,
            onStop: () => stopped++,
          );
          expect(tester.takeException(), isNull);
          final stop = tester.getRect(find.byTooltip('Stop'));
          expect(stop.left, greaterThanOrEqualTo(0));
          expect(stop.right, lessThanOrEqualTo(width));
          await tester.tap(find.byTooltip('Stop'));
          expect(stopped, 1);
        });

        testWidgets('${width.toInt()} px, a ${elapsed.inHours} h timer of '
            'three: the count stays on screen', (tester) async {
          await pumpTight(tester, width: width, elapsed: elapsed, count: 3);
          expect(tester.takeException(), isNull);
          final count = tester.getRect(find.text('3 timers'));
          expect(count.left, greaterThanOrEqualTo(0));
          expect(count.right, lessThanOrEqualTo(width));
        });
      }
    }
  });

  group('RunningTimerDock over the real task streams', () {
    // The fixture's session names no user, so no task is anyone's own: the
    // timer shows because it was started on this device.
    Future<void> running(ShellFixture f, {required bool on}) async {
      await f.services.timerStartedHere.set(
        recordTimerStart(
          '',
          timerStartKey(
            'co1',
            't1',
            DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000),
          ),
        ),
      );
      await f.db.taskDao.upsert(
        TasksCompanion.insert(
          id: 't1',
          companyId: 'co1',
          updatedAt: on ? 1 : 2,
          isRunning: Value(on),
          payload: jsonEncode({
            'id': 't1',
            'number': '0042',
            'description': 'Kitchen refit',
            'time_log': jsonEncode([
              [1700000000, on ? 0 : 1700003600, '', true],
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
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    Widget host(Services services, {String? hiddenTaskId}) =>
        Provider<Services>.value(
          value: services,
          child: MaterialApp(
            localizationsDelegates: kTestLocalizationsDelegates,
            theme: _theme,
            home: RunningTimerDock(
              hiddenTaskId: hiddenTaskId,
              child: const _Probe(),
            ),
          ),
        );

    testWidgets('docks while a timer runs and undocks when it stops', (
      tester,
    ) async {
      tester.view.physicalSize = _window;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Acme')],
        closeStreamsSynchronously: true,
      );
      addTearDown(f.dispose);

      await tester.pumpWidget(host(f.services));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsNothing);
      expect(tester.getSize(find.byType(_Probe)).height, _window.height);

      await tester.runAsync(() => running(f, on: true));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsOneWidget);
      expect(
        tester.getSize(find.byType(_Probe)).height,
        _window.height - kRunningTimerDockHeight,
      );

      await tester.runAsync(() => running(f, on: false));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsNothing);
      expect(tester.getSize(find.byType(_Probe)).height, _window.height);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('leaves out the task whose edit screen is open', (
      tester,
    ) async {
      // invoiceninja/app#204: that form's Stop is a draft until Save, so the
      // bar went on ticking under a form that said the timer had stopped.
      tester.view.physicalSize = _window;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Acme')],
        closeStreamsSynchronously: true,
      );
      addTearDown(f.dispose);
      // A pump first: the preference write below waits on a database turn
      // the fixture's own start left queued in the fake zone.
      await tester.pump();
      await tester.runAsync(() => running(f, on: true));
      await tester.pumpWidget(host(f.services, hiddenTaskId: 't1'));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsNothing);
      expect(tester.getSize(find.byType(_Probe)).height, _window.height);

      // Leaving the edit screen brings it back, on the same mounted dock.
      await tester.pumpWidget(host(f.services));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsOneWidget);

      await tester.pumpWidget(host(f.services, hiddenTaskId: 't1'));
      await settle(tester);
      expect(find.text('Kitchen refit'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  });

  group('taskIdBeingEdited', () {
    test('reads the id off a task edit route', () {
      expect(
        taskIdBeingEdited(Uri.parse('/tasks/Wpmbk5ezJn/edit')),
        'Wpmbk5ezJn',
      );
      expect(
        taskIdBeingEdited(Uri.parse('/tasks/Wpmbk5ezJn/edit?view=full')),
        'Wpmbk5ezJn',
      );
    });

    test('is null anywhere else', () {
      for (final path in [
        '/tasks',
        '/tasks/new',
        '/tasks/new/edit',
        '/tasks/Wpmbk5ezJn',
        '/clients/Wpmbk5ezJn/edit',
        '/tasks/Wpmbk5ezJn/edit/extra',
      ]) {
        expect(taskIdBeingEdited(Uri.parse(path)), isNull, reason: path);
      }
    });
  });
}
