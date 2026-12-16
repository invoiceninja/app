import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/task_merge.dart';
import 'package:admin/domain/tasks/task_merger.dart';
import 'package:admin/domain/tasks/task_time_move.dart';

class _UnusedApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Task _task(
  String id, {
  String log = '[]',
  String description = '',
  String clientId = '',
  String projectId = '',
  String invoiceId = '',
  int estimated = 0,
}) => Task.fromApi(
  TaskApi(
    id: id,
    timeLog: log,
    description: description,
    clientId: clientId,
    projectId: projectId,
    invoiceId: invoiceId,
    estimatedDuration: estimated,
    updatedAt: 1,
  ),
);

void main() {
  group('taskMergeProblem', () {
    test('none for tasks of one client, or of none, with time apart', () {
      expect(
        taskMergeProblem([
          _task('a', log: '[[100,200,"",true]]', clientId: 'c'),
          _task('b', log: '[[200,300,"",true]]'),
        ]),
        isNull,
      );
    });

    test('two clients, time at once, an invoiced task or a running one', () {
      expect(
        taskMergeProblem([
          _task('a', clientId: 'c'),
          _task('b', clientId: 'd'),
        ]),
        TaskMergeProblem.differentClients,
      );
      expect(
        taskMergeProblem([
          _task('a', log: '[[100,200,"",true]]'),
          _task('b', log: '[[150,300,"",true]]'),
        ]),
        TaskMergeProblem.overlap,
      );
      expect(
        taskMergeProblem([_task('a'), _task('b', invoiceId: 'i')]),
        TaskMergeProblem.notMergeable,
      );
      expect(
        taskMergeProblem([_task('a'), _task('b', log: '[[100,0,"",true]]')]),
        TaskMergeProblem.notMergeable,
      );
    });
  });

  test('the task kept has all the time, in order, and every description', () {
    final merged = mergedTask(
      _task('a', log: '[[300,400,"late",true]]', description: 'Design'),
      [
        _task(
          'b',
          log: '[[100,200,"early",false]]',
          description: 'Design',
          clientId: 'c',
          projectId: 'p',
          estimated: 60,
        ),
        _task('d', description: 'Calls', estimated: 30),
      ],
    );
    expect(merged.id, 'a');
    expect(merged.timeLog.map((e) => e.description), ['early', 'late']);
    expect(merged.timeLog.first.billable, isFalse);
    expect(merged.description, 'Design\nCalls');
    expect(merged.clientId, 'c');
    expect(merged.projectId, 'p');
    expect(merged.estimatedSeconds, 90);
  });

  test('its own client and project stand', () {
    final merged = mergedTask(_task('a', clientId: 'c', projectId: 'p'), [
      _task('b', clientId: 'c', projectId: 'q'),
    ]);
    expect(merged.projectId, 'p');
  });

  group('moveTimeEntries', () {
    final from = _task('a', log: '[[100,200,"x",true],[300,0,"",true]]');
    final first = [from.timeLog.first];

    test('takes the time out of one and puts it in the other, in order', () {
      final moved = moveTimeEntries(
        from: from,
        to: _task('b', log: '[[300,400,"",true]]', clientId: 'another'),
        entries: first,
      );
      expect(moved.problemKey, isNull);
      expect(moved.from!.timeLog, [from.timeLog.last]);
      expect(moved.to!.timeLog.first, first.single);
      expect(moved.to!.timeLog, hasLength(2));
    });

    String? problem(Task to, [List<TimeEntry>? entries]) => moveTimeEntries(
      from: from,
      to: to,
      entries: entries ?? first,
    ).problemKey;

    test('not onto the same hours, an invoiced task, or itself', () {
      expect(
        problem(_task('b', log: '[[150,250,"",true]]')),
        'move_time_overlap',
      );
      expect(problem(_task('b', invoiceId: 'i')), 'move_time_locked');
      expect(problem(from), 'move_time_locked');
    });

    test('not a running entry, nor one changed since', () {
      expect(movableTimeEntries(from), first);
      expect(problem(_task('b'), [from.timeLog.last]), 'move_time_failed');
      expect(
        problem(_task('b'), [first.single.copyWith(description: 'y')]),
        'move_time_failed',
      );
    });
  });

  group('TaskMerger', () {
    late AppDatabase db;
    late TaskRepository repo;
    late Map<String, Task> server;
    late List<SyncRowOutcome> answers;
    late List<int> withdrawn;

    /// What the server makes of a task it is sent.
    late Task Function(Task) onSaved;
    var online = true;
    var sameCompany = true;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = TaskRepository(db: db, api: _UnusedApi());
      server = {
        'a': _task('a', log: '[[100,200,"",true]]'),
        'b': _task('b', log: '[[300,400,"",true]]'),
        'c': _task('c'),
      };
      answers = [];
      withdrawn = [];
      onSaved = (task) => task;
      online = true;
      sameCompany = true;
    });
    tearDown(() => db.close());

    TaskMerger merger() => TaskMerger(
      tasks: repo,
      fetch: (id) async => server[id]!,
      // Success unless the test says otherwise.
      awaitRow: (rowId) async {
        final outcome = answers.isEmpty
            ? SyncRowOutcome.success
            : answers.removeAt(0);
        if (outcome == SyncRowOutcome.success) {
          final row = (await db.outboxDao.byId(rowId))!;
          final saved = TaskApi.fromJson({
            ...jsonDecode(row.payload) as Map<String, dynamic>,
            'id': row.entityId,
          });
          server[row.entityId] = onSaved(Task.fromApi(saved));
        }
        return SyncRowResult(outcome: outcome);
      },
      withdraw: (rowId) async => withdrawn.add(rowId),
      isOnline: () async => online,
      isCurrentCompany: () => sameCompany,
    );
    Future<String?> merge() =>
        merger().merge(companyId: 'co', keepId: 'a', otherIds: ['b', 'c']);
    Future<String?> move() => merger().moveTime(
      companyId: 'co',
      fromId: 'a',
      toId: 'b',
      entries: server['a']!.timeLog.take(1).toList(),
    );

    Future<List<String>> queued() async => [
      for (final r in await db.outboxDao.pendingRowsForCompany('co'))
        '${r.mutationKind} ${r.entityId}',
    ];
    Future<Task?> local(String id) => repo.watch(companyId: 'co', id: id).first;

    test('moves the time, then empties and archives the others', () async {
      expect(await merge(), isNull);
      expect(await queued(), [
        'update a',
        'update b',
        'archive b',
        'archive c',
      ]);
      expect((await local('a'))!.timeLog, hasLength(2));
      expect((await local('b'))!.timeLog, isEmpty);
    });

    test('the others are left alone unless the server has the time', () async {
      for (final outcome in SyncRowOutcome.values) {
        if (outcome == SyncRowOutcome.success) continue;
        await db.outboxDao.deletePendingForCompany('co');
        answers = [outcome];
        withdrawn = [];
        expect(await merge(), 'merge_tasks_failed', reason: '$outcome');
        expect(await queued(), ['update a'], reason: '$outcome');
        // Left queued it would go later; one that may have gone is the user's.
        expect(
          withdrawn,
          hasLength(outcome == SyncRowOutcome.unconfirmed ? 0 : 1),
          reason: '$outcome',
        );
      }
    });

    test('one that could not be emptied is left, and the rest done', () async {
      server['c'] = _task('c', log: '[[500,600,"",true]]');
      answers = [SyncRowOutcome.success, SyncRowOutcome.serverError];
      expect(await merge(), 'merge_tasks_partly');
      expect(await queued(), ['update a', 'update b', 'update c', 'archive c']);
      expect(server['b']!.timeLog, hasLength(1));
    });

    test(
      'nothing is emptied when the server changed what it was sent',
      () async {
        // Rounded down to nothing, say.
        onSaved = (task) =>
            task.copyWith(timeLog: task.timeLog.take(1).toList());
        expect(await merge(), 'merge_tasks_partly');
        expect(await queued(), ['update a']);
        expect(server['b']!.timeLog, hasLength(1));
      },
    );

    test('time logged on another meanwhile is not wiped', () async {
      onSaved = (task) {
        if (task.id == 'a') {
          server['b'] = _task(
            'b',
            log: '[[300,400,"",true],[700,800,"new",true]]',
          );
        }
        return task;
      };
      expect(await merge(), 'merge_tasks_partly');
      expect(server['b']!.timeLog, hasLength(2));
      expect(await queued(), ['update a', 'archive c']);
    });

    test('goes by what the server has, not this device', () async {
      // Logged elsewhere since: now it overlaps.
      server['b'] = _task('b', log: '[[150,400,"",true]]');
      expect(await merge(), TaskMergeProblem.overlap.messageKey);
      expect(await queued(), isEmpty);
    });

    /// This device's copies of the server's tasks, as a sync leaves them.
    Future<void> seedLocal() async {
      for (final t in server.values) {
        await repo.applyUpdateResponse(
          companyId: 'co',
          serverResponse: TaskApi.fromJson({...t.toApiJson(), 'id': t.id}),
        );
      }
    }

    test('with the company switched, nothing is touched', () async {
      sameCompany = false;
      expect(await merge(), isNotNull);
      online = false;
      expect(await merge(), isNotNull);
      expect(await queued(), isEmpty);
    });

    test('offline, the merge is queued as one batch: the kept task first, '
        'then each other emptied, then archived; each waits on the one '
        'before', () async {
      await seedLocal();
      online = false;
      expect(await merge(), 'merged_tasks_queued');
      final rows = await db.outboxDao.pendingRowsForCompany('co');
      expect(
        [for (final r in rows) '${r.mutationKind} ${r.entityId}'],
        ['update a', 'update b', 'update c', 'archive b', 'archive c'],
      );
      expect(rows.map((r) => r.batchId).toSet(), hasLength(1));
      expect(rows.first.batchId, isNotNull);
      expect((await local('a'))!.timeLog, hasLength(2));
      expect((await local('b'))!.timeLog, isEmpty);
      expect((await local('b'))!.archivedAt, isNotNull);
    });

    test('offline, a merge the server would refuse is refused here', () async {
      server['b'] = _task('b', log: '[[150,250,"",true]]');
      await seedLocal();
      online = false;
      expect(await merge(), TaskMergeProblem.overlap.messageKey);
      expect(await queued(), isEmpty);
    });

    test('a task with a change waiting to be sent is left alone', () async {
      final edit = await repo.save(
        companyId: 'co',
        task: _task('b', description: 'mine'),
      );
      expect(await merge(), 'sync_first_generic');
      expect(await move(), 'sync_first_generic');
      expect(await queued(), ['update b']);
      expect(await db.outboxDao.byId(edit.outboxRowId), isNotNull);
    });

    group('moveTime', () {
      test('is in its new task before it leaves the old', () async {
        expect(await move(), isNull);
        expect(await queued(), ['update b', 'update a']);
        expect(server['b']!.timeLog, hasLength(2));
        expect(server['a']!.timeLog, isEmpty);
      });

      test('leaves the old task alone unless the server has it', () async {
        answers = [SyncRowOutcome.serverError];
        expect(await move(), 'move_time_failed');
        expect(await queued(), ['update b']);
        expect(withdrawn, hasLength(1));
      });

      test('says so when the time is left in both', () async {
        answers = [SyncRowOutcome.success, SyncRowOutcome.serverError];
        expect(await move(), 'move_time_partly');
        expect(server['a']!.timeLog, hasLength(1));
        expect(server['b']!.timeLog, hasLength(2));
      });

      test('time logged on the old task meanwhile is not wiped', () async {
        onSaved = (task) {
          if (task.id == 'b') {
            server['a'] = _task(
              'a',
              log: '[[100,200,"",true],[700,800,"new",true]]',
            );
          }
          return task;
        };
        expect(await move(), 'move_time_partly');
        expect(server['a']!.timeLog, hasLength(2));
        expect(await queued(), ['update b']);
      });

      test('offline, the task gaining the time is queued first and the one '
          'losing it waits on it', () async {
        await seedLocal();
        online = false;
        expect(await move(), 'moved_time_queued');
        final rows = await db.outboxDao.pendingRowsForCompany('co');
        expect(
          [for (final r in rows) '${r.mutationKind} ${r.entityId}'],
          ['update b', 'update a'],
        );
        expect(rows.first.batchId, isNotNull);
        expect(rows.last.batchId, rows.first.batchId);
        expect((await local('b'))!.timeLog, hasLength(2));
        expect((await local('a'))!.timeLog, isEmpty);
      });

      test('offline, a second move of a task still in an earlier one is '
          'refused: it would take the task out of that batch', () async {
        await seedLocal();
        online = false;
        expect(await move(), 'moved_time_queued');
        final before = await queued();
        expect(
          await merger().moveTime(
            companyId: 'co',
            fromId: 'c',
            toId: 'b',
            entries: const [],
          ),
          'time_move_still_queued',
        );
        expect(
          await merger().merge(companyId: 'co', keepId: 'b', otherIds: ['c']),
          'time_move_still_queued',
        );
        expect(await queued(), before);
      });

      test('offline, after an earlier move failed, the refusal says to '
          'retry or discard it', () async {
        await seedLocal();
        online = false;
        expect(await move(), 'moved_time_queued');
        for (final r in await db.outboxDao.pendingRowsForCompany('co')) {
          await db.outboxDao.markDead(id: r.id, error: 'refused');
        }
        expect(
          await merger().merge(companyId: 'co', keepId: 'b', otherIds: ['c']),
          'time_move_failed_first',
        );
      });

      test(
        'offline, time from several tasks is one batch, the target first',
        () async {
          server['c'] = _task('c', log: '[[500,600,"",true]]');
          await seedLocal();
          online = false;
          final results = await merger().moveTimeFromMany(
            companyId: 'co',
            toId: 'b',
            sources: {'a': server['a']!.timeLog, 'c': server['c']!.timeLog},
          );
          expect(results, {'a': 'moved_time_queued', 'c': 'moved_time_queued'});
          final rows = await db.outboxDao.pendingRowsForCompany('co');
          expect(
            [for (final r in rows) '${r.mutationKind} ${r.entityId}'],
            ['update b', 'update a', 'update c'],
          );
          expect({for (final r in rows) r.batchId}, hasLength(1));
          expect((await local('b'))!.timeLog, hasLength(3));
          expect((await local('a'))!.timeLog, isEmpty);
          expect((await local('c'))!.timeLog, isEmpty);
        },
      );
    });
  });
}
