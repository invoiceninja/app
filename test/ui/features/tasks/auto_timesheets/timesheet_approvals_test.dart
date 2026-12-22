import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

class _NoApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _day = DateTime.utc(2027, 3, 16);
DateTime _at(int h, [int m = 0]) =>
    DateTime.utc(_day.year, _day.month, _day.day, h, m);
TimeSpan _span(DateTime a, DateTime b) => (start: a, end: b);

/// docs/automatic-timesheets.md § Approving writes only what the user saw.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late TimesheetApprovals approvals;
  var rounding = TaskRounding.none;

  setUp(() {
    rounding = const TaskRounding(seconds: 15 * 60, up: true);
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db: db, api: _NoApi());
    approvals = TimesheetApprovals(
      tasks: tasks,
      firstStatusId: (_) async => 's1',
      rounding: (_, _) async => rounding,
    );
  });
  tearDown(() => db.close());

  Future<Task> existing({String invoiceId = ''}) async => (await tasks.create(
    companyId: 'co',
    draft: emptyTask().copyWith(
      description: 'Homepage',
      invoiceId: invoiceId,
      timeLog: [TimeEntry(start: _at(12), stop: _at(13))],
    ),
  )).entity;

  Future<Task> read(String id) async =>
      (await tasks.getByIds(companyId: 'co', ids: [id])).single;

  test('drafts for one task are one save on its log; a new task holds its '
      'time and only the name the user saw', () async {
    final task = await existing();
    await db.delete(db.outbox).go();
    final done = await approvals.approve(
      companyId: 'co',
      drafts: [
        DraftApproval(
          spans: [_span(_at(9), _at(9, 30))],
          destination: ExistingTaskDestination(task.id),
        ),
        DraftApproval(
          spans: [_span(_at(10), _at(11))],
          destination: ExistingTaskDestination(task.id),
        ),
        DraftApproval(
          spans: [_span(_at(14), _at(15))],
          destination: const NewTaskDestination(
            clientId: 'c1',
            projectId: 'p1',
            name: 'Kickoff call',
          ),
        ),
      ],
    );
    expect(done.refused, isEmpty);
    expect(done.approved, hasLength(3));
    expect(done.changes, hasLength(2));
    expect((await read(task.id)).timeLog.map((e) => e.start), [
      _at(9),
      _at(10),
      _at(12),
    ]);
    final made = await read(done.changes.last.taskId);
    expect(made.description, contains('Kickoff call'));
    expect((made.clientId, made.projectId, made.statusId), ('c1', 'p1', 's1'));
    expect(made.timeLog.single.stop, _at(15));

    final queued = await db.select(db.outbox).get();
    expect(queued, hasLength(2), reason: 'one save a place');
  });

  test('Undo puts each log back and archives the task it made', () async {
    final task = await existing();
    final done = await approvals.approve(
      companyId: 'co',
      drafts: [
        DraftApproval(
          spans: [_span(_at(9), _at(10))],
          destination: ExistingTaskDestination(task.id),
        ),
        DraftApproval(
          spans: [_span(_at(14), _at(15))],
          destination: const NewTaskDestination(clientId: 'c1', name: 'Call'),
        ),
      ],
    );
    final undone = await approvals.undo(companyId: 'co', outcome: done);
    expect(undone, hasLength(2));
    expect((await read(task.id)).timeLog.single.start, _at(12));
    final made = await read(done.changes.last.taskId);
    expect(made.timeLog, isEmpty);
    expect(made.archivedAt, isNotNull);
  });

  test('time over an entry, an invoiced task and a gone one are refused, '
      'and leave the rest approved', () async {
    final task = await existing();
    final invoiced = await existing(invoiceId: 'inv');
    DraftApproval to(String id, int h) => DraftApproval(
      spans: [_span(_at(h), _at(h, 30))],
      destination: ExistingTaskDestination(id),
    );
    final done = await approvals.approve(
      companyId: 'co',
      drafts: [
        to(task.id, 12),
        to(invoiced.id, 8),
        to('gone', 7),
        DraftApproval(
          spans: [_span(_at(16), _at(17))],
          destination: const NewTaskDestination(clientId: 'c1', name: 'Call'),
        ),
      ],
    );
    expect(done.refused.map((r) => r.why), [
      TimeLogReplaceResult.changedElsewhere,
      TimeLogReplaceResult.refused,
      TimeLogReplaceResult.missing,
    ]);
    expect(done.approved, hasLength(1));
    expect((await read(task.id)).timeLog, hasLength(1));
  });

  test('Undo takes off only what it added: other time on the task stays, an '
      'end the server rounded is still found, and an entry described since is '
      'left, as is one stretched', () async {
    final task = await existing();
    final done = await approvals.approve(
      companyId: 'co',
      drafts: [
        DraftApproval(
          spans: [_span(_at(9), _at(10))],
          destination: ExistingTaskDestination(task.id),
        ),
      ],
    );
    final now = await read(task.id);
    Future<void> put(TimeEntry ours) => tasks.save(
      companyId: 'co',
      task: now.copyWith(
        timeLog: [
          ours,
          TimeEntry(start: _at(12), stop: _at(13)),
          TimeEntry(start: _at(20), stop: _at(21)),
        ],
      ),
    );
    await put(TimeEntry(start: _at(9), stop: _at(10), description: 'Mine'));
    expect(await approvals.undo(companyId: 'co', outcome: done), isEmpty);
    expect((await read(task.id)).timeLog, hasLength(3));
    await put(TimeEntry(start: _at(9), stop: _at(12)));
    expect(await approvals.undo(companyId: 'co', outcome: done), isEmpty);
    await put(TimeEntry(start: _at(9), stop: _at(10), billable: false));
    expect(await approvals.undo(companyId: 'co', outcome: done), isEmpty);
    await put(TimeEntry(start: _at(9), stop: _at(9, 45)));
    expect(await approvals.undo(companyId: 'co', outcome: done), hasLength(1));
    expect((await read(task.id)).timeLog.map((e) => e.start), [
      _at(12),
      _at(20),
    ]);
  });

  test(
    'with task rounding on, a draft is fitted to it: pieces are one entry, '
    'none reaches the next, and one it leaves nothing of is refused',
    () async {
      final task = await existing();
      Future<ApprovalOutcome> approve(List<TimeSpan> spans) =>
          approvals.approve(
            companyId: 'co',
            drafts: [
              DraftApproval(
                spans: spans,
                destination: ExistingTaskDestination(task.id),
              ),
            ],
          );
      Future<List<(DateTime?, DateTime?)>> log() async => [
        for (final e in (await read(task.id)).timeLog) (e.start, e.stop),
      ];
      final done = await approve([
        _span(_at(9), _at(9, 20)),
        _span(_at(9, 25), _at(9, 50)),
        _span(_at(11, 10), _at(11, 58)),
      ]);
      expect(done.refused, isEmpty);
      expect(done.saved.first, _span(_at(9), _at(9, 45)), reason: 'as saved');
      expect(await log(), [
        (_at(9), _at(9, 45)),
        (_at(11), _at(11, 48)),
        (_at(12), _at(13)),
      ]);
      expect(
        await approvals.undo(companyId: 'co', outcome: done),
        hasLength(1),
      );
      expect(await log(), hasLength(1));

      rounding = const TaskRounding(seconds: 15 * 60, up: false);
      final short = await approve([_span(_at(9), _at(9, 14))]);
      expect(short.roundedAway, [short.refused.single.draft]);
      expect(short.approved, isEmpty);
      expect(await log(), hasLength(1));
    },
  );

  test(
    'a draft over time the task holds, a colleague\'s perhaps, is refused as '
    'logged and holds back no other',
    () async {
      final task = await existing();
      DraftApproval draft(DateTime from, DateTime to) => DraftApproval(
        spans: [_span(from, to)],
        destination: ExistingTaskDestination(task.id),
      );
      final done = await approvals.approve(
        companyId: 'co',
        drafts: [draft(_at(9), _at(10)), draft(_at(12, 30), _at(13, 30))],
      );
      expect(done.approved, hasLength(1));
      expect(done.refused.single.why, TimeLogReplaceResult.changedElsewhere);
      expect((await read(task.id)).timeLog, hasLength(2));
    },
  );

  test(
    'what the server will round an entry up over is told, for the time to '
    'stay to be reviewed; how it rounds is asked once for a client',
    () async {
      final asked = <String>[];
      approvals = TimesheetApprovals(
        tasks: tasks,
        firstStatusId: (_) async => 's1',
        rounding: (_, client) async {
          asked.add(client);
          if (client == 'c2') throw StateError('offline');
          return rounding;
        },
      );
      final task = await existing();
      const to = NewTaskDestination(clientId: 'c1', name: 'Call');
      final roundings = await approvals.roundingsFor('co', [
        to,
        to,
        const NewTaskDestination(clientId: 'c2', name: 'Else'),
        ExistingTaskDestination(task.id),
      ]);
      expect(asked, unorderedEquals(['c1', 'c2', task.clientId]));
      expect(roundings.keys, unorderedEquals(['c1', task.clientId]));
      asked.clear();
      final done = await approvals.approve(
        companyId: 'co',
        roundings: roundings,
        drafts: [
          DraftApproval(spans: [_span(_at(9), _at(9, 50))], destination: to),
        ],
      );
      expect(asked, isEmpty);
      expect(done.changes.single.rounded, [
        (
          taskId: done.changes.single.taskId,
          start: _at(9).millisecondsSinceEpoch,
          end: _at(9, 50).millisecondsSinceEpoch,
          stored: _at(10).millisecondsSinceEpoch,
          seen: RoundedSeen.not,
        ),
      ]);
    },
  );

  test('a new task with no name is refused; one meeting alone carries its key '
      'and is marked logged, and unmarked by Undo', () async {
    final marks = <String>[];
    approvals = TimesheetApprovals(
      tasks: tasks,
      firstStatusId: (_) async => 's1',
      markMeetingLogged: (c, key, task) async => marks.add('+$key'),
      unmarkMeetingLogged: (c, key) async => marks.add('-$key'),
    );
    final done = await approvals.approve(
      companyId: 'co',
      drafts: [
        DraftApproval(
          spans: [_span(_at(9), _at(10))],
          destination: const NewTaskDestination(clientId: 'c1', name: ' '),
        ),
        DraftApproval(
          spans: [_span(_at(14), _at(15))],
          destination: const NewTaskDestination(clientId: 'c1', name: 'Call'),
          eventKey: 'device:e1@1',
        ),
      ],
    );
    expect(done.refused.single.why, TimeLogReplaceResult.invalid);
    final made = await read(done.changes.single.taskId);
    expect(made.meta?.calendarEventId, 'device:e1@1');
    await approvals.undo(companyId: 'co', outcome: done);
    expect(marks, ['+device:e1@1', '-device:e1@1']);
  });

  test('a meeting has one task: in two parts to one place it is that task, to '
      'two places or when it has one already it is neither', () async {
    DraftApproval part(int h, String name, String key) => DraftApproval(
      spans: [_span(_at(h), _at(h, 30))],
      destination: NewTaskDestination(clientId: 'c1', name: name),
      eventKey: key,
    );
    final done = await approvals.approve(
      companyId: 'co',
      takenEvents: {'device:taken@1'},
      drafts: [
        part(8, 'Same', 'device:a@1'),
        part(9, 'Same', 'device:a@1'),
        part(10, 'One', 'device:b@1'),
        part(11, 'Two', 'device:b@1'),
        part(14, 'Again', 'device:taken@1'),
      ],
    );
    expect(done.changes, hasLength(4));
    expect(
      [
        for (final c in done.changes)
          (await read(c.taskId)).meta?.calendarEventId ?? '',
      ],
      ['device:a@1', '', '', ''],
    );
  });

  test(
    'one place failing keeps what the others did, to be taken back',
    () async {
      final task = await existing();
      approvals = TimesheetApprovals(
        tasks: tasks,
        firstStatusId: (_) async => throw StateError('no statuses'),
      );
      final done = await approvals.approve(
        companyId: 'co',
        drafts: [
          DraftApproval(
            spans: [_span(_at(9), _at(10))],
            destination: ExistingTaskDestination(task.id),
          ),
          DraftApproval(
            spans: [_span(_at(14), _at(15))],
            destination: const NewTaskDestination(clientId: 'c1', name: 'Call'),
          ),
        ],
      );
      expect(done.approved, hasLength(1));
      expect(done.refused.single.why, isNull);
      expect(
        await approvals.undo(companyId: 'co', outcome: done),
        hasLength(1),
      );
    },
  );
}
