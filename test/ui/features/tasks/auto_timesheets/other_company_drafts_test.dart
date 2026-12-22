import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/handled_time.dart';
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
  late int looks;
  late Duration every;

  /// Held, the look at the other companies waits; failed, it fails.
  Completer<void>? gate;
  late TimesheetDraftsModel model;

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
    watchTasks: (companyId, _) => tasks.watchAllActive(companyId: companyId),
    loadClients: (_) async => const [
      TimesheetClient(id: 'acme', name: 'Acme Corp'),
    ],
    loadProjects: (_) async => const [],
    resolveTaskId: tasks.resolveId,
    others: OtherCompanyDrafts(
      companies: () => [
        (id: 'co', name: 'Mine', mayCreate: true),
        (id: 'nw', name: 'Northwind Studio', mayCreate: mayCreate),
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
      loadClients: (id) async => [
        if (id == 'nw') const TimesheetClient(id: 'globex', name: 'Globex'),
      ],
      loadProjects: (_) async => const [],
    ),
    othersEvery: every,
    recordEvery: Duration.zero,
    now: () => _at(18),
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db: db, api: _NoApi());
    learning = ValueNotifier('');
    handled = ValueNotifier('');
    mayCreate = true;
    looks = 0;
    every = const Duration(milliseconds: 30);
    gate = null;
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

  test('what this company is sure of too is approved here, not said', () async {
    await task('co', 'Billing portal');
    await task('nw', 'Billing portal');
    await show([_rec(_at(9), _at(10), 'Billing portal v2')]);
    expect(model.rows.single.sure, isTrue);
    expect(line(), isEmpty);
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
