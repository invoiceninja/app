import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart' hide DraftRow;
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/logged_here.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/other_company_drafts.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

class _NoApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _day = Date(2027, 3, 16);
DateTime _at(int h, [int m = 0]) => DateTime(2027, 3, 16, h, m).toUtc();

ActivityRecord _rec(DateTime a, DateTime b, String title) => ActivityRecord(
  appId: 'com.figma.Desktop',
  appName: 'Figma',
  title: title,
  start: a,
  end: b,
  gaps: const [],
);

/// docs/automatic-timesheets.md § Another company's drafts are a line, never
/// rows. 'co' is shown; Northwind has the task "Billing portal".
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ValueNotifier<String> learning;
  late ValueNotifier<String> handled;
  late bool mayCreate;
  late List<DraftsCompany> more;
  late int looks;
  late Duration every;

  /// Held, a look waits with the day's records already read.
  Completer<void>? names;

  /// Held, the shown company's tasks reach the model late.
  Completer<void>? slow;

  /// Called in each drafting pass, before it has drafted anything.
  void Function()? inPass;

  /// Companies never opened on this device.
  late Set<String> unopened;

  /// Held, the look at the other companies waits; failed, it fails.
  Completer<void>? gate;
  late TimesheetDraftsModel model;

  /// What the other company's tasks that aren't the user's hold of theirs.
  late LoggedOnOthers theirs;

  TimesheetDraftsModel build() => TimesheetDraftsModel(
    records: db.activityRecordsDao,
    approvals: TimesheetApprovals(
      tasks: tasks,
      firstStatusId: (_) async => 's1',
    ),
    learning: learning,
    setLearning: (v) async => learning.value = v,
    handled: handled,
    setHandled: (v) async => handled.value = v,
    watchTasks: (companyId, _) =>
        tasks.watchAllActive(companyId: companyId).asyncMap((all) async {
          await slow?.future;
          return all;
        }),
    loadClients: (_) async => const [
      TimesheetClient(id: 'acme', name: 'Acme Corp'),
    ],
    loadProjects: (_) async => const [],
    resolveTaskId: tasks.resolveId,
    loadLoggedElsewhere: (_, _) async {
      inPass?.call();
      return const LoggedOnOthers();
    },
    others: OtherCompanyDrafts(
      companies: () => [
        (id: 'co', name: 'Mine', mayCreate: true),
        (id: 'nw', name: 'Northwind Studio', mayCreate: mayCreate),
        ...more,
      ],
      records: db.activityRecordsDao,
      learning: learning,
      handled: handled,
      tasksSince: (companyId, _) async {
        if (companyId == 'co') {
          looks++;
          await gate?.future;
        }
        return tasks.watchAllActive(companyId: companyId).first;
      },
      loadClients: (id) async {
        await names?.future;
        return [
          if (id == 'nw') const TimesheetClient(id: 'globex', name: 'Globex'),
        ];
      },
      loadProjects: (_) async => const [],
      loggedOnOthers: (id, _) async =>
          id == 'nw' ? theirs : const LoggedOnOthers(),
      openedHere: (id) async => !unopened.contains(id),
    ),
    othersEvery: every,
    recordEvery: Duration.zero,
    now: () => _at(18),
  );

  setUp(() {
    theirs = const LoggedOnOthers();
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db: db, api: _NoApi());
    learning = ValueNotifier('');
    handled = ValueNotifier('');
    mayCreate = true;
    more = const [];
    looks = 0;
    unopened = {};
    every = const Duration(milliseconds: 30);
    gate = null;
    slow = null;
    names = null;
    inPass = null;
  });
  tearDown(() async {
    model.dispose();
    await db.close();
  });

  Future<Task> task(
    String companyId,
    String name, [
    List<TimeEntry> log = const [],
  ]) async => (await tasks.create(
    companyId: companyId,
    draft: emptyTask().copyWith(description: name, timeLog: log),
  )).entity;

  Future<void> settle([int ms = 150]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> show(List<ActivityRecord> records) async {
    await db.activityRecordsDao.insertAll(records);
    model = build()..show(companyId: 'co', day: _day);
    await settle();
  }

  List<(String, int)> line() => [
    for (final o in model.draftedElsewhere)
      (
        o.company,
        o.spans.fold(0, (sum, s) => sum + s.end.difference(s.start).inMinutes),
      ),
  ];
  List<DateTime> starts() => [for (final r in model.rows) r.spans.first.start];

  test('time that is surely theirs is a line, and not unassigned here; a '
      'guess stays here', () async {
    await task('nw', 'Billing portal');
    await task('nw', 'Kickoff call');
    await task('nw', 'Kickoff call');
    await show([
      _rec(_at(9), _at(10, 20), 'Billing portal v2'),
      _rec(_at(11), _at(12), 'Kickoff call'),
      _rec(_at(13), _at(14), 'logo.ai'),
    ]);
    expect(line(), [('Northwind Studio', 80)]);
    expect(starts(), [_at(11), _at(13)]);
    expect(model.hasSomething, isTrue);
  });

  test('a new task there counts only where the user may make one', () async {
    mayCreate = false;
    await show([_rec(_at(9), _at(10), 'Globex plan')]);
    expect(line(), isEmpty);
    expect(starts(), [_at(9)]);
    model.dispose();
    mayCreate = true;
    model = build()..show(companyId: 'co', day: _day);
    await settle();
    expect(line(), [('Northwind Studio', 60)]);
  });

  test(
    'its rules count, and a task there needs no right to make one',
    () async {
      mayCreate = false;
      final portal = await task('nw', 'Portal');
      learning.value = TimesheetLearningStore.decode('')
          .withCompany(
            'nw',
            TimesheetLearning(
              rules: [
                TimesheetRule(
                  id: 'r1',
                  appId: 'com.figma.Desktop',
                  destination: ExistingTaskDestination(portal.id),
                ),
              ],
            ),
          )
          .encode();
      await show([_rec(_at(9), _at(10), 'logo.ai')]);
      expect(line(), [('Northwind Studio', 60)]);
      expect(starts(), isEmpty);
    },
  );

  test('a review counts for a company with nothing waiting, not for one with '
      'a draft, nor where the look failed', () async {
    more = const [(id: 'c1', name: 'One', mayCreate: true)];
    Future<List<bool>> reviewed() async => [
      for (final c in ['co', 'nw', 'c1'])
        await db.activityRecordsDao.reviewedAt(companyId: c, day: _day) != null,
    ];
    await task('nw', 'Billing portal');
    await show([
      _rec(_at(9), _at(10), 'Billing portal v2'),
      _rec(_at(13), _at(14), 'logo.ai'),
    ]);
    expect(line(), [('Northwind Studio', 60)]);
    expect(await reviewed(), [false, false, false]);
    await model.finishDay();
    await settle();
    expect(await reviewed(), [true, false, true]);
    // Never opened here: nothing could match. Known to the look that follows.
    unopened = {'c1'};
    await model.takeBackReview('co', _day);
    await settle();
    expect(await reviewed(), [false, false, false]);
    await model.finishDay();
    await settle();
    expect(await reviewed(), [true, false, false]);
    unopened = {};
    await model.takeBackReview('co', _day);

    // Not looked at yet: said once it has been.
    model.dispose();
    gate = Completer();
    model = build()..show(companyId: 'co', day: _day);
    await settle();
    await model.finishDay();
    await settle();
    expect(await reviewed(), [true, false, false]);
    gate!.complete();
    gate = null;
    await settle();
    expect(await reviewed(), [true, false, true]);
  });

  test('a review counts at once for one with nothing waiting, by the last look '
      'at it', () async {
    more = const [(id: 'c1', name: 'One', mayCreate: true)];
    // The next look is a long way off.
    every = const Duration(minutes: 5);
    await show([_rec(_at(13), _at(14), 'logo.ai')]);
    await model.finishDay();
    expect(
      await db.activityRecordsDao.reviewedAt(companyId: 'c1', day: _day),
      isNotNull,
    );
  });

  test('a review does not count where the same time waits too, left here, nor '
      'by a look from before an Undo', () async {
    Future<bool> theirs() async =>
        await db.activityRecordsDao.reviewedAt(companyId: 'nw', day: _day) !=
        null;
    await task('co', 'Billing portal');
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    // Sure here too, so it has no line.
    expect(model.rows, hasLength(1));
    expect(line(), isEmpty);
    await model.finishDay();
    await settle();
    expect((model.reviewed, await theirs()), (true, false));
    await model.takeBackReview('co', _day);

    final done = await model.approve(model.rows);
    await settle();
    // The time is this company's now: nothing of the day is left there.
    expect((model.reviewed, await theirs()), (true, false));
    // The next look is a long way off.
    every = const Duration(minutes: 5);
    model.dispose();
    model = build()..show(companyId: 'co', day: _day);
    await settle();
    await model.undo(done!);
    await settle();
    expect(model.rows, hasLength(1));
    await model.finishDay();
    await settle();
    expect((model.reviewed, await theirs()), (true, false));
  });

  test('of more companies than there are lines for, the time of the rest '
      'stays unassigned here', () async {
    more = const [
      (id: 'c1', name: 'One', mayCreate: true),
      (id: 'c2', name: 'Two', mayCreate: true),
      (id: 'c3', name: 'Three', mayCreate: true),
    ];
    await task('nw', 'Billing portal');
    await task('c1', 'Alpha site');
    await task('c2', 'Bravo site');
    await task('c3', 'Gamma site');
    await show([
      _rec(_at(8), _at(8, 20), 'Billing portal v2'),
      _rec(_at(9), _at(10), 'Alpha site v2'),
      _rec(_at(11), _at(12, 30), 'Bravo site v2'),
      _rec(_at(13), _at(13, 40), 'Gamma site v2'),
    ]);
    expect(line(), [('Two', 90), ('One', 60), ('Three', 40)]);
    expect(starts(), [_at(8)]);
  });

  test('a company whose time this one is sure of too takes no line from '
      'another', () async {
    more = const [
      (id: 'c1', name: 'One', mayCreate: true),
      (id: 'c2', name: 'Two', mayCreate: true),
      (id: 'c3', name: 'Three', mayCreate: true),
    ];
    for (final c in ['co', 'nw', 'c1', 'c2']) {
      await task(c, 'Billing portal');
    }
    await task('c3', 'Gamma site');
    await show([
      _rec(_at(9), _at(11), 'Billing portal v2'),
      _rec(_at(13), _at(13, 45), 'Gamma site v2'),
    ]);
    expect(line(), [('Three', 45)]);
  });

  test('once everything is deleted the lines go at once, and no look from '
      'before brings one back', () async {
    every = const Duration(minutes: 5);
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(line(), [('Northwind Studio', 60)]);
    await db.activityRecordsDao.deleteAllActivity();
    expect(line(), isEmpty);
    model.dispose();

    final held = names = Completer();
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(line(), isEmpty);
    await db.activityRecordsDao.deleteAllActivity();
    names = null;
    held.complete();
    await settle();
    expect(line(), isEmpty);
    expect(model.rows, isEmpty);
  });

  test('what was deleted places nothing in another company either', () async {
    every = const Duration(milliseconds: 60);
    final yesterday = _day.addDays(-1);
    DateTime then(int h) =>
        DateTime(yesterday.year, yesterday.month, yesterday.day, h).toUtc();
    await task('nw', 'Retainer', [TimeEntry(start: then(9), stop: then(10))]);
    await show([
      _rec(then(9), then(10), 'x.ai'),
      _rec(_at(9), _at(10), 'x.ai'),
    ]);
    expect(line(), [('Northwind Studio', 60)]);
    await db.activityRecordsDao.deleteAllActivity();
    await db.activityRecordsDao.insertAll([_rec(_at(11), _at(12), 'x.ai')]);
    await settle(400);
    expect(line(), isEmpty);
    expect(starts(), [_at(11)]);
  });

  test('time being approved or marked here is not said to be theirs for a '
      'moment, nor as an Undo brings it back', () async {
    // An Undo comes well before the next look.
    every = const Duration(minutes: 5);
    await task('co', 'Billing portal');
    await task('nw', 'Billing portal');
    // An hour of its own, or it would have no line to say more in.
    await task('nw', 'Kickoff call');
    await show([
      _rec(_at(9), _at(10), 'Billing portal v2'),
      _rec(_at(13), _at(14), 'Kickoff call'),
    ]);
    const own = [('Northwind Studio', 60)];
    expect(line(), own);
    final said = <Object>[];
    void look() {
      if (!listEquals(line(), own)) said.add(line());
    }

    model.addListener(look);
    // The column can be drawn at any time, not only when the model says so.
    handled.addListener(look);
    final done = await model.approve(model.rows);
    await settle();
    expect(await model.undo(done!), isTrue);
    await settle();
    expect(model.rows, hasLength(1));
    final undo = await model.markNotWork(model.rows);
    await settle();
    await undo();
    await settle();
    expect(model.rows, hasLength(1));
    expect(said, isEmpty);
  });

  test(
    'an Undo whose task is read late is not said to be theirs meanwhile',
    () async {
      every = const Duration(minutes: 5);
      await task('co', 'Billing portal');
      await task('nw', 'Billing portal');
      // As recorded: an entry is cut to whole seconds.
      const ms = Duration(milliseconds: 400);
      await task('nw', 'Kickoff call');
      await show([
        _rec(_at(9).add(ms), _at(10).add(ms), 'Billing portal v2'),
        _rec(_at(13), _at(14), 'Kickoff call'),
      ]);
      const own = [('Northwind Studio', 60)];
      expect(line(), own);
      final done = await model.approve(model.rows);
      await settle();
      final said = <Object>[];
      void look() {
        if (!listEquals(line(), own)) said.add(line());
      }

      // The column can be drawn at any moment: between the task coming and the
      // pass over it, too.
      Future<void> watch() async {
        final until = DateTime.now().add(const Duration(milliseconds: 150));
        while (DateTime.now().isBefore(until)) {
          look();
          await Future<void>.delayed(Duration.zero);
        }
      }

      inPass = look;
      final held = slow = Completer();
      expect(await model.undo(done!), isTrue);
      // A pass over the task as it was, the time still logged to it.
      await watch();
      expect(model.rows, isEmpty);
      slow = null;
      held.complete();
      await watch();
      expect(model.rows, hasLength(1));
      expect(said, isEmpty);
    },
  );

  test('time already logged there on a task that is not the user\'s, or that '
      'may be, is not said to be theirs', () async {
    await task('nw', 'Billing portal');
    final day = [_rec(_at(9), _at(10), 'Billing portal v2')];
    await show(day);
    expect(line(), isNotEmpty);
    final span = (start: _at(9), end: _at(10));
    for (final logged in [
      LoggedOnOthers(ours: [span]),
      LoggedOnOthers(
        maybe: [
          MaybeLogged(span: span, task: 'Desk', clientId: '', here: true),
        ],
      ),
    ]) {
      theirs = logged;
      model.dispose();
      await show(const []);
      expect(line(), isEmpty);
    }
  });

  List<String> alsoFor(DraftRow r) => [for (final o in r.alsoFor) o.company];

  test('what this company is sure of too waits to be checked, and is not said '
      'twice', () async {
    await task('co', 'Billing portal');
    await task('nw', 'Billing portal');
    await show([
      _rec(_at(9), _at(10), 'Billing portal v2'),
      _rec(_at(12), _at(12, 30), 'logo.ai'),
    ]);
    final row = model.rows.first;
    expect(alsoFor(row), ['Northwind Studio']);
    expect(model.companyName, 'Mine');
    expect((row.ready, row.settled), (true, false));
    expect(model.sureRows, isEmpty);
    expect(line(), isEmpty);
    // An end moved is no word on whose it is.
    model.resize(row, end: _at(9, 45));
    await settle();
    expect(model.sureRows, isEmpty);
    // A place picked is.
    model.assign(model.rows.first, row.destination!);
    expect(alsoFor(model.rows.first), isEmpty);
    expect(model.sureRows, hasLength(1));
  });

  test('it waits in the other company too', () async {
    await task('co', 'Billing portal');
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    model.show(companyId: 'nw', day: _day);
    await settle();
    expect(alsoFor(model.rows.single), ['Mine']);
    expect(model.sureRows, isEmpty);
  });

  test('one sure before an end was moved is not kept from the other '
      'company', () async {
    await task('co', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    model.resize(model.rows.single, end: _at(9, 45));
    await settle();
    expect(model.sureRows, hasLength(1));
    await task('nw', 'Billing portal');
    await db.activityRecordsDao.insertAll([
      _rec(_at(12), _at(12, 30), 'logo.ai'),
    ]);
    await settle(300);
    expect(model.sureRows, isEmpty);
  });

  test('a few minutes in common, or a place this user may not make, is not '
      'between the two', () async {
    await task('co', 'Billing portal');
    await task('nw', 'Gamma site');
    await show([
      _rec(_at(9), _at(10), 'Billing portal v2'),
      _rec(_at(10), _at(11), 'Gamma site v2'),
    ]);
    expect(model.sureRows, hasLength(1));
    expect(line(), [('Northwind Studio', 60)]);
  });

  test('Approve all waits for the look at the other companies, and leaves '
      'what it finds', () async {
    await task('co', 'Billing portal');
    await task('co', 'Alpha site');
    await task('nw', 'Billing portal');
    final held = gate = Completer<void>();
    await show([
      _rec(_at(9), _at(10), 'Billing portal v2'),
      _rec(_at(11), _at(12), 'Alpha site v2'),
    ]);
    expect(model.sureRows, hasLength(2), reason: 'not looked yet');
    final approving = model.approve(model.sureRows, unseen: true);
    await settle();
    expect(model.approving, isTrue);
    held.complete();
    expect((await approving)!.outcome.approved.single.spans, [
      (start: _at(11), end: _at(12)),
    ]);
    expect(alsoFor(model.rows.single), ['Northwind Studio']);
    // The user's word on that one is enough.
    expect((await model.approve(model.rows))!.outcome.approved, hasLength(1));
  });

  for (final closed in [false, true]) {
    test(
      'and does so for its own day once ${closed ? 'the view is closed' : 'another day is shown'}',
      () async {
        final mine = await task('co', 'Billing portal');
        await task('nw', 'Billing portal');
        final held = gate = Completer<void>();
        await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
        final approving = model.approve(model.sureRows, unseen: true);
        await settle();
        if (closed) {
          model.dispose();
        } else {
          model.show(companyId: 'co', day: _day.addDays(-1));
        }
        held.complete();
        expect(await approving, isNull);
        final now = await tasks.watchAllActive(companyId: 'co').first;
        expect(now.singleWhere((t) => t.id == mine.id).timeLog, isEmpty);
        if (closed) model = build();
      },
    );
  }

  test('a look that fails holds nothing up', () async {
    await task('co', 'Billing portal');
    final failing = gate = Completer<void>()..completeError(StateError('disk'));
    failing.future.ignore();
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(
      (await model.approve(model.rows, unseen: true))!.outcome.approved,
      hasLength(1),
    );
  });

  test('what this company is sure of too, approved here, is '
      "nobody's", () async {
    await task('co', 'Billing portal');
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    // Dealt with here, it is nobody's.
    await model.approve(model.rows);
    expect(line(), isEmpty);
    await settle();
    expect(line(), isEmpty);
  });

  test('a draft the user placed here stays, and is not said', () async {
    // Theirs only once the user has placed it.
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    final mine = await task('co', 'Support');
    model.assign(model.rows.single, ExistingTaskDestination(mine.id));
    await task('nw', 'Billing portal');
    await db.activityRecordsDao.insertAll([
      _rec(_at(12), _at(12, 30), 'Billing portal v2'),
    ]);
    await settle(300);
    expect(line(), [('Northwind Studio', 30)]);
    expect(starts(), [_at(9)]);
    expect(model.rows.single.chosen, isTrue);
  });

  test('time dealt with since is not said, before the next '
      'look', () async {
    every = const Duration(minutes: 5);
    await task('nw', 'Billing portal');
    await show([
      _rec(_at(9), _at(10), 'Billing portal v2'),
      _rec(_at(13), _at(14), 'logo.ai'),
    ]);
    expect(line(), [('Northwind Studio', 60)]);
    final before = looks;
    void deal(DateTime a, DateTime b) => handled.value = HandledTime.decode(
      handled.value,
    ).plus(_day, [(start: a, end: b)]).encode();
    deal(_at(9), _at(9, 40));
    await settle();
    expect(line(), [('Northwind Studio', 20)]);
    deal(_at(9, 40), _at(9, 57));
    await settle();
    expect(line(), isEmpty, reason: 'three minutes are no draft');
    expect(looks, before);
  });

  test('logged here in part, the rest is this company\'s to draft', () async {
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(line(), [('Northwind Studio', 60)]);
    final mine = await task('co', 'Support', [
      TimeEntry(start: _at(9), stop: _at(9, 40)),
    ]);
    await settle();
    expect(model.rows.single.destination, ExistingTaskDestination(mine.id));
    expect(line(), isEmpty);
  });

  test('the day never waits for it, nor fails with it', () async {
    await task('nw', 'Billing portal');
    gate = Completer();
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(model.loaded, isTrue);
    expect(starts(), [_at(9)]);
    expect(line(), isEmpty);
    gate!.completeError(StateError('disk'));
    await settle();
    expect(model.failed, isFalse);
    expect(starts(), [_at(9)]);
    // The next one finds it.
    gate = null;
    await db.activityRecordsDao.insertAll([_rec(_at(13), _at(14), 'logo.ai')]);
    await settle();
    expect(line(), [('Northwind Studio', 60)]);
  });

  test('it is worked out at most every so often, and rests once nothing '
      'changes', () async {
    every = const Duration(milliseconds: 400);
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(looks, 1);
    for (var i = 0; i < 4; i++) {
      await db.activityRecordsDao.insertAll([
        _rec(_at(13, i * 10), _at(13, i * 10 + 10), 'Billing portal v2'),
      ]);
      await settle(20);
    }
    expect(looks, 1);
    await settle(900);
    expect(line(), [('Northwind Studio', 100)]);
    final rested = looks;
    expect(rested, lessThanOrEqualTo(3));
    await settle(900);
    expect(looks, rested);
  });

  test('an answer for a day no longer shown is let go', () async {
    await task('nw', 'Billing portal');
    gate = Completer();
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    model.show(companyId: 'co', day: const Date(2027, 3, 17));
    await settle();
    var said = false;
    void hear() => said |= line().isNotEmpty;
    model.addListener(hear);
    gate!.complete();
    gate = null;
    await settle();
    expect(line(), isEmpty);
    expect(said, isFalse, reason: 'not for a moment either');
    model.removeListener(hear);
    model.show(companyId: 'co', day: _day);
    await settle();
    expect(line(), [('Northwind Studio', 60)]);
  });

  test('shown from the other company it is a draft there', () async {
    await task('nw', 'Billing portal');
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Billing portal v2'),
    ]);
    model = build()..show(companyId: 'nw', day: _day);
    await settle();
    expect(model.rows.single.sure, isTrue);
    expect(line(), isEmpty);
  });
}
