import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/app/timesheets_backlog.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/logged_here.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/core/utils/text_input_focus.dart' show leaderModeArmed;
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_sheet.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/lane_drafts.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/lane_draft.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_discovery_card.dart'
    show DaySideColumn;
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_column.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/other_company_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

import '../../../../_localization_helper.dart';
import '_auto_timesheets_fixture.dart';

class _NoApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _day = Date(2027, 3, 16);
DateTime _at(int h, [int m = 0]) => DateTime(2027, 3, 16, h, m).toUtc();

ActivityRecord _rec(
  DateTime a,
  DateTime b,
  String title, {
  String app = 'Figma',
  List<ActivityGap> gaps = const [],
}) => ActivityRecord(
  appId: 'app.$app',
  appName: app,
  title: title,
  start: a,
  end: b,
  gaps: gaps,
);

/// The Drafts column over a real model and database.
class _Rig {
  _Rig._(this.fx, this.tasks, this.model);

  static Future<_Rig> open(
    WidgetTester tester, {
    TimesheetDestination? asked,
    double height = 1100,
    double width = 360,
    bool ownTasks = true,
    bool mayCreate = true,
    List<DraftsCompany> companies = const [],
  }) async {
    final fx = AutoTimesheetsFixture.create();
    final tasks = TaskRepository(db: fx.db, api: _NoApi());
    late final _Rig rig;
    final model = TimesheetDraftsModel(
      records: fx.db.activityRecordsDao,
      approvals: TimesheetApprovals(
        tasks: tasks,
        firstStatusId: (_) async => 's1',
      ),
      learning: fx.learning,
      setLearning: fx.learning.set,
      handled: fx.handled,
      setHandled: fx.handled.set,
      watchTasks: (companyId, _) => ownTasks
          ? tasks.watchAllActive(companyId: companyId)
          : Stream.value(const []),
      loadClients: (_) async => const [
        TimesheetClient(id: 'acme', name: 'Acme Corp'),
        TimesheetClient(id: 'initech', name: 'Initech'),
      ],
      loadProjects: (_) async => const [],
      refreshTasks: (_, _) async {
        if (rig.offline) throw StateError('offline');
      },
      resolveTaskId: tasks.resolveId,
      mayCreate: (_) => mayCreate,
      clientName: (_, id) async => id == 'old' ? 'Old Client' : '',
      others: OtherCompanyDrafts(
        companies: () => companies,
        records: fx.db.activityRecordsDao,
        learning: fx.learning,
        handled: fx.handled,
        tasksSince: (companyId, _) =>
            tasks.watchAllActive(companyId: companyId).first,
        loadClients: (id) async => [
          TimesheetClient(id: 'c-$id', name: 'Client of $id'),
        ],
        loadProjects: (_) async => const [],
      ),
      othersEvery: const Duration(hours: 1),
      recordEvery: Duration.zero,
      loadLoggedElsewhere: (_, _) async => rig.failing
          ? throw StateError('disk')
          : LoggedOnOthers(maybe: rig.maybe),
      now: () => _at(18),
    );
    rig = _Rig._(fx, tasks, model)..asked = asked;
    addTearDown(() async {
      model.dispose();
      rig.toasts.dispose();
      await fx.dispose();
    });
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return rig;
  }

  final AutoTimesheetsFixture fx;
  final TaskRepository tasks;
  final TimesheetDraftsModel model;
  final toasts = ToastController();
  TimesheetDestination? asked;
  final logs = <String?>[];
  final switched = <(String, String)>[];
  Completer<void>? switching;
  VoidCallback? whileAsked;
  bool failing = false;
  List<MaybeLogged> maybe = const [];
  bool offline = false;
  DateTime? splitAt;

