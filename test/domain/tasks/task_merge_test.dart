import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/task_merge.dart';
import 'package:admin/domain/tasks/task_merger.dart';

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

    Future<String?> merge() => TaskMerger(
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
    ).merge(companyId: 'co', keepId: 'a', otherIds: ['b', 'c']);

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

    test('offline, or with the company switched, nothing is touched', () async {
      online = false;
      expect(await merge(), 'merge_tasks_offline');
      online = true;
      sameCompany = false;
      expect(await merge(), isNotNull);
      expect(await queued(), isEmpty);
    });
  });
}
