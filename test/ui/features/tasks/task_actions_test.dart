import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart' show CompaniesCompanion;
import 'package:admin/data/db/dao/task_dao.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/api/task_status_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/detail/entity_quick_actions.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/ui/features/tasks/widgets/task_status_dialog.dart';

import '../shell/_shell_test_helpers.dart';

/// H1 gating coverage for `TaskActions.itemsFor`. The single-task billing
/// actions (`newInvoice` / `addToInvoice`) must be disabled for a RUNNING task
/// (billing a live-timer snapshot) and an already-INVOICED task (double-bill +
/// lock), matching admin-portal / React.
final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

Task _task({
  String id = 't1',
  String invoiceId = '',
  List<TimeEntry> log = const [],
}) => Task(
  id: id,
  number: '',
  description: id,
  rate: Decimal.zero,
  invoiceId: invoiceId,
  clientId: 'c1',
  projectId: 'p1',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: 'u1',
  timeLog: log,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

void main() {
  Future<List<EntityActionItem<TaskAction>>> resolveItems(
    WidgetTester tester, {
    required Task task,
  }) async {
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);

    late List<EntityActionItem<TaskAction>> items;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) {
            items = TaskActions.itemsFor(context, task, (_) {});
            return const SizedBox();
          },
        ),
      ),
    );
    return items;
  }

  bool enabledOf(List<EntityActionItem<TaskAction>> items, TaskAction kind) =>
      items.firstWhere((i) => i.kind == kind).enabled;

  testWidgets('billing actions enabled for a stopped, un-invoiced task', (
    tester,
  ) async {
    final items = await resolveItems(
      tester,
      task: _task(
        log: [
          TimeEntry(
            start: DateTime.utc(2026, 1, 1, 9),
            stop: DateTime.utc(2026, 1, 1, 10),
          ),
        ],
      ),
    );
    expect(enabledOf(items, TaskAction.newInvoice), isTrue);
    expect(enabledOf(items, TaskAction.addToInvoice), isTrue);
  });

  testWidgets('a live task takes a comment and a logged call', (tester) async {
    // The Comments tab on a task had nothing to press until these existed;
    // the deleted case is pinned by "a deleted task offers only what does not
    // change it" below.
    final items = await resolveItems(tester, task: _task());
    expect(enabledOf(items, TaskAction.addComment), isTrue);
    expect(enabledOf(items, TaskAction.logCall), isTrue);
  });

  testWidgets('billing actions disabled for a RUNNING task', (tester) async {
    final items = await resolveItems(
      tester,
      task: _task(
        // Last entry has no stop → task.isRunning == true.
        log: [TimeEntry(start: DateTime.utc(2026, 1, 1, 9), stop: null)],
      ),
    );
    expect(enabledOf(items, TaskAction.newInvoice), isFalse);
    expect(enabledOf(items, TaskAction.addToInvoice), isFalse);
  });

  testWidgets('newInvoice disabled for an already-invoiced task', (
    tester,
  ) async {
    final items = await resolveItems(
      tester,
      task: _task(
        invoiceId: 'inv1',
        log: [
          TimeEntry(
            start: DateTime.utc(2026, 1, 1, 9),
            stop: DateTime.utc(2026, 1, 1, 10),
          ),
        ],
      ),
    );
    expect(enabledOf(items, TaskAction.newInvoice), isFalse);
  });

  testWidgets('addToInvoice label carries no :placeholder (app#35)', (
    tester,
  ) async {
    final items = await resolveItems(tester, task: _task());
    final label = items
        .firstWhere((i) => i.kind == TaskAction.addToInvoice)
        .label;
    // The generic `add_to_invoice` string is "Add to invoice :invoice" and
    // this menu fires before an invoice is picked, so it must resolve the
    // dedicated placeholder-free `action_add_to_invoice` instead. Blanking
    // the token is not an acceptable substitute — de/ja put it mid-string.
    expect(label, 'Add To Invoice');
    expect(label, isNot(contains(':')));
  });
  group('Start vs Resume (app#149)', () {
    // "Resume" claims previously-worked time. Offering it on a task whose log
    // is a booking — which `timeLog.isNotEmpty` and `hasStoppedEntries` both
    // answer yes to — was the issue's opening complaint. Exercised through
    // `itemsFor` rather than by grepping for a token, which cannot tell this
    // gate from any other use of the same enum.
    TimeEntry blockAt(DateTime start, Duration length) =>
        TimeEntry(start: start, stop: start.add(length));

    Future<Set<TaskAction>> kindsFor(WidgetTester tester, Task task) async {
      late List<EntityActionItem<TaskAction>> items;
      await tester.pumpWidget(
        wrapWithShell(
          (await buildFixture(
            companies: [const FakeCompany(id: 'co1', name: 'Co')],
          )).services,
          Builder(
            builder: (context) {
              items = TaskActions.itemsFor(context, task, (_) {});
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pump();
      return items.map((i) => i.kind).toSet();
    }

    testWidgets('a task booked ahead offers Start, never Resume', (
      tester,
    ) async {
      final kinds = await kindsFor(
        tester,
        _task(
          log: [
            blockAt(
              DateTime.now().add(const Duration(hours: 3)),
              const Duration(hours: 2),
            ),
          ],
        ),
      );
      expect(kinds, contains(TaskAction.start));
      expect(kinds, isNot(contains(TaskAction.resume)));
    });

    testWidgets('a task with real worked time still offers Resume', (
      tester,
    ) async {
      final kinds = await kindsFor(
        tester,
        _task(
          log: [
            blockAt(
              DateTime.now().subtract(const Duration(hours: 3)),
              const Duration(hours: 1),
            ),
          ],
        ),
      );
      expect(kinds, contains(TaskAction.resume));
      expect(kinds, isNot(contains(TaskAction.start)));
    });

    testWidgets('a task with no log at all offers Start', (tester) async {
      final kinds = await kindsFor(tester, _task());
      expect(kinds, contains(TaskAction.start));
    });
  });

  group('the quick-action strip', () {
    final worked = [
      TimeEntry(
        start: DateTime.utc(2026, 1, 1, 9),
        stop: DateTime.utc(2026, 1, 1, 10),
      ),
    ];

    Future<List<EntityQuickAction<TaskAction>>> quick(
      WidgetTester tester,
      Task task, {
      ValueListenable<bool>? busy,
      FakeCompany company = const FakeCompany(id: 'co1', name: 'Co'),
    }) async {
      final fixture = await buildFixture(companies: [company]);
      addTearDown(fixture.dispose);
      late List<EntityQuickAction<TaskAction>> tiles;
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          Builder(
            builder: (context) {
              tiles = TaskActions.quickItemsFor(
                context,
                task,
                (_) {},
                timerBusy: busy,
              );
              return const SizedBox();
            },
          ),
        ),
      );
      return tiles;
    }

    List<TaskAction> picked(List<EntityQuickAction<TaskAction>> priority) => [
      for (final q in pickQuickActions(priority, max: kQuickActionsNarrowMax))
        q.item.kind,
    ];

    testWidgets('the timer leads, then the ways to bill the time', (
      tester,
    ) async {
      expect(picked(await quick(tester, _task(log: worked))), [
        TaskAction.resume,
        TaskAction.newInvoice,
        TaskAction.addToInvoice,
        TaskAction.clone,
      ]);
    });

    testWidgets('nothing to bill yet: the billing tiles yield their slots', (
      tester,
    ) async {
      expect(picked(await quick(tester, _task())), [
        TaskAction.start,
        TaskAction.clone,
      ]);
    });

    testWidgets('an estimate is something to bill, before any work', (
      tester,
    ) async {
      // A task booked from a quote line and invoiced ahead of the visit is
      // billed at its estimate (`taskBillableHours`).
      final tiles = await quick(
        tester,
        _task().copyWith(estimatedSeconds: 7200),
      );
      expect(picked(tiles), contains(TaskAction.newInvoice));
    });

    testWidgets('a running task offers Stop, and is not billed mid-timer', (
      tester,
    ) async {
      final tiles = await quick(
        tester,
        _task(log: [TimeEntry(start: DateTime.utc(2026, 1, 1, 9), stop: null)]),
      );
      expect(picked(tiles), [TaskAction.stop, TaskAction.clone]);
    });

    testWidgets('only the timer tile carries the busy state', (tester) async {
      final busy = ValueNotifier<bool>(false);
      addTearDown(busy.dispose);
      final tiles = await quick(tester, _task(log: worked), busy: busy);
      for (final q in tiles) {
        expect(
          q.busy,
          TaskActions.isTimerAction(q.item.kind) ? same(busy) : isNull,
          reason: '${q.item.kind}',
        );
      }
      expect(tiles.where((q) => q.busy != null), hasLength(1));
    });

    testWidgets('an invoiced task goes on in a new one, with nothing left to '
        'bill', (tester) async {
      final tiles = await quick(tester, _task(invoiceId: 'inv1', log: worked));
      expect(picked(tiles), [TaskAction.continueTask, TaskAction.clone]);
    });

    testWidgets('none for a deleted or an unsynced task', (tester) async {
      expect(
        await quick(tester, _task(log: worked).copyWith(isDeleted: true)),
        isEmpty,
      );
      expect(await quick(tester, _task(id: 'tmp_1', log: worked)), isEmpty);
    });

    testWidgets('billing and cloning need their own permissions', (
      tester,
    ) async {
      final tiles = await quick(
        tester,
        _task(log: worked),
        company: const FakeCompany(
          id: 'co1',
          name: 'Co',
          isAdmin: false,
          isOwner: false,
          permissions: 'view_task,edit_task',
        ),
      );
      // Edit rights never imply create — of a task (Clone) or of an invoice.
      expect(picked(tiles), [TaskAction.resume]);
    });
  });

  testWidgets('a deleted task offers only what does not change it', (
    tester,
  ) async {
    final items = await resolveItems(
      tester,
      task: _task().copyWith(isDeleted: true),
    );
    final offered = [
      for (final i in items)
        if (i.isVisible) i.kind,
    ];
    expect(offered, [
      TaskAction.viewClient,
      TaskAction.copyLink,
      TaskAction.restore,
    ]);
    // Edit is still in the list, disabled: hidden from every menu, but what
    // a wide list row draws as its greyed pencil so the row's `⋮` keeps its
    // place.
    final edit = items.singleWhere((i) => i.kind == TaskAction.edit);
    expect(edit.isPrimary, isTrue);
    expect(edit.enabled, isFalse);
  });

  // Beta feedback, 2026-12-06: a status could only be changed in the editor.
  group('Change Status', () {
    testWidgets('is offered on a task the server will edit', (tester) async {
      final live = await resolveItems(tester, task: _task());
      expect(enabledOf(live, TaskAction.changeStatus), isTrue);
      // Lock Invoiced Tasks is off here, as by default; with it on,
      // invoiced_task_lock_test.dart.
      final invoiced = await resolveItems(
        tester,
        task: _task(invoiceId: 'inv1'),
      );
      expect(enabledOf(invoiced, TaskAction.changeStatus), isTrue);
      final deleted = await resolveItems(
        tester,
        task: _task().copyWith(isDeleted: true),
      );
      expect([
        for (final i in deleted) i.kind,
      ], isNot(contains(TaskAction.changeStatus)));
    });

    testWidgets('lists the statuses in board order, the current one marked', (
      tester,
    ) async {
      // Built in real time: a store opened in the test's fake zone never
      // finishes a transaction made outside it.
      final fixture = (await tester.runAsync(() async {
        final fixture = await buildFixture(
          companies: [const FakeCompany(id: 'co1', name: 'Co')],
          closeStreamsSynchronously: true,
        );
        await _seedStatuses(fixture);
        return fixture;
      }))!;
      addTearDown(() => tester.runAsync(fixture.dispose));
      String? picked;
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => picked = await showTaskStatusDialog(
                  context,
                  companyId: 'co1',
                  current: 's_w',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      for (var i = 0; i < 20 && find.text('Done').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      expect(top('Ready'), lessThan(top('Waiting')));
      expect(top('Waiting'), lessThan(top('Done')));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('task_status_s_w')),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Done'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(picked, 's_done');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });

    test('moves the task and queues one save; an invoiced one only while '
        'invoiced tasks are not locked', () async {
      final fixture = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Co')],
      );
      addTearDown(fixture.dispose);
      await _seedStatuses(fixture);
      final tasks = fixture.services.tasks;
      Future<bool> move(String id) =>
          tasks.setStatus(companyId: 'co1', taskId: id, statusId: 's_done');
      expect(await move('t1'), isTrue);
      expect(
        (await tasks.watch(companyId: 'co1', id: 't1').first)!.statusId,
        's_done',
      );
      // Already there: nothing to save.
      expect(await move('t2'), isFalse);

      await tasks.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: const TaskApi(
          id: 't5',
          statusId: 's_w',
          invoiceId: 'inv1',
          updatedAt: 1800000000,
        ),
      );
      Future<void> lock(bool on) => fixture.db
          .update(fixture.db.companies)
          .write(CompaniesCompanion(invoiceTaskLock: Value(on)));
      await lock(true);
      expect(await move('t5'), isFalse);

      // invoiceninja/app#266: the company's own setting decides, as on the
      // server and in React.
      await lock(false);
      expect(await move('t5'), isTrue);
      final moved = (await tasks.watch(companyId: 'co1', id: 't5').first)!;
      expect(moved.statusId, 's_done');
      expect(moved.isInvoiced, isTrue);
      final sent = (await fixture.db.outboxDao.pendingRowsForEntity(
        companyId: 'co1',
        entityType: 'task',
        entityId: 't5',
        mutationKind: MutationKind.update.wireName,
      )).single;
      final body = jsonDecode(sent.payload) as Map<String, dynamic>;
      expect(body['status_id'], 's_done');
      // The server takes an invoice_id only with the invoice's own client, so
      // a task with none could not be saved with it.
      expect(body.containsKey('invoice_id'), isFalse);
    });

    test('a list sorted by status follows the board, not the ids', () async {
      final fixture = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Co')],
      );
      addTearDown(fixture.dispose);
      await _seedStatuses(fixture);
      Future<List<String>> ids({required bool ascending}) async => [
        for (final t
            in await fixture.services.tasks
                .watchPage(
                  companyId: 'co1',
                  sortField: TaskFieldIds.taskStatusId,
                  sortAscending: ascending,
                )
                .first)
          t.id,
      ];
      // t1 waits; t2 is done; t3 and t4 are ready, t4 touched last.
      expect(await ids(ascending: true), ['t4', 't3', 't1', 't2']);
      expect(await ids(ascending: false), ['t2', 't1', 't4', 't3']);
    });
  });

  // invoiceninja/app#229.
  test('a list sorts by first and last entry, and by due date', () async {
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);
    final tasks = fixture.services.tasks;
    for (final (id, log, due) in [
      ('march', '[[1772000000,1772003600,"",true]]', '2026-12-01'),
      ('january', '[[1767000000,1767003600,"",true]]', '2026-12-20'),
      // Two entries: the first is what counts.
      (
        'february',
        '[[1770000000,1770003600,"",true],[1780000000,1780003600,"",true]]',
        '2026-12-10',
      ),
      ('unlogged', '', ''),
    ]) {
      await tasks.applyUpdateResponse(
        companyId: 'co1',
        serverResponse: TaskApi(
          id: id,
          timeLog: log,
          dueDate: due,
          updatedAt: 1800000000,
        ),
      );
    }
    Future<List<String>> ids(String field, {bool ascending = true}) async => [
      for (final t
          in await tasks
              .watchPage(
                companyId: 'co1',
                sortField: field,
                sortAscending: ascending,
              )
              .first)
        t.id,
    ];
    expect(await ids(TaskFieldIds.date), [
      'unlogged',
      'january',
      'february',
      'march',
    ]);
    expect(await ids(TaskFieldIds.date, ascending: false), [
      'march',
      'february',
      'january',
      'unlogged',
    ]);
    // The end of the last entry (invoiceninja/app#233): February's second one
    // is the latest of all. A running one counts from its start.
    await tasks.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const TaskApi(
        id: 'running',
        timeLog: '[[1766000000,1766003600,"",true],[1775000000,0,"",true]]',
        dueDate: '2026-12-30',
        updatedAt: 1800000000,
      ),
    );
    expect(await ids(TaskFieldIds.endDate), [
      'unlogged',
      'january',
      'march',
      'running',
      'february',
    ]);
    expect(await ids(TaskFieldIds.dueDate), [
      'unlogged',
      'march',
      'february',
      'january',
      'running',
    ]);
  });

  group('lifecycle actions need edit_task', () {
    Future<List<TaskAction>> kinds(
      WidgetTester tester,
      Task task,
      String permissions,
    ) async {
      final fixture = await buildFixture(
        companies: [
          FakeCompany(
            id: 'co1',
            name: 'Co',
            isAdmin: false,
            isOwner: false,
            permissions: permissions,
          ),
        ],
      );
      addTearDown(fixture.dispose);
      late List<EntityActionItem<TaskAction>> items;
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          Builder(
            builder: (context) {
              items = TaskActions.itemsFor(context, task, (_) {});
              return const SizedBox();
            },
          ),
        ),
      );
      return [for (final i in items) i.kind];
    }

    testWidgets('a viewer is offered none of them', (tester) async {
      // The server authorizes all three through the edit policy; ungated,
      // the record's state banner offered a viewer a Restore it would refuse.
      final active = await kinds(tester, _task(), 'view_task');
      expect(active, isNot(contains(TaskAction.archive)));
      expect(active, isNot(contains(TaskAction.delete)));
    });

    testWidgets('an editor is', (tester) async {
      final active = await kinds(tester, _task(), 'edit_task');
      expect(active, containsAll([TaskAction.archive, TaskAction.delete]));
      // …and still may not clone: that is a create.
      expect(active, isNot(contains(TaskAction.clone)));
    });

    testWidgets('Restore follows the same rule', (tester) async {
      final archived = _task().copyWith(archivedAt: DateTime.utc(2026, 5, 1));
      expect(
        await kinds(tester, archived, 'view_task'),
        isNot(contains(TaskAction.restore)),
      );
    });
  });
}

/// Three statuses whose ids sort the other way to their places on the board,
/// and four tasks in them.
Future<void> _seedStatuses(ShellFixture fixture) async {
  await fixture.services.taskStatuses.applyBundle(
    companyId: 'co1',
    bundle: const [
      TaskStatusApi(id: 's_z', name: 'Ready', statusOrder: 1),
      TaskStatusApi(id: 's_w', name: 'Waiting', statusOrder: 2),
      TaskStatusApi(id: 's_done', name: 'Done', statusOrder: 3),
    ],
  );
  for (final (i, (id, status)) in [
    ('t1', 's_w'),
    ('t2', 's_done'),
    ('t3', 's_z'),
    ('t4', 's_z'),
  ].indexed) {
    await fixture.services.tasks.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: TaskApi(
        id: id,
        description: id,
        statusId: status,
        updatedAt: 1800000000 + i,
      ),
    );
  }
}
