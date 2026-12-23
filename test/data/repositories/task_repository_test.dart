import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/company_switched_exception.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/tasks/task_schedule.dart' show TaskClaimFrom;

/// Task-specific repository behavior the base contract doesn't probe:
/// the kanban invoiced-exclusion (B6) and the bulk `startTimer` op (B7).
void main() {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  Task task({
    String statusId = 's1',
    String invoiceId = '',
    String projectId = '',
    List<String> tagIds = const <String>[],
    List<TimeEntry> timeLog = const <TimeEntry>[],
    Date? dueDate,
  }) => Task(
    dueDate: dueDate,
    id: '',
    number: '',
    description: '',
    rate: Decimal.zero,
    invoiceId: invoiceId,
    clientId: '',
    projectId: projectId,
    tagIds: tagIds,
    statusId: statusId,
    statusOrder: 0,
    assignedUserId: '',
    timeLog: timeLog,
    customValue1: '',
    customValue2: '',
    customValue3: '',
    customValue4: '',
    updatedAt: epoch,
    createdAt: epoch,
    archivedAt: null,
    isDeleted: false,
  );

  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  TaskRepository makeRepo() => TaskRepository(db: db, api: _FakeTasksApi());

  /// A repository on a fixed clock: the planner reads the calendar day
  /// (claim vs. claimOtherDay, a booking's due date), so a fixture built from
  /// the wall clock failed in the half hour after local midnight. Local
  /// times, so every day boundary holds in any zone (CLAUDE.md § Strict
  /// rules).
  TaskRepository clockedRepo(DateTime clock) =>
      TaskRepository(db: db, api: _FakeTasksApi(), now: () => clock);

  test('saveInOrder queues its saves as one batch, in order: the task that '
      'gains time goes first, so the one that loses it waits on it', () async {
    final repo = makeRepo();
    await repo.saveInOrder(
      companyId: 'co',
      tasks: [
        task(statusId: 's1').copyWith(id: 'gains'),
        task(statusId: 's1').copyWith(id: 'loses'),
      ],
    );
    final rows = await db.outboxDao.nextReady(
      companyId: 'co',
      now: 9999999999999,
    );
    expect(rows.map((r) => r.entityId), ['gains', 'loses']);
    final batch = rows.first.batchId;
    expect(batch, isNotNull);
    expect(rows.last.batchId, batch);
    expect(
      (await db.outboxDao.earlierRowsOfBatch(
        companyId: 'co',
        batchId: batch!,
        beforeId: rows.last.id,
      )).map((r) => r.entityId),
      ['gains'],
    );
  });

  test(
    'every save tells what it did to the time, once it is written',
    () async {
      final repo = makeRepo();
      final told = <List<(String, int, int)>>[];
      final stored = <int>[];
      repo.onTimeLogged = (companyId, saved) {
        told.add([
          for (final s in saved) (s.taskId, s.before.length, s.after.length),
        ]);
        unawaited(
          repo
              .getByIds(companyId: companyId, ids: [saved.first.taskId])
              .then((t) => stored.add(t.single.timeLog.length)),
        );
      };
      TimeEntry at(int hour) => TimeEntry(
        start: DateTime.utc(2026, 3, 17, hour),
        stop: DateTime.utc(2026, 3, 17, hour + 1),
      );
      final a = task(statusId: 's1').copyWith(id: 'a', timeLog: [at(9)]);
      final b = task(statusId: 's1').copyWith(id: 'b', timeLog: const []);
      final made = await repo.create(companyId: 'co', draft: a);
      await repo.save(companyId: 'co', task: a);
      await repo.save(
        companyId: 'co',
        task: a.copyWith(timeLog: [at(9), at(12)]),
      );
      await repo.saveInOrder(
        companyId: 'co',
        tasks: [
          b.copyWith(timeLog: [at(12)]),
          a,
        ],
      );
      await repo.queueMerge(
        companyId: 'co',
        keep: a.copyWith(timeLog: [at(9), at(12)]),
        others: [b],
      );
      expect(told, [
        [(made.entity.id, 0, 1)],
        [('a', 0, 1)],
        [('a', 1, 2)],
        [('b', 0, 1), ('a', 2, 1)],
        [('a', 1, 2), ('b', 1, 0)],
      ]);
      await pumpEventQueue();
      expect(stored, [1, 1, 2, 1, 2]);
    },
  );

  test('replaceTimeLog saves only over the log it was worked out from, and '
      'never on an invoiced task or a log the server would refuse', () async {
    final repo = makeRepo();
    final at9 = DateTime.utc(2026, 3, 17, 9);
    final first = TimeEntry(
      start: at9,
      stop: at9.add(const Duration(hours: 1)),
    );
    final moved = first.copyWith(
      start: at9.add(const Duration(hours: 2)),
      stop: at9.add(const Duration(hours: 3)),
    );
    await repo.save(
      companyId: 'co',
      task: task(timeLog: [first]).copyWith(id: 'a', description: 'Keep'),
    );
    final stale = await repo.replaceTimeLog(
      companyId: 'co',
      taskId: 'a',
      expected: [moved],
      next: [first],
    );
    expect(stale, TimeLogReplaceResult.changedElsewhere);
    expect(
      await repo.replaceTimeLog(
        companyId: 'co',
        taskId: 'a',
        expected: [first],
        next: [first, first],
      ),
      TimeLogReplaceResult.invalid,
    );
    expect(
      await repo.replaceTimeLog(
        companyId: 'co',
        taskId: 'a',
        expected: [first],
        next: [moved],
        setDueDate: true,
        dueDate: const Date(2026, 3, 18),
      ),
      TimeLogReplaceResult.saved,
    );
    final saved = (await repo.getByIds(companyId: 'co', ids: ['a'])).single;
    expect(saved.timeLog, [moved]);
    expect(saved.dueDate, const Date(2026, 3, 18));
    expect(saved.description, 'Keep');

    await repo.save(
      companyId: 'co',
      task: task(timeLog: [first], invoiceId: 'inv').copyWith(id: 'b'),
    );
    expect(
      await repo.replaceTimeLog(
        companyId: 'co',
        taskId: 'b',
        expected: [first],
        next: [moved],
      ),
      TimeLogReplaceResult.refused,
    );
    expect(
      await repo.replaceTimeLog(
        companyId: 'co',
        taskId: 'nope',
        expected: const [],
        next: [moved],
      ),
      TimeLogReplaceResult.missing,
    );
  });

  test('a save never sends invoice_id: one from a device that has not heard '
      'the task was invoiced would take it off its invoice', () async {
    final repo = makeRepo();
    for (final (id, invoiceId) in [('billed', 'inv_1'), ('unaware', '')]) {
      await repo.save(
        companyId: 'co',
        task: task(invoiceId: invoiceId).copyWith(id: id),
      );
    }
    final rows = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 50);
    expect(rows, isNotEmpty);
    for (final row in rows) {
      expect(jsonDecode(row.payload), isNot(contains('invoice_id')));
    }
  });

  test('a later save of a task in a batch rewrites its queued change in '
      'place: same row, same batch, the new body', () async {
    final repo = makeRepo();
    await repo.saveInOrder(
      companyId: 'co',
      tasks: [
        task(statusId: 's1').copyWith(id: 'gains'),
        task(statusId: 's1').copyWith(id: 'loses'),
      ],
    );
    final before = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 50);
    // The losing task's timer stopped, or its form saved, before the batch went.
    final saved = await repo.save(
      companyId: 'co',
      task: task(statusId: 's1').copyWith(id: 'loses', description: 'later'),
    );
    final after = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 50);
    expect(after.map((r) => r.id), before.map((r) => r.id));
    expect(saved.outboxRowId, before.last.id);
    expect(after.last.batchId, before.last.batchId);
    expect(after.last.payload, contains('later'));
  });

  test('a batch row that died is kept by a later save of its task and holds '
      'that save back', () async {
    final repo = makeRepo();
    await repo.saveInOrder(
      companyId: 'co',
      tasks: [
        task(statusId: 's1').copyWith(id: 'gains'),
        task(statusId: 's1').copyWith(id: 'loses'),
      ],
    );
    final rows = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 50);
    // The gaining task was refused, so the losing task's change died with it.
    await db.outboxDao.deleteRow(rows.first.id);
    await db.outboxDao.markDead(id: rows.last.id, error: 'batch failed');
    final next = await repo.save(
      companyId: 'co',
      task: task(statusId: 's1').copyWith(id: 'loses', description: 'later'),
    );
    expect(await db.outboxDao.byId(rows.last.id), isNotNull);
    expect(
      await db.outboxDao.hasEarlierActiveRowForEntity(
        companyId: 'co',
        entityType: 'task',
        entityId: 'loses',
        beforeId: next.outboxRowId,
        now: 0,
      ),
      isTrue,
    );
  });

  test('a pinned timer starts a new session with its own description and '
      'Billable', () async {
    final repo = makeRepo();
    await repo.save(
      companyId: 'co',
      task: task(
        timeLog: [
          TimeEntry(
            start: DateTime.utc(2026, 3, 16, 9),
            stop: DateTime.utc(2026, 3, 16, 10),
            description: 'last time',
          ),
        ],
      ).copyWith(id: 'p'),
    );
    expect(
      await repo.startTimer(
        companyId: 'co',
        taskId: 'p',
        description: 'Standup',
        billable: false,
      ),
      TaskStartResult.started,
    );
    final running = (await repo.getByIds(
      companyId: 'co',
      ids: ['p'],
    )).single.timeLog.last;
    expect(running.isRunning, isTrue);
    expect(running.description, 'Standup');
    expect(running.billable, isFalse);
  });

  test('addComment enqueues one add_comment row against the task, with '
      'trimmed notes', () async {
    final repo = makeRepo();
    await repo.addComment(
      companyId: 'co',
      entityId: 'task_7',
      text: '  waiting on the client  ',
    );
    final rows = await db.outboxDao.nextReady(
      companyId: 'co',
      now: 9999999999999,
    );
    expect(rows, hasLength(1));
    final row = rows.single;
    // The entity type is what `EntityActivityViewModel` filters its
    // optimistic "Syncing…" rows on, so a wrong one hides the pending note.
    expect(row.entityType, 'task');
    expect(row.entityId, 'task_7');
    expect(row.mutationKind, MutationKind.addComment.wireName);
    final payload = jsonDecode(row.payload) as Map<String, dynamic>;
    expect(payload, {'entity_id': 'task_7', 'notes': 'waiting on the client'});
  });

  test(
    'watchAllByStatus excludes invoiced tasks from the kanban (B6)',
    () async {
      final repo = makeRepo();
      await repo.create(
        companyId: 'co',
        draft: task(statusId: 's1'),
      );
      await repo.create(
        companyId: 'co',
        draft: task(statusId: 's1', invoiceId: 'inv_1'),
      );

      final byStatus = await repo.watchAllByStatus(companyId: 'co').first;
      expect(byStatus['s1'], hasLength(1));
      expect(byStatus['s1']!.single.isInvoiced, isFalse);
    },
  );

  // React #3380: the task list's due-date window (`due_date_range`) has a
  // local mirror, or the chip would narrow the server page while the Drift
  // window still showed every cached task.
  test('watchWorkedSince looks back by enteredAhead, a month unless a '
      'caller asks less', () async {
    final repo = makeRepo();
    final day = DateTime(2025, 3, 17);
    Future<void> put(String id, DateTime updated) => db.taskDao.upsert(
      TasksCompanion.insert(
        id: id,
        companyId: 'co',
        updatedAt: updated.millisecondsSinceEpoch ~/ 1000,
        payload: jsonEncode({'id': id, 'user_id': 'me', 'time_log': '[]'}),
      ),
    );
    await put('same-day', day.add(const Duration(hours: 9)));
    await put('day-before', day.subtract(const Duration(hours: 12)));
    await put('week-before', day.subtract(const Duration(days: 7)));
    Future<Set<String>> ids([Duration? ahead]) async => {
      for (final t
          in await (ahead == null
                  ? repo.watchWorkedSince(
                      companyId: 'co',
                      since: day,
                      userId: 'me',
                    )
                  : repo.watchWorkedSince(
                      companyId: 'co',
                      since: day,
                      userId: 'me',
                      enteredAhead: ahead,
                    ))
              .first)
        t.id,
    };
    expect(await ids(), {'same-day', 'day-before', 'week-before'});
    expect(await ids(const Duration(days: 1)), {'same-day', 'day-before'});
  });

  test('watchPage mirrors the due_date_range window, inclusive', () async {
    final repo = makeRepo();
    for (final (n, due) in [
      ('before', Date(2026, 8, 31)),
      ('first', Date(2026, 9, 1)),
      ('last', Date(2026, 9, 30)),
      ('after', Date(2026, 10, 1)),
    ]) {
      await repo.create(
        companyId: 'co',
        draft: task().copyWith(description: n, dueDate: due),
      );
    }
    await repo.create(
      companyId: 'co',
      draft: task().copyWith(description: 'undated'),
    );

    final rows = await repo
        .watchPage(
          companyId: 'co',
          extraFilters: const {
            'due_date_range': {'due_date,2026-09-01,2026-09-30'},
          },
        )
        .first;

    expect(rows.map((t) => t.description).toSet(), {'first', 'last'});
  });

  group('startTimer vs. a booking (app#149)', () {
    TimeEntry block(DateTime start, Duration length) =>
        TimeEntry(start: start, stop: start.add(length));

    // invoiceninja/app#220: an entry the server rounded up past now.
    test('inside the rounding tail of the entry just stopped, that entry '
        'runs on', () async {
      final repo = makeRepo();
      final now = DateTime.now();
      final start = now.subtract(const Duration(minutes: 10));
      final created = await repo.create(
        companyId: 'co',
        draft: task(
          timeLog: [
            TimeEntry(
              start: start,
              stop: now.add(const Duration(minutes: 5)),
              description: 'kept',
            ),
          ],
        ),
      );

      expect(
        await repo.startTimer(companyId: 'co', taskId: created.entity.id),
        TaskStartResult.blocked,
        reason: 'no interval passed: the overlap is refused, as before',
      );
      expect(
        await repo.startTimer(
          companyId: 'co',
          taskId: created.entity.id,
          roundUpSeconds: 15 * 60,
        ),
        TaskStartResult.resumed,
      );
      final stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.timeLog, hasLength(1));
      final entry = stored.timeLog.single;
      expect(entry.isRunning, isTrue);
      expect(
        entry.start!.millisecondsSinceEpoch ~/ 1000,
        start.millisecondsSinceEpoch ~/ 1000,
      );
      expect(entry.description, 'kept');
      expect(stored.isRunning, isTrue);
    });

    // On an injected clock, at noon and just after midnight: built from the
    // wall clock it failed in the half hour after local midnight, when the
    // booking began on the day before its due date.
    for (final clock in [
      DateTime(2026, 9, 14, 12),
      DateTime(2026, 9, 14, 0, 40),
    ]) {
      test('a live booking becomes the running entry — no second row '
          '(${clock.hour}:${clock.minute})', () async {
        final repo = clockedRepo(clock);
        final created = await repo.create(
          companyId: 'co',
          draft: task(
            // A live booking needs the task's own `due_date` to be a booking
            // at all — without it a block spanning `now` is an ordinary
            // forward-looking timesheet row, which must never be claimed.
            dueDate: Date(clock.year, clock.month, clock.day),
            timeLog: [
              block(
                clock.subtract(const Duration(minutes: 30)),
                const Duration(hours: 2),
              ),
            ],
          ),
        );

        final result = await repo.startTimer(
          companyId: 'co',
          taskId: created.entity.id,
        );

        expect(result, TaskStartResult.claimed);
        final stored = await repo
            .watch(companyId: 'co', id: created.entity.id)
            .first;
        // The point: ONE entry, not two. Appending here is the 422 —
        // `checkTimeLog` rejects an entry that starts inside another.
        expect(stored!.timeLog, hasLength(1));
        expect(stored.timeLog.single.isRunning, isTrue);
        expect(stored.isRunning, isTrue);
      });
    }

    test('just after midnight, a booking still live from yesterday asks '
        'first (another day), and writes nothing until confirmed', () async {
      final clock = DateTime(2026, 9, 14, 0, 10);
      final repo = clockedRepo(clock);
      final start = clock.subtract(const Duration(minutes: 30));
      final created = await repo.create(
        companyId: 'co',
        draft: task(
          dueDate: Date(start.year, start.month, start.day),
          timeLog: [block(start, const Duration(hours: 2))],
        ),
      );
      expect(
        await repo.startTimer(companyId: 'co', taskId: created.entity.id),
        TaskStartResult.needsConfirmation,
      );
      final stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.isRunning, isFalse);
    });

    test('a booking on another day writes NOTHING until confirmed', () async {
      final repo = makeRepo();
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final created = await repo.create(
        companyId: 'co',
        draft: task(timeLog: [block(tomorrow, const Duration(hours: 2))]),
      );

      expect(
        await repo.startTimer(companyId: 'co', taskId: created.entity.id),
        TaskStartResult.needsConfirmation,
      );
      var stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.isRunning, isFalse, reason: 'nothing may be written');
      expect(stored.timeLog.single.isRunning, isFalse);

      expect(
        await repo.startTimer(
          companyId: 'co',
          taskId: created.entity.id,
          confirmClaim: true,
        ),
        TaskStartResult.claimed,
      );
      stored = await repo.watch(companyId: 'co', id: created.entity.id).first;
      expect(stored!.timeLog.single.isRunning, isTrue);
    });

    test('two unfinished bookings are refused, not half-applied', () async {
      final repo = makeRepo();
      final now = DateTime.now();
      final created = await repo.create(
        companyId: 'co',
        draft: task(
          timeLog: [
            block(now.add(const Duration(hours: 2)), const Duration(hours: 1)),
            block(now.add(const Duration(days: 1)), const Duration(hours: 1)),
          ],
        ),
      );

      expect(
        await repo.startTimer(
          companyId: 'co',
          taskId: created.entity.id,
          confirmClaim: true,
        ),
        TaskStartResult.blocked,
      );
      final stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.timeLog, hasLength(2));
      expect(stored.isRunning, isFalse);
    });

    test('a claim can carry the task onto the In-progress status', () async {
      // An injected clock, as above: the booking must start on its due date.
      final now = DateTime(2026, 9, 14, 12);
      final repo = clockedRepo(now);
      final created = await repo.create(
        companyId: 'co',
        draft: task(
          statusId: 'backlog-id',
          dueDate: Date(now.year, now.month, now.day),
          timeLog: [
            block(
              now.subtract(const Duration(minutes: 5)),
              const Duration(hours: 1),
            ),
          ],
        ),
      );

      await repo.startTimer(
        companyId: 'co',
        taskId: created.entity.id,
        claimStatusId: 'in-progress-id',
      );
      final stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.statusId, 'in-progress-id');
    });

    test(
      'a plain append never moves the status, even when one is offered',
      () async {
        final repo = makeRepo();
        final created = await repo.create(
          companyId: 'co',
          draft: task(statusId: 'backlog-id'),
        );

        expect(
          await repo.startTimer(
            companyId: 'co',
            taskId: created.entity.id,
            claimStatusId: 'in-progress-id',
          ),
          TaskStartResult.started,
        );
        final stored = await repo
            .watch(companyId: 'co', id: created.entity.id)
            .first;
        expect(stored!.statusId, 'backlog-id');
      },
    );

    test('a start status is applied to a plain append too', () async {
      // `TaskActions._beginTimer` passes it on every non-bulk start, so a
      // plain Start on a Backlog task lands it on In progress.
      final repo = makeRepo();
      final created = await repo.create(
        companyId: 'co',
        draft: task(statusId: 'backlog-id'),
      );

      expect(
        await repo.startTimer(
          companyId: 'co',
          taskId: created.entity.id,
          startStatusId: 'in-progress-id',
        ),
        TaskStartResult.started,
      );
      final stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.statusId, 'in-progress-id');
      expect(stored.isRunning, isTrue);
    });

    test('a refused start moves no status', () async {
      final repo = makeRepo();
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final created = await repo.create(
        companyId: 'co',
        draft: task(
          statusId: 'backlog-id',
          timeLog: [block(tomorrow, const Duration(hours: 2))],
        ),
      );

      expect(
        await repo.startTimer(
          companyId: 'co',
          taskId: created.entity.id,
          startStatusId: 'in-progress-id',
        ),
        TaskStartResult.needsConfirmation,
      );
      final stored = await repo
          .watch(companyId: 'co', id: created.entity.id)
          .first;
      expect(stored!.statusId, 'backlog-id');
    });

    test('the is_running COLUMN and the payload can never disagree', () async {
      // The desync this whole sorting discipline exists to prevent: the column
      // is written from the in-memory list's `.last`, the payload from
      // `toApiJson`, and `_fromRow` reads the domain back out of the payload.
      // Save an out-of-order log — `weekly_merge` and `addEntry` both can —
      // and if the two orders differ, `watchRunning` counts a timer that
      // `stopRunningTimer` then refuses to stop.
      final repo = makeRepo();
      final now = DateTime.now();
      final created = await repo.create(companyId: 'co', draft: task());
      final id = created.entity.id;
      await repo.save(
        companyId: 'co',
        task: created.entity.copyWith(
          timeLog: [
            TimeEntry(start: now, stop: null),
            block(
              now.subtract(const Duration(hours: 3)),
              const Duration(hours: 1),
            ),
          ],
        ),
      );

      final stored = await repo.watch(companyId: 'co', id: id).first;
      expect(stored!.timeLog.last.isRunning, isTrue);
      expect(stored.isRunning, isTrue);
      expect(await repo.watchRunningCount(companyId: 'co').first, 1);
      await repo.stopRunningTimer(companyId: 'co', taskId: id);
      expect(await repo.watchRunningCount(companyId: 'co').first, 0);
    });
  });

  group('stopRunningTimer from a home-screen widget', () {
    // Whole seconds: the wire log is second-resolution.
    DateTime secs(DateTime d) => DateTime.fromMillisecondsSinceEpoch(
      d.millisecondsSinceEpoch ~/ 1000 * 1000,
    );

    Future<(TaskRepository, String, DateTime)> running() async {
      final repo = makeRepo();
      final start = secs(DateTime.now().subtract(const Duration(hours: 2)));
      final created = await repo.create(
        companyId: 'co',
        draft: task(timeLog: [TimeEntry(start: start, stop: null)]),
      );
      return (repo, created.entity.id, start);
    }

    test('stops at the time the stop was asked for, not now', () async {
      final (repo, id, start) = await running();
      final at = start.add(const Duration(minutes: 30));
      expect(
        await repo.stopRunningTimer(companyId: 'co', taskId: id, stopAt: at),
        TimerStopResult.stopped,
      );
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(after!.timeLog.last.stop!.isAtSameMomentAs(at), isTrue);
    });

    test('a stop time before the entry started is clamped to it', () async {
      final (repo, id, start) = await running();
      await repo.stopRunningTimer(
        companyId: 'co',
        taskId: id,
        stopAt: start.subtract(const Duration(hours: 1)),
      );
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(after!.timeLog.last.stop!.isAtSameMomentAs(start), isTrue);
    });

    test('a task restarted elsewhere since is left running', () async {
      final (repo, id, start) = await running();
      final stopped = await repo.stopRunningTimer(
        companyId: 'co',
        taskId: id,
        runningSince: start.add(const Duration(minutes: 5)),
      );
      expect(stopped, TimerStopResult.changedElsewhere);
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(after!.isRunning, isTrue);
    });

    test('the running entry the widget saw is stopped', () async {
      final (repo, id, start) = await running();
      expect(
        await repo.stopRunningTimer(
          companyId: 'co',
          taskId: id,
          runningSince: start,
        ),
        TimerStopResult.stopped,
      );
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(after!.isRunning, isFalse);
    });
  });

  // docs/timer-everywhere.md: a quick start and an Undo Stop from outside
  // the app, applied later through the outbox.
  group('the timer outside the app', () {
    DateTime secs(DateTime d) => DateTime.fromMillisecondsSinceEpoch(
      d.millisecondsSinceEpoch ~/ 1000 * 1000,
    );

    List<(int?, int?)> spans(List<TimeEntry> log) => [
      for (final e in log)
        (e.start?.millisecondsSinceEpoch, e.stop?.millisecondsSinceEpoch),
    ];

    Future<int> queued() async => (await db.outboxDao.nextReady(
      companyId: 'co',
      now: 9999999999999,
    )).length;

    test('a quick start starts at the tap, not when it was applied, and is '
        'queued for the server', () async {
      final repo = makeRepo();
      final id = (await repo.create(companyId: 'co', draft: task())).entity.id;
      final before = await queued();
      final tap = secs(DateTime.now().subtract(const Duration(minutes: 40)));
      expect(
        await repo.startTimer(companyId: 'co', taskId: id, startAt: tap),
        TaskStartResult.started,
      );
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(after!.timeLog.single.start!.isAtSameMomentAs(tap), isTrue);
      expect(after.isRunning, isTrue);
      expect(await queued(), greaterThan(before));
    });

    test('a quick start whose tap is past work logged since is not plain: '
        'nothing is written', () async {
      final repo = makeRepo();
      final now = secs(DateTime.now());
      final worked = TimeEntry(
        start: now.subtract(const Duration(minutes: 30)),
        stop: now.subtract(const Duration(minutes: 10)),
      );
      final id = (await repo.create(
        companyId: 'co',
        draft: task(timeLog: [worked]),
      )).entity.id;
      final result = await repo.startTimer(
        companyId: 'co',
        taskId: id,
        startAt: now.subtract(const Duration(hours: 1)),
      );
      expect(result, TaskStartResult.blocked);
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(after!.timeLog, hasLength(1));
      expect(after.isRunning, isFalse);
    });

    Future<(TaskRepository, String, DateTime)> stopped() async {
      final repo = makeRepo();
      final start = secs(DateTime.now().subtract(const Duration(hours: 2)));
      final stop = secs(DateTime.now().subtract(const Duration(minutes: 5)));
      final id = (await repo.create(
        companyId: 'co',
        draft: task(
          timeLog: [
            TimeEntry(
              start: start.subtract(const Duration(days: 1)),
              stop: start.subtract(const Duration(hours: 20)),
            ),
            TimeEntry(start: start, stop: stop),
          ],
        ),
      )).entity.id;
      return (repo, id, start);
    }

    test(
      'Undo Stop runs the stopped session again, from its own start',
      () async {
        final (repo, id, start) = await stopped();
        final before = await queued();
        expect(
          await repo.reopenStoppedTimer(
            companyId: 'co',
            taskId: id,
            runningSince: start,
          ),
          TimerReopenResult.reopened,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(after!.isRunning, isTrue);
        expect(after.timeLog.last.start!.isAtSameMomentAs(start), isTrue);
        expect(after.timeLog, hasLength(2));
        expect(await queued(), greaterThan(before));
      },
    );

    test(
      'a second Undo is no news; another session is changed elsewhere',
      () async {
        final (repo, id, start) = await stopped();
        expect(
          await repo.reopenStoppedTimer(
            companyId: 'co',
            taskId: id,
            runningSince: start.add(const Duration(minutes: 1)),
          ),
          TimerReopenResult.changedElsewhere,
        );
        await repo.reopenStoppedTimer(
          companyId: 'co',
          taskId: id,
          runningSince: start,
        );
        expect(
          await repo.reopenStoppedTimer(
            companyId: 'co',
            taskId: id,
            runningSince: start,
          ),
          TimerReopenResult.running,
        );
      },
    );

    // docs/watch-apps.md: a booked start answered on the wrist, applied as of
    // the tap, and a wrist start taken back.
    group('a watch answer to a booking', () {
      final clock = DateTime(2026, 9, 14, 12);
      final booking = TimeEntry(
        start: DateTime(2026, 9, 14, 11, 30),
        stop: DateTime(2026, 9, 14, 13, 30),
      );
      final tap = DateTime(2026, 9, 14, 11, 42);

      Future<(TaskRepository, String)> booked() async {
        final repo = TaskRepository(
          db: db,
          api: _FakeTasksApi(),
          now: () => clock,
        );
        final id = (await repo.create(
          companyId: 'co',
          draft: task(
            timeLog: [booking],
          ).copyWith(dueDate: const Date(2026, 9, 14)),
        )).entity.id;
        return (repo, id);
      }

      test('From the booking runs it from its own start', () async {
        final (repo, id) = await booked();
        expect(
          await repo.startTimer(
            companyId: 'co',
            taskId: id,
            startAt: tap,
            claimFrom: TaskClaimFrom.booking,
            bookedStart: booking.start,
          ),
          TaskStartResult.claimed,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(after!.isRunning, isTrue);
        expect(
          after.timeLog.single.start!.isAtSameMomentAs(booking.start!),
          isTrue,
        );
      });

      test('From now runs it from the tap', () async {
        final (repo, id) = await booked();
        expect(
          await repo.startTimer(
            companyId: 'co',
            taskId: id,
            startAt: tap,
            bookedStart: booking.start,
          ),
          TaskStartResult.claimed,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(after!.timeLog.single.start!.isAtSameMomentAs(tap), isTrue);
      });

      test('an answer to another booking, or with none named, writes '
          'nothing', () async {
        final (repo, id) = await booked();
        expect(
          await repo.startTimer(
            companyId: 'co',
            taskId: id,
            startAt: tap,
            bookedStart: DateTime(2026, 9, 14, 9),
          ),
          TaskStartResult.blocked,
        );
        expect(
          await repo.startTimer(companyId: 'co', taskId: id, startAt: tap),
          TaskStartResult.blocked,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(spans(after!.timeLog), spans([booking]));
      });

      test('Cancel puts a claimed booking back as it was', () async {
        final (repo, id) = await booked();
        await repo.startTimer(
          companyId: 'co',
          taskId: id,
          startAt: tap,
          bookedStart: booking.start,
        );
        expect(
          await repo.cancelStartedTimer(
            companyId: 'co',
            taskId: id,
            runningSince: tap,
            bookedStart: booking.start,
            bookedEnd: booking.stop,
          ),
          TimerCancelResult.cancelled,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(spans(after!.timeLog), spans([booking]));
        expect(after.isRunning, isFalse);
      });
    });

    test('Cancel removes the entry a wrist start made, only that one, and '
        'compares to the second', () async {
      final repo = makeRepo();
      final earlier = TimeEntry(
        start: secs(DateTime.now().subtract(const Duration(hours: 3))),
        stop: secs(DateTime.now().subtract(const Duration(hours: 2))),
      );
      final since = secs(DateTime.now().subtract(const Duration(seconds: 8)));
      final id = (await repo.create(
        companyId: 'co',
        draft: task(
          timeLog: [
            earlier,
            TimeEntry(start: since, stop: null),
          ],
        ),
      )).entity.id;
      expect(
        await repo.cancelStartedTimer(
          companyId: 'co',
          taskId: id,
          runningSince: since.add(const Duration(seconds: 5)),
        ),
        TimerCancelResult.changedElsewhere,
      );
      expect(
        await repo.cancelStartedTimer(
          companyId: 'co',
          taskId: id,
          // The watch's tap time keeps its milliseconds; the log doesn't.
          runningSince: since.add(const Duration(milliseconds: 420)),
        ),
        TimerCancelResult.cancelled,
      );
      final after = await repo.watch(companyId: 'co', id: id).first;
      expect(spans(after!.timeLog), spans([earlier]));
      expect(
        await repo.cancelStartedTimer(
          companyId: 'co',
          taskId: id,
          runningSince: since,
        ),
        TimerCancelResult.notRunning,
      );
    });

    // Review fix 1: a wrist start that RESUMED a rounded entry (#220) runs
    // from that entry's own start; taking it back must not delete the
    // session worked before it.
    group('Cancel of a start that resumed an earlier entry', () {
      Future<(TaskRepository, String, TimeEntry, DateTime)> resumed() async {
        final repo = makeRepo();
        final start = secs(
          DateTime.now().subtract(const Duration(minutes: 40)),
        );
        final stop = secs(DateTime.now().subtract(const Duration(minutes: 3)));
        final tap = secs(DateTime.now().subtract(const Duration(minutes: 1)));
        final worked = TimeEntry(start: start, stop: stop, description: 'kept');
        final id = (await repo.create(
          companyId: 'co',
          draft: task(timeLog: [worked.copyWith(stop: null)]),
        )).entity.id;
        return (repo, id, worked, tap);
      }

      test('never removes the entry that began before the start', () async {
        final (repo, id, worked, tap) = await resumed();
        expect(
          await repo.cancelStartedTimer(
            companyId: 'co',
            taskId: id,
            runningSince: worked.start!,
            startedAt: tap,
          ),
          TimerCancelResult.changedElsewhere,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(after!.timeLog, hasLength(1));
        expect(after.isRunning, isTrue);
      });

      test('puts back the stop it had', () async {
        final (repo, id, worked, tap) = await resumed();
        expect(
          await repo.cancelStartedTimer(
            companyId: 'co',
            taskId: id,
            runningSince: worked.start!,
            startedAt: tap,
            restoreStop: worked.stop,
          ),
          TimerCancelResult.cancelled,
        );
        final after = await repo.watch(companyId: 'co', id: id).first;
        expect(spans(after!.timeLog), spans([worked]));
        expect(after.timeLog.single.description, 'kept');
      });
    });

    test('a Stop guarded by a tap time with milliseconds still stops the '
        'session the server echoed in whole seconds', () async {
      final repo = makeRepo();
      final since = secs(DateTime.now().subtract(const Duration(minutes: 20)));
      final id = (await repo.create(
        companyId: 'co',
        draft: task(timeLog: [TimeEntry(start: since, stop: null)]),
      )).entity.id;
      expect(
        await repo.stopRunningTimer(
          companyId: 'co',
          taskId: id,
          runningSince: since.add(const Duration(milliseconds: 730)),
        ),
        TimerStopResult.stopped,
      );
    });

    test("Undo Stop honours the caller's edit rule", () async {
      final (repo, id, start) = await stopped();
      expect(
        await repo.reopenStoppedTimer(
          companyId: 'co',
          taskId: id,
          runningSince: start,
          only: (_) => false,
        ),
        TimerReopenResult.refused,
      );
    });
  });

  test('startTimer appends a running entry (B7 bulk start)', () async {
    final repo = makeRepo();
    final created = await repo.create(companyId: 'co', draft: task());
    final id = created.entity.id;

    await repo.startTimer(companyId: 'co', taskId: id);

    final after = await repo.watchByRealId(companyId: 'co', id: id).first;
    expect(after, isNotNull);
    expect(after!.timeLog, hasLength(1));
    expect(after.isRunning, isTrue);
  });

  test('startTimer starts a blank, billable entry — nothing carries from the '
      'last one (invoiceninja/app#210)', () async {
    final repo = makeRepo();
    final created = await repo.create(
      companyId: 'co',
      draft: task(
        timeLog: [
          // Real (non-zero) timestamps: unix second 0 is the "no time"
          // sentinel and would round-trip to a null start and be dropped.
          // Last entry is NON-billable to prove billable is not inherited.
          TimeEntry(
            start: DateTime.utc(2026, 1, 1, 9),
            stop: DateTime.utc(2026, 1, 1, 10),
            description: 'Design work',
            billable: false,
          ),
        ],
      ),
    );
    final id = created.entity.id;

    await repo.startTimer(companyId: 'co', taskId: id);

    final after = await repo.watchByRealId(companyId: 'co', id: id).first;
    expect(after!.timeLog, hasLength(2));
    final running = after.timeLog.last;
    expect(running.isRunning, isTrue);
    expect(running.description, isEmpty, reason: 'a new piece of work');
    expect(running.billable, isTrue, reason: 'a new timer starts billable');
  });

  test('watchRunningCount + stopAllRunning cover concurrent timers', () async {
    final repo = makeRepo();
    final a = await repo.create(companyId: 'co', draft: task());
    final b = await repo.create(companyId: 'co', draft: task());
    await repo.startTimer(companyId: 'co', taskId: a.entity.id);
    await repo.startTimer(companyId: 'co', taskId: b.entity.id);

    expect(await repo.watchRunningCount(companyId: 'co').first, 2);

    await repo.stopAllRunning(companyId: 'co');
    expect(await repo.watchRunningCount(companyId: 'co').first, 0);
  });

  test(
    'the shell streams leave out the task whose edit screen is open',
    () async {
      // invoiceninja/app#204: the form's Stop is a draft until Save, so the
      // pill kept ticking beside it. The shell passes that task's id and the
      // pill and dock leave it out — but still show any other running timer.
      final repo = makeRepo();
      final a = await repo.create(companyId: 'co', draft: task());
      final b = await repo.create(companyId: 'co', draft: task());
      await repo.startTimer(companyId: 'co', taskId: a.entity.id);
      await repo.startTimer(companyId: 'co', taskId: b.entity.id);
      final newest = (await repo.watchRunning(companyId: 'co').first)!.id;
      final other = newest == a.entity.id ? b.entity.id : a.entity.id;

      expect(
        (await repo.watchRunning(companyId: 'co', exceptTaskId: newest).first)
            ?.id,
        other,
      );
      expect(
        await repo
            .watchRunningCount(companyId: 'co', exceptTaskId: newest)
            .first,
        1,
      );

      await repo.stopRunningTimer(companyId: 'co', taskId: other);
      expect(
        await repo.watchRunning(companyId: 'co', exceptTaskId: newest).first,
        isNull,
      );
      expect(
        await repo
            .watchRunningCount(companyId: 'co', exceptTaskId: newest)
            .first,
        0,
      );
      expect((await repo.watchRunning(companyId: 'co').first)?.id, newest);
    },
  );

  test('watchDueNow leaves out the task whose edit screen is open', () async {
    // A live slot: the clock is inside it. Before this fix `watchBooked`
    // asked for a block that *starts* after now, so "Due now" never had a row.
    final repo = makeRepo();
    final now = DateTime.now();
    final start = now.subtract(const Duration(minutes: 10));
    final booked = await repo.create(
      companyId: 'co',
      draft: task(
        // The anchor that tells a live booking from a block of worked time.
        dueDate: Date(start.year, start.month, start.day),
        timeLog: [
          TimeEntry(start: start, stop: now.add(const Duration(minutes: 50))),
        ],
      ),
    );
    final id = booked.entity.id;
    expect((await repo.watchDueNow(companyId: 'co').first)?.id, id);
    expect(
      await repo.watchDueNow(companyId: 'co', exceptTaskId: id).first,
      isNull,
    );
  });

  test('watchDueNow finds a live booking with a block worked inside it — '
      'the last entry by start has already ended', () async {
    final repo = makeRepo();
    final now = DateTime.now();
    final start = now.subtract(const Duration(hours: 3));
    final booked = await repo.create(
      companyId: 'co',
      draft: task(
        dueDate: Date(start.year, start.month, start.day),
        timeLog: [
          TimeEntry(start: start, stop: now.add(const Duration(hours: 5))),
          TimeEntry(
            start: now.subtract(const Duration(hours: 2)),
            stop: now.subtract(const Duration(minutes: 90)),
          ),
        ],
      ),
    );
    expect(
      (await repo.watchDueNow(companyId: 'co').first)?.id,
      booked.entity.id,
    );
  });

  test('stopAllRunning(only:) leaves the timers it refuses running', () async {
    // The pill's "Stop all" passes the user's edit rule: every running timer
    // in the company is in Drift, a teammate's too, and the server refuses
    // (401) the save of a task the user may not edit.
    final repo = makeRepo();
    final mine = await repo.create(companyId: 'co', draft: task());
    final theirs = await repo.create(companyId: 'co', draft: task());
    await repo.startTimer(companyId: 'co', taskId: mine.entity.id);
    await repo.startTimer(companyId: 'co', taskId: theirs.entity.id);

    await repo.stopAllRunning(
      companyId: 'co',
      only: (t) => t.id == mine.entity.id,
    );

    final a = await repo.watch(companyId: 'co', id: mine.entity.id).first;
    final b = await repo.watch(companyId: 'co', id: theirs.entity.id).first;
    expect(a!.isRunning, isFalse);
    expect(b!.isRunning, isTrue);
    expect(await repo.watchRunningCount(companyId: 'co').first, 1);
  });

  test('startTimer is a no-op on a soft-deleted task', () async {
    final repo = makeRepo();
    final created = await repo.create(
      companyId: 'co',
      draft: task(
        timeLog: [
          TimeEntry(
            start: DateTime.utc(2026, 1, 1, 9),
            stop: DateTime.utc(2026, 1, 1, 10),
          ),
        ],
      ),
    );
    final id = created.entity.id;
    // Soft-delete through the real flow: `markDeletedDirty` flips the
    // is_deleted column, and `_fromRow` overlays it so the domain isDeleted
    // (which startTimer guards on) reflects it immediately.
    await repo.delete(companyId: 'co', id: id);

    await repo.startTimer(companyId: 'co', taskId: id);

    // The guard blocked appending a running entry: still the single stopped
    // one, and not running. (`watchByRealId` maps through `_fromRow` and does
    // not filter deleted rows, so it still surfaces the soft-deleted task.)
    final after = await repo.watchByRealId(companyId: 'co', id: id).first;
    expect(after, isNotNull);
    expect(after!.isRunning, isFalse);
    expect(after.timeLog, hasLength(1));
  });

  group('watchPage extraFilters mirrors (H1)', () {
    test('task_status narrows locally and hides invoiced rows', () async {
      final repo = makeRepo();
      await repo.create(
        companyId: 'co',
        draft: task(statusId: 's1'),
      );
      await repo.create(
        companyId: 'co',
        draft: task(statusId: 's2'),
      );
      // Matches the status but is invoiced — the server pairs task_status
      // with whereNull(invoice_id), so the local mirror must exclude it.
      await repo.create(
        companyId: 'co',
        draft: task(statusId: 's1', invoiceId: 'inv_1'),
      );

      final rows = await repo
          .watchPage(
            companyId: 'co',
            extraFilters: const {
              'task_status': {'s1'},
            },
          )
          .first;
      expect(rows, hasLength(1));
      expect(rows.single.statusId, 's1');
      expect(rows.single.isInvoiced, isFalse);
    });

    test('project_tasks narrows locally', () async {
      final repo = makeRepo();
      await repo.create(
        companyId: 'co',
        draft: task(projectId: 'p1'),
      );
      await repo.create(
        companyId: 'co',
        draft: task(projectId: 'p2'),
      );

      final rows = await repo
          .watchPage(
            companyId: 'co',
            extraFilters: const {
              'project_tasks': {'p1'},
            },
          )
          .first;
      expect(rows, hasLength(1));
      expect(rows.single.projectId, 'p1');
    });

    test('save/create stamp the denormalized tag_names sort key from the '
        'local tag cache (offline rows are dirty — the server echo cannot '
        'refresh it, so sort-by-tags would go stale)', () async {
      final repo = makeRepo();
      await db
          .into(db.tags)
          .insert(
            TagsCompanion.insert(
              id: 't1',
              companyId: 'co',
              entityType: const Value('task'),
              name: const Value('Design'),
              updatedAt: 0,
              payload: '{}',
            ),
          );

      final created = await repo.create(
        companyId: 'co',
        draft: task(tagIds: const ['t1']),
      );
      var row = await db.taskDao.getByIds(
        companyId: 'co',
        ids: [created.entity.id],
      );
      expect(row.single.tagNames, 'design');

      await repo.save(
        companyId: 'co',
        task: created.entity.copyWith(tagIds: const []),
      );
      row = await db.taskDao.getByIds(
        companyId: 'co',
        ids: [created.entity.id],
      );
      expect(row.single.tagNames, '', reason: 'tag removal clears the key');
    });

    /// The quiet half of the `tmp_` tag bug: a tag whose inline create drained
    /// while the task form was open has had its tmp row deleted, so the draft's
    /// id names nothing. `resolveTagNames` did `byId[id] ?? ''` and
    /// `joinTagNames` drops empties, so the row's `tag_names` sort key silently
    /// lost that tag — and the stored payload kept a token only the sync drain
    /// could rescue.
    test('create canonicalizes a tmp tag id whose create already round-tripped '
        '(tag_names and the stored ids both follow the remap)', () async {
      final repo = makeRepo();
      // The post-drain state: real tag row present, tmp row gone, alias written.
      await db
          .into(db.tags)
          .insert(
            TagsCompanion.insert(
              id: 'real9',
              companyId: 'co',
              entityType: const Value('task'),
              name: const Value('Design'),
              updatedAt: 0,
              payload: '{}',
            ),
          );
      await db.idRemapDao.remember(
        entityType: 'tag',
        tempId: 'tmp_1f3c',
        realId: 'real9',
        now: 0,
      );

      final created = await repo.create(
        companyId: 'co',
        draft: task(tagIds: const ['tmp_1f3c']),
      );

      final row = await db.taskDao.getByIds(
        companyId: 'co',
        ids: [created.entity.id],
      );
      expect(row.single.tagNames, 'design', reason: 'sort key keeps the tag');
      expect(created.entity.tagIds, [
        'real9',
      ], reason: 'the stored id follows the remap, not just the sort key');
    });

    test(
      'canonicalizing collapses a draft holding both the tmp and real id',
      () async {
        // Reachable on rows saved before this shipped: the picker filtered its
        // pool by raw id, so after the swap it re-offered the just-created tag
        // under its real id and appended a second entry for the same tag.
        final repo = makeRepo();
        await db.idRemapDao.remember(
          entityType: 'tag',
          tempId: 'tmp_1f3c',
          realId: 'real9',
          now: 0,
        );

        final created = await repo.create(
          companyId: 'co',
          draft: task(tagIds: const ['tmp_1f3c', 'real9']),
        );

        expect(created.entity.tagIds, ['real9']);
      },
    );

    test('tag_ids narrows post-decode with OR membership', () async {
      final repo = makeRepo();
      await repo.create(
        companyId: 'co',
        draft: task(tagIds: const ['t1', 't2']),
      );
      await repo.create(
        companyId: 'co',
        draft: task(tagIds: const ['t3']),
      );
      await repo.create(companyId: 'co', draft: task());

      final rows = await repo
          .watchPage(
            companyId: 'co',
            extraFilters: const {
              'tag_ids': {'t1', 't3'},
            },
          )
          .first;
      // OR semantics: any selected tag matches (server whereIn parity).
      expect(rows, hasLength(2));
      expect(rows.every((t) => t.tagIds.isNotEmpty), isTrue);
    });
  });

  test('startTimer is a no-op on an invoiced task', () async {
    final repo = makeRepo();
    final created = await repo.create(
      companyId: 'co',
      draft: task(invoiceId: 'inv_1'),
    );

    await repo.startTimer(companyId: 'co', taskId: created.entity.id);

    final after = await repo
        .watchByRealId(companyId: 'co', id: created.entity.id)
        .first;
    expect(after!.isRunning, isFalse);
    expect(after.timeLog, isEmpty);
  });

  // TaskRepository isn't registered on the shared contract (see
  // `_base_entity_repository_contract.dart`), so the timestamp-survival check
  // every other entity gets from there lives here instead.
  test('a locally-edited task keeps its server timestamps and creator', () async {
    final repo = makeRepo();
    const seconds = 1700000000;
    final seeded = Task.fromApi(
      const TaskApi(
        id: 't_1',
        userId: 'u_9',
        updatedAt: seconds,
        createdAt: seconds,
      ),
    );
    await repo.save(companyId: 'co', task: seeded);

    // `toApiJson` (rightly) omits `created_at` / `updated_at`, and the same map
    // is written into the Drift `payload` column — so a `_fromRow` that decodes
    // the payload without overlaying the columns reports epoch 0, which the
    // list paints as 1 Jan 1970. `user_id` has no column at all, which is why
    // `Task.toApiJson` emits it.
    final after = await repo.watchByRealId(companyId: 'co', id: 't_1').first;
    expect(after, isNotNull);
    expect(after!.updatedAt.millisecondsSinceEpoch ~/ 1000, seconds);
    expect(after.createdAt.millisecondsSinceEpoch ~/ 1000, seconds);
    expect(after.userId, 'u_9', reason: 'the created-by column needs this');
  });

  // -- /refresh delta top-up (invoiceninja/app#170) ----------------------
  //
  // Tasks are the one browsable entity not registered against the shared
  // `BaseEntityRepository` contract, so the delta behaviour the contract
  // covers for the other thirteen is pinned here instead. Worth having on its
  // own: `_apiToCompanion` encodes the `time_log`, and a delta is the only
  // path that writes it without a list fetch in front of it.
  group('applyRefreshDelta', () {
    test(
      'upserts rows and advances the cursor without claiming a full sync',
      () async {
        final repo = makeRepo();
        // A cursor a page-1 fetch already stored — a delta only moves one.
        await db.syncStateDao.writeCursor(
          companyId: 'co',
          entityType: 'task',
          updatedAt: 50,
          id: 'seed',
          now: 0,
        );
        await repo.applyRefreshDelta(
          companyId: 'co',
          bundle: const [
            TaskApi(id: 't_d1', description: 'A', updatedAt: 100),
            TaskApi(id: 't_d2', description: 'B', updatedAt: 200),
          ],
        );

        final row = await repo.watchByRealId(companyId: 'co', id: 't_d2').first;
        expect(row, isNotNull);
        expect(row!.description, 'B');

        final cursor = await db.syncStateDao.read(
          companyId: 'co',
          entityType: 'task',
        );
        expect(cursor.updatedAt, 200);
        expect(cursor.lastFullAt, isNull);
      },
    );

    test('never seeds a cursor', () async {
      // The contract's twin: no cursor means the list never fetched page 1,
      // and a seeded one would narrow every later page 1 to the delta.
      final repo = makeRepo();
      await repo.applyRefreshDelta(
        companyId: 'co',
        bundle: const [TaskApi(id: 't_s1', description: 'A', updatedAt: 100)],
      );

      final row = await repo.watchByRealId(companyId: 'co', id: 't_s1').first;
      expect(row, isNotNull);
      final cursor = await db.syncStateDao.read(
        companyId: 'co',
        entityType: 'task',
      );
      expect(cursor.isEmpty, isTrue);
    });

    test('a newer row replaces the one already stored', () async {
      // Paired with the drop test below: together they pin that the staleness
      // guard discriminates rather than rejecting everything.
      final repo = makeRepo();
      await repo.applyRefreshDelta(
        companyId: 'co',
        bundle: const [TaskApi(id: 't_n1', description: 'Old', updatedAt: 100)],
      );
      await repo.applyRefreshDelta(
        companyId: 'co',
        bundle: const [TaskApi(id: 't_n1', description: 'New', updatedAt: 300)],
      );

      final row = await repo.watchByRealId(companyId: 'co', id: 't_n1').first;
      expect(row!.description, 'New');
      expect(row.updatedAt.millisecondsSinceEpoch ~/ 1000, 300);
    });

    test('drops a row older than the one already stored', () async {
      final repo = makeRepo();
      await repo.applyRefreshDelta(
        companyId: 'co',
        bundle: const [TaskApi(id: 't_r1', description: 'New', updatedAt: 200)],
      );
      await repo.applyRefreshDelta(
        companyId: 'co',
        bundle: const [TaskApi(id: 't_r1', description: 'Old', updatedAt: 100)],
      );

      final row = await repo.watchByRealId(companyId: 'co', id: 't_r1').first;
      expect(row!.description, 'New');
      expect(row.updatedAt.millisecondsSinceEpoch ~/ 1000, 200);
    });

    test('an empty delta writes nothing and leaves the cursor alone', () async {
      final repo = makeRepo();
      await repo.applyRefreshDelta(companyId: 'co', bundle: const []);
      final cursor = await db.syncStateDao.read(
        companyId: 'co',
        entityType: 'task',
      );
      expect(cursor.isEmpty, isTrue);
    });
  });

  group('fetchWorkedSince', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() async => db.close());
    final since = DateTime(2027, 3, 9);
    Future<List<Task>> stored(TaskRepository repo, String companyId) =>
        repo.watchAllActive(companyId: companyId).first;

    test('reads to the last page', () async {
      final api = _PagedTasksApi(
        (page) => [
          for (var i = 0; i < (page < 3 ? 100 : 1); i++)
            TaskApi(id: 't$page-$i', updatedAt: 5),
        ],
      );
      final repo = TaskRepository(db: db, api: api);
      await repo.fetchWorkedSince(companyId: 'co', since: since);
      expect(api.pages, [1, 2, 3]);
      expect(await stored(repo, 'co'), hasLength(201));
    });

    test('asks nothing while another company has the token', () async {
      final api = _PagedTasksApi((_) => [const TaskApi(id: 'a', updatedAt: 5)]);
      final repo = TaskRepository(db: db, api: api)
        ..activeCompanyId = () => 'old';
      await expectLater(
        repo.fetchWorkedSince(companyId: 'new', since: since),
        throwsA(isA<CompanySwitchedException>()),
      );
      expect(api.pages, isEmpty);
      expect(await stored(repo, 'new'), isEmpty);
    });

    test('stores nothing that arrives after a switch', () async {
      var active = 'old';
      final api = _PagedTasksApi((_) {
        active = 'new';
        return [const TaskApi(id: 'a', updatedAt: 5)];
      });
      final repo = TaskRepository(db: db, api: api)
        ..activeCompanyId = () => active;
      await expectLater(
        repo.fetchWorkedSince(companyId: 'old', since: since),
        throwsA(isA<CompanySwitchedException>()),
      );
      expect(await stored(repo, 'old'), isEmpty);
      expect(await stored(repo, 'new'), isEmpty);
    });

    test('says when there is too much to read', () async {
      final api = _PagedTasksApi(
        (page) => [
          for (var i = 0; i < 100; i++) TaskApi(id: 't$i', updatedAt: 5),
        ],
      );
      await expectLater(
        TaskRepository(
          db: db,
          api: api,
        ).fetchWorkedSince(companyId: 'co', since: since),
        throwsA(isA<TooManyWorkedTasksException>()),
      );
      expect(api.pages, hasLength(50));
    });
  });
}

/// The repo paths under test never hit the network, so a throwing stub is
/// sufficient (mirrors `_FakeProductsApi`).
class _FakeTasksApi implements TasksApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Answers a list request with [answer], page by page.
class _PagedTasksApi implements TasksApi {
  _PagedTasksApi(this.answer);
  final List<TaskApi> Function(int page) answer;
  final pages = <int>[];

  @override
  Future<({TaskListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    pages.add(page);
    return (
      data: TaskListApi(data: answer(page)),
      cursorUpdatedAt: null,
      cursorId: null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
