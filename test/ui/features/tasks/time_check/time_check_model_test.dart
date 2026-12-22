import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/time_check_prefs.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
final _now = DateTime(2026, 3, 17, 12);

Task _t(String id, List<TimeEntry> log) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: 'me',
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

TimeEntry _e(DateTime start, DateTime stop) =>
    TimeEntry(start: start.toUtc(), stop: stop.toUtc(), billable: true);

class _Repo implements TaskRepository {
  _Repo(this.tasks);
  final List<Task> tasks;
  Set<EntityState>? watchedStates;
  final pages = <({int page, Map<String, Set<String>> filters})>[];
  bool Function(int page) more = (_) => false;
  Object? failOn;

  @override
  Stream<List<Task>> watchAllActive({
    required String companyId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    watchedStates = states;
    return Stream.value(tasks);
  }

  @override
  Future<bool> ensurePageLoaded({
    required String companyId,
    required int page,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Map<String, Set<String>> extraFilters = const {},
    bool ignoreCursor = false,
    bool excludeDeletedClients = true,
  }) async {
    pages.add((page: page, filters: extraFilters));
    if (failOn != null) throw failOn!;
    return more(page);
  }

  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

({TimeCheckModel model, _Repo repo, DevicePref<String> prefs}) _build(
  List<Task> tasks, {
  bool activityDates = false,
  Future<TaskRounding?> Function(String clientId)? loadRounding,
}) {
  final store = DevicePrefsStore(null);
  final repo = _Repo(tasks);
  final prefs = DevicePref<String>(
    store,
    DevicePrefKeys.timeCheck,
    fallback: '',
  );
  final model = TimeCheckModel(
    repo: repo,
    companyId: 'co',
    userId: 'me',
    prefs: prefs,
    dismissedPref: DevicePref<String>(
      store,
      DevicePrefKeys.timeCheckDismissed,
      fallback: '',
    ),
    useActivityDates: activityDates,
    loadRounding: loadRounding,
    now: () => _now,
  );
  addTearDown(model.dispose);
  return (model: model, repo: repo, prefs: prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tasks = [
    // Overlap 10:30 – 11:00 on Mar 16.
    _t('a', [_e(DateTime(2026, 3, 16, 9), DateTime(2026, 3, 16, 11))]),
    _t('b', [_e(DateTime(2026, 3, 16, 10, 30), DateTime(2026, 3, 16, 12))]),
    // Empty on Mar 2: inside This month, outside the last 14 days.
    _t('c', [_e(DateTime(2026, 3, 2, 9), DateTime(2026, 3, 2, 9))]),
  ];

  test('the rounding is asked once, kept while it is asked again after a '
      'resume, and asked again at the tap', () async {
    var answer = TaskRounding.none;
    var asked = 0;
    Completer<void>? gate;
    final b = _build(
      tasks,
      loadRounding: (_) async {
        asked++;
        await gate?.future;
        return answer;
      },
    );
    bool fixable() => b.model.audit.issues.single.overlapFixes.isNotEmpty;
    await pumpEventQueue();
    expect(fixable(), isFalse, reason: 'not known yet');
    await pumpEventQueue();
    expect(fixable(), isTrue);
    expect(asked, 1);

    gate = Completer();
    TestWidgetsFlutterBinding.instance
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(fixable(), isTrue, reason: 'what was known holds');
    expect(asked, 2);
    gate.complete();
    gate = null;
    await pumpEventQueue();

    // Rounding is turned on in Settings while the screen stays open.
    expect(await b.model.mayFix(''), isTrue);
    answer = const TaskRounding(seconds: 900, up: true);
    expect(await b.model.mayFix(''), isFalse);
    expect(fixable(), isFalse);
  });

  test('watches archived tasks too, and audits the chosen range', () async {
    final b = _build(tasks);
    await pumpEventQueue();
    expect(b.repo.watchedStates, {EntityState.active, EntityState.archived});
    expect(b.model.bounds.from, Date(2026, 3, 4));
    expect(b.model.audit.issues.map((i) => i.kind.name), ['overlap']);
    expect(b.model.issuesOn(Date(2026, 3, 16)), hasLength(1));

    await b.model.setRange(TimeCheckRange.thisMonth);
    expect(b.model.audit.issues, hasLength(2));
    expect(
      b.model.between(Date(2026, 3, 1), Date(2026, 3, 7)).issues,
      hasLength(1),
    );
  });

  test(
    'a dismissal hides an issue, its Undo and Show again bring it back',
    () async {
      final b = _build(tasks);
      await pumpEventQueue();
      final issue = b.model.audit.issues.single;
      final undo = await b.model.dismiss(issue);
      expect(b.model.audit.issues, isEmpty);
      expect(b.model.hiddenInRange, 1);
      undo();
      await pumpEventQueue();
      expect(b.model.audit.issues, hasLength(1));
      await b.model.dismiss(issue);
      await b.model.showAgain();
      expect(b.model.audit.issues, hasLength(1));
    },
  );

  test('the long setting changes what is flagged', () async {
    final long = [
      _t('d', [_e(DateTime(2026, 3, 10, 8), DateTime(2026, 3, 10, 19))]),
    ];
    final b = _build(long);
    await pumpEventQueue();
    expect(b.model.audit.issues, hasLength(1)); // 11h > 10h
    await b.prefs.set(const TimeCheckPrefs(longHours: 12).encode());
    expect(b.model.audit.issues, isEmpty);
  });

  test('a ranged load pages to the end and only then is loaded', () async {
    final b = _build(tasks);
    b.repo.more = (page) => page < 3;
    await b.model.loadRange();
    expect(b.repo.pages.map((p) => p.page), [1, 2, 3]);
    expect(b.repo.pages.first.filters, {
      'date_range': {'calculated_start_date,2026-03-04,2026-03-17'},
    });
    expect(b.model.load, TimeCheckLoad.loaded);
  });

  test('activity_dates where the server has it', () async {
    final b = _build(tasks, activityDates: true);
    await b.model.loadRange();
    expect(b.repo.pages.single.filters, {
      'activity_dates': {'2026-03-04,2026-03-17'},
    });
  });

  test('past the page cap, or a failure, is not loaded', () async {
    final capped = _build(tasks);
    capped.repo.more = (_) => true;
    await capped.model.loadRange();
    expect(capped.repo.pages, hasLength(kTimeCheckLoadMaxPages));
    expect(capped.model.load, TimeCheckLoad.failed);

    final failed = _build(tasks);
    failed.repo.failOn = Exception('offline');
    await failed.model.loadRange();
    expect(failed.model.load, TimeCheckLoad.failed);
  });

  test('loading shows while the pages come in', () async {
    final b = _build(tasks);
    final gate = Completer<void>();
    b.repo.more = (_) => false;
    final seen = <TimeCheckLoad>[];
    b.model.addListener(() => seen.add(b.model.load));
    final run = b.model.loadRange();
    expect(b.model.load, TimeCheckLoad.loading);
    gate.complete();
    await run;
    expect(seen.first, TimeCheckLoad.loading);
    expect(b.model.load, TimeCheckLoad.loaded);
  });
}
