import 'dart:async';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/draft_approval_queue.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/logged_here.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

class _NoApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _day = Date(2027, 3, 16);

/// Local times: a draft belongs to a local day.
DateTime _at(int h, [int m = 0]) => DateTime(2027, 3, 16, h, m).toUtc();

ActivityRecord _rec(DateTime a, DateTime b, String title, [String? app]) =>
    ActivityRecord(
      appId: app ?? 'com.figma.Desktop',
      appName: 'Figma',
      title: title,
      start: a,
      end: b,
      gaps: const [],
    );

/// Holds the reading of the past.
class _Records extends ActivityRecordsDao {
  _Records(super.db, this.onRetained);
  final Future<void> Function() onRetained;

  @override
  Future<List<ActivityRecord>> retained({required String companyId}) async {
    final rows = await super.retained(companyId: companyId);
    await onRetained();
    return rows;
  }
}

/// docs/automatic-timesheets.md § The day's drafts are worked out, never
/// stored.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late ValueNotifier<String> learning;
  late ValueNotifier<String> handled;
  late DateTime clock;
  late List<TimeSpan> elsewhere;
  late List<MaybeLogged> maybe;
  late List<TimesheetClient> clients;
  late StreamController<void> named;
  late ValueNotifier<String> loggedHere;
  late ValueNotifier<int> calendar;
  late List<DeviceEvent> events;
  late TimesheetDraftsModel model;

  /// Held, a drafting pass or an approval waits in its reads.
  Completer<void>? gate;

  /// How the server rounds.
  var rounding = TaskRounding.none;

  /// Held, the past is still being read.
  Completer<void>? past;

  /// The server's answer to a fetch of tasks, and what was asked of it.
  Future<void> Function()? server;
  late List<(String, DateTime)> fetched;

  /// Whether the test disposed of the model itself.
  late bool closed;

  /// Who is signed in.
  late String who;
  late DraftApprovalQueue queue;

  /// How long an approval waits for the tasks. Long, or a busy machine ends a
  /// wait the test means to end itself; [lessPatient] where running out is the
  /// point.
  late Duration patience;

  /// The tasks of a company still loading.
  StreamController<List<Task>>? late;

  TimesheetDraftsModel build() => TimesheetDraftsModel(
    records: _Records(db, () async => past?.future),
    approvals: TimesheetApprovals(
      tasks: tasks,
      firstStatusId: (_) async => 's1',
      rounding: (_, _) async => rounding,
    ),
    learning: learning,
    setLearning: (v) async => learning.value = v,
    handled: handled,
    setHandled: (v) async => handled.value = v,
    watchTasks: (companyId, since) =>
        late?.stream ?? tasks.watchAllActive(companyId: companyId),
    loadClients: (_) async => [
      const TimesheetClient(
        id: 'acme',
        name: 'Acme Corp',
        domains: {'acme.com'},
      ),
      ...clients,
    ],
    loadProjects: (_) async => const [],
    refreshTasks: (companyId, since) async {
      fetched.add((companyId, since));
      await server?.call();
    },
    identity: () => who,
    queue: queue,
    refreshWait: patience,
    meetings: calendar,
    loggedHere: loggedHere,
    meetingEvents: (_) => events,
    resolveTaskId: tasks.resolveId,
    tasksById: (companyId, ids) =>
        tasks.getByIds(companyId: companyId, ids: ids),
    namesChanged: named.stream,
    namesEvery: Duration.zero,
    loadLoggedElsewhere: (_, _) async {
      await gate?.future;
      return LoggedOnOthers(ours: elsewhere, maybe: maybe);
    },
    recordEvery: Duration.zero,
    now: () => clock,
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db: db, api: _NoApi());
    learning = ValueNotifier('');
    handled = ValueNotifier('');
    clock = _at(18);
    elsewhere = [];
    maybe = [];
    clients = [];
    named = StreamController.broadcast();
    loggedHere = ValueNotifier('');
    calendar = ValueNotifier(0);
    events = [];
    gate = null;
    rounding = TaskRounding.none;
    late = null;
    past = null;
    server = null;
    fetched = [];
    closed = false;
    who = 'sam';
    queue = DraftApprovalQueue();
    patience = const Duration(seconds: 20);
    model = build();
  });
  tearDown(() async {
    if (!closed) model.dispose();
    await db.close();
  });

  void lessPatient(int milliseconds) {
    model.dispose();
    patience = Duration(milliseconds: milliseconds);
    model = build();
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  Future<Task> homepage() async => (await tasks.create(
    companyId: 'co',
    draft: emptyTask().copyWith(
      description: 'Homepage redesign',
      clientId: 'acme',
      timeLog: [TimeEntry(start: _at(12), stop: _at(13))],
    ),
  )).entity;

  Future<void> show() async {
    model.show(companyId: 'co', day: _day);
    await settle();
  }

  test('the record becomes drafts, live, and logged time never one', () async {
    final task = await homepage();
    await show();
    expect(model.loaded, isTrue);
    expect(model.rows, isEmpty);
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(12), _at(13), 'Homepage redesign v3'),
    ]);
    await settle();
    final row = model.rows.single;
    expect(row.destination, ExistingTaskDestination(task.id));
    expect((row.spans.single.start, row.length.inMinutes), (_at(9), 60));
  });

  test('approving empties the list; Undo brings the draft back', () async {
    final task = await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
    ]);
    await show();
    final done = await model.approve(model.rows);
    await settle();
    expect(done!.outcome.approved, hasLength(1));
    expect(model.rows, isEmpty);
    expect(await model.undo(done), isTrue);
    await settle();
    expect(model.rows.single.destination, ExistingTaskDestination(task.id));
  });

  test('a client made while the drafts are up is matched', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Globex brochure.pdf'),
    ]);
    await show();
    expect(model.rows.single.destination, isNull);
    clients = const [TimesheetClient(id: 'globex', name: 'Globex')];
    named.add(null);
    await settle();
    await settle();
    expect(
      (model.rows.single.destination! as NewTaskDestination).clientId,
      'globex',
    );
  });

  group('approved time comes back', () {
    /// The task as it is once [log] is all the server has, or not a task.
    Future<void> landed(String id, List<TimeEntry> log, {bool gone = false}) =>
        db.customUpdate(
          'UPDATE tasks SET is_dirty = 0, is_deleted = ?, '
          "payload = json_set(payload, '\$.time_log', ?) WHERE id = ?",
          variables: [
            Variable.withBool(gone),
            Variable.withString(TimeEntry.encodeLog(log)),
            Variable.withString(id),
          ],
          updates: {db.tasks},
        );

    Future<Task> approved() async {
      final task = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
      ]);
      await show();
      expect((await model.approve(model.rows))!.outcome.approved, hasLength(1));
      await settle();
      expect(model.rows, isEmpty);
      return task;
    }

    test('once its save was discarded, and not while it waits', () async {
      final task = await approved();
      calendar.value++;
      await settle();
      expect(model.rows, isEmpty, reason: 'on its way');
      // Nor while the user's own change of it waits.
      final saved = (await tasks.getByIds(
        companyId: 'co',
        ids: [task.id],
      )).single;
      await tasks.save(
        companyId: 'co',
        task: saved.copyWith(timeLog: const []),
      );
      await settle();
      expect(HandledTime.decode(handled.value).near(_day), hasLength(1));
      await landed(task.id, const []);
      await settle();
      await settle();
      expect(model.rows.single.length.inMinutes, 60);
      expect(HandledTime.decode(handled.value).near(_day), isEmpty);
      expect(model.sureRows, isEmpty);
    });

    test('to be checked, as its entry may only have been moved', () async {
      final task = await approved();
      await landed(task.id, [TimeEntry(start: _at(14), stop: _at(15))]);
      await settle();
      await settle();
      final row = model.rows.single;
      expect(row.maybeLogged?.spans, [(start: _at(9), end: _at(10))]);
      expect(row.maybeLogged?.task, 'Homepage redesign');
      expect(model.sureRows, isEmpty);
      // Picked, it is logged again.
      model.assign(row, row.destination!);
      expect(model.sureRows, hasLength(1));
      expect((await model.approve(model.rows))!.outcome.refused, isEmpty);
    });

    test('for the one entry of several that is gone', () async {
      final task = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(15), _at(16), 'Homepage redesign v3'),
      ]);
      await show();
      expect((await model.approve(model.rows))!.outcome.approved, hasLength(2));
      await landed(task.id, [TimeEntry(start: _at(9), stop: _at(10))]);
      await settle();
      await settle();
      expect(model.rows.single.spans, [(start: _at(15), end: _at(16))]);
      expect(model.sureRows, isEmpty);
      final marks = HandledTime.decode(handled.value).approvedOn(_day);
      expect(
        [for (final m in marks) (m.lost, m.spans.single.start)],
        [(false, _at(9)), (true, _at(15))],
      );
    });

    test('not for a task that is only not on this device', () async {
      final task = await approved();
      await db.customUpdate(
        "UPDATE tasks SET id = 'real', is_dirty = 0 WHERE id = ?",
        variables: [Variable.withString(task.id)],
        updates: {db.tasks},
      );
      handled.value = handled.value.replaceAll(task.id, 'elsewhere');
      calendar.value++;
      await settle();
      await settle();
      expect(model.rows, isEmpty);
      final left = HandledTime.decode(handled.value);
      expect(left.near(_day), hasLength(1));
      expect(left.approvedOn(_day).single.lost, isFalse);
    });

    test('once its task was deleted', () async {
      final task = await approved();
      await landed(task.id, [
        TimeEntry(start: _at(9), stop: _at(10)),
      ], gone: true);
      await settle();
      await settle();
      expect(model.rows.single.length.inMinutes, 60);
      expect(model.sureRows, isEmpty);
    });

    test('and not where the server has it, a little shorter', () async {
      final task = await approved();
      await landed(task.id, [TimeEntry(start: _at(9), stop: _at(9, 45))]);
      await settle();
      await settle();
      expect(model.rows, isEmpty);
    });
  });

  test('a resized draft is approved as resized, and a break inside it '
      'stays', () async {
    await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(9, 30), 'Homepage redesign v3'),
      _rec(_at(9, 34), _at(10), 'Homepage redesign v3'),
    ]);
    await show();
    model.resize(model.rows.single, start: _at(9, 15), end: _at(10, 30));
    const minutes = 15 + 56;
    expect(model.rows.single.length.inMinutes, minutes);
    model.resize(model.rows.single, start: _at(10), end: _at(9));
    expect(model.rows.single.length.inMinutes, minutes, reason: 'backwards');
    final done = await model.approve(model.rows);
    expect(
      [for (final e in done!.outcome.changes.single.entries) (e.start, e.stop)],
      [(_at(9, 15), _at(9, 30)), (_at(9, 34), _at(10, 30))],
    );
  });

  MaybeLogged entry(DateTime start, DateTime end, {String client = 'acme'}) =>
      MaybeLogged(
        span: (start: start, end: end),
        task: 'Front desk',
        clientId: client,
        here: false,
      );

  test('time that may be logged already on a task nobody has is to check, '
      'until the user picks a place for it', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Acme Corp logo.ai'),
      _rec(_at(12), _at(13), 'Acme Corp logo.ai'),
    ]);
    await show();
    expect(model.sureRows, hasLength(2));
    maybe = [entry(_at(9), _at(10)), entry(_at(12), _at(13), client: 'globex')];
    // Something was logged here.
    loggedHere.value = 'x';
    await settle();
    expect(model.rows.first.maybeLogged?.task, 'Front desk');
    expect(model.rows.last.maybeLogged, isNull, reason: 'another client');
    expect(model.sureRows.single.key, model.rows.last.key);
    final row = model.rows.first;
    model.assign(row, row.destination!);
    expect(model.rows.first.maybeLogged, isNull);
    expect(model.sureRows, hasLength(2));
    expect((await model.approve(model.rows))!.outcome.refused, isEmpty);
  });

  test('time that turns out to be on such a task while approving is not '
      'logged, unless the user picked the place', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Acme Corp logo.ai'),
      _rec(_at(12), _at(13), 'Acme Corp logo.ai'),
    ]);
    await show();
    model.assign(model.rows.last, model.rows.last.destination!);
    // The tasks known are too old to go by.
    clock = clock.add(const Duration(minutes: 2));
    server = () async =>
        maybe = [entry(_at(9), _at(10)), entry(_at(12), _at(13))];
    final done = await model.approve(model.rows);
    expect(
      [for (final r in done!.outcome.refused) r.draft.spans.single.start],
      [_at(9)],
    );
    await settle();
    expect(model.rows.single.maybeLogged, isNotNull);
  });

  test('time entered here on a colleague\'s task is said of a draft that '
      'needs a place too; Already logged leaves out that part only', () async {
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(12), 'Untitled')]);
    await show();
    expect(model.rows.single.sure, isFalse);
    maybe = [
      MaybeLogged(
        span: (start: _at(9), end: _at(9, 30)),
        task: 'Front desk',
        clientId: 'globex',
        here: true,
      ),
    ];
    loggedHere.value = 'x';
    await settle();
    final row = model.rows.single;
    expect(row.maybeLogged?.spans, [(start: _at(9), end: _at(9, 30))]);
    final undo = await model.markLogged(row);
    await settle();
    expect(model.rows.single.spans, [(start: _at(9, 30), end: _at(12))]);
    expect(model.rows.single.maybeLogged, isNull);
    await undo();
    await settle();
    expect(model.rows.single.length.inMinutes, 180);
  });

  test('a resize whose time has since been logged gives way to what is '
      'left', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo_v4.ai'),
    ]);
    await show();
    model.resize(model.rows.single, start: _at(9, 30), end: _at(10, 30));
    elsewhere = [(start: _at(9, 30), end: _at(10, 30))];
    calendar.value++;
    await settle();
    final left = model.rows.single.spans.single;
    expect((left.start, left.end), (_at(9), _at(9, 30)));
  });

  group('a placed draft stays as placed when approving another one teaches '
      'what its document is', () {
    const elsewhereTo = NewTaskDestination(clientId: '', name: 'Other');

    /// Approves the draft starting at [start] onto a task, not to be learned.
    Future<void> approveOnto(String taskId, DateTime start) async {
      final row = model.rows.firstWhere((r) => r.spans.first.start == start);
      model
        ..assign(row, ExistingTaskDestination(taskId))
        ..setRemember(row, false);
      await settle();
      await model.approve([
        model.rows.firstWhere((r) => r.spans.first.start == start),
      ]);
      await settle();
      expect(learning.value, isEmpty);
    }

    test('no part of it leaves', () async {
      final a = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'logo.ai'),
        _rec(_at(14), _at(14, 24), 'Scratch'),
        _rec(_at(14, 24), _at(14, 40), 'logo.ai'),
      ]);
      await show();
      model.assign(model.rows.last, elsewhereTo);
      await settle();
      await approveOnto(a.id, _at(9));
      final row = model.rows.single;
      expect((row.length.inMinutes, row.destination), (40, elsewhereTo));
    });

    test('it does not join its neighbour', () async {
      final a = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'Homepage redesign v3'),
        _rec(_at(9, 30), _at(10), 'logo.ai'),
        _rec(_at(15), _at(15, 30), 'logo.ai'),
      ]);
      await show();
      model.assign(model.rows[1], elsewhereTo);
      await settle();
      await approveOnto(a.id, _at(15));
      expect(
        [for (final r in model.rows) (r.length.inMinutes, r.destination)],
        [(30, ExistingTaskDestination(a.id)), (30, elsewhereTo)],
      );
    });
  });

  test('the half of a split left alone is not sure for what it is hardly '
      'about, though approving the other half teaches it', () async {
    final a = await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(14), _at(14, 36), 'Scratch'),
      _rec(_at(14, 36), _at(15), 'Inbox', 'com.apple.mail'),
    ]);
    await show();
    expect(model.split(model.rows.single, _at(14, 30)), isTrue);
    await settle();
    model
      ..assign(model.rows.first, ExistingTaskDestination(a.id))
      ..setRemember(model.rows.first, false);
    await settle();
    await model.approve([model.rows.first]);
    await settle();
    final row = model.rows.single;
    expect(row.length.inMinutes, 30);
    expect(row.draft.destination, ExistingTaskDestination(a.id));
    expect(model.sureRows, isEmpty);
  });

  group('Undo puts back what was said', () {
    const elsewhereTo = NewTaskDestination(clientId: '', name: 'Other');

    for (final way in ['an approval', 'Not work']) {
      test('$way: the place, once only, the ends', () async {
        await homepage();
        await db.activityRecordsDao.insertAll([
          _rec(_at(9), _at(10), 'Homepage redesign v3'),
        ]);
        await show();
        model
          ..assign(model.rows.single, elsewhereTo)
          ..resize(model.rows.single, start: _at(9), end: _at(9, 50))
          ..setRemember(model.rows.single, false);
        await settle();
        if (way == 'Not work') {
          final undo = await model.markNotWork(model.rows);
          await settle();
          expect(model.rows.where((r) => r.chosen), isEmpty);
          await undo();
        } else {
          final done = await model.approve(model.rows);
          await settle();
          expect(model.rows.where((r) => r.chosen), isEmpty);
          expect(await model.undo(done!), isTrue);
        }
        await settle();
        final row = model.rows.single;
        expect((row.destination, row.chosen), (elsewhereTo, true));
        expect(row.remember, isFalse);
        expect(row.spans.single, (start: _at(9), end: _at(9, 50)));
      });
    }

    test('half of a split comes back whole', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 3), 'Homepage redesign v3'),
        _rec(_at(9, 3), _at(9, 7), 'Inbox', 'com.apple.mail'),
        _rec(_at(9, 7), _at(9, 30), 'Homepage redesign v3'),
      ]);
      await show();
      expect(model.split(model.rows.single, _at(9, 7)), isTrue);
      await settle();
      final done = await model.approve([model.rows.first]);
      await settle();
      expect(await model.undo(done!), isTrue);
      await settle();
      expect([for (final r in model.rows) r.length.inMinutes], [7, 23]);
    });

    test('and forgets none of it in a pass that still finds the time '
        'logged', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      model.assign(model.rows.single, elsewhereTo);
      await settle();
      final undo = await model.markNotWork(model.rows);
      elsewhere = [(start: _at(9), end: _at(10))];
      await undo();
      await settle();
      expect(model.rows, isEmpty);
      elsewhere = [];
      calendar.value++;
      await settle();
      expect(model.rows.single.destination, elsewhereTo);
    });
  });

  test('picked again after its start was logged, a draft keeps that start if '
      'the entry goes, and shares its key with none', () async {
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
    await show();
    const to = NewTaskDestination(clientId: 'acme', name: 'Other');
    model.assign(model.rows.single, to);
    elsewhere = [(start: _at(9), end: _at(9, 20))];
    calendar.value++;
    await settle();
    model.assign(model.rows.single, to);
    elsewhere = [];
    calendar.value++;
    await settle();
    final row = model.rows.single;
    expect((row.length.inMinutes, row.destination), (60, to));
  });

  test('a resized draft does not take back time logged since', () async {
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
    await show();
    model.resize(model.rows.single, start: _at(9), end: _at(10, 30));
    elsewhere = [(start: _at(9), end: _at(9, 20))];
    calendar.value++;
    await settle();
    expect(model.rows.single.spans.single, (
      start: _at(9, 20),
      end: _at(10, 30),
    ));
  });

  group('merging', () {
    const other = NewTaskDestination(clientId: 'acme', name: 'Other');

    /// 9:00 to 10:00 sure, then 10:00 to 10:30 and 11:00 to 11:20 matched by
    /// nothing, and 12:00 to 12:20 sure again.
    Future<void> four() async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(10), _at(10, 30), 'Inbox', 'com.apple.mail'),
        _rec(_at(11), _at(11, 20), 'General', 'com.slack'),
        _rec(_at(14), _at(14, 20), 'Homepage redesign v3'),
      ]);
      await show();
      expect(model.rows, hasLength(4));
    }

    test('makes one draft that holds every minute, whatever comes '
        'after', () async {
      await four();
      final [_, b, c, _] = model.rows;
      model
        ..tick(b)
        ..tick(c);
      expect(model.merge(model.tickedRows), isTrue);
      expect(model.tickedRows, isEmpty);
      expect(model.opened, b.key);
      for (var i = 0; i < 2; i++) {
        calendar.value++;
        await settle();
        expect(model.rows, hasLength(3));
        expect(model.rows[1].spans, [
          (start: _at(10), end: _at(10, 30)),
          (start: _at(11), end: _at(11, 20)),
        ]);
      }
      model.assign(model.rows[1], other);
      final done = await model.approve([model.rows[1]]);
      expect(done!.outcome.changes.single.entries, hasLength(2));
      expect(await model.undo(done), isTrue);
      await settle();
      expect(model.rows[1].destination, other);
      expect(model.split(model.rows[1], _at(10, 40)), isTrue);
      await settle();
      expect(model.rows, hasLength(4));
    });

    test('is for drafts next to each other, with no end moved '
        'between', () async {
      await four();
      final rows = model.rows;
      bool may(List<int> i) =>
          model.mayMerge([for (final x in i) model.rows[x]]);
      expect(may([0]), isFalse);
      expect(may([0, 2]), isFalse);
      expect(model.merge([rows[0], rows[2]]), isFalse);
      expect(may([2, 1]), isTrue);
      expect(may([0, 1, 2]), isTrue);
      expect(may([2, 3]), isFalse, reason: '12 to 1 is logged');
      elsewhere = [(start: _at(10, 40), end: _at(10, 50))];
      calendar.value++;
      await settle();
      expect(may([1, 2]), isFalse);
      elsewhere = [];
      calendar.value++;
      await settle();
      model.resize(rows[1], start: _at(10, 5));
      expect(may([1, 2]), isTrue, reason: 'an outer end');
      expect(may([0, 1]), isFalse);
      model.resize(rows[2], end: _at(11, 10));
      expect(may([1, 2]), isTrue);
      expect(may([2, 3]), isFalse);
      expect(model.merge([model.rows[1], model.rows[2]]), isTrue);
      await settle();
      expect(
        (model.rows[1].spans.first.start, model.rows[1].spans.last.end),
        (_at(10, 5), _at(11, 10)),
      );
    });

    test('goes where the longest placed one was put, for once if any '
        'was', () async {
      await four();
      const third = NewTaskDestination(clientId: 'acme', name: 'Third');
      model
        ..assign(model.rows[1], other)
        ..assign(model.rows[2], third)
        ..setRemember(model.rows[2], true);
      expect(model.merge(model.rows.sublist(1, 3)), isTrue);
      await settle();
      final row = model.rows[1];
      expect((row.destination, row.chosen, row.remember), (other, true, false));
    });

    test('of drafts all sure of one place stays sure; of others it is '
        'matched as a whole', () async {
      await four();
      final sure = model.rows.first.destination;
      expect(model.split(model.rows.first, _at(9, 30)), isTrue);
      await settle();
      expect(model.merge(model.rows.sublist(0, 2)), isTrue);
      await settle();
      expect(
        (model.rows.first.sure, model.rows.first.destination),
        (true, sure),
      );
      expect(model.rows.first.length.inMinutes, 60);
      expect(model.merge(model.rows.sublist(0, 2)), isTrue);
      await settle();
      expect(model.rows.first.length.inMinutes, 90);
      expect(model.rows.first.sure, isFalse);
    });

    test('teaches where it goes only when all of it was put '
        'there', () async {
      await four();
      model
        ..assign(model.rows[1], other)
        ..assign(model.rows[2], other);
      expect(model.merge(model.rows.sublist(1, 3)), isTrue);
      await settle();
      expect(model.rows[1].remember, isTrue);
      expect(model.merge(model.rows.sublist(0, 2)), isTrue);
      await settle();
      final row = model.rows.first;
      expect((row.destination, row.remember), (other, false));
    });

    test('takes in none that is being dealt with', () async {
      await four();
      final [_, b, c, _] = model.rows;
      final marking = model.markNotWork([b]);
      expect(model.accepts(b), isFalse);
      expect(model.mayMerge([model.rows.first, c]), isFalse);
      await marking;
      await settle();
      expect(model.mayMerge([model.rows[0], model.rows[1]]), isFalse);
    });

    test('is tried again when the pass after it fails', () async {
      await four();
      final [_, b, c, _] = model.rows;
      gate = Completer()..completeError(StateError('disk'));
      gate!.future.ignore();
      expect(model.merge([b, c]), isTrue);
      await settle();
      expect(model.rows, hasLength(4));
      expect(model.accepts(b), isFalse);
      gate = null;
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await settle();
      expect(model.rows, hasLength(3));
      expect(model.accepts(model.rows[1]), isTrue);
    });

    test('that no pass can finish offers Try again', () async {
      await four();
      final [_, b, c, _] = model.rows;
      gate = Completer()..completeError(StateError('disk'));
      gate!.future.ignore();
      expect(model.merge([b, c]), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 3300));
      expect(model.failed, isTrue);
      gate = null;
      model.retry();
      await settle();
      expect(model.failed, isFalse);
      expect(model.rows, hasLength(3));
      expect(model.accepts(model.rows[1]), isTrue);
    });

    test('takes in no time a rule leaves out', () async {
      learning.value = const TimesheetLearningStore({})
          .withCompany(
            'co',
            const TimesheetLearning(
              rules: [
                TimesheetRule(id: 'r', appId: 'com.spotify', notWork: true),
              ],
            ),
          )
          .encode();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'a.ai'),
        _rec(_at(9, 30), _at(9, 50), 'Jazz', 'com.spotify'),
        _rec(_at(9, 50), _at(10, 30), 'b.ai'),
        _rec(_at(11), _at(11, 30), 'c.ai'),
      ]);
      await show();
      expect(model.rows, hasLength(3));
      expect(model.mayMerge(model.rows.sublist(0, 2)), isFalse);
      expect(model.mayMerge(model.rows.sublist(1)), isTrue);
    });

    test('of drafts sure of one place stays sure of a stretch', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
      ]);
      await show();
      final sure = model.rows.single.destination;
      expect(model.split(model.rows.single, _at(9, 30)), isTrue);
      await settle();
      model.resize(model.rows.last, end: _at(10, 20));
      await db.activityRecordsDao.insertAll([
        _rec(_at(10), _at(10, 20), 'General', 'com.slack'),
      ]);
      await settle();
      expect(model.merge(model.rows), isTrue);
      await settle();
      final row = model.rows.single;
      expect(row.length.inMinutes, 80);
      expect(row.draft.confidence, DraftConfidence.check);
      expect((row.sure, row.chosen, row.destination), (true, false, sure));
    });

    test('leaves a break that a moved end never fills', () async {
      await four();
      final [_, b, c, _] = model.rows;
      expect(model.merge([b, c]), isTrue);
      await settle();
      List<(DateTime, DateTime)> spans() => [
        for (final s in model.rows[1].spans) (s.start, s.end),
      ];
      model.resize(model.rows[1], end: _at(10, 45));
      expect(spans(), [(_at(10), _at(10, 30))]);
      expect(model.lengthWith(model.rows[1], end: _at(10, 45)).inMinutes, 30);
      model.nudgeEnd(model.rows[1], 15);
      expect(spans(), [(_at(10), _at(10, 30)), (_at(11), _at(11, 15))]);
      model.resize(model.rows[1], start: _at(10, 45), end: _at(11, 50));
      expect(spans(), [(_at(11), _at(11, 50))]);
    });

    test('or a split leaves the old drafts deaf until the new ones '
        'show', () async {
      await four();
      final [a, b, c, _] = model.rows;
      expect(model.merge([b, c]), isTrue);
      model
        ..resize(model.rows[2], end: _at(11, 10))
        ..assign(model.rows[2], other)
        ..tick(model.rows[1]);
      expect(await model.approve([model.rows[2]]), isNull);
      expect(model.split(a, _at(9, 30)), isTrue);
      model.resize(model.rows.first, end: _at(9, 50));
      await settle();
      expect(
        [for (final r in model.rows) r.length.inMinutes],
        [30, 30, 50, 20],
      );
      expect([for (final r in model.rows) r.chosen], everyElement(isFalse));
      model.assign(model.rows[2], other);
      expect(model.rows[2].chosen, isTrue);
    });

    test('assigning several to one new task makes one task', () async {
      await four();
      final rows = model.rows.sublist(1, 3);
      model.tick(rows.first);
      model.assignAll(
        rows,
        const NewTaskDestination(clientId: 'acme', name: ''),
      );
      expect(model.tickedRows, isEmpty);
      await settle();
      expect(model.rows.sublist(1, 3).map((r) => r.remember), [false, false]);
      // The user can still have one remembered.
      model.setRemember(model.rows[1], true);
      expect(model.rows[1].remember, isTrue);
      model.setRemember(model.rows[1], false);
      final before = learning.value;
      final done = await model.approve(model.rows.sublist(1, 3));
      expect(done!.outcome.changes, hasLength(1));
      expect(done.outcome.changes.single.entries, hasLength(2));
      expect(learning.value, before, reason: 'nothing learned unseen');
    });

    test('ticks go with their drafts, their day, and an open one', () async {
      await four();
      model
        ..open(model.rows.first.key)
        ..tick(model.rows[0])
        ..tick(model.rows[1]);
      expect(model.opened, isNull);
      final undo = await model.markNotWork([model.rows[0]]);
      await settle();
      expect(model.tickedRows, hasLength(1));
      await undo();
      await settle();
      expect(model.tickedRows, hasLength(1));
      expect(model.opened, isNull);
      model.open(model.rows[1].key);
      await model.markNotWork([model.rows[1]]);
      expect(model.opened, isNull);
      await settle();
      model.tick(model.rows.first);
      model.open(model.rows.first.key);
      expect(model.tickedRows, isEmpty);
      model.tick(model.rows.first);
      model
        ..show(companyId: 'co', day: const Date(2027, 3, 17))
        ..show(companyId: 'co', day: _day);
      await settle();
      expect(model.rows, hasLength(3));
      expect(model.tickedRows, isEmpty);
    });
  });

  group('a moved end', () {
    List<(DateTime, DateTime)> shown() => [
      for (final r in model.rows) (r.spans.first.start, r.spans.last.end),
    ];

    for (final m in [2, 5, 8]) {
      test('split at 10:0$m, in what its end was stretched over', () async {
        await db.activityRecordsDao.insertAll([
          _rec(_at(9), _at(10), 'logo.ai'),
        ]);
        const to = NewTaskDestination(clientId: 'acme', name: 'Other');
        await show();
        model
          ..assign(model.rows.single, to)
          ..resize(model.rows.single, end: _at(10, 14));
        await db.activityRecordsDao.insertAll([
          _rec(_at(10), _at(10, 4), 'Inbox', 'com.apple.mail'),
          _rec(_at(10, 4), _at(10, 14), 'General', 'com.slack'),
        ]);
        await settle();
        expect(model.rows.single.length.inMinutes, 74);
        expect(model.split(model.rows.single, _at(10, m)), isTrue);
        await settle();
        expect(shown(), [(_at(9), _at(10, m)), (_at(10, m), _at(10, 14))]);
        expect(
          [for (final r in model.rows) (r.destination, r.length.inMinutes)],
          [(to, 60 + m), (to, 14 - m)],
        );
        final done = await model.approve(model.rows);
        expect(done!.outcome.refused, isEmpty);
      });
    }

    for (final m in [51, 55]) {
      test('split at 9:$m, in what its start was stretched over', () async {
        await db.activityRecordsDao.insertAll([
          _rec(_at(10), _at(11), 'logo.ai'),
        ]);
        const to = NewTaskDestination(clientId: 'acme', name: 'Other');
        await show();
        model
          ..assign(model.rows.single, to)
          ..resize(model.rows.single, start: _at(9, 44));
        await db.activityRecordsDao.insertAll([
          _rec(_at(9, 44), _at(9, 50), 'Inbox', 'com.apple.mail'),
          _rec(_at(9, 50), _at(10), 'General', 'com.slack'),
        ]);
        await settle();
        expect(model.split(model.rows.single, _at(9, m)), isTrue);
        for (var i = 0; i < 2; i++) {
          calendar.value++;
          await settle();
          expect(shown(), [(_at(9, 44), _at(9, m)), (_at(9, m), _at(11))]);
          expect([for (final r in model.rows) r.destination], [to, to]);
        }
      });
    }

    test('stops at another draft stretched over what was cut off '
        'it', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(10), _at(11), 'Inbox', 'com.apple.mail'),
      ]);
      await show();
      expect(model.rows, hasLength(2));
      model.resize(model.rows.first, end: _at(9, 45));
      model.resize(model.rows.last, start: _at(9, 45));
      await settle();
      model.resize(model.rows.first, end: _at(10));
      await settle();
      expect(shown(), [(_at(9), _at(9, 45)), (_at(9, 45), _at(11))]);
    });

    test('goes on past an entry inside the draft, step by step', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      const to = NewTaskDestination(clientId: 'acme', name: 'Other');
      model.assign(model.rows.single, to);
      elsewhere = [(start: _at(9, 20), end: _at(9, 40))];
      calendar.value++;
      await settle();
      model.resize(model.rows.single, end: _at(9, 30));
      expect(model.rows.single.spans.last.end, _at(9, 20));
      model.nudgeEnd(model.rows.single, 15);
      expect(model.rows.single.spans, [
        (start: _at(9), end: _at(9, 20)),
        (start: _at(9, 40), end: _at(9, 50)),
      ]);
      model.nudgeEnd(model.rows.single, -15);
      expect(model.rows.single.spans.last.end, _at(9, 20));
    });

    test('leaves a sure draft sure of its place, and an Undo '
        'too', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
      ]);
      await show();
      final to = model.rows.single.destination;
      expect(model.rows.single.sure, isTrue);
      model.resize(model.rows.single, end: _at(10, 20));
      await db.activityRecordsDao.insertAll([
        _rec(_at(10), _at(10, 20), 'General', 'com.slack'),
      ]);
      await settle();
      DraftConfidence engines() => model.rows.single.draft.confidence;
      expect(engines(), DraftConfidence.check, reason: 'or it proves nothing');
      expect(
        (model.rows.single.sure, model.rows.single.destination),
        (true, to),
      );
      expect(model.rows.single.chosen, isFalse, reason: 'teaches nothing');
      final undo = await model.markNotWork(model.rows);
      await settle();
      await undo();
      await settle();
      expect(
        (model.rows.single.sure, model.rows.single.destination),
        (true, to),
      );
      // Each half of a split speaks for itself.
      expect(model.split(model.rows.single, _at(10, 10)), isTrue);
      await settle();
      expect([for (final r in model.rows) r.sure], [false, false]);
    });

    test('takes what is recorded up to it, so no minute is drafted '
        'twice', () async {
      clock = _at(10, 4);
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
        _rec(_at(10), _at(10, 3), 'Inbox', 'com.apple.mail'),
      ]);
      await show();
      model.resize(model.rows.single, end: _at(10, 4));
      clock = _at(10, 30);
      await db.activityRecordsDao.insertAll([
        _rec(_at(10, 3), _at(10, 30), 'Inbox', 'com.apple.mail'),
      ]);
      await settle();
      expect(
        [for (final r in model.rows) r.spans.single],
        [
          (start: _at(9), end: _at(10, 4)),
          (start: _at(10, 4), end: _at(10, 30)),
        ],
      );
      // Moved back in, it gives that time up again.
      model.resize(model.rows.first, end: _at(10));
      await settle();
      expect(model.rows.last.spans.single.start, _at(10));
    });

    test('takes in all it was moved over, whatever is recorded there '
        'later', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      model.resize(model.rows.single, end: _at(10, 40));
      await db.activityRecordsDao.insertAll([
        _rec(_at(10, 10), _at(10, 20), 'Inbox', 'com.apple.mail'),
      ]);
      await settle();
      expect(model.rows.single.spans, [(start: _at(9), end: _at(10, 40))]);
    });

    test('never lands on time logged inside the draft', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      model.assign(
        model.rows.single,
        const NewTaskDestination(clientId: 'acme', name: 'Other'),
      );
      elsewhere = [(start: _at(9, 20), end: _at(9, 40))];
      calendar.value++;
      await settle();
      expect(model.rows.single.length.inMinutes, 40);
      model.resize(model.rows.single, start: _at(9, 30));
      expect(model.rows.single.spans, [(start: _at(9, 40), end: _at(10))]);
      expect(model.lengthWith(model.rows.single, start: _at(9)).inMinutes, 40);
      model.resize(model.rows.single, start: _at(9));
      expect(
        model.rows.single.length.inMinutes,
        40,
        reason: 'as it said it would be',
      );
      model.resize(model.rows.single, end: _at(9, 30));
      expect(model.rows.single.spans, [(start: _at(9), end: _at(9, 20))]);
      await settle();
      final done = await model.approve(model.rows);
      expect(done!.outcome.refused, isEmpty);
    });

    test('leaves the other where the draft has it', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      const to = NewTaskDestination(clientId: 'acme', name: 'Other');
      model.assign(model.rows.single, to);
      elsewhere = [(start: _at(9), end: _at(9, 20))];
      calendar.value++;
      await settle();
      model.resize(model.rows.single, end: _at(9, 45));
      elsewhere = [];
      calendar.value++;
      await settle();
      expect(model.rows.single.spans.single, (start: _at(9), end: _at(9, 45)));
    });

    test('at the start leaves the end where the draft has it', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      const to = NewTaskDestination(clientId: 'acme', name: 'Other');
      model.assign(model.rows.single, to);
      elsewhere = [(start: _at(9, 40), end: _at(10))];
      calendar.value++;
      await settle();
      model.resize(model.rows.single, start: _at(9, 15));
      elsewhere = [];
      calendar.value++;
      await settle();
      expect(model.rows.single.spans.single, (start: _at(9, 15), end: _at(10)));
    });
  });

  test('a stretch made before an Undo is drafted again gives way to what it '
      'brings back', () async {
    final task = await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(10), _at(11), 'x.ai'),
    ]);
    await show();
    model.resize(model.rows.last, end: _at(10, 57));
    final done = await model.approve([
      model.rows.last.on(ExistingTaskDestination(task.id)),
    ]);
    await settle();
    expect(model.rows.single.spans.single.end, _at(10));
    gate = Completer();
    expect(await model.undo(done!), isTrue);
    model.resize(model.rows.first, end: _at(10, 20));
    gate!.complete();
    gate = null;
    await settle();
    expect(
      [for (final r in model.rows) (r.spans.first.start, r.spans.last.end)],
      [(_at(9), _at(10)), (_at(10), _at(10, 57))],
    );
  });

  group('with task rounding on', () {
    setUp(() => rounding = const TaskRounding(seconds: 900, up: true));

    /// Acme's Homepage 9:00-9:50, then ten minutes of something else.
    Future<Task> beside() async {
      final task = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 50), 'Homepage redesign v2'),
        _rec(_at(9, 50), _at(10), 'logo_v4.ai', 'com.illustrator'),
      ]);
      await show();
      expect(model.rows, hasLength(2));
      return task;
    }

    /// As it comes back from the server.
    Future<void> sync(String id) async {
      final task = (await tasks.getByIds(companyId: 'co', ids: [id])).single;
      await db.transaction(() async {
        await tasks.save(
          companyId: 'co',
          task: task.copyWith(
            timeLog: [for (final e in task.timeLog) rounding.stored(e)],
          ),
        );
        await db.customUpdate(
          'UPDATE tasks SET is_dirty = 0',
          updates: {db.tasks},
        );
      });
      await settle();
    }

    test('time the server rounds an approved entry up over is still there to '
        'review, and an Undo forgets it', () async {
      final task = await beside();
      final done = (await model.approve([model.rows.first]))!;
      expect(done.outcome.approved, hasLength(1));
      await sync(task.id);
      final left = model.rows.single;
      expect(left.spans.single, (start: _at(9, 50), end: _at(10)));
      // Nor does that teach that it is the entry's.
      expect(left.settled, isFalse);
      expect(left.draft.candidates, isEmpty);
      expect(HandledTime.decode(handled.value).roundedUp, hasLength(1));
      // It can be approved too, to another task.
      const other = NewTaskDestination(clientId: 'acme', name: 'Logo');
      final second = await model.approve([left.on(other)]);
      expect(second!.outcome.refused, isEmpty);
      expect(await model.undo(second), isTrue);
      expect(await model.undo(done), isTrue);
      expect(HandledTime.decode(handled.value).roundedUp, isEmpty);
      expect(handled.value, isEmpty);
    });

    test('what the rounding joined into an entry comes back, to be checked, '
        'once that entry is on another task', () async {
      final task = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'Homepage redesign v1'),
        _rec(_at(9, 37), _at(10), 'Homepage redesign v1'),
        _rec(_at(10, 8), _at(10, 15), 'Homepage redesign v1'),
        _rec(_at(15), _at(16), 'Homepage redesign v1'),
      ]);
      await show();
      await model.approve(model.rows);
      final saved = (await tasks.getByIds(
        companyId: 'co',
        ids: [task.id],
      )).single;
      bool first(TimeEntry e) => e.start!.isAtSameMomentAs(_at(9));
      await tasks.create(
        companyId: 'co',
        draft: emptyTask().copyWith(
          description: 'Other',
          clientId: 'acme',
          timeLog: [...saved.timeLog.where(first)],
        ),
      );
      await tasks.save(
        companyId: 'co',
        task: saved.copyWith(
          timeLog: [
            for (final e in saved.timeLog)
              if (!first(e)) e,
          ],
        ),
      );
      await db.customUpdate(
        'UPDATE tasks SET is_dirty = 0',
        updates: {db.tasks},
      );
      await settle();
      await settle();
      // The entry is over the first two; the last was billed in it.
      expect(model.rows.single.spans, [(start: _at(10, 8), end: _at(10, 15))]);
      expect(model.sureRows, isEmpty);
    });

    test('pieces the rounding joined into one entry stay dealt with once it '
        'is saved', () async {
      final task = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'Homepage redesign v1'),
        _rec(_at(9, 37), _at(10), 'Homepage redesign v1'),
        _rec(_at(10, 8), _at(10, 15), 'Homepage redesign v1'),
      ]);
      await show();
      final done = await model.approve(model.rows);
      expect(done!.outcome.refused, isEmpty);
      // The premise: what is saved ends before the last piece.
      expect(
        done.outcome.changes.single.entries.last.stop!.isAfter(_at(10, 8)),
        isFalse,
      );
      await sync(task.id);
      await settle();
      expect(model.rows, isEmpty);
      expect(await model.undo(done), isTrue);
      expect(HandledTime.decode(handled.value).approvedOn(_day), isEmpty);
    });

    test('an approved entry rounded up past now is not a booking whose time '
        'is free', () async {
      clock = _at(10, 3);
      final task = (await tasks.create(
        companyId: 'co',
        draft: emptyTask().copyWith(
          description: 'Homepage redesign',
          clientId: 'acme',
          dueDate: _day,
          timeLog: [TimeEntry(start: _at(8), stop: _at(8, 30))],
        ),
      )).entity;
      await db.activityRecordsDao.insertAll([
        _rec(_at(9, 20), _at(10, 2), 'Homepage redesign v2'),
      ]);
      await show();
      final done = await model.approve(model.rows);
      expect(done!.outcome.approved, hasLength(1));
      await sync(task.id);
      await settle();
      expect(model.rows, isEmpty);
      expect(
        HandledTime.decode(handled.value).approvedOn(_day).single.lost,
        isFalse,
      );
    });

    test('an approved entry the user then stretches is as long as they say, '
        'and its mark goes', () async {
      final task = await beside();
      await model.approve([model.rows.first]);
      await sync(task.id);
      expect(model.rows, hasLength(1));
      final now = (await tasks.getByIds(
        companyId: 'co',
        ids: [task.id],
      )).single;
      await tasks.save(
        companyId: 'co',
        task: now.copyWith(
          timeLog: [
            for (final e in now.timeLog)
              e.start!.isAtSameMomentAs(_at(9))
                  ? e.copyWith(stop: _at(10, 5))
                  : e,
          ],
        ),
      );
      await settle();
      expect(model.rows, isEmpty);
      final kept = HandledTime.decode(handled.value);
      expect(kept.roundedUp, isEmpty);
      expect(kept.on(_day), [(start: _at(9), end: _at(9, 50))]);
    });

    test('two drafts are not joined over a third the user has yet to see, '
        'though the user left the day while the approval waited', () async {
      final task = await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
        _rec(_at(10), _at(10, 12), 'logo_v4.ai', 'com.illustrator'),
        _rec(_at(10, 12), _at(11), 'Homepage redesign v2'),
      ]);
      await show();
      final ours = [
        for (final r in model.rows)
          if (r.destination == ExistingTaskDestination(task.id)) r,
      ];
      expect(ours.expand((r) => r.spans), hasLength(2));
      clock = clock.add(const Duration(minutes: 2));
      final held = Completer<void>();
      server = () => held.future;
      final approving = model.approve(ours);
      model.show(companyId: 'co', day: _day.addDays(1));
      held.complete();
      final done = await approving;
      expect(done!.outcome.saved, [
        (start: _at(9), end: _at(10)),
        (start: _at(10, 12), end: _at(11)),
      ]);
    });
  });

  group('a day is reviewed', () {
    Future<DateTime?> review([Date day = _day]) =>
        db.activityRecordsDao.reviewedAt(companyId: 'co', day: day);

    test('once its last draft is approved or marked, not before, and an Undo '
        'of either takes it back', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
        _rec(_at(14), _at(15), 'logo.ai'),
      ]);
      await show();
      expect(model.mayFinish, isTrue);
      final done = await model.approve([model.rows.first]);
      await settle();
      expect((model.rows.length, model.reviewed), (1, false));
      expect(await review(), isNull);
      final undo = await model.markNotWork(model.rows);
      await settle();
      expect((model.reviewed, model.mayFinish), (true, false));
      // Today's is of what was read.
      expect(await review(), _at(15));
      await undo();
      await settle();
      expect((model.rows.length, model.reviewed), (1, false));
      expect(await review(), isNull);
      await model.markNotWork(model.rows);
      await settle();
      expect(await review(), isNotNull);
      await model.undo(done!);
      await settle();
      expect(await review(), isNull);
      expect(model.reviewed, isFalse);
    });

    test('not while a part of the approved draft is left', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
      ]);
      await show();
      model.resize(model.rows.single, end: _at(9, 30));
      await model.approve(model.rows);
      await settle();
      expect(model.rows, hasLength(1));
      expect((await review(), model.reviewed), (null, false));
    });

    test('not for a moment while a pass is still to find that part', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
        _rec(_at(14), _at(15), 'Homepage redesign v2'),
      ]);
      await show();
      var said = false;
      model.addListener(() => said |= model.reviewed);
      final [first, second] = model.rows;
      model.resize(second, end: _at(14, 30));
      await settle();
      await model.approve([first]);
      // Its pass ends while this one is being approved.
      await model.approve([model.rows.single]);
      await settle();
      expect(model.rows, hasLength(1));
      expect((said, await review()), (false, null));
    });

    test('never by being looked at, nor by being logged by hand', () async {
      await db.activityRecordsDao.insertAll([
        _rec(_at(12), _at(13), 'Homepage redesign v2'),
      ]);
      await homepage();
      await show();
      expect(model.rows, isEmpty);
      expect((await review(), model.reviewed), (null, false));
      // Today says nothing yet; a past day can be done with.
      expect(model.mayFinish, isFalse);
      clock = clock.add(const Duration(days: 1));
      expect((model.mayFinish, model.hasSomething), (true, true));
    });

    test('by hand, its drafts staying; no longer once more is '
        'recorded', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      await model.finishDay();
      await settle();
      expect((model.reviewed, model.rows.length), (true, 1));
      await model.takeBackReview('co', _day);
      await settle();
      expect((await review(), model.reviewed), (null, false));
      expect(model.mayFinish, isTrue);
      await model.finishDay();
      await db.activityRecordsDao.insertAll([
        _rec(_at(16), _at(17), 'notes.txt'),
      ]);
      await settle();
      expect((model.reviewed, model.mayFinish), (false, true));
    });

    test('a past one when it is said, so its record lasts the week', () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      clock = clock.add(const Duration(days: 3));
      await show();
      await model.finishDay();
      expect(await review(), clock);
    });
  });

  group('an approval waits for the latest tasks', () {
    /// Logged on the web while another company was open here.
    Future<void> loggedOnTheWeb() => tasks.create(
      companyId: 'co',
      draft: emptyTask().copyWith(
        description: 'From the web',
        timeLog: [TimeEntry(start: _at(9), stop: _at(10))],
      ),
    );
    Future<List<TimeSpan>> logged() async => loggedSpansOf(
      await tasks.watchAllActive(companyId: 'co').first,
      now: clock,
    );

    test('and logs nothing they already hold', () async {
      await homepage();
      final answer = Completer<void>();
      server = () async {
        await answer.future;
        await loggedOnTheWeb();
      };
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
      ]);
      await show();
      expect(model.rows, hasLength(1));
      final approving = model.approve(model.rows);
      await settle();
      expect(await logged(), hasLength(1), reason: 'only what was there');
      answer.complete();
      final done = await approving;
      expect(done!.outcome.approved, isEmpty);
      expect(
        done.outcome.refused.single.why,
        TimeLogReplaceResult.changedElsewhere,
      );
      expect(await logged(), hasLength(2));
      expect(model.mayBeStale, isFalse);
    });

    test('but goes on, and says so, offline or when they are late', () async {
      lessPatient(60);
      await homepage();
      server = () async => throw StateError('offline');
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
        _rec(_at(14), _at(15), 'Homepage redesign v2'),
      ]);
      await show();
      expect(model.mayBeStale, isTrue);
      expect(
        (await model.approve([model.rows.first]))!.outcome.approved,
        hasLength(1),
      );

      final never = Completer<void>();
      server = () => never.future;
      await settle();
      expect(
        (await model.approve([model.rows.first]))!.outcome.approved,
        hasLength(1),
      );
      expect(model.mayBeStale, isTrue);
      never.complete();
      await settle();
      expect(model.mayBeStale, isFalse);
    });

    group('time that arrives after an approval went on without it', () {
      Future<void> logElsewhere() async {
        await tasks.create(
          companyId: 'co',
          draft: emptyTask().copyWith(
            description: 'Logged on the web',
            // On the same second, which Time check takes for typed hours.
            timeLog: [TimeEntry(start: _at(9), stop: _at(9, 30))],
          ),
        );
        await settle();
      }

      Future<DraftsApproved> approved({required bool offline}) async {
        await homepage();
        if (offline) server = () async => throw StateError('offline');
        await db.activityRecordsDao.insertAll([
          _rec(_at(9), _at(10), 'Homepage redesign v2'),
        ]);
        await show();
        final done = (await model.approve(model.rows))!;
        expect(done.outcome.approved, hasLength(1));
        await settle();
        expect(model.loggedTwice, isEmpty);
        return done;
      }

      test('is named, until dismissed', () async {
        await approved(offline: true);
        await logElsewhere();
        expect(model.loggedTwice, [(start: _at(9), end: _at(9, 30))]);
        model.dismissLoggedTwice();
        await settle();
        expect(model.loggedTwice, isEmpty);
      });

      test('or until the approval is undone', () async {
        final done = await approved(offline: true);
        await logElsewhere();
        expect(model.loggedTwice, hasLength(1));
        expect(await model.undo(done), isTrue);
        await settle();
        expect(model.loggedTwice, isEmpty);
      });

      test('nor for the same time approved again once they were', () async {
        final done = await approved(offline: true);
        expect(await model.undo(done), isTrue);
        await settle();
        server = null;
        expect(
          (await model.approve(model.rows))!.outcome.approved,
          hasLength(1),
        );
        expect(model.mayBeStale, isFalse);
        await logElsewhere();
        expect(model.loggedTwice, isEmpty);
      });

      test('is not looked for where the tasks were up to date', () async {
        await approved(offline: false);
        await logElsewhere();
        expect(model.loggedTwice, isEmpty);
      });
    });

    test(
      'and says so when the wait runs out over tasks known before',
      () async {
        lessPatient(60);
        await homepage();
        await db.activityRecordsDao.insertAll([
          _rec(_at(9), _at(10), 'Homepage redesign v2'),
        ]);
        await show();
        expect(model.mayBeStale, isFalse);
        clock = clock.add(const Duration(minutes: 2));
        final never = Completer<void>();
        server = () => never.future;
        expect(
          (await model.approve(model.rows))!.outcome.approved,
          hasLength(1),
        );
        expect(model.mayBeStale, isTrue);
        never.complete();
        await settle();
      },
    );

    test(
      'and what it could not check stays said until a fetch works',
      () async {
        await homepage();
        await db.activityRecordsDao.insertAll([
          _rec(_at(9), _at(10), 'Homepage redesign v2'),
        ]);
        await show();
        clock = clock.add(const Duration(minutes: 2));
        server = () async => throw StateError('offline');
        expect(
          (await model.approve(model.rows))!.outcome.approved,
          hasLength(1),
        );
        model.show(companyId: 'co', day: _day.addDays(-1));
        await settle();
        expect(model.mayBeStale, isTrue);
        server = null;
        model.show(companyId: 'co', day: _day);
        await settle();
        expect(model.mayBeStale, isFalse);
      },
    );

    test('and logs nothing, and says so, once another company is shown; '
        'what is shown then waits for nothing', () async {
      lessPatient(600);
      await homepage();
      final never = Completer<void>();
      server = () => never.future;
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
      ]);
      await show();
      final failed = expectLater(model.approve(model.rows), throwsStateError);
      await settle();
      server = null;
      model.show(companyId: 'other', day: _day);
      await settle();
      expect(model.approving, isFalse, reason: 'not when its wait runs out');
      await failed;
      expect(await logged(), hasLength(1));
      // The time it would have waited is not held against this company.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(model.mayBeStale, isFalse);
    });

    test('and an Undo of another does not wait for them', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
        _rec(_at(14), _at(15), 'Homepage redesign v2'),
      ]);
      await show();
      final done = (await model.approve([model.rows.first]))!;
      await settle();
      clock = clock.add(const Duration(minutes: 2));
      final answer = Completer<void>();
      server = () => answer.future;
      final approving = model.approve([model.rows.single]);
      await settle();
      expect(model.approving, isTrue);
      expect(
        await model.undo(done).timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(model.approving, isTrue);
      answer.complete();
      expect((await approving)!.outcome.approved, hasLength(1));
    });

    test('and logs what was approved once the view is closed', () async {
      await homepage();
      final answer = Completer<void>();
      server = () => answer.future;
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
      ]);
      await show();
      final approving = model.approve(model.rows);
      await settle();
      model.dispose();
      closed = true;
      answer.complete();
      expect((await approving)!.outcome.approved, hasLength(1));
      expect(await logged(), hasLength(2));
    });

    test('and writes nothing once somebody else is signed in, the view open '
        'or closed', () async {
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'logo.ai'),
        _rec(_at(14), _at(15), 'notes.txt'),
      ]);
      await show();
      const to = NewTaskDestination(clientId: 'acme', name: 'Logo');
      for (final close in [false, true]) {
        final answer = Completer<void>();
        server = () => answer.future;
        clock = clock.add(const Duration(minutes: 2));
        who = 'sam';
        final row = model.rows.first;
        model.assign(row, to);
        final failed = expectLater(
          model.approve([model.rows.first]),
          throwsStateError,
        );
        await settle();
        who = 'alex';
        if (close) {
          model.dispose();
          closed = true;
        }
        answer.complete();
        await failed;
        expect(await logged(), isEmpty);
        expect(handled.value, isEmpty);
      }
    });

    test('and a view opened again does not offer it meanwhile, but does '
        'when it failed', () async {
      await homepage();
      final answer = Completer<void>();
      server = () => answer.future;
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
      ]);
      await show();
      final failed = expectLater(model.approve(model.rows), throwsStateError);
      await settle();
      model.dispose();
      model = build()..show(companyId: 'co', day: _day);
      await settle();
      expect(model.rows, isEmpty);
      who = 'alex';
      answer.complete();
      await failed;
      expect(model.rows, hasLength(1));
    });

    test('and holds back nothing else, nor offers the draft again', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
        _rec(_at(14), _at(15), 'Homepage redesign v2'),
      ]);
      await show();
      final first = await model.approve([model.rows.last]);
      final answer = Completer<void>();
      server = () => answer.future;
      clock = clock.add(const Duration(minutes: 2));
      model.show(companyId: 'co', day: _day.addDays(1));
      model.show(companyId: 'co', day: _day);
      await settle();
      final approving = model.approve([model.rows.single]);
      expect(await model.undo(first!), isTrue);
      expect(answer.isCompleted, isFalse);
      // Away and back while it waits.
      model.show(companyId: 'co', day: _day.addDays(1));
      model.show(companyId: 'co', day: _day);
      await settle();
      expect([for (final r in model.rows) r.spans.single.start], [_at(14)]);
      answer.complete();
      expect((await approving)!.outcome.approved, hasLength(1));
    });

    test('that nobody asks for before the switch is over', () async {
      model.show(companyId: 'co', day: _day);
      expect(fetched, isEmpty);
      await settle();
      expect(fetched, hasLength(1));
    });

    test('never asked again where it is too much, but for a later day; nor '
        'for a day too old to hold drafts', () async {
      await homepage();
      server = () async {
        if (fetched.last.$2.isBefore(DateTime(2027, 3))) {
          throw TooManyWorkedTasksException(_at(0));
        }
      };
      await show();
      expect(fetched, hasLength(1));
      final old = _day.addDays(-20);
      model.show(companyId: 'co', day: old);
      await settle();
      expect(model.mayBeStale, isTrue);
      expect(fetched, hasLength(2));
      // Today was read, and is still known.
      model.show(companyId: 'co', day: _day);
      await settle();
      expect(model.mayBeStale, isFalse);
      model.show(companyId: 'co', day: old);
      await settle();
      expect(model.mayBeStale, isTrue);
      expect(fetched, hasLength(2));
      // Less far back than what was too much.
      model.show(companyId: 'co', day: _day.addDays(-8));
      await settle();
      expect(fetched, hasLength(3));
      expect(model.mayBeStale, isFalse);

      model.show(companyId: 'other', day: _day.addDays(-91));
      await settle();
      expect(fetched, hasLength(3));
    });

    test('never asked again where it is refused', () async {
      server = () async => throw PermissionDeniedException('No');
      await show();
      clock = clock.add(const Duration(hours: 1));
      model.show(companyId: 'co', day: _day.addDays(-1));
      await settle();
      expect(fetched, hasLength(1));
      expect(model.mayBeStale, isTrue);
    });

    test('fetched once for ten minutes and a week back, and again for a '
        'company switched to', () async {
      await homepage();
      await show();
      expect(fetched, [('co', DateTime(2027, 3, 9))]);
      model.show(companyId: 'co', day: _day.addDays(-3));
      await settle();
      model.show(companyId: 'co', day: _day);
      await settle();
      expect(fetched, hasLength(1));
      model.show(companyId: 'co', day: _day.addDays(-9));
      await settle();
      expect(fetched.last, ('co', DateTime(2027, 2, 28)));

      model.show(companyId: 'co', day: _day);
      await settle();
      expect(fetched, hasLength(2));
      // Good enough to show a day by for ten minutes, to approve by for one.
      clock = clock.add(const Duration(minutes: 2));
      model.show(companyId: 'co', day: _day.addDays(-1));
      model.show(companyId: 'co', day: _day);
      await settle();
      expect(fetched, hasLength(2));
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v2'),
      ]);
      await settle();
      await model.approve(model.rows);
      expect(fetched, hasLength(3));

      model.show(companyId: 'other', day: _day);
      await settle();
      model.show(companyId: 'co', day: _day);
      await settle();
      expect([for (final f in fetched.skip(3)) f.$1], ['other', 'co']);
    });
  });

  test('a deletion as a pass ends leaves nothing of it for the next', () async {
    final yesterday = _day.addDays(-1);
    DateTime then(int h) =>
        DateTime(yesterday.year, yesterday.month, yesterday.day, h).toUtc();
    await tasks.create(
      companyId: 'co',
      draft: emptyTask().copyWith(
        description: 'Retainer',
        timeLog: [TimeEntry(start: then(9), stop: then(10))],
      ),
    );
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'x.ai')]);
    // The deletion at every microtask in turn: one falls just before the end.
    for (var n = 0; n <= 20; n++) {
      await db.activityRecordsDao.insertAll([_rec(then(9), then(10), 'x.ai')]);
      final held = gate = Completer();
      model.show(companyId: 'co', day: yesterday);
      model.show(companyId: 'co', day: _day);
      await settle();
      // Nothing but the count below may start another pass.
      await db.customStatement('DELETE FROM activity_records WHERE day = ?', [
        yesterday.toIso(),
      ]);
      gate = null;
      held.complete();
      for (var i = 0; i < n; i++) {
        await null;
      }
      model.records.deletions.value++;
      await settle();
      expect(model.rows.single.destination, isNull, reason: 'after $n');
    }
  });

  test('what was deleted no longer places new time, even read a moment '
      'before', () async {
    // Matched by the past alone: yesterday's x.ai was logged to it.
    final yesterday = _day.addDays(-1);
    DateTime then(int h) =>
        DateTime(yesterday.year, yesterday.month, yesterday.day, h).toUtc();
    final task = (await tasks.create(
      companyId: 'co',
      draft: emptyTask().copyWith(
        description: 'Retainer',
        timeLog: [TimeEntry(start: then(9), stop: then(10))],
      ),
    )).entity;
    Future<void> work(int h) =>
        db.activityRecordsDao.insertAll([_rec(_at(h), _at(h + 1), 'x.ai')]);
    await db.activityRecordsDao.insertAll([_rec(then(9), then(10), 'x.ai')]);
    await work(9);
    await show();
    expect(model.rows.single.destination, ExistingTaskDestination(task.id));

    await model.records.deleteAllActivity();
    await work(11);
    await settle();
    expect(model.rows.single.destination, isNull);

    // A pass that read the past and still waits puts nothing back.
    await db.activityRecordsDao.insertAll([_rec(then(9), then(10), 'x.ai')]);
    final held = past = Completer();
    model.show(companyId: 'co', day: yesterday);
    model.show(companyId: 'co', day: _day);
    await settle();
    past = null;
    await model.records.deleteAllOfApp('com.figma.Desktop');
    held.complete();
    await work(13);
    await settle();
    expect(model.rows.single.destination, isNull);
  });

  test('an Undo does not take back what was said since about time that came '
      'back', () async {
    const first = NewTaskDestination(clientId: 'acme', name: 'First');
    const second = NewTaskDestination(clientId: 'acme', name: 'Second');
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
    await show();
    model.assign(model.rows.single, first);
    elsewhere = [(start: _at(9), end: _at(9, 20))];
    calendar.value++;
    await settle();
    final undo = await model.markNotWork(model.rows);
    elsewhere = [];
    calendar.value++;
    await settle();
    model.assign(model.rows.single, second);
    await settle();
    await undo();
    await settle();
    expect(
      [
        for (final r in model.rows)
          if (r.chosen) r.destination,
      ],
      [second],
    );
  });

  test(
    'what the pointer was on is forgotten with its row and its day',
    () async {
      await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
      await show();
      model.light(key: model.rows.single.key);
      await model.markNotWork(model.rows);
      expect(model.lit.value.key, isNull);
      model
        ..light(sure: true)
        ..show(companyId: 'co', day: const Date(2027, 3, 17));
      expect(model.lit.value.sure, isFalse);
    },
  );

  test('an end goes as far as what is logged, dealt with or drafted beside it, '
      'the day and now', () async {
    clock = _at(17);
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo.ai'),
      _rec(_at(12), _at(13), 'logo.ai'),
      _rec(_at(15), _at(16), 'logo.ai'),
    ]);
    elsewhere = [(start: _at(11), end: _at(11, 30))];
    await show();
    TimeSpan room(int i) => model.roomOf(model.rows[i]);
    expect(room(0), (start: DateTime(2027, 3, 16).toUtc(), end: _at(11)));
    expect(room(1), (start: _at(11, 30), end: _at(15)));
    expect(room(2), (start: _at(13), end: _at(17)));
    await model.markNotWork([model.rows[1]]);
    await settle();
    expect(room(1), (start: _at(13), end: _at(17)));
    model.resize(model.rows[1], start: _at(6), end: _at(23));
    expect(model.rows[1].spans.single, (start: _at(13), end: _at(17)));
    model.resize(model.rows[1], end: _at(13, 4));
    expect(model.rows[1].spans.single.end, _at(17), reason: 'none left');
    model.resize(model.rows[1], start: _at(15, 58), end: _at(16, 2));
    expect(model.rows[1].spans.single.end, _at(17), reason: 'too short');
  });

  test('a new task keeps the name it had when it was picked', () async {
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
    await show();
    model.assign(
      model.rows.single,
      const NewTaskDestination(clientId: 'acme', name: ''),
    );
    await settle();
    final name = (model.rows.single.destination! as NewTaskDestination).name;
    expect(name, isNotEmpty);
    elsewhere = [(start: _at(9), end: _at(9, 40))];
    await db.activityRecordsDao.insertAll([
      _rec(_at(9, 35), _at(9, 59), 'Acme Corp plan', 'com.apple.mail'),
    ]);
    calendar.value++;
    await settle();
    expect((model.rows.single.destination! as NewTaskDestination).name, name);
  });

  test('a placed draft whose start has since been logged keeps its '
      'place', () async {
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'logo.ai')]);
    await show();
    const to = NewTaskDestination(clientId: 'acme', name: 'Other');
    final stale = model.rows.single;
    model.assign(stale, to);
    elsewhere = [(start: _at(9), end: _at(9, 20))];
    calendar.value++;
    await settle();
    final row = model.rows.single;
    expect((row.length.inMinutes, row.destination), (40, to));
    expect(model.split(stale, _at(9, 30)), isNull, reason: 'not as it was');
  });

  group('a split', () {
    /// 9:00 to 9:20 and 9:24 to 9:50 on the task, a glance at Mail between.
    Future<void> glance() async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 20), 'Homepage redesign v3'),
        _rec(_at(9, 20), _at(9, 24), 'Inbox', 'com.apple.mail'),
        _rec(_at(9, 24), _at(9, 50), 'Homepage redesign v3'),
      ]);
      await show();
      expect(model.rows.single.length.inMinutes, 50);
    }

    for (final m in [15, 20, 22, 24, 40]) {
      test('at 9:$m keeps every minute and the place picked, though the glance '
          'was only absorbed', () async {
        await glance();
        const to = NewTaskDestination(clientId: 'acme', name: 'Other');
        model
          ..assign(model.rows.single, to)
          ..setRemember(model.rows.single, false);
        await settle();
        expect(model.split(model.rows.single, _at(9, m)), isTrue);
        await settle();
        expect(
          [for (final r in model.rows) (r.spans.first.start, r.spans.last.end)],
          [(_at(9), _at(9, m)), (_at(9, m), _at(9, 50))],
        );
        expect([for (final r in model.rows) r.length.inMinutes], [m, 50 - m]);
        for (final r in model.rows) {
          expect((r.destination, r.chosen, r.remember), (to, true, false));
        }
        // What the user then says of one half moves nothing.
        model.assign(model.rows.first, to);
        calendar.value++;
        await settle();
        expect(model.rows, hasLength(2));
        expect(model.rows.last.chosen, isTrue);
      });
    }

    test('that would leave a piece too short to be a draft is refused, and '
        'changes nothing', () async {
      await glance();
      for (final m in [0, 4, 46, 50]) {
        expect(
          model.split(model.rows.single, _at(9, m)),
          isFalse,
          reason: '$m',
        );
      }
      await settle();
      expect(model.rows.single.length.inMinutes, 50);
    });

    test('of a resized draft splits what is shown', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Homepage redesign v3'),
      ]);
      await show();
      model.resize(model.rows.single, start: _at(9, 20), end: _at(10, 30));
      await settle();
      expect(model.split(model.rows.single, _at(9, 22)), isFalse);
      // 9:58 on is 32 minutes shown, but only two of them drafted.
      expect(model.split(model.rows.single, _at(9, 58)), isFalse);
      expect(model.split(model.rows.single, _at(9, 40)), isTrue);
      await settle();
      expect(
        [
          for (final r in model.rows)
            (r.spans.single.start, r.spans.single.end),
        ],
        [(_at(9, 20), _at(9, 40)), (_at(9, 40), _at(10, 30))],
      );
    });

    test('twice, then more recorded, leaves three as they were and the rest '
        'on its own', () async {
      await glance();
      expect(model.split(model.rows.single, _at(9, 22)), isTrue);
      await settle();
      expect(model.split(model.rows.last, _at(9, 35)), isTrue);
      await db.activityRecordsDao.insertAll([
        _rec(_at(9, 50), _at(10, 10), 'Homepage redesign v3'),
      ]);
      await settle();
      expect(
        [for (final r in model.rows) r.length.inMinutes],
        [22, 13, 15, 20],
      );
    });

    test('never brings back time a resize cut off', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'Homepage redesign v3'),
        _rec(_at(9, 34), _at(10), 'Homepage redesign v3'),
      ]);
      await show();
      model.resize(model.rows.single, start: _at(9), end: _at(9, 33));
      await settle();
      expect(model.split(model.rows.single, _at(9, 25)), isTrue);
      await settle();
      expect(
        [
          for (final r in model.rows)
            (r.spans.single.start, r.spans.single.end),
        ],
        [(_at(9), _at(9, 25)), (_at(9, 25), _at(9, 30))],
      );
    });

    test('in a break leaves the break out of both', () async {
      await homepage();
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(9, 30), 'Homepage redesign v3'),
        _rec(_at(9, 34), _at(10), 'Homepage redesign v3'),
      ]);
      await show();
      expect(model.split(model.rows.single, _at(9, 32)), isTrue);
      await settle();
      expect([for (final r in model.rows) r.length.inMinutes], [30, 26]);
    });

    test('of a row whose day is no longer shown says nothing', () async {
      await glance();
      final row = model.rows.single;
      model.show(companyId: 'co', day: const Date(2027, 3, 15));
      expect(model.split(row, _at(9, 20)), isNull);
    });
  });

  test('a picked place makes a draft ready, is learned on approval, and is '
      'unlearned by its Undo', () async {
    final task = await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo_v4.ai'),
    ]);
    await show();
    expect(model.sureRows, isEmpty);
    expect(await model.approve(model.rows), isNull);
    model.assign(model.rows.single, ExistingTaskDestination(task.id));
    expect(model.sureRows, hasLength(1));
    final done = await model.approve(model.rows);
    final learned = TimesheetLearningStore.decode(learning.value).of('co');
    expect(
      learned.learned.single.destination,
      ExistingTaskDestination(task.id),
    );
    expect(await model.undo(done!), isTrue);
    expect(
      TimesheetLearningStore.decode(learning.value).of('co').learned,
      isEmpty,
    );
  });

  test(
    'Not work leaves the day, keeps times only, and can be taken back',
    () async {
      await db.activityRecordsDao.insertAll([
        _rec(_at(9), _at(10), 'Holiday photos'),
      ]);
      await show();
      final undo = await model.markNotWork(model.rows);
      await settle();
      expect(model.rows, isEmpty);
      expect(handled.value, isNot(contains('Holiday')));
      expect(handled.value, isNot(contains('igma')));
      await undo();
      await settle();
      expect(model.rows, hasLength(1));
      expect(handled.value, '');
    },
  );

  test('a meeting is drafted for its client on a recorded day only, and is '
      'never stored', () async {
    events = [
      DeviceEvent(
        externalId: 'e1',
        calendarId: 'work',
        title: 'Kickoff call',
        start: _at(14),
        end: _at(15),
        attendeeEmails: const ['ann@acme.com'],
      ),
    ];
    await show();
    expect(model.rows, isEmpty, reason: 'nothing was recorded');
    expect(model.meetingKeys, isEmpty);
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(9, 30), 'Notes')]);
    await settle();
    final row = model.rows.singleWhere((r) => r.draft.start == _at(14));
    expect((row.destination! as NewTaskDestination).clientId, 'acme');
    final stored = await db.activityRecordsDao.retained(companyId: 'co');
    expect(stored.map((r) => r.event), [null]);
    final key = events.single.logKey;
    expect(model.meetingKeys, {key});
    await model.markNotWork([row]);
    await settle();
    expect(model.meetingKeys, {key}, reason: 'dealt with, not to log');
    events = [];
    calendar.value++;
    await settle();
    expect(model.rows, hasLength(1), reason: 'the switch went off');
    expect(model.meetingKeys, isEmpty);
  });

  test('a meeting approved while it is still on: the rest of it is drafted '
      'too', () async {
    events = [
      DeviceEvent(
        externalId: 'e1',
        calendarId: 'work',
        title: 'Kickoff call',
        start: _at(14),
        end: _at(15),
        attendeeEmails: const ['ann@acme.com'],
      ),
    ];
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(9, 30), 'Notes')]);
    clock = _at(14, 30);
    await show();
    final e = events.single;
    expect(model.handledPartOf(e, _day), isFalse);
    await model.approve([
      model.rows.singleWhere((r) => r.draft.start == _at(14)),
    ]);
    await settle();
    expect(model.handledPartOf(e, _day), isTrue);
    clock = _at(15, 30);
    calendar.value++;
    await settle();
    final rest = model.rows.singleWhere(
      (r) => !r.draft.start.isBefore(_at(14)),
    );
    expect((rest.draft.start, rest.draft.end), (_at(14, 30), _at(15)));
    // To the task its first half made: a meeting has one.
    final [made] = await tasks.watchAllActive(companyId: 'co').first;
    expect(rest.destination, ExistingTaskDestination(made.id));
    expect(made.clientId, 'acme');
  });

  test('while a meeting is being approved it is held from Meetings to log, and '
      'no other is', () async {
    DeviceEvent event(String id, int hour) => DeviceEvent(
      externalId: id,
      calendarId: 'work',
      title: id,
      start: _at(hour),
      end: _at(hour + 1),
      attendeeEmails: const ['ann@acme.com'],
    );
    final call = event('call', 14), review = event('review', 16);
    events = [call, review];
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(9, 30), 'Notes')]);
    await show();
    clock = clock.add(const Duration(minutes: 2));
    final held = Completer<void>();
    server = () => held.future;
    final approving = model.approve([
      model.rows.singleWhere((r) => r.draft.start == _at(14)),
    ]);
    await settle();
    expect(handled.value, isEmpty, reason: 'nothing is logged yet');
    expect(
      [for (final e in events) model.handledPartOf(e, _day)],
      [true, false],
    );
    held.complete();
    expect((await approving)!.outcome.approved, hasLength(1));
    await settle();
    expect(
      [for (final e in events) model.handledPartOf(e, _day)],
      [true, false],
    );
  });

  test('a meeting logged by hand in part is not offered whole while the rest '
      'of it is drafted', () async {
    events = [
      DeviceEvent(
        externalId: 'e1',
        calendarId: 'work',
        title: 'Kickoff call',
        start: _at(10),
        end: _at(11),
        attendeeEmails: const ['ann@acme.com'],
      ),
    ];
    final e = events.single;
    clock = _at(17);
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(9, 30), 'Notes')]);
    await show();
    elsewhere = [(start: _at(10), end: _at(10, 35))];
    calendar.value++;
    await settle();
    expect(model.meetingKeys, {e.logKey});
    elsewhere = [(start: _at(10), end: _at(11))];
    calendar.value++;
    await settle();
    expect(model.meetingKeys, isEmpty, reason: 'shown as logged there');
  });

  test('a meeting too short for a draft or Away, away from the Mac, is left to '
      'Meetings to log; one marked Not work is not, the drafts shown or '
      'not', () async {
    DeviceEvent event(String id, DateTime from, DateTime to) => DeviceEvent(
      externalId: id,
      calendarId: 'work',
      title: id,
      start: from,
      end: to,
      attendeeEmails: const ['ann@acme.com'],
    );
    final short = event('short', _at(12), _at(12, 9));
    final lunch = event('lunch', _at(13), _at(14));
    final call = event('call', _at(15), _at(16));
    events = [short, lunch, call];
    await db.activityRecordsDao.insertAll([
      ActivityRecord(
        appId: 'com.figma.Desktop',
        appName: 'Figma',
        title: 'x.ai',
        start: _at(11),
        end: _at(14, 30),
        gaps: [
          ActivityGap(
            start: _at(12),
            end: _at(12, 9),
            kind: ActivityGapKind.away,
          ),
          ActivityGap(start: _at(13), end: _at(14), kind: ActivityGapKind.away),
        ],
      ),
    ]);
    clock = _at(17);
    await show();
    expect(model.meetingKeys, {lunch.logKey, call.logKey});
    expect(model.meetingsHandled, isEmpty);
    await model.markNotWork([
      model.rows.singleWhere((r) => r.draft.start == _at(15)),
    ]);
    await settle();
    expect(model.meetingKeys, {lunch.logKey, call.logKey});
    expect(model.meetingsHandled, {call.logKey});
  });

  test('a pass under way when the company changes is dropped, with what it '
      'read', () async {
    await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
    ]);
    await show();
    final held = model.rows;
    gate = Completer();
    calendar.value++;
    await settle();
    late = StreamController();
    model.show(companyId: 'other', day: _day);
    gate!.complete();
    await settle();
    // The old pass has finished; the new company's tasks are not here yet.
    expect((model.loaded, model.rows.length), (false, 0));
    late!.add(const []);
    await settle();
    expect(model.loaded, isTrue);
    expect(model.rows.single.destination, isNull);
    // A row a dialog held across the switch does nothing here.
    expect(await model.approve(held), isNull);
    await model.markNotWork(held);
    expect(handled.value, '');
    await late!.close();
  });

  test("the past read for one company is never another's: what its own record "
      'says about a document is found', () async {
    // On another day this document went to other's task, and is its record.
    final before = _at(9).subtract(const Duration(days: 4));
    final task = (await tasks.create(
      companyId: 'other',
      draft: emptyTask().copyWith(
        description: 'Zed',
        timeLog: [
          TimeEntry(start: before, stop: before.add(const Duration(hours: 1))),
        ],
      ),
    )).entity;
    final ids = await db.activityRecordsDao.insertAll([
      _rec(before, before.add(const Duration(hours: 1)), 'logo_v4.ai'),
    ]);
    await db.activityRecordsDao.claim(companyId: 'other', ids: ids);
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo_v4.ai'),
    ]);
    // co's first pass is reading the past when the company changes, and
    // other's tasks come only once that read is done.
    final held = past = Completer();
    await show();
    expect(model.loaded, isFalse);
    late = StreamController();
    past = null;
    model.show(companyId: 'other', day: _day);
    held.complete();
    await settle();
    late!.add([task]);
    await settle();
    expect(model.rows.single.destination, ExistingTaskDestination(task.id));
    await late!.close();
  });

  test('tasks that cannot be read are said, and Retry reads again', () async {
    late = StreamController()..addError(StateError('no'));
    await show();
    expect((model.loaded, model.failed), (false, true));
    unawaited(late!.close());
    late = null;
    model.retry();
    await settle();
    expect((model.loaded, model.failed), (true, false));
  });

  test('two at once: a second Approve is one approval, an Undo meanwhile takes '
      'off only its own, and Not work twice is undone once', () async {
    final task = await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
      _rec(_at(12), _at(13), 'Homepage redesign v3'),
      _rec(_at(14), _at(15), 'Homepage redesign v3'),
      _rec(_at(16), _at(17), 'Holiday photos'),
    ]);
    await show();
    final [a, b, c] = model.rows;
    final first = await model.approve([a]);
    await settle();
    final both = await Future.wait([
      model.approve([b]),
      model.approve([b]),
      model.undo(first!).then((_) => null),
    ]);
    expect(both.nonNulls, hasLength(1));
    final now = (await tasks.getByIds(companyId: 'co', ids: [task.id])).single;
    expect(now.timeLog.map((e) => e.start), [_at(12), _at(14)]);
    await settle();
    final undos = await Future.wait([
      model.markNotWork([c]),
      model.markNotWork([c]),
    ]);
    await settle();
    expect(model.rows, hasLength(1));
    await undos.first();
    await settle();
    expect(model.rows, hasLength(2));
  });

  test('a row being approved is off the screen, so it cannot be marked Not '
      'work meanwhile; refused, it comes back', () async {
    await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'Homepage redesign v3'),
    ]);
    await show();
    final row = model.rows.single;
    gate = Completer();
    final approving = model.approve([row]);
    expect((model.approving, model.rows.length), (true, 0));
    await model.markNotWork([row]);
    expect(handled.value, '');
    // Logged in another company meanwhile.
    elsewhere = [(start: _at(9, 30), end: _at(9, 40))];
    gate!.complete();
    final done = await approving;
    expect(done!.outcome.refused, hasLength(1));
    await settle();
    expect(model.approving, isFalse);
    expect(model.rows, isNotEmpty);
  });

  test('the record goes to a company once nothing of it is left, and comes '
      'back with an Undo', () async {
    await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(11), 'Homepage redesign v3'),
    ]);
    Future<int> others() async =>
        (await db.activityRecordsDao.retained(companyId: 'x')).length;
    await show();
    model.resize(model.rows.single, start: _at(9), end: _at(10));
    final first = await model.approve(model.rows);
    expect(await others(), 1, reason: 'an hour of it is left');
    await settle();
    final second = await model.approve(model.rows);
    expect(await others(), 0);
    await model.undo(first!);
    expect(await others(), 1);
    await model.undo(second!);
    expect(await others(), 1);
  });

  test('a second Approve finds nothing, and what a resize left out comes back '
      'as it was recorded, unpicked', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo_v4.ai'),
    ]);
    await show();
    model
      ..resize(model.rows.single, start: _at(9, 15), end: _at(10, 30))
      ..assign(
        model.rows.single,
        const NewTaskDestination(clientId: 'acme', name: 'Logo'),
      );
    final shown = model.rows;
    final done = await model.approve(shown);
    expect(done!.outcome.changes, hasLength(1));
    // At once, before the next pass, and from the rows still on screen.
    expect(model.sureRows, isEmpty);
    final again = await model.approve(shown);
    expect(again!.outcome.changes, isEmpty);
    await settle();
    final left = model.rows.single;
    expect(
      (left.spans.single.start, left.spans.single.end),
      (_at(9), _at(9, 15)),
    );
    expect(left.chosen, isFalse);
    expect(await tasks.watchAllActive(companyId: 'co').first, hasLength(1));
  });

  test('a pick is for the time the user saw: what is recorded after is a draft '
      'of its own', () async {
    clock = _at(10);
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo_v4.ai'),
    ]);
    await show();
    model.assign(
      model.rows.single,
      const NewTaskDestination(clientId: 'acme', name: 'Logo'),
    );
    clock = _at(12);
    await db.activityRecordsDao.insertAll([
      _rec(_at(10), _at(12), 'Holiday photos'),
    ]);
    await settle();
    expect(model.rows.map((r) => (r.chosen, r.length.inMinutes)), [
      (true, 60),
      (false, 120),
    ]);
    expect(model.sureRows, hasLength(1));
  });

  test('approved as shown: the name on screen is the one saved, and time '
      'logged meanwhile is refused, not logged twice', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(10), 'logo_v4.ai'),
    ]);
    await show();
    model.assign(model.rows.single, const NewTaskDestination(clientId: 'acme'));
    final shown = model.rows.single;
    final name = (shown.destination! as NewTaskDestination).name;
    expect(name, isNotEmpty);
    final task = await homepage();
    await tasks.save(
      companyId: 'co',
      task: task.copyWith(
        timeLog: [TimeEntry(start: _at(9, 30), stop: _at(9, 40))],
      ),
    );
    final late = await model.approve([shown]);
    expect(late!.outcome.changes, isEmpty);
    expect(late.outcome.refused, hasLength(1));
    await tasks.save(
      companyId: 'co',
      task: task.copyWith(timeLog: []),
    );
    final done = await model.approve([shown]);
    final made = (await tasks.getByIds(
      companyId: 'co',
      ids: [done!.outcome.changes.single.taskId],
    )).single;
    expect(made.description, contains(name));
  });

  test('approved time stays dealt with when the server rounds it, in every '
      'company', () async {
    final task = await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(9, 50), 'Homepage redesign v3'),
    ]);
    await show();
    await model.approve(model.rows);
    final now = (await tasks.getByIds(companyId: 'co', ids: [task.id])).single;
    await tasks.save(
      companyId: 'co',
      task: now.copyWith(
        timeLog: [
          TimeEntry(start: _at(9), stop: _at(9, 30)),
          TimeEntry(start: _at(12), stop: _at(13)),
        ],
      ),
    );
    await settle();
    expect(model.rows, isEmpty);
    model.show(companyId: 'other', day: _day);
    await settle();
    expect(model.rows, isEmpty);
  });

  test('time logged in another company is not drafted', () async {
    elsewhere = [(start: _at(9), end: _at(9, 30))];
    await db.activityRecordsDao.insertAll([_rec(_at(9), _at(10), 'x.ai')]);
    await show();
    expect(model.rows.single.spans.single.start, _at(9, 30));
  });

  test('meetings: declined and day-long ones are left out, one past midnight '
      'is cut there, and time away in one is Away with its name', () async {
    DeviceEvent event(
      String id,
      DateTime a,
      DateTime b, [
      MeetingResponse r = MeetingResponse.accepted,
    ]) => DeviceEvent(
      externalId: id,
      calendarId: 'work',
      title: 'Meeting $id',
      start: a,
      end: b,
      response: r,
      attendeeEmails: const ['ann@acme.com'],
    );
    clock = _at(23, 59).add(const Duration(days: 3));
    events = [
      event('no', _at(6), _at(7), MeetingResponse.declined),
      event('long', _at(7), _at(7).add(const Duration(days: 2))),
      event('late', _at(23), _at(23).add(const Duration(hours: 2))),
      event('lunch', _at(12), _at(13)),
    ];
    await db.activityRecordsDao.insertAll([
      ActivityRecord(
        appId: 'com.figma.Desktop',
        appName: 'Figma',
        title: 'x.ai',
        start: _at(11, 50),
        end: _at(13),
        gaps: [
          ActivityGap(start: _at(12), end: _at(13), kind: ActivityGapKind.away),
        ],
      ),
    ]);
    await show();
    final keys = {
      for (final r in model.rows) r.draft.evidence.first.eventTitle,
    };
    expect(keys, {'', 'Meeting late'});
    final late = model.rows.last;
    expect(late.length.inMinutes, 60);
    expect(model.away.single.event?.title, 'Meeting lunch');
  });

  group('time away', () {
    /// Away 12 to 1, in a meeting with Acme.
    Future<void> lunch() async {
      events = [
        DeviceEvent(
          externalId: 'lunch',
          calendarId: 'work',
          title: 'Lunch with Ann',
          start: _at(12),
          end: _at(13),
          response: MeetingResponse.accepted,
          attendeeEmails: const ['ann@acme.com'],
        ),
      ];
      await db.activityRecordsDao.insertAll([
        ActivityRecord(
          appId: 'com.figma.Desktop',
          appName: 'Figma',
          title: 'x.ai',
          start: _at(11),
          end: _at(14),
          gaps: [
            ActivityGap(
              start: _at(12),
              end: _at(13),
              kind: ActivityGapKind.away,
            ),
          ],
        ),
      ]);
      await show();
    }

    test('is logged where the user says, starting from its meeting, and Undo '
        'offers it again', () async {
      await lunch();
      List<Object?> shown() => [
        for (final r in model.rows)
          (r.spans.single, r.destination, r.draft.confidence),
      ];
      final before = shown();
      expect(before, hasLength(2));
      final row = model.awayRow(model.away.single);
      expect(row.draft.suggestedName, 'Lunch with Ann');
      expect((row.destination! as NewTaskDestination).clientId, 'acme');
      final adding = model.approve([
        row.on(
          const NewTaskDestination(clientId: 'acme', name: 'Lunch with Ann'),
        ),
      ]);
      expect(model.away, isEmpty, reason: 'not to be added twice');
      // Nor back before the next pass, however long that takes.
      void hold() => gate ??= Completer();
      handled.addListener(hold);
      final done = (await adding)!;
      await settle();
      handled.removeListener(hold);
      expect(gate, isNotNull);
      expect(model.away, isEmpty);
      gate!.complete();
      gate = null;
      expect(done.outcome.refused, isEmpty);
      final [task] = await tasks.watchAllActive(companyId: 'co').first;
      final [entry] = task.timeLog;
      expect((entry.start, entry.stop), (_at(12), _at(13)));
      expect(task.clientId, 'acme');
      expect(task.meta?.calendarEventId, events.single.logKey);
      expect(learning.value, isEmpty, reason: 'it teaches nothing');
      await settle();
      expect(model.away, isEmpty);
      expect(shown(), before, reason: 'nor by what was open around it');
      // In every company.
      expect(HandledTime.decode(handled.value).near(_day), hasLength(1));

      expect(await model.undo(done), isTrue);
      await settle();
      expect(model.away.single.start, _at(12));
      expect(await tasks.watchAllActive(companyId: 'co').first, isEmpty);
    });

    test('of a meeting partly worked is not the meeting', () async {
      await lunch();
      await db.activityRecordsDao.deleteAllActivity();
      await db.activityRecordsDao.insertAll([
        ActivityRecord(
          appId: 'com.figma.Desktop',
          appName: 'Figma',
          title: 'x.ai',
          start: _at(12),
          end: _at(13),
          gaps: [
            ActivityGap(
              start: _at(12, 30),
              end: _at(13),
              kind: ActivityGapKind.away,
            ),
          ],
        ),
      ]);
      await settle();
      final row = model.awayRow(model.away.single);
      expect(row.draft.suggestedName, 'Lunch with Ann');
      final done = await model.approve([
        row.on(const NewTaskDestination(clientId: '', name: 'Coffee')),
      ]);
      expect(done!.outcome.changes, hasLength(1));
      await settle();
      final [coffee] = await tasks.watchAllActive(companyId: 'co').first;
      expect(coffee.meta?.calendarEventId, isNull);
      expect(
        (model.rows.single.destination! as NewTaskDestination).clientId,
        'acme',
        reason: 'the worked half stays where the meeting goes',
      );
    });

    test('that a draft was stretched over is that draft\'s', () async {
      await lunch();
      model.resize(model.rows.first, end: _at(12, 20));
      expect(
        [for (final a in model.away) (a.start, a.end)],
        [(_at(12, 20), _at(13))],
      );
      final left = model.awayRow(model.away.single);
      expect(left.draft.evidence.single.eventKey, isEmpty);
      void hold() => gate ??= Completer();
      handled.addListener(hold);
      await model.approve([
        left.on(const NewTaskDestination(clientId: '', name: 'Coffee')),
      ]);
      handled.removeListener(hold);
      expect(model.away, isEmpty);
      gate!.complete();
      gate = null;
      await settle();
      expect(model.rows.first.spans.last.end, _at(12, 20));
      model.resize(model.rows.first, end: _at(12));
      await settle();
      expect(model.away.single.end, _at(12, 20));
    });

    test('is still offered in every company once the work around it is '
        'logged', () async {
      await lunch();
      await model.approve([
        for (final r in model.rows)
          r.on(const NewTaskDestination(clientId: 'acme', name: 'Design')),
      ]);
      await settle();
      expect(model.rows, isEmpty);
      model.show(companyId: 'nw', day: _day);
      await settle();
      expect(model.rows, isEmpty);
      final done = await model.approve([
        model
            .awayRow(model.away.single)
            .on(const NewTaskDestination(clientId: '', name: 'Lunch')),
      ]);
      expect(done!.outcome.changes, hasLength(1));
      await settle();
      model.show(companyId: 'co', day: _day);
      await settle();
      expect(model.away, isEmpty);
    });

    test('logged meanwhile is refused, and one of another day does '
        'nothing', () async {
      await lunch();
      final to = ExistingTaskDestination((await homepage()).id);
      // Its entry is 12 to 1.
      final row = model.awayRow(model.away.single).on(to);
      final late = (await model.approve([row]))!;
      expect(late.outcome.changes, isEmpty);
      expect(late.outcome.refused, hasLength(1));
      model.show(companyId: 'co', day: const Date(2027, 3, 17));
      await settle();
      expect(await model.approve([row]), isNull);
    });
  });

  test('a meeting: its pick is learned for the series, and Not work while it '
      'is still on holds for the rest of it and can be taken back', () async {
    final task = await homepage();
    clock = _at(14, 30).add(const Duration(microseconds: 7));
    events = [
      DeviceEvent(
        externalId: 'e1',
        calendarId: 'work',
        title: 'Standup',
        start: _at(14),
        end: _at(15),
      ),
    ];
    await db.activityRecordsDao.insertAll([_rec(_at(8), _at(8, 2), 'n')]);
    await show();
    final undo = await model.markNotWork(model.rows);
    clock = _at(15, 30);
    calendar.value++;
    await settle();
    expect(model.rows, isEmpty);
    await undo();
    await settle();
    expect(model.rows.single.length.inMinutes, 60);
    expect(handled.value, '');
    model.assign(model.rows.single, ExistingTaskDestination(task.id));
    await model.approve(model.rows);
    final choice = TimesheetLearningStore.decode(
      learning.value,
    ).of('co').learned.single;
    expect((choice.appId, choice.titleKey), (kCalendarAppId, 'device:e1'));
  });

  test('Not work marks only the time shown: not another draft during the '
      'meeting, nor what a resize left out', () async {
    clock = _at(9, 40);
    events = [
      DeviceEvent(
        externalId: 'sync',
        calendarId: 'work',
        title: 'Team sync',
        start: _at(9),
        end: _at(10),
      ),
    ];
    await homepage();
    await db.activityRecordsDao.insertAll([
      _rec(_at(9, 20), _at(9, 40), 'Homepage redesign v3'),
    ]);
    await show();
    final [sync, work] = model.rows;
    expect(sync.length.inMinutes, 20);
    await model.markNotWork([sync]);
    await settle();
    expect(model.rows.single.key, work.key);
    clock = _at(18);
    model.resize(model.rows.single, start: _at(9, 20), end: _at(9, 30));
    await model.markNotWork(model.rows);
    expect(HandledTime.decode(handled.value).on(_day).last.end, _at(9, 30));
  });

  test('a glance never names a new task, even at another client', () async {
    await db.activityRecordsDao.insertAll([
      _rec(_at(9), _at(9, 3), 'Acme Corp logo'),
      _rec(_at(9, 3), _at(9, 7), 'Divorce papers'),
      _rec(_at(9, 7), _at(9, 10), 'Acme Corp poster'),
    ]);
    await show();
    final row = model.rows.single;
    expect(row.draft.evidence.first.title, 'Divorce papers');
    model.assign(row, const NewTaskDestination(clientId: 'other'));
    final to = model.rows.single.destination! as NewTaskDestination;
    expect(to.name, startsWith('Acme'));
  });

  test('time dealt with: junk reads as none, old days go, minus takes exactly '
      'what plus added', () {
    expect(HandledTime.decode('nope').encode(), '');
    expect(
      HandledTime.decode('{"x":[[1,2]],"2027-03-16":[["a",1],7]}').on(_day),
      isEmpty,
    );
    final spans = [
      (start: _at(9), end: _at(10).add(const Duration(microseconds: 9))),
    ];
    final h = const HandledTime().plus(_day, spans);
    expect(HandledTime.decode(h.encode()).on(_day), hasLength(1));
    expect(h.near(_day.addDays(1)), hasLength(1), reason: 'past midnight');
    expect(h.since(_day.addDays(1)).encode(), '');
    expect(HandledTime.decode(h.encode()).minus(_day, spans).encode(), '');
  });
}
