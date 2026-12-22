import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/core/utils/text_input_focus.dart' show leaderModeArmed;
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_discovery_card.dart'
    show DaySideColumn;
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_column.dart';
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
    bool ownTasks = true,
    bool mayCreate = true,
  }) async {
    final fx = AutoTimesheetsFixture.create();
    final tasks = TaskRepository(db: fx.db, api: _NoApi());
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
      resolveTaskId: tasks.resolveId,
      mayCreate: (_) => mayCreate,
      clientName: (_, id) async => id == 'old' ? 'Old Client' : '',
      recordEvery: Duration.zero,
      now: () => _at(18),
    );
    final rig = _Rig._(fx, tasks, model)..asked = asked;
    addTearDown(() async {
      model.dispose();
      rig.toasts.dispose();
      await fx.dispose();
    });
    tester.view.physicalSize = Size(360, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return rig;
  }

  final AutoTimesheetsFixture fx;
  final TaskRepository tasks;
  final TimesheetDraftsModel model;
  final toasts = ToastController();
  TimesheetDestination? asked;
  DateTime? splitAt;

  Future<void> pump(
    WidgetTester tester,
    List<ActivityRecord> records, {
    InTheme? theme,
  }) async {
    await tester.runAsync(() async {
      await fx.db.activityRecordsDao.insertAll(records);
      model.show(companyId: 'co', day: _day);
    });
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildInTheme(theme ?? InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: DraftsColumn(
              model: model,
              controls: fx.controls,
              toasts: toasts,
              askDestination: (_, _) async => asked,
              askSplit: (_, _) async => splitAt,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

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
  Finder key(String k) => find.byKey(Key(k));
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

  testWidgets('N and the digits work only from inside the opened draft', (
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
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await rig.settle(tester);
    expect(rig.model.rows, hasLength(2));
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
      await tester.runAsync(() => rig.model.approve([rig.model.rows.first]));
      await rig.settle(tester);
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