  Future<void> pump(
    WidgetTester tester,
    List<ActivityRecord> records, {
    InTheme? theme,
    bool lane = false,
    bool sheet = false,
  }) async {
    await tester.runAsync(() async {
      await fx.db.activityRecordsDao.insertAll(records);
      model.show(companyId: 'co', day: _day);
    });
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: lane
            // A click there draws at once; on touch it waits for its handles.
            ? buildInTheme(
                theme ?? InTheme.light,
              ).copyWith(platform: TargetPlatform.macOS)
            : buildInTheme(theme ?? InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: Row(
              children: [
                if (lane) Expanded(child: _lane()),
                SizedBox(width: 360, child: sheet ? _bar() : _column()),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  final shown = <Date>[];

  /// Days before the one shown, in a time where it is about to go.
  late final backlog = TimesheetsBacklog(
    records: fx.db.activityRecordsDao,
    user: () => 'u1',
    recording: () => true,
    pausedUntil: fx.pausedUntil,
    setPausedUntil: fx.pausedUntil.set,
    retentionDays: () => 30,
    dealtWith: (_, {required fetch}) async => const [],
    session: fx.handled,
    changes: fx.handled,
    now: () => backlogNow,
  );
  DateTime backlogNow = _at(18);

  Widget _column({VoidCallback? onClose}) => DraftsColumn(
    model: model,
    onClose: onClose,
    dayLabel: (day) => day == _day ? 'Tuesday' : day.toIso(),
    backlog: backlog,
    onShowDay: shown.add,
    controls: fx.controls,
    toasts: toasts,
    askDestination: (_, row, {logs}) async {
      this.logs.add(logs);
      whileAsked?.call();
      return asked;
    },
    askSplit: (_, _) async => splitAt,
    onSwitchCompany: (id, name) async {
      switched.add((id, name));
      await switching?.future;
    },
  );

  /// What a narrow window has instead, opening the same column.
  Widget _bar() => Builder(
    builder: (context) => DraftsBar(
      model: model,
      onOpen: () => openSheet(context),
      recorder: fx.recorder,
      backlog: backlog,
      dayLabel: (day) => day.toIso(),
    ),
  );

  void openSheet(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push(
        draftsSheetRoute(
          context,
          (context) => _column(onClose: () => Navigator.of(context).pop()),
        ),
      );

  /// Whether the pane is too narrow for the column.
  bool narrow = false;

  /// The Day view's timeline, as the screen feeds it.
  Widget _lane() => ListenableBuilder(
    listenable: model,
    builder: (context, _) => TimelineLane(
      days: const [_day],
      // A client's name is read through the app's services.
      tasks: [for (final t in logged) t.copyWith(clientId: '')],
      canEdit: (_) => true,
      onCommit: (_, _, _) async {},
      onOpen: (_) => went++,
      drafts: laneDraftsOf(
        context,
        model,
        onOpened: narrow ? () => openSheet(context) : null,
      ),
      now: () => _at(18),
      onCreate: (_, start, end, _) async => drawn.add((start, end)),
    ),
  );

  List<Task> logged = const [];
  int went = 0;
  final drawn = <(int, int)>[];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<Task> task(
    WidgetTester tester,
    String name,
    String client, [
    List<TimeEntry> log = const [],
  ]) async => (await tester.runAsync(
    () => tasks.create(
      companyId: 'co',
      draft: emptyTask().copyWith(
        description: name,
        clientId: client,
        timeLog: log,
      ),
    ),
  ))!.entity;

  Future<List<Task>> all(WidgetTester tester) async => (await tester.runAsync(
    () => tasks.watchAllActive(companyId: 'co').first,
  ))!;
}

/// docs/automatic-timesheets.md § The Drafts column.
void main() {
  testWidgets('a day about to be deleted is named, with a way to it, and '
      'this one without', (tester) async {
    final rig = await _Rig.open(tester);
    final before = _day.addDays(-1);
    DateTime on(int h) => DateTime(before.year, before.month, before.day, h);
    await rig.pump(tester, [
      _rec(on(9).toUtc(), on(10).toUtc(), 'a'),
      _rec(_at(9), _at(10), 'b'),
    ]);
    Future<void> goTo(int days) async {
      final d = _day.addDays(days);
      rig.backlogNow = DateTime(d.year, d.month, d.day, 12);
      await tester.runAsync(rig.backlog.check);
      await tester.pump();
    }

    await goTo(1);
    expect(find.byKey(const Key('drafts_going')), findsNothing);
    await goTo(26);
    expect(
      find.text(
        'Not reviewed: ${before.toIso()}. Its record is deleted on '
        '${before.addDays(30).toIso()}.',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('drafts_going_review')));
    expect(rig.shown, [before]);
    await goTo(28);
    expect(
      find.text("This day's record is deleted on ${_day.addDays(30).toIso()}."),
      findsOneWidget,
    );
    expect(find.byKey(const Key('drafts_going_review')), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('paused for review it says what resumes it', (tester) async {
    final rig = await _Rig.open(tester);
    await tester.runAsync(() async {
      await rig.fx.controls.consentAndTurnOn();
      rig.fx.recorder.attach();
      await rig.fx.pausedUntil.set('review::2027-01-01');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await rig.pump(tester, [_rec(_at(9), _at(10), 'a')]);
    expect(find.text('Paused · Review to resume'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('drafts_pause')),
        matching: find.text('Review'),
      ),
      findsOneWidget,
    );
  });

  Finder key(String k) => find.byKey(Key(k));
  Finder key2(String k) => find.byKey(ValueKey(k));
  Finder text(String s) => find.textContaining(s, findRichText: true);

  /// 9 to 10 on Acme's task (sure), and an hour that matches nobody.
  Future<_Rig> twoKinds(
    WidgetTester tester, {
    TimesheetDestination? asked,
  }) async {
    final rig = await _Rig.open(tester, asked: asked);
    await rig.task(tester, 'Homepage redesign', 'acme', [
      TimeEntry(start: _at(6), stop: _at(7)),
    ]);
    await rig.pump(tester, [
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(11), _at(12), 'logo_v4.ai', app: 'Illustrator'),
    ]);
    return rig;
  }

  group('on the timeline', () {
    Finder onLane(String s) =>
        find.descendant(of: find.byType(TimelineLane), matching: text(s));
    Finder draft(int h, [int m = 0]) =>
        find.byKey(ValueKey('draft-${_at(h, m).millisecondsSinceEpoch}'));
    LaneDraft shown(WidgetTester tester, Finder f) =>
        tester.widget<LaneDraftView>(f).draft;

    /// 9 to 10 sure, 10:30 to 11 logged, 12 to 1 unassigned.
    Future<_Rig> day(WidgetTester tester, {double height = 1100}) async {
      final rig = await _Rig.open(tester, width: 1100, height: height);
      rig.logged = [
        await rig.task(tester, 'Homepage redesign', 'acme', [
          TimeEntry(start: _at(10, 30), stop: _at(11)),
        ]),
      ];
      await rig.pump(tester, [
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(12), _at(13), 'logo_v4.ai', app: 'Illustrator'),
      ], lane: true);
      return rig;
    }

    testWidgets('each draft is in its gap, named as it will be logged', (
      tester,
    ) async {
      await day(tester);
      expect(shown(tester, draft(9)).title, 'Homepage redesign');
      expect(shown(tester, draft(9)).detail, 'Acme Corp');
      expect(shown(tester, draft(9)).kind, LaneDraftKind.sure);
      expect(onLane('9:00 AM – 10:00 AM · 1h'), findsOneWidget);
      expect(shown(tester, draft(12)).title, 'Unassigned');
      expect(shown(tester, draft(12)).detail, 'logo_v4.ai · Illustrator');
      expect(onLane('DRAFT'), findsNothing);
      expect(
        tester.getRect(draft(9)).bottom,
        lessThan(tester.getRect(draft(12)).top),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('pointing at a row lights its draft, at Approve-all the sure '
        'ones', (tester) async {
      await day(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      List<bool> lit() => [
        for (final f in [draft(9), draft(12)]) shown(tester, f).isLit!(),
      ];
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('logo_v4.ai')));
      await tester.pump();
      await tester.pump();
      expect(lit(), [false, true]);
      expect(onLane('DRAFT'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(key('drafts_approve_all')));
      await tester.pump();
      await tester.pump();
      expect(lit(), [true, false]);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await tester.pump();
      expect(lit(), [false, false]);
    });

    testWidgets('a click opens it in the column, which takes the keys', (
      tester,
    ) async {
      final rig = await day(tester);
      await tester.tap(draft(9));
      await rig.settle(tester);
      expect(key('drafts_another'), findsOneWidget);
      expect(rig.model.opened, _at(9).millisecondsSinceEpoch);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.settle(tester);
      expect(rig.model.rows, hasLength(1));
      expect(rig.model.receipt, isNotNull);
      expect(rig.drawn, isEmpty);
    });

    testWidgets('only an open one has grips; an end goes by quarter hours, up '
        'to what is logged beside it', (tester) async {
      final rig = await day(tester);
      expect(find.byKey(const ValueKey('draft_grip_end')), findsNothing);
      rig.model.open(_at(9).millisecondsSinceEpoch);
      await tester.pump();
      Future<void> drag(String grip, double hours, {String? shows}) async {
        final g = await tester.startGesture(
          tester.getCenter(find.byKey(ValueKey(grip))),
          kind: PointerDeviceKind.mouse,
        );
        await g.moveBy(Offset(0, hours * 24));
        await g.moveBy(Offset(0, hours * 24));
        await tester.pump();
        if (shows != null) expect(onLane(shows), findsOneWidget);
        await g.up();
        await tester.pump();
      }

      (DateTime, DateTime) ends() => (
        rig.model.rows.first.spans.first.start,
        rig.model.rows.first.spans.last.end,
      );
      await drag('draft_grip_end', -0.27);
      expect(ends(), (_at(9), _at(9, 45)));
      await drag('draft_grip_end', 3, shows: '– 10:30 AM · 1h 30m');
      expect(ends(), (_at(9), _at(10, 30)));
      await drag('draft_grip_start', 4);
      expect(ends(), (_at(9, 55), _at(10, 30)), reason: 'some of it is left');
      await drag('draft_grip_start', -0.5);
      expect(ends(), (_at(9, 30), _at(10, 30)));
      await drag('draft_grip_end', -0.75);
      expect(ends(), (_at(9, 30), _at(9, 45)));
      // Nor past the other end.
      await drag('draft_grip_start', 1);
      expect(ends(), (_at(9, 40), _at(9, 45)));
      rig.model.resize(
        rig.model.rows.first,
        start: _at(9, 30),
        end: _at(10, 30),
      );
      await tester.pump();
      await drag('draft_grip_end', -1);
      expect(ends(), (_at(9, 30), _at(9, 35)));
      rig.model.resize(rig.model.rows.first, end: _at(10, 30));
      await tester.pump();
      expect(ends(), (_at(9, 30), _at(10, 30)));
      rig.model.open(null);
      await rig.settle(tester);
      await tester.tap(find.byTooltip('Approve · Homepage redesign'));
      await rig.settle(tester);
      expect(
        rig.model.receipt!.outcome.changes.single.entries.single,
        (TimeEntry(start: _at(9, 30), stop: _at(10, 30))),
      );
    });

    testWidgets('Shift and an arrow move the end of the open one, one short '
        'of nothing', (tester) async {
      final rig = await day(tester);
      await tester.tap(draft(9));
      await rig.settle(tester);
      Future<void> press(LogicalKeyboardKey k) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
        await tester.sendKeyEvent(k);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
        await tester.pump();
      }

      await press(LogicalKeyboardKey.arrowDown);
      expect(rig.model.rows.first.length.inMinutes, 75);
      for (var i = 0; i < 9; i++) {
        await press(LogicalKeyboardKey.arrowUp);
      }
      expect(rig.model.rows.first.length.inMinutes, 15);
    });

    testWidgets('a drag is dropped by Esc, and a pass meanwhile moves only the '
        'other end', (tester) async {
      final rig = await day(tester);
      await tester.tap(draft(12));
      await rig.settle(tester);
      Future<TestGesture> grab(double hours) async {
        final g = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('draft_grip_start'))),
          kind: PointerDeviceKind.mouse,
        );
        await g.moveBy(Offset(0, hours * 24));
        await g.moveBy(Offset(0, hours * 24));
        await tester.pump();
        return g;
      }

      final first = await grab(0.5);
      expect(onLane('12:30 PM – 1:00 PM · 30m'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(onLane('12:00 PM – 1:00 PM · 1h'), findsOneWidget);
      await first.up();
      await tester.pump();
      expect(rig.model.rows.last.length.inMinutes, 60);

      final second = await grab(0.5);
      await tester.runAsync(
        () => rig.fx.db.activityRecordsDao.insertAll([
          _rec(_at(13), _at(13, 20), 'logo_v4.ai', app: 'Illustrator'),
        ]),
      );
      await rig.settle(tester);
      await second.up();
      await tester.pump();
      final row = rig.model.rows.last;
      expect(row.spans.single, (start: _at(12, 30), end: _at(13, 20)));
      // The keys are the column's again.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await rig.settle(tester);
      expect(rig.model.rows.last.spans.single, (
        // What was cut off it is offered again.
        start: _at(12),
        end: _at(12, 30),
      ));
    });

    testWidgets('a drag that starts on a draft draws an entry, and one opened '
        'by a click stays under the pointer', (tester) async {
      final rig = await day(tester, height: 500);
      final lane = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(TimelineLane),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final g = await tester.startGesture(
        tester.getCenter(draft(12)),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(0, 24));
      await g.moveBy(const Offset(0, 48));
      await tester.pump();
      await g.up();
      await rig.settle(tester);
      expect(rig.drawn, hasLength(1));
      expect(rig.model.opened, isNull);

      lane.position.jumpTo(
        lane.position.pixels + tester.getRect(draft(9)).top + 30,
      );
      await tester.pump();
      final at = lane.position.pixels;
      final seen = tester.getRect(draft(9));
      await tester.tapAt(Offset(seen.center.dx, seen.bottom - 6));
      await rig.settle(tester);
      expect(rig.model.opened, isNotNull);
      expect(lane.position.pixels, at);
      // One opened in the column is brought into sight.
      rig.model
        ..open(null)
        ..open(_at(9).millisecondsSinceEpoch);
      await tester.pumpAndSettle();
      rig.model.open(_at(12).millisecondsSinceEpoch);
      await tester.pump();
      rig.model.open(_at(9).millisecondsSinceEpoch);
      await tester.pumpAndSettle();
      expect(lane.position.pixels, lessThan(at));
    });

    testWidgets('a draft that goes while its end is dragged gives the keys '
        'back', (tester) async {
      final rig = await day(tester);
      await tester.tap(draft(12));
      await rig.settle(tester);
      final before = FocusManager.instance.primaryFocus;
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('draft_grip_start'))),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(0, 12));
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNot(before));
      rig.model.open(null);
      await tester.pump();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, before);
      await g.up();
      await tester.pump();
      expect(rig.model.rows.last.length.inMinutes, 60);
    });

    testWidgets('one that is logged while its end is dragged hands the keys '
        'to another', (tester) async {
      final rig = await day(tester);
      await tester.tap(draft(12));
      await rig.settle(tester);
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('draft_grip_start'))),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(0, 12));
      await tester.pump();
      await rig.task(tester, 'Logo', 'acme', [
        TimeEntry(start: _at(12), stop: _at(13)),
      ]);
      await rig.settle(tester);
      expect(rig.model.rows, hasLength(1));
      await g.up();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await rig.settle(tester);
      expect(rig.model.rows, isEmpty);
    });

    testWidgets('and to the one beside it, not the first', (tester) async {
      final rig = await day(tester);
      await tester.runAsync(
        () => rig.fx.db.activityRecordsDao.insertAll([
          _rec(_at(14), _at(15), 'budget.xlsx', app: 'Excel'),
        ]),
      );
      await rig.settle(tester);
      expect(rig.model.rows, hasLength(3));
      await tester.tap(draft(12));
      await rig.settle(tester);
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('draft_grip_start'))),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(0, 12));
      await tester.pump();
      await rig.task(tester, 'Logo', 'acme', [
        TimeEntry(start: _at(12), stop: _at(13)),
      ]);
      await rig.settle(tester);
      expect(rig.model.rows, hasLength(2));
      await g.up();
      await tester.pump();
      InkWell row(int h) => tester.widget<InkWell>(
        key2('drafts_row_${_at(h).millisecondsSinceEpoch}'),
      );
      expect(row(14).focusNode!.hasPrimaryFocus, isTrue);
      rig.model.refocus(_at(16).millisecondsSinceEpoch);
      await tester.pump();
      await tester.pump();
      expect(row(14).focusNode!.hasPrimaryFocus, isTrue);
    });

    testWidgets('an entry logged inside a draft stays in reach while it is '
        'open', (tester) async {
      final rig = await day(tester);
      rig.model.assign(
        rig.model.rows.last,
        const NewTaskDestination(clientId: 'acme', name: 'Logo'),
      );
      rig.logged = [
        ...rig.logged,
        await rig.task(tester, 'Call', 'acme', [
          TimeEntry(start: _at(12, 20), stop: _at(12, 40)),
        ]),
      ];
      await rig.settle(tester);
      rig.model.open(_at(12).millisecondsSinceEpoch);
      await rig.settle(tester);
      expect(rig.model.rows.last.length.inMinutes, 40);
      await tester.tap(onLane('Call'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(rig.went, 1);
    });

    testWidgets('time away is drawn, and drawn over', (tester) async {
      final rig = await _Rig.open(tester, width: 1100);
      await rig.pump(tester, [
        ActivityRecord(
          appId: 'com.figma.Desktop',
          appName: 'Figma',
          title: 'logo_v4.ai',
          start: _at(9),
          end: _at(12),
          gaps: [
            ActivityGap(
              start: _at(10),
              end: _at(11),
              kind: ActivityGapKind.idle,
            ),
          ],
        ),
      ], lane: true);
      expect(onLane('Away'), findsOneWidget);
      await tester.tapAt(tester.getCenter(onLane('Away')));
      await rig.settle(tester);
      expect(rig.model.opened, isNull);
      expect(rig.drawn, hasLength(1));
    });

    testWidgets('a five-minute one is an outline without text', (tester) async {
      final rig = await _Rig.open(tester, width: 1100);
      await rig.pump(tester, [
        _rec(_at(9), _at(9, 5), 'logo_v4.ai'),
      ], lane: true);
      expect(onLane('Unassigned'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(draft(9));
      await rig.settle(tester);
      expect(key('drafts_another'), findsOneWidget);
    });
  });

  testWidgets('sure drafts sit under their client, the rest under '
      'Unassigned, and Approve-all counts only the sure', (tester) async {
    await twoKinds(tester);
    expect(find.text('ACME CORP'), findsOneWidget);
    expect(find.text('UNASSIGNED'), findsOneWidget);
    expect(find.text('Homepage redesign'), findsOneWidget);
    expect(find.text('logo_v4.ai'), findsOneWidget);
    expect(find.text('Approve 1 · 1h'), findsOneWidget);
    expect(tester.widget<Text>(key('drafts_total')).data, '2h');
  });

  testWidgets('Approve-all logs only the sure ones, leaves a receipt, and '
      'the toast undoes it', (tester) async {
    final rig = await twoKinds(tester);
    await tester.tap(key('drafts_approve_all'));
    await rig.settle(tester);
    expect((await rig.all(tester)).single.timeLog, hasLength(2));
    expect(find.text('logo_v4.ai'), findsOneWidget);
    expect(key('drafts_approve_all'), findsNothing);
    expect(key('drafts_receipt'), findsOneWidget);
    expect(tester.widget<Text>(key('drafts_total')).data, '1h left');

    final toast = rig.toasts.toasts.single;
    expect(toast.message, '1 entry added · 1h');
    expect(toast.action!.undo, isTrue);
    toast.action!.onPressed();
    await rig.settle(tester);
    expect((await rig.all(tester)).single.timeLog, hasLength(1));
    expect(key('drafts_receipt'), findsNothing);
    expect(find.text('Approve 1 · 1h'), findsOneWidget);
  });

  testWidgets('Not work takes a draft away and its toast brings it back', (
    tester,
  ) async {
    final rig = await twoKinds(tester);
    await tester.tap(find.text('Not work'));
    await rig.settle(tester);
    expect(find.text('logo_v4.ai'), findsNothing);
    expect((await rig.all(tester)).single.timeLog, hasLength(1));
    rig.toasts.toasts.single.action!.onPressed();
    await rig.settle(tester);
    expect(find.text('logo_v4.ai'), findsOneWidget);
  });

  testWidgets('Done with this day says it is reviewed and offers Undo in its '
      'place, the keys with it', (tester) async {
    final rig = await twoKinds(tester);
    Finder button(String label) => find.descendant(
      of: key('drafts_day_done'),
      matching: find.widgetWithText(TextButton, label),
    );
    // A double click does not press the Undo that takes its place.
    await tester.tap(button('Done with this day'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 5));
    }
    await tester.tap(button('Undo'));
    await rig.settle(tester);
    expect(find.text('Day reviewed'), findsOneWidget);
    expect(find.text('logo_v4.ai'), findsOneWidget);
    expect(button('Done with this day'), findsNothing);
    Focus.of(tester.element(find.text('Undo'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    expect(find.text('Day reviewed'), findsNothing);
    expect(
      Focus.of(tester.element(find.text('Done with this day'))).hasFocus,
      isTrue,
    );
  });

  group('in a narrow window', () {
    Future<_Rig> open(
      WidgetTester tester, {
      bool tap = true,
      bool lane = false,
      List<ActivityRecord> more = const [],
    }) async {
      final rig = await _Rig.open(tester, width: 800, height: 700);
      await rig.task(tester, 'Homepage redesign', 'acme');
      await rig.pump(
        tester,
        [
          _rec(_at(9), _at(10), 'Homepage redesign v3'),
          _rec(_at(11), _at(12), 'logo_v4.ai'),
          ...more,
        ],
        sheet: true,
        lane: lane,
      );
      if (tap) {
        await tester.tap(key('drafts_bar'));
        await tester.pumpAndSettle();
        await rig.settle(tester);
      }
      return rig;
    }

    testWidgets('a line says what waits and opens the same list, the keys '
        'on its first draft', (tester) async {
      final rig = await open(tester, tap: false);
      expect(find.byType(DraftsColumn), findsNothing);
      expect(
        find.descendant(of: key('drafts_bar'), matching: text('2 · 2h')),
        findsOneWidget,
      );
      await tester.tap(key('drafts_bar'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(DraftsColumn)).width, 720);
      expect(find.text('Drafts · Tuesday'), findsOneWidget);
      await rig.settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.settle(tester);
      expect(rig.model.opened, rig.model.rows.first.key);
      await tester.tap(key('drafts_approve_all'));
      await rig.settle(tester);
      expect((await rig.all(tester)).single.timeLog, hasLength(1));
      expect(find.byType(DraftsColumn), findsOneWidget);
    });

    testWidgets('Esc closes an open draft, then the sheet; so does its '
        'button', (tester) async {
      final rig = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await rig.settle(tester);
      expect(rig.model.opened, isNull);
      expect(find.byType(DraftsColumn), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(DraftsColumn), findsNothing);
      await tester.tap(key('drafts_bar'));
      await tester.pumpAndSettle();
      await tester.tap(key('drafts_close'));
      await tester.pumpAndSettle();
      expect(find.byType(DraftsColumn), findsNothing);
    });

    testWidgets('a double click on the timeline opens it and does nothing to '
        'what comes under the pointer', (tester) async {
      final rig = await _Rig.open(tester, width: 800, height: 700);
      rig.narrow = true;
      await rig.task(tester, 'Homepage redesign', 'acme');
      await rig.pump(
        tester,
        [_rec(_at(9), _at(10), 'Homepage redesign v3')],
        lane: true,
        sheet: true,
      );
      await tester.tap(
        find.byKey(ValueKey('draft-${_at(9).millisecondsSinceEpoch}')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(key('drafts_approve_all'), warnIfMissed: true);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      expect(rig.model.rows, hasLength(1));
      expect(await rig.all(tester), hasLength(1));
      await rig.settle(tester);
      await tester.tap(key('drafts_approve_all'));
      await rig.settle(tester);
      expect(rig.model.rows, isEmpty);

      // ⌘Z takes it back, as the toast says, though no row has the focus.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await rig.settle(tester);
      expect(rig.model.rows, hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.settle(tester);
      expect(rig.model.opened, isNotNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a narrow lane draws its drafts at large text, open or not', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = await _Rig.open(tester, width: 620, height: 700);
      rig.narrow = true;
      await rig.task(tester, 'Homepage redesign', 'acme');
      await rig.pump(
        tester,
        [_rec(_at(9), _at(10), 'Homepage redesign v3')],
        lane: true,
        sheet: true,
      );
      expect(find.byType(LaneDraftView), findsOneWidget);
      expect(tester.takeException(), isNull);
      rig.model.open(rig.model.rows.single.key);
      await rig.settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Tab stays in it', (tester) async {
      // Its entries can have the focus too.
      await open(tester, lane: true);
      for (var i = 0; i < 30; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final at = primaryFocus!.context!;
        expect(
          at.findAncestorWidgetOfExactType<DraftsColumn>(),
          isNotNull,
          reason: 'after $i',
        );
      }
    });

    testWidgets('one opened on the timeline has the keys there', (
      tester,
    ) async {
      final rig = await open(
        tester,
        tap: false,
        more: [_rec(_at(14), _at(15), 'poster.ai')],
      );
      final last = rig.model.rows.last.key;
      rig.model.open(last, reveal: true);
      await tester.tap(key('drafts_bar'));
      await tester.pumpAndSettle();
      expect(rig.model.opened, last);
      // Enter approves the open one; it has no place, so nothing happens. The
      // arrow goes up from it.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.settle(tester);
      expect(rig.model.opened, rig.model.rows[1].key);
    });
  });

  testWidgets('Assign logs nothing until Approve, and a cancel changes '
      'nothing', (tester) async {
    final rig = await twoKinds(tester);
    await tester.tap(find.text('Assign…'));
    await rig.settle(tester);
    expect(find.text('UNASSIGNED'), findsOneWidget);

    rig.asked = const NewTaskDestination(clientId: 'initech', name: 'Logo');
    await tester.tap(find.text('Assign…'));
    await rig.settle(tester);
    expect(find.text('UNASSIGNED'), findsNothing);
    expect(find.text('INITECH'), findsOneWidget);
    expect(text('→ new task'), findsOneWidget);
    expect(find.text('Approve 2 · 2h'), findsOneWidget);
    expect(await rig.all(tester), hasLength(1));

    await tester.tap(key('drafts_approve_all'));
    await rig.settle(tester);
    final made = (await rig.all(
      tester,
    )).singleWhere((t) => t.description.contains('Logo'));
    expect(made.clientId, 'initech');
    expect(made.timeLog.single.start, _at(11));
  });

  testWidgets('a draft matching two clients waits under Check, and a tap '
      'picks one', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Kickoff call', 'acme');
    await rig.task(tester, 'Kickoff call', 'initech');
    await rig.pump(tester, [_rec(_at(9), _at(10), 'Kickoff call')]);
    expect(find.text('CHECK'), findsOneWidget);
    expect(key('drafts_approve_all'), findsNothing);
    await tester.tap(find.text('Initech'));
    await rig.settle(tester);
    expect(find.text('CHECK'), findsNothing);
    expect(find.text('INITECH'), findsOneWidget);
    expect(find.text('Approve 1 · 1h'), findsOneWidget);
  });

  testWidgets('a place picked by key on a draft being dealt with does '
      'nothing', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Kickoff call', 'acme');
    await rig.task(tester, 'Kickoff call', 'initech');
    await rig.pump(tester, [
      _rec(_at(9), _at(10), 'Kickoff call'),
      _rec(_at(11), _at(12), 'logo.ai'),
    ]);
    final row = rig.model.rows.first;
    final node =
        tester.widget<InkWell>(key2('drafts_row_${row.key}')).focusNode!
          ..requestFocus();
    await tester.pump();
    final marked = rig.model.markNotWork([row]);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    expect(node.hasPrimaryFocus, isTrue, reason: 'it did not move on');
    await rig.settle(tester);
    await marked;
    expect(rig.model.rows, hasLength(1));
  });

  testWidgets('Add says so when the day changed under its dialog', (
    tester,
  ) async {
    final rig = await _Rig.open(
      tester,
      asked: const NewTaskDestination(clientId: '', name: 'Coffee'),
    );
    await rig.pump(tester, [
      _rec(
        _at(9),
        _at(12),
        'x.ai',
        gaps: [
          ActivityGap(
            start: _at(10),
            end: _at(10, 30),
            kind: ActivityGapKind.away,
          ),
        ],
      ),
    ]);
    await tester.tap(key('drafts_away'));
    await tester.pump();
    rig.whileAsked = () =>
        rig.model.show(companyId: 'co', day: const Date(2027, 3, 17));
    await tester.tap(find.text('Add as…'));
    await rig.settle(tester);
    expect(rig.toasts.toasts.single.isUndo, isFalse);
    expect(await rig.all(tester), isEmpty);
  });

  testWidgets('tasks that could not be fetched leave the drafts to approve, '
      'under a line that says so', (tester) async {
    const line = 'Time logged on another device may not be here yet.';
    final rig = await twoKinds(tester);
    expect(find.text(line), findsNothing);
    rig.offline = true;
    await tester.runAsync(() async {
      rig.model.show(companyId: 'other', day: _day);
      rig.model.show(companyId: 'co', day: _day);
    });
    await rig.settle(tester);
    expect(find.text(line), findsOneWidget);
    expect(find.text('logo_v4.ai'), findsOneWidget);
  });

  testWidgets('time logged twice, as it turns out later, is named until '
      'dismissed', (tester) async {
    final rig = await twoKinds(tester);
    rig.offline = true;
    await tester.runAsync(() async {
      rig.model.show(companyId: 'other', day: _day);
      rig.model.show(companyId: 'co', day: _day);
    });
    await rig.settle(tester);
    // Not awaited in runAsync: its queue was made on the fake clock, which only
    // a pump moves on, so that wait would never end.
    final approving = rig.model.approve([rig.model.rows.first]);
    await rig.settle(tester);
    expect(await approving, isNotNull);
    expect(key('drafts_logged_twice'), findsNothing);
    await rig.task(tester, 'Logged on the web', '', [
      TimeEntry(start: _at(9), stop: _at(10)),
    ]);
    await rig.settle(tester);
    expect(key('drafts_logged_twice'), findsOneWidget);
    expect(find.textContaining('Logged twice: '), findsOneWidget);
    await tester.tap(key('drafts_logged_twice_dismiss'));
    await rig.settle(tester);
    expect(key('drafts_logged_twice'), findsNothing);
  });

  testWidgets('drafts shown before a failure stay, under Try again', (
    tester,
  ) async {
    final rig = await twoKinds(tester);
    rig.failing = true;
    await tester.runAsync(() async {
      expect(rig.model.split(rig.model.rows.first, _at(9, 30)), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 3400));
    });
    await rig.settle(tester);
    expect(key('drafts_retry'), findsOneWidget);
    expect(find.text('logo_v4.ai'), findsOneWidget);
    rig.failing = false;
    await tester.tap(key('drafts_retry'));
    await rig.settle(tester);
    expect(key('drafts_retry'), findsNothing);
    expect(rig.model.rows, hasLength(3));
  });

  testWidgets('Approve-all leaves a draft under Check, though it has a first '
      'guess', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Homepage redesign', 'acme');
    await rig.task(tester, 'Kickoff call', 'acme');
    await rig.task(tester, 'Kickoff call', 'initech');
    await rig.pump(tester, [
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(11), _at(12), 'Kickoff call'),
    ]);
    expect(find.text('Approve 1 · 1h'), findsOneWidget);
    await tester.tap(key('drafts_approve_all'));
    await rig.settle(tester);
    expect(find.text('CHECK'), findsOneWidget);
    expect([for (final t in await rig.all(tester)) t.timeLog.length]..sort(), [
      0,
      0,
      1,
    ]);
  });

  testWidgets('time away is last, not counted, and opens to its hours', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Homepage redesign', 'acme');
    await rig.pump(tester, [
      _rec(
        _at(9),
        _at(12),
        'Homepage redesign v3',
        gaps: [
          ActivityGap(
            start: _at(10),
            end: _at(10, 30),
            kind: ActivityGapKind.idle,
          ),
        ],
      ),
    ]);
    expect(find.text('30m · not counted'), findsOneWidget);
    expect(tester.widget<Text>(key('drafts_total')).data, '2h 30m');
    expect(text('10:00 – 10:30 AM'), findsNothing);
    await tester.tap(key('drafts_away'));
    await tester.pump();
    expect(text('10:00 – 10:30 AM'), findsOneWidget);
  });

  testWidgets('time drafted in other companies is a line for each, that '
      'switches there once', (tester) async {
    final rig = await _Rig.open(
      tester,
      companies: const [
        (id: 'co', name: 'Mine', mayCreate: true),
        (id: 'nw', name: 'Northwind Studio', mayCreate: true),
        (id: 'gx', name: 'Globex', mayCreate: true),
      ],
    );
    await rig.pump(tester, [
      _rec(_at(9), _at(10, 20), 'Client of nw plan'),
      _rec(_at(11), _at(13), 'Client of gx plan'),
    ]);
    await rig.settle(tester);
    final lines = [
      find.text('2h drafted for Globex'),
      find.text('1h 20m drafted for Northwind Studio'),
    ];
    for (final l in lines) {
      expect(l, findsOneWidget);
    }
    expect(
      tester.getTopLeft(lines.first).dy,
      lessThan(tester.getTopLeft(lines.last).dy),
      reason: 'the most time first',
    );
    final go = find.text('Switch');
    expect(tester.getSemantics(go.last).label, 'Switch Northwind Studio');
    rig.switching = Completer();
    await tester.tap(go.last);
    await tester.pump();
    await tester.tap(go.last, warnIfMissed: false);
    await tester.pump();
    expect(rig.switched, [('nw', 'Northwind Studio')]);
    // Refused or cancelled, it can be tried again.
    rig.switching!.complete();
    rig.switching = null;
    await rig.settle(tester);
    final node = Focus.of(tester.element(go.last))..requestFocus();
    await tester.pump();
    rig.switching = Completer();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(rig.switched, hasLength(2));
    expect(node.hasPrimaryFocus, isTrue, reason: 'a Cancel is back here');
    rig.switching!.complete();
    await rig.settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('time that may be logged on another\'s task waits under Check, '
      'naming it, and Already logged leaves it out', (tester) async {
    final rig = await _Rig.open(tester);
    rig.maybe = [
      MaybeLogged(
        span: (start: _at(9), end: _at(9, 30)),
        task: 'Front desk',
        clientId: 'acme',
        here: false,
      ),
    ];
    await rig.pump(tester, [_rec(_at(9), _at(10), 'Acme Corp logo')]);
    await rig.settle(tester);
    expect(find.text('CHECK'), findsOneWidget);
    expect(
      find.textContaining('May already be logged on “Front desk” · 9:00'),
      findsOneWidget,
    );
    expect(key('drafts_approve_all'), findsNothing);
    await tester.tap(find.text('Already logged'));
    await rig.settle(tester);
    expect(rig.model.rows.single.length.inMinutes, 30, reason: 'the rest');
    expect(find.text('Already logged'), findsNothing);
    expect(rig.toasts.toasts.single.message, 'Already logged');
    expect(await rig.all(tester), isEmpty);
  });

  testWidgets('time two companies are sure of waits under Check, naming both; '
      'it can be placed here or looked at there', (tester) async {
    final rig = await _Rig.open(
      tester,
      companies: const [
        (id: 'co', name: 'Mine', mayCreate: true),
        (id: 'nw', name: 'Northwind Studio', mayCreate: true),
      ],
    );
    await rig.task(tester, 'Client of nw plan', 'acme');
    await rig.pump(tester, [_rec(_at(9), _at(10), 'Client of nw plan')]);
    await rig.settle(tester);
    expect(find.text('CHECK'), findsOneWidget);
    expect(find.text('Could be for Mine, Northwind Studio'), findsOneWidget);
    expect(key('drafts_approve_all'), findsNothing);
    await tester.tap(find.text('Switch · Northwind Studio'));
    await rig.settle(tester);
    expect(rig.switched, [('nw', 'Northwind Studio')]);
    await tester.tap(
      find.byKey(ValueKey('drafts_pick_${rig.model.rows.single.key}_0')),
    );
    await rig.settle(tester);
    expect(find.text('Could be for Mine, Northwind Studio'), findsNothing);
    expect(key('drafts_approve_all'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add as… logs time away at once, to the place named; its toast '
      'takes it back, and the keys stay in the column', (tester) async {
    final rig = await _Rig.open(tester);
    final task = await rig.task(tester, 'Homepage redesign', 'acme');
    await rig.pump(tester, [
      _rec(
        _at(9),
        _at(12),
        'Homepage redesign v3',
        gaps: [
          for (final h in [10, 11])
            ActivityGap(
              start: _at(h),
              end: _at(h, 30),
              kind: ActivityGapKind.away,
            ),
        ],
      ),
    ]);
    await tester.tap(key('drafts_away'));
    await tester.pump();
    final add = find.text('Add as…');
    expect(add, findsNWidgets(2));
    // Named with its time for a screen reader.
    expect(
      tester.getSemantics(add.first).label,
      'Add as… 10:00 – 10:30 AM · 30m',
    );
    await tester.tap(add.first);
    await rig.settle(tester);
    expect(rig.logs, ['10:00 – 10:30 AM · 30m']);
    expect(rig.toasts.toasts, isEmpty, reason: 'cancelled');

    rig.asked = ExistingTaskDestination(task.id);
    Future<void> enter() async {
      Focus.of(tester.element(add.first)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.settle(tester);
    }

    await enter();
    final [entry] = (await rig.all(tester)).single.timeLog;
    expect((entry.start, entry.stop), (_at(10), _at(10, 30)));
    expect(add, findsOneWidget);
    expect(
      tester.widget<InkWell>(key('drafts_away')).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    rig.toasts.toasts.single.action!.onPressed();
    await rig.settle(tester);
    expect(add, findsNWidgets(2));
    await enter();
    await enter();
    expect(key('drafts_away'), findsNothing);
    expect(
      tester
          .widget<InkWell>(key2('drafts_row_${rig.model.rows.last.key}'))
          .focusNode!
          .hasPrimaryFocus,
      isTrue,
    );
    // Not while drafts are ticked, as a row's own buttons.
    rig.toasts.toasts.last.action!.onPressed();
    await rig.settle(tester);
    expect(add, findsOneWidget);
    rig.model.tick(rig.model.rows.first);
    await tester.pump();
    rig.logs.clear();
    await tester.tap(add, warnIfMissed: false);
    await rig.settle(tester);
    expect(rig.logs, isEmpty);
  });

  /// Opens the draft titled [title].
  Future<void> openDraft(WidgetTester tester, _Rig rig, String title) async {
    await tester.tap(find.text(title));
    await rig.settle(tester);
  }

  testWidgets('an opened draft says why each place was suggested, and picking '
      'one keeps it open', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Kickoff call', 'acme');
    await rig.task(tester, 'Kickoff call', 'initech');
    await rig.pump(tester, [_rec(_at(9), _at(10), 'Kickoff call')]);
    expect(text('WHY THIS DRAFT'), findsNothing);
    await openDraft(tester, rig, 'Kickoff call');
    expect(text('WHY THIS DRAFT · 1h'), findsOneWidget);
    expect(text('matched'), findsNWidgets(2));
    expect(find.text('Figma · Kickoff call'), findsOneWidget);
    await tester.tap(key('drafts_candidate_1'));
    await rig.settle(tester);
    expect(rig.model.rows.single.chosen, isTrue);
    expect(find.text('CHECK'), findsNothing);
    expect(key('drafts_open_approve'), findsOneWidget);
  });

  testWidgets('a picked place is learned unless Next time is unticked', (
    tester,
  ) async {
    final rig = await twoKinds(
      tester,
      asked: const NewTaskDestination(clientId: 'initech', name: 'Logo'),
    );
    await openDraft(tester, rig, 'logo_v4.ai');
    expect(key('drafts_remember'), findsNothing, reason: 'nothing picked');
    await tester.tap(key('drafts_another'));
    await rig.settle(tester);
    await tester.tap(key('drafts_remember'));
    await rig.settle(tester);
    await tester.tap(key('drafts_open_approve'));
    await rig.settle(tester);
    expect(await rig.all(tester), hasLength(2));
    expect(rig.fx.learning.value, isEmpty);
  });

  testWidgets('a split makes two drafts for the same place, and a piece too '
      'short to be one is refused', (tester) async {
    final rig = await twoKinds(
      tester,
      asked: const NewTaskDestination(clientId: 'initech', name: 'Logo'),
    );
    await openDraft(tester, rig, 'logo_v4.ai');
    await tester.tap(key('drafts_another'));
    await rig.settle(tester);
    rig.splitAt = _at(11, 3);
    await tester.tap(key('drafts_split'));
    await rig.settle(tester);
    expect(rig.model.rows, hasLength(2));
    expect(
      rig.toasts.toasts.single.message,
      'Each part needs at least 5 minutes.',
    );

    rig.splitAt = _at(11, 20);
    await tester.tap(key('drafts_split'));
    await rig.settle(tester);
    final halves = rig.model.rows.skip(1).toList();
    expect([for (final h in halves) h.length.inMinutes], [20, 40]);
    expect(halves.every((h) => h.chosen && h.ready), isTrue);
  });

  testWidgets('Enter opens a draft, and approves it once open', (tester) async {
    final rig = await twoKinds(tester);
    Focus.of(tester.element(find.text('Homepage redesign'))).requestFocus();
    await tester.pump();
    // Held: the repeats must not approve what the press opened.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    expect(text('WHY THIS DRAFT'), findsOneWidget);
    expect((await rig.all(tester)).single.timeLog, hasLength(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    expect((await rig.all(tester)).single.timeLog, hasLength(2));
  });

  testWidgets('Shift Enter approves the sure ones, N marks the open one not '
      'work', (tester) async {
    final rig = await twoKinds(tester);
    // The click takes the focus, so the keys work from there.
    await openDraft(tester, rig, 'logo_v4.ai');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await rig.settle(tester);
    expect((await rig.all(tester)).single.timeLog, hasLength(2));
    expect(find.text('logo_v4.ai'), findsOneWidget);
    // G N is the leader's.
    leaderModeArmed = true;
    addTearDown(() => leaderModeArmed = false);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await rig.settle(tester);
    expect(find.text('logo_v4.ai'), findsOneWidget);
    leaderModeArmed = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await rig.settle(tester);
    expect(find.text('logo_v4.ai'), findsNothing);
  });

  testWidgets('N and the digits are for the draft with the focus', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Homepage redesign', 'acme');
    await rig.task(tester, 'Kickoff call', 'acme');
    await rig.task(tester, 'Kickoff call', 'initech');
    await rig.pump(tester, [
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(11), _at(12), 'Kickoff call'),
    ]);
    await openDraft(tester, rig, 'Kickoff call');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await rig.settle(tester);
    final picked = rig.model.rows.last;
    expect(picked.chosen, isTrue);
    expect(picked.destination, picked.draft.candidates[1].destination);

    Focus.of(tester.element(find.text('Homepage redesign'))).requestFocus();
    await tester.pump();
    // Closed and sure, it shows no places to pick from.
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await rig.settle(tester);
    expect(rig.model.rows.first.chosen, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await rig.settle(tester);
    expect(rig.model.rows.single.key, picked.key, reason: 'not the open one');
  });

  group('several at once', () {
    /// 9 to 10 sure, 11 to 12 and 1 to 1:30 for nobody. Listed in that order.
    Future<_Rig> three(
      WidgetTester tester, {
      TimesheetDestination? asked,
    }) async {
      final rig = await _Rig.open(tester, asked: asked);
      await rig.task(tester, 'Homepage redesign', 'acme');
      await rig.pump(tester, [
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(11), _at(12), 'logo_v4.ai', app: 'Illustrator'),
        _rec(_at(13), _at(13, 30), 'budget.xlsx', app: 'Excel'),
      ]);
      expect(rig.model.rows, hasLength(3));
      return rig;
    }

    Finder row(int h) => key2('drafts_row_${_at(h).millisecondsSinceEpoch}');
    bool focused(WidgetTester tester, int h) =>
        tester.widget<InkWell>(row(h)).focusNode!.hasPrimaryFocus;
    Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    Future<void> focus(WidgetTester tester, int h) async {
      tester.widget<InkWell>(row(h)).focusNode!.requestFocus();
      await tester.pump();
    }

    testWidgets('the arrows go from draft to draft, in or out of its details, '
        'and stop at the ends', (tester) async {
      await three(tester);
      await focus(tester, 9);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester, 9), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester, 11), isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key('drafts_another'), findsOneWidget);
      Focus.of(
        tester.element(find.text('Another client or task…')),
      ).requestFocus();
      await tester.pump();
      expect(focused(tester, 11), isFalse);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester, 13), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester, 13), isTrue);
      await press(tester, LogicalKeyboardKey.escape);
      expect(key('drafts_another'), findsNothing);
      // From above the drafts, to the first.
      Focus.of(tester.element(text('Approve 1'))).requestFocus();
      await tester.pump();
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester, 9), isTrue);
    });

    testWidgets('a draft that is dealt with hands the keys to the next, the '
        'last to the one before', (tester) async {
      final rig = await three(tester);
      await focus(tester, 11);
      await press(tester, LogicalKeyboardKey.keyN);
      await rig.settle(tester);
      expect(focused(tester, 13), isTrue);
      await press(tester, LogicalKeyboardKey.keyN);
      await rig.settle(tester);
      expect(focused(tester, 9), isTrue);
      await press(tester, LogicalKeyboardKey.enter);
      await press(tester, LogicalKeyboardKey.enter);
      await rig.settle(tester);
      expect(rig.model.rows, isEmpty);
      expect(rig.model.receipt!.outcome.approved, hasLength(1));
    });

    testWidgets('N on a draft that is being dealt with says nothing', (
      tester,
    ) async {
      final rig = await three(tester);
      await focus(tester, 11);
      // Marked, and the row not drawn again yet.
      final marked = rig.model.markNotWork([rig.model.rows[1]]);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await rig.settle(tester);
      await marked;
      expect(rig.model.rows, hasLength(2));
      expect(rig.toasts.toasts, isEmpty);
    });

    testWidgets('Space ticks, once however long it is held; Enter and a click '
        'tick too while one is; Esc lets go', (tester) async {
      final rig = await three(tester);
      List<int> ticked() => [
        for (final r in rig.model.tickedRows)
          r.spans.first.start.toLocal().hour,
      ];
      int h(int utc) => _at(utc).toLocal().hour;
      await focus(tester, 11);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(ticked(), [h(11)]);
      expect(text('1 selected · 1h'), findsOneWidget);
      await tester.tap(row(13));
      await tester.pump();
      expect(ticked(), [h(11), h(13)]);
      expect(rig.model.opened, isNull);
      await press(tester, LogicalKeyboardKey.enter);
      expect(ticked(), [h(11)]);
      await press(tester, LogicalKeyboardKey.escape);
      expect(ticked(), isEmpty);
      expect(key('drafts_ticked'), findsNothing);
    });

    testWidgets('a box to tick shows under the pointer; with the command key a '
        'click ticks', (tester) async {
      final rig = await three(tester);
      final box = key2('drafts_tick_${_at(11).millisecondsSinceEpoch}');
      expect(find.byType(Checkbox), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row(11)));
      await tester.pump();
      await tester.pump();
      final name = tester.getTopLeft(find.text('logo_v4.ai'));
      final below = tester.getTopLeft(find.text('budget.xlsx'));
      expect(find.byType(Checkbox), findsOneWidget);
      await tester.tap(box);
      await tester.pump();
      expect(rig.model.tickedRows, hasLength(1));
      expect(rig.model.opened, isNull);
      expect(find.byType(Checkbox), findsNWidgets(3));
      // Nothing moves from under the next click.
      expect(tester.getTopLeft(find.text('logo_v4.ai')), name);
      expect(tester.getTopLeft(find.text('budget.xlsx')), below);
      await tester.tap(key('drafts_clear'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // Android here, so Control; ⌘ on an Apple device.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(row(9));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(rig.model.tickedRows.single.sure, isTrue);
    });

    testWidgets('a double click ticks one draft once, also where an open one '
        'closed above it', (tester) async {
      final rig = await three(tester);
      await tester.tap(row(9));
      await rig.settle(tester);
      expect(key('drafts_another'), findsOneWidget);
      // Enough below for one to come under the pointer.
      await rig.pump(tester, [
        for (final (i, name) in const ['a', 'b', 'c', 'd', 'e', 'f'].indexed)
          _rec(
            _at(14, i * 20),
            _at(14, i * 20 + 10),
            '$name$name$name.psd',
            app: 'App $name',
          ),
      ]);
      expect(rig.model.rows, hasLength(9));
      // Low in the row, where another one is once the open one is closed.
      final at = tester.getCenter(row(11)) + const Offset(0, 24);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      expect(rig.model.opened, isNull);
      expect([
        for (final r in rig.model.rows)
          if (tester.getRect(key2('drafts_row_${r.key}')).contains(at)) r.key,
      ], isNot(anyOf(isEmpty, contains(_at(11).millisecondsSinceEpoch))));
      await tester.tapAt(at);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 60));
      expect(rig.model.tickedRows.single.length.inMinutes, 60);
      expect(rig.model.tickedRows.single.sure, isFalse);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(row(13));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(row(13));
      await tester.pump(const Duration(milliseconds: 60));
      expect(rig.model.tickedRows, hasLength(2));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('while some are ticked nothing logs or places a single '
        'one', (tester) async {
      final rig = await three(tester);
      await focus(tester, 11);
      await press(tester, LogicalKeyboardKey.space);
      await tester.tap(
        find.byTooltip('Approve · Homepage redesign'),
        warnIfMissed: false,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      final all = tester.widget<ButtonStyleButton>(key('drafts_approve_all'));
      expect(all.onPressed, isNull);
      rig.logs.clear();
      final rowsOwn = find.descendant(
        of: key2('draft_${rig.model.rows.last.key}'),
        matching: find.text('Assign…'),
      );
      await tester.tap(rowsOwn, warnIfMissed: false);
      await rig.settle(tester);
      expect(rig.logs, isEmpty);
      expect(rig.model.rows, hasLength(3));
      expect(rig.model.receipt, isNull);
    });

    testWidgets('a box ticked takes the keys', (tester) async {
      final rig = await three(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row(11)));
      await tester.pump();
      await tester.pump();
      await tester.tap(key2('drafts_tick_${_at(11).millisecondsSinceEpoch}'));
      await tester.pump();
      expect(focused(tester, 11), isTrue);
      await press(tester, LogicalKeyboardKey.escape);
      expect(rig.model.tickedRows, isEmpty);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('on an Apple device it is Command that ticks, not Control', (
      tester,
    ) async {
      final rig = await three(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(row(11));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(seconds: 1));
        expect(rig.model.tickedRows, isEmpty);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(row(13));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(seconds: 1));
        expect(rig.model.tickedRows, hasLength(1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('a place picked by key on a closed draft moves on to the '
        'next', (tester) async {
      final rig = await _Rig.open(tester);
      await rig.task(tester, 'Kickoff call', 'acme');
      await rig.task(tester, 'Kickoff call', 'initech');
      await rig.pump(tester, [
        _rec(_at(9), _at(10), 'Kickoff call'),
        _rec(_at(11), _at(12), 'logo_v4.ai', app: 'Illustrator'),
      ]);
      await focus(tester, 9);
      await press(tester, LogicalKeyboardKey.digit2);
      await rig.settle(tester);
      expect(rig.model.rows.first.chosen, isTrue);
      expect(focused(tester, 11), isTrue);
    });

    testWidgets('Merge, Assign and Not work are for all that are '
        'ticked', (tester) async {
      const to = NewTaskDestination(clientId: 'acme', name: 'Other');
      final rig = await three(tester, asked: to);
      Future<void> tick(List<int> hours) async {
        for (final h in hours) {
          await focus(tester, h);
          await press(tester, LogicalKeyboardKey.space);
        }
      }

      await tick([9, 13]);
      expect(
        tester.widget<OutlinedButton>(key('drafts_merge')).onPressed,
        isNull,
      );
      expect(
        find.byTooltip(
          'Only drafts one after the other in time, with nothing logged '
          'between them and no end moved there, can be merged.',
        ),
        findsOneWidget,
      );
      await press(tester, LogicalKeyboardKey.escape);
      await tick([11, 13]);
      await tester.tap(key('drafts_merge'));
      await rig.settle(tester);
      expect(rig.model.rows, hasLength(2));
      expect(rig.model.rows.last.length.inMinutes, 90);
      expect(key('drafts_another'), findsOneWidget, reason: 'opened');
      expect(focused(tester, 11), isTrue);

      await press(tester, LogicalKeyboardKey.escape);
      await tick([9, 11]);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(key('drafts_assign_ticked'));
      await rig.settle(tester);
      expect([for (final r in rig.model.rows) r.destination], [to, to]);
      expect(key('drafts_ticked'), findsNothing);

      await tick([9, 11]);
      await press(tester, LogicalKeyboardKey.keyN);
      await rig.settle(tester);
      expect(rig.model.rows, isEmpty);
    });

    testWidgets('the keys are shown where there is a keyboard', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await three(tester);
        expect(key('drafts_keys'), findsOneWidget);
        expect(find.text('Space'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  testWidgets('a double click on one ✓ does not approve the row that moves up '
      'under it', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Homepage redesign', 'acme');
    await rig.pump(tester, [
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(11), _at(12), 'Homepage redesign v3'),
    ]);
    final tick = find.byTooltip('Approve · Homepage redesign');
    await tester.tap(tick.first);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(rig.model.rows, hasLength(1));
    await tester.tap(tick);
    await rig.settle(tester);
    expect(rig.model.rows, hasLength(1));
    // A click of its own, later, does.
    await tester.tap(tick);
    await rig.settle(tester);
    expect(rig.model.rows, isEmpty);
  });

  testWidgets('a double click on a row opens it', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.pump(tester, [_rec(_at(9), _at(10), 'logo.ai')]);
    await tester.tap(find.text('logo.ai'));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.text('logo.ai').first);
    await rig.settle(tester);
    expect(key('drafts_another'), findsOneWidget);
    await tester.tap(find.text('logo.ai').first);
    await rig.settle(tester);
    expect(key('drafts_another'), findsNothing);
  });

  testWidgets('a double click on a place picks it for one draft', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Kickoff call', 'acme');
    await rig.task(tester, 'Kickoff call', 'initech');
    await rig.pump(tester, [
      _rec(_at(9), _at(10), 'Kickoff call'),
      _rec(_at(11), _at(12), 'Kickoff call'),
    ]);
    await tester.tap(find.text('Initech').first);
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.text('Initech').last);
    await rig.settle(tester);
    expect(rig.model.rows.where((r) => r.chosen), hasLength(1));
  });

  testWidgets('without leave to make tasks a new-task draft is not approved, '
      'and says where to put it', (tester) async {
    final rig = await _Rig.open(tester, mayCreate: false);
    await rig.pump(tester, [_rec(_at(9), _at(10), 'Acme Corp plan')]);
    expect(find.text('ACME CORP'), findsOneWidget);
    expect(key('drafts_approve_all'), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
    expect(await rig.model.approve(rig.model.rows), isNull);
    rig.asked = ExistingTaskDestination(
      (await rig.task(tester, 'Planning', 'acme')).id,
    );
    await tester.tap(find.text('Assign…'));
    await rig.settle(tester);
    expect(find.text('Approve 1 · 1h'), findsOneWidget);
  });

  testWidgets('a client that is not among the active ones is still named', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);
    await rig.task(tester, 'Handover', 'old');
    await rig.pump(tester, [_rec(_at(9), _at(10), 'Handover notes')]);
    expect(find.text('NO CLIENT'), findsNothing);
    expect(find.text('OLD CLIENT'), findsOneWidget);
  });

  testWidgets('the Approve-all tooltip names every place', (tester) async {
    await twoKinds(tester);
    final tip = tester.widget<Tooltip>(
      find.ancestor(
        of: key('drafts_approve_all'),
        matching: find.byType(Tooltip),
      ),
    );
    expect(
      tip.richMessage!.toPlainText(),
      '1h → Homepage redesign · Acme Corp\n'
      'Check, Unassigned and Away are left for you.',
    );
  });

  testWidgets('a task that is not the user\'s own recent one is still named', (
    tester,
  ) async {
    final rig = await _Rig.open(tester, ownTasks: false);
    final task = await rig.task(tester, 'Archive clean-up', 'initech');
    rig.asked = ExistingTaskDestination(task.id);
    await rig.pump(tester, [_rec(_at(9), _at(10), 'logo_v4.ai')]);
    await tester.tap(find.text('Assign…'));
    await rig.settle(tester);
    expect(find.text('Archive clean-up'), findsOneWidget);
    expect(find.text('INITECH'), findsOneWidget);
  });

  testWidgets('what the column warns of is on the narrow window\'s line '
      'too', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.pump(tester, [_rec(_at(9), _at(10), 'b')], sheet: true);
    final sign = find.descendant(
      of: key('drafts_bar'),
      matching: find.byIcon(Icons.warning_amber_outlined),
    );
    expect(sign, findsNothing);
    final late = _day.addDays(28);
    rig.backlogNow = DateTime(late.year, late.month, late.day, 12);
    await tester.runAsync(rig.backlog.check);
    await tester.pump();
    expect(sign, findsOneWidget);
    expect(
      find.text("This day's record is deleted on ${_day.addDays(30).toIso()}."),
      findsOneWidget,
    );
  });

  testWidgets('a draft\'s box says what it ticks', (tester) async {
    final semantics = tester.ensureSemantics();
    final rig = await _Rig.open(tester);
    await rig.pump(tester, [_rec(_at(9), _at(10), 'logo_v4.ai')]);
    rig.model.tick(rig.model.rows.single);
    await tester.pump();
    expect(
      tester.widget<Checkbox>(find.byType(Checkbox)).semanticLabel,
      'Select · logo_v4.ai',
    );
    semantics.dispose();
  });

  testWidgets('with nothing yet today, it says drafts come while it records', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);
    await tester.runAsync(() async {
      rig.fx.recorder.attach();
      await rig.fx.controls.consentAndTurnOn();
    });
    await rig.pump(tester, const []);
    expect(
      find.text('Nothing to draft yet. Drafts appear here as you work.'),
      findsOneWidget,
    );
    await tester.runAsync(() => rig.fx.controls.setTracking(false));
    await rig.settle(tester);
    expect(find.text('No drafts for this day.'), findsOneWidget);
  });

  testWidgets('a day with nothing says so', (tester) async {
    final rig = await _Rig.open(tester);
    await rig.pump(tester, const []);
    expect(find.text('No drafts for this day.'), findsOneWidget);
    expect(key('drafts_total'), findsNothing);
  });

  for (final height in [260.0, 380.0, 500.0, 640.0, 820.0]) {
    testWidgets('$height px at large text scrolls with everything showing, it '
        'does not overflow', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = await _Rig.open(tester, height: height);
      rig.fx.recorder.attach();
      await tester.runAsync<void>(() => rig.fx.controls.consentAndTurnOn());
      await rig.task(tester, 'Homepage redesign', 'acme');
      await rig.pump(tester, [
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(11), _at(12), 'logo_v4.ai', app: 'Illustrator'),
        _rec(_at(13), _at(14), 'Homepage redesign v3'),
      ]);
      // A receipt and Approve-all together.
      // Not awaited in `runAsync`: its turn comes in the test's own zone, which
      // stands still there.
      final approving = rig.model.approve([rig.model.rows.first]);
      await rig.settle(tester);
      expect(await approving, isNotNull);
      expect(key('drafts_receipt'), findsOneWidget);
      expect(key('drafts_approve_all'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('where the drafts leave no room for the Time check panel, its '
      'banner stands above them', (tester) async {
    Future<void> at(double height) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          child: SizedBox(
            height: height,
            child: const DaySideColumn(
              drafts: SizedBox(key: Key('d'), height: 40),
              panel: SizedBox(key: Key('p'), height: 40),
              banner: SizedBox(key: Key('b'), height: 40),
            ),
          ),
        ),
      ),
    );
    await at(500);
    expect((key('b').evaluate().length, key('p').evaluate().length), (1, 0));
    await at(590);
    expect((key('b').evaluate().length, key('p').evaluate().length), (0, 1));
    expect(key('d'), findsOneWidget);
  });
}
