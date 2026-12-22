// The status tabs count what is left under the search and the filters, with the
// very query the rows come from (invoiceninja/app#263).
// docs/entity-lists.md § A tab's count follows the search and the filters.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/ui/features/tasks/view_models/task_list_view_model.dart';

class _EmptyTasks implements TasksApi {
  @override
  Future<({TaskListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async => (
    data: const TaskListApi(data: <TaskApi>[]),
    cursorUpdatedAt: null,
    cursorId: null,
  );

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late TaskListViewModel vm;

  Future<void> task(
    String id, {
    String client = 'c1',
    String invoice = '',
    String status = '',
    bool running = false,
    String description = '',
    Object? tags,
    int? archivedAt,
    String company = 'co',
  }) => db.taskDao.upsert(
    TasksCompanion.insert(
      id: id,
      companyId: company,
      updatedAt: 1,
      payload: jsonEncode({
        'id': id,
        'client_id': client,
        'invoice_id': invoice,
        'status_id': status,
        'description': description,
        'tags': ?tags,
      }),
      clientId: Value(client),
      invoiceId: Value(invoice),
      taskStatusId: Value(status),
      isRunning: Value(running),
      description: Value(description),
      archivedAt: Value(archivedAt),
    ),
  );

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<int> count(String mode) => vm.watchTabCount(mode)!.first;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await task('a1', description: 'Kitchen tiles', status: 's1');
    await task('a2', invoice: 'inv', description: 'Kitchen sink');
    await task('a3', running: true, tags: ['t1']);
    await task('b1', client: 'c2', description: 'Kitchen lamp', status: 's1');
    await task(
      'b2',
      client: 'c2',
      tags: [
        {'id': 't1', 'name': 'Site'},
        {'id': 't2', 'name': 'Rush'},
      ],
    );
    await task('gone', archivedAt: 5);
    await task('other', company: 'elsewhere');
    vm = TaskListViewModel(
      repo: TaskRepository(db: db, api: _EmptyTasks()),
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
      companyId: 'co',
      searchDebounce: Duration.zero,
      persistDebounce: Duration.zero,
    );
    await settle();
  });
  tearDown(() async {
    vm.dispose();
    await db.close();
  });

  Future<void> client(Set<String> ids) async {
    await vm.setExtraFilter(serverKey: 'client_id', values: ids);
    await settle();
  }

  test('an unfiltered list is not narrowed: its tabs keep the sidebar\'s '
      'counts, picked tab or not', () async {
    expect(vm.narrowedBeyondTab, isFalse);
    expect(vm.tabCountKey, '');
    await vm.setBadgeMode('uninvoiced');
    await settle();
    expect(vm.narrowedBeyondTab, isFalse);
    expect(vm.tabCountKey, '');
  });

  test('a client filter narrows every tab\'s count, and each is the number of '
      'rows that tab then lists', () async {
    await client({'c1'});
    expect(vm.narrowedBeyondTab, isTrue);
    expect(await count(kBadgeModeTotal), 3);
    expect(await count('uninvoiced'), 2);
    expect(await count('running'), 1);
    for (final mode in [kBadgeModeTotal, 'uninvoiced', 'running', 'overdue']) {
      final counted = await count(mode);
      await vm.setBadgeMode(mode == kBadgeModeTotal ? null : mode);
      await settle();
      expect(vm.items, hasLength(counted), reason: mode);
    }
  });

  test('picking a tab moves no number and builds no new stream', () async {
    await client({'c1'});
    final key = vm.tabCountKey;
    await vm.setBadgeMode('running');
    await settle();
    expect(vm.tabCountKey, key);
    expect(await count(kBadgeModeTotal), 3);
    expect(await count('uninvoiced'), 2);
  });

  test('asking for a count leaves the list\'s own filters and rows alone', () {
    final filters = vm.extraFilters;
    final rows = vm.items;
    var notified = 0;
    vm.addListener(() => notified++);
    vm.watchTabCount('running');
    expect(identical(vm.extraFilters, filters), isTrue);
    expect(identical(vm.items, rows), isTrue);
    expect(vm.activeBadgeModeId, isNull);
    expect(notified, 0);
  });

  test('the search counts too', () async {
    vm.setSearch('kitchen');
    await settle();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(vm.narrowedBeyondTab, isTrue);
    expect(await count(kBadgeModeTotal), 3);
    expect(await count('uninvoiced'), 2);
  });

  test('a tag filter counts the server\'s tag objects, the bare ids of a row '
      'edited here, and survives a payload that is not JSON', () async {
    await db.taskDao.upsert(
      TasksCompanion.insert(
        id: 'broken',
        companyId: 'co',
        updatedAt: 1,
        payload: 'not json',
        archivedAt: const Value(null),
        clientId: const Value('c9'),
      ),
    );
    await vm.setExtraFilter(serverKey: 'tag_ids', values: {'t1'});
    expect(await count(kBadgeModeTotal), 2);
    expect(await count('running'), 1);
    await vm.setExtraFilter(serverKey: 'tag_ids', values: {'t2', "o'dd"});
    expect(await count(kBadgeModeTotal), 1);
  });

  test('under a status chip, All keeps the chip and a tab counts without it, '
      'as picking the tab drops it', () async {
    await vm.setExtraFilter(serverKey: 'task_status', values: {'s1'});
    await settle();
    expect(await count(kBadgeModeTotal), 2);
    expect(await count('running'), 1);
  });

  test('the count is live', () async {
    await client({'c2'});
    final seen = <int>[];
    final sub = vm.watchTabCount('uninvoiced')!.listen(seen.add);
    await settle();
    await task('b3', client: 'c2');
    await settle();
    await task('a4');
    await settle();
    await sub.cancel();
    expect(seen, [2, 3]);
  });

  test('no list builds its page asynchronously: the count is asked for while '
      'watchPage runs', () {
    final offenders = <String>[];
    var scanned = 0;
    for (final dir in ['lib/data/repositories', 'lib/ui/features']) {
      for (final f in Directory(
        dir,
      ).listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('_repository.dart') &&
            !f.path.endsWith('_list_view_model.dart')) {
          continue;
        }
        final src = f.readAsStringSync();
        if (!src.contains('badgeModeId:')) continue;
        scanned++;
        if (RegExp(r'watchPage\([^;]*?\)\s*async\*').hasMatch(src)) {
          offenders.add(f.path);
        }
      }
    }
    expect(scanned, greaterThanOrEqualTo(28));
    expect(offenders, isEmpty);
  });
}
