@TestOn('vm')
library;

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/app/menu_bar/menu_bar_timer.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/project_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/menu_bar_bridge.dart';
import 'package:admin/data/services/projects_api.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/domain/menu_bar/time_totals.dart';
import 'package:admin/domain/tasks/activity_recording.dart';

/// The menu bar timer against a real Drift store: what is drawn, whose timers
/// count, and that a choice made from an out-of-date menu changes nothing.

class _NoTasksApi implements TasksApi {
  /// The `updated_at` of each page asked for; it throws while [offline].
  final List<int?> asked = [];
  bool offline = false;

  @override
  Future<({TaskListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    asked.add(sinceUpdatedAt);
    if (offline) throw StateError('offline');
    return (
      data: const TaskListApi(data: []),
      cursorUpdatedAt: null,
      cursorId: null,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _NoClientsApi implements ClientsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _NoProjectsApi implements ProjectsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeBridge implements MenuBarBridge {
  Map<String, Object?> state = const {};
  int updates = 0;
  int windows = 0;
  Future<Object?> Function(String, Map<String, Object?>)? choose;

  @override
  Future<void> update(Map<String, Object?> state) async {
    this.state = state;
    updates++;
  }

  @override
  Future<void> showWindow() async => windows++;

  @override
  Future<void> clearSleep() async {}

  @override
  void listen(
    Future<Object?> Function(String method, Map<String, Object?> arguments)?
    onChoice,
  ) => choose = onChoice;

  bool get visible => state['visible'] == true;
  List<Map<String, Object?>> rows(String key) =>
      (state[key] as List? ?? const []).cast<Map<String, Object?>>();
  List<Object?> ids(String key) => [for (final r in rows(key)) r['id']];
}

AuthSession _session({String company = 'co', bool admin = true}) => AuthSession(
  baseUrl: '',
  isHosted: false,
  accountId: '',
  userId: 'me',
  currentCompanyId: company,
  companies: [
    for (final id in ['co', 'co2'])
      AuthCompany(
        id: id,
        name: id,
        displayName: id,
        permissions: admin ? '' : 'create_invoice',
        isAdmin: admin,
        isOwner: false,
        enabledModules: 0x7FFFFFFF,
      ),
  ],
);

final _now = DateTime.utc(2026, 12, 8, 12);
final _started = DateTime.utc(2026, 12, 8, 11);

Task _task(
  String id, {
  String userId = 'me',
  String assigned = '',
  bool running = false,
  DateTime? start,
  String? description,
}) => Task(
  id: id,
  number: id,
  description: description ?? 'Task $id',
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: assigned,
  userId: userId,
  timeLog: [
    TimeEntry(
      start: start ?? _started,
      stop: running
          ? null
          : (start ?? _started).add(const Duration(minutes: 30)),
    ),
  ],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _started,
  createdAt: _started,
  archivedAt: null,
  isDeleted: false,
);

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late _NoTasksApi api;
  late ValueNotifier<String> totals;
  TimeTotalsFetch? totalsFetch;
  late _FakeBridge bridge;
  late ValueNotifier<AuthSession?> session;
  late ValueNotifier<bool> locked;
  late ValueNotifier<bool> enabled;
  late ValueNotifier<bool> animated;
  late ValueNotifier<String> usedOn;
  late MenuBarTimer timer;
  late List<String> calls;
  late PinnedTimers pins;
  late ChangeNotifier pinsChanged;
  late bool startSucceeds;
  late bool autoStarts;
  late ValueNotifier<RecordingStatus> recording;
  late ValueNotifier<Duration> leftToday;
  Future<void> Function()? opened;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    api = _NoTasksApi();
    tasks = TaskRepository(db: db, api: api);
    totals = ValueNotifier(TimeTotalsChoice.initial.stored);
    totalsFetch = null;
    bridge = _FakeBridge();
    session = ValueNotifier(_session());
    locked = ValueNotifier(false);
    enabled = ValueNotifier(true);
    animated = ValueNotifier(true);
    usedOn = ValueNotifier('');
    calls = [];
    pins = PinnedTimers();
    pinsChanged = ChangeNotifier();
    startSucceeds = true;
    autoStarts = false;
    recording = ValueNotifier(RecordingStatus.off);
    leftToday = ValueNotifier(Duration.zero);
    timer = MenuBarTimer(
      recording: recording,
      leftToday: leftToday,
      onReviewToday: () => calls.add('review today'),
      onRecording: (pause) async =>
          calls.add('recording ${pause?.name ?? 'resume'}'),
      bridge: bridge,
      tasks: tasks,
      clients: ClientRepository(db: db, api: _NoClientsApi()),
      projects: ProjectRepository(db: db, api: _NoProjectsApi()),
      session: session,
      locked: locked,
      enabled: enabled,
      animated: animated,
      usedOn: usedOn,
      totals: totals,
      setTotals: (v) async => totals.value = v,
      totalsFetch: (_) => totalsFetch,
      setTotalsFetch: (_, fetch) async => totalsFetch = fetch,
      firstDayOfWeek: (_) async => 1,
      setEnabled: (v) async => enabled.value = v,
      setUsedOn: (v) async => usedOn.value = v,
      military: (_) => false,
      start: (company, id, {description, billable}) async {
        calls.add(
          description == null
              ? 'start $id'
              : 'start $id "$description" billable=$billable',
        );
        return startSucceeds;
      },
      pins: pinsChanged,
      readPins: () => pins,
      openTask: (company, id, {andStart, description, billable}) {
        calls.add(
          'open $id${andStart == null ? '' : ' and start'}'
          '${description == null ? '' : ' "$description" billable=$billable'}',
        );
        opened = andStart;
      },
      create: (company, name) async {
        calls.add('create $name');
        return startSucceeds ? 'tmp_new' : null;
      },
      autoStarts: (_) async => autoStarts,
      rename: (company, id, name) async => calls.add('name $id $name'),
      openSettings: () => calls.add('settings'),
      newTask: () => calls.add('new'),
      refresh: () => calls.add('refresh'),
      now: () => _now,
    );
  });

  tearDown(() async {
    timer.dispose();
    await db.close();
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> begin(List<Task> seed, {String company = 'co'}) async {
    for (final t in seed) {
      await tasks.save(companyId: company, task: t);
    }
    timer
      ..setLocalization(
        (key, [params]) => params == null ? key : '$key ${params.values.first}',
        localeTag: 'en-US',
        rtl: false,
      )
      ..attach();
    await settle();
  }

  Future<Task> read(String id) async =>
      (await tasks.watch(companyId: 'co', id: id).first)!;

  Map<String, Object?> about(String id, {DateTime? since, DateTime? at}) => {
    'id': id,
    'companyId': 'co',
    if (since != null) 'since': since.millisecondsSinceEpoch,
    if (at != null) 'at': at.millisecondsSinceEpoch,
  };

  test('someone who never runs a timer never sees the icon', () async {
    await begin([_task('a')]);
    expect(bridge.visible, isFalse);
    expect(usedOn.value, isEmpty);
  });

  test('recording keeps the icon with its pause, the timer setting off and '
      'no timer ever run, and Quit says it stops recording', () async {
    enabled.value = false;
    recording.value = RecordingStatus(
      RecordingMode.recording,
      since: _now.subtract(const Duration(hours: 1)),
    );
    await begin([_task('a')]);
    expect(bridge.visible, isTrue);
    final rec = bridge.state['recording']! as Map<String, Object?>;
    expect(rec['paused'], isFalse);
    final strings = rec['strings']! as Map<String, Object?>;
    expect(strings['status'], startsWith('recording_on_this_mac · '));
    expect(strings['quit'], 'quit_stops_recording');

    await bridge.choose!('recordingPause', {'minutes': 60});
    await bridge.choose!('recordingResume', {});
    expect(calls, ['recording hour', 'recording resume']);
    leftToday.value = const Duration(minutes: 50);
    await pumpEventQueue();
    expect(
      ((bridge.state['recording']! as Map)['strings']! as Map)['reviewToday'],
      'review_today · 50m',
    );
    await bridge.choose!('recordingReview', {});
    expect(calls.last, 'review today');

    recording.value = RecordingStatus.off;
    await settle();
    expect(bridge.visible, isFalse, reason: 'the setting is off again');
  });

  test('a running timer shows it, and it stays once stopped', () async {
    await begin([_task('a', running: true), _task('b')]);
    expect(bridge.visible, isTrue);
    expect(bridge.ids('timers'), ['a']);
    expect(bridge.ids('recents'), ['b']);
    expect(usedOn.value, isNotEmpty);

    await bridge.choose!('stop', about('a', since: _started));
    await settle();
    expect((await read('a')).isRunning, isFalse);
    expect(bridge.visible, isTrue);
    expect(bridge.ids('timers'), isEmpty);
  });

  test('a timer started on a task made offline shows at once', () async {
    await begin([_task('tmp_1', userId: '', running: true)]);
    expect(bridge.ids('timers'), ['tmp_1']);
  });

  test('only my own timers count', () async {
    await begin([
      _task('assigned', userId: 'them', assigned: 'me', running: true),
      _task('handed-out', assigned: 'them', running: true),
      _task('theirs', userId: 'them', running: true),
    ]);
    expect(bridge.ids('timers'), ['assigned']);

    await bridge.choose!('stopAll', about(''));
    await settle();
    expect((await read('assigned')).isRunning, isFalse);
    expect((await read('handed-out')).isRunning, isTrue);
    expect((await read('theirs')).isRunning, isTrue);
  });

  test('a stop at the time the Mac slept drops the night', () async {
    await begin([_task('a', running: true)]);
    final slept = _started.add(const Duration(minutes: 20));
    await bridge.choose!('stop', about('a', since: _started, at: slept));
    expect((await read('a')).timeLog.last.stop!.isAtSameMomentAs(slept), true);
  });

  test('a menu older than the data changes nothing', () async {
    await begin([_task('a', running: true)]);
    // Restarted elsewhere since the menu was drawn.
    await bridge.choose!(
      'stop',
      about('a', since: _started.subtract(const Duration(hours: 1))),
    );
    // Drawn for another company.
    await bridge.choose!('stop', {...about('a'), 'companyId': 'co2'});
    expect((await read('a')).isRunning, isTrue);
  });

  test('pinned timers: listed with their label, and a click starts the task '
      'with the pin', () async {
    pins = PinnedTimers([
      const PinnedTimer(
        id: 'p1',
        companyId: 'co',
        taskId: 'b',
        description: 'Daily standup',
        billable: false,
        label: 'Standup',
      ),
      // A colleague's task, and a running one, are not offered.
      const PinnedTimer(id: 'p2', companyId: 'co', taskId: 'c'),
      const PinnedTimer(id: 'p3', companyId: 'co', taskId: 'a'),
      // Another company's.
      const PinnedTimer(id: 'p4', companyId: 'co2', taskId: 'b'),
    ]);
    await begin([
      _task('a', running: true),
      _task('b'),
      _task('c', userId: 'someone'),
    ]);
    expect(bridge.state['pins'], [
      {'id': 'b', 'pin': 'p1', 'title': 'Standup'},
    ]);

    await bridge.choose!('start', {...about('b'), 'pin': 'p1'});
    expect(calls, ['start b "Daily standup" billable=false']);

    // A start that needs the user (a booking to claim) opens the task and
    // starts it there, with the pin still.
    startSucceeds = false;
    await bridge.choose!('start', {...about('b'), 'pin': 'p1'});
    expect(calls.last, 'open b and start "Daily standup" billable=false');
    startSucceeds = true;
    await bridge.choose!('start', about('b'));
    expect(calls.last, 'start b', reason: 'a recent row is no pin');

    locked.value = true;
    await settle();
    expect(bridge.state['pins'], isEmpty, reason: 'a locked menu names none');
  });

  test('switching stops the old timer only once the new one runs', () async {
    await begin([_task('a', running: true), _task('b')]);
    final choice = {...about('b', since: _started), 'stopId': 'a'};

    startSucceeds = false;
    await bridge.choose!('start', choice);
    expect((await read('a')).isRunning, isTrue);
    expect(bridge.windows, 1);
    expect(calls, ['start b', 'open b and start']);

    // The question was answered with No.
    await opened!();
    expect((await read('a')).isRunning, isTrue);

    startSucceeds = true;
    await bridge.choose!('start', choice);
    expect((await read('a')).isRunning, isFalse);
    expect(bridge.windows, 1, reason: 'a plain start stays in the background');
  });

  test('a switch that had to ask stops the old timer too', () async {
    await begin([_task('a', running: true), _task('b')]);
    startSucceeds = false;
    await bridge.choose!('start', {
      ...about('b', since: _started),
      'stopId': 'a',
    });
    await tasks.save(companyId: 'co', task: _task('b', running: true));
    await opened!();
    expect((await read('a')).isRunning, isFalse);
  });

  test('a new task replaces the running one, with nothing opened', () async {
    await begin([_task('a', running: true)]);
    final choice = {
      ...about('', since: _started),
      'name': 'Fix the gate',
      'stopId': 'a',
    };

    startSucceeds = false;
    await bridge.choose!('newTask', choice);
    expect((await read('a')).isRunning, isTrue);
    expect(calls, ['create Fix the gate', 'new'], reason: 'the form instead');
    expect(bridge.windows, 1);

    startSucceeds = true;
    await bridge.choose!('newTask', choice);
    expect((await read('a')).isRunning, isFalse);
    expect(bridge.windows, 1);
  });

  test('with Auto Start Tasks, a new task runs before it has a name', () async {
    await begin([_task('a', running: true)]);
    final click = {...about('', since: _started), 'stopId': 'a'};
    expect(await bridge.choose!('beginTask', click), isNull);
    expect(calls, isEmpty, reason: 'off: its name is asked for first');
    expect((await read('a')).isRunning, isTrue);

    autoStarts = true;
    expect(await bridge.choose!('beginTask', click), 'tmp_new');
    expect((await read('a')).isRunning, isFalse);
    await bridge.choose!('nameTask', {...about('tmp_new'), 'name': 'Gate'});
    await bridge.choose!('nameTask', {...about('tmp_new'), 'name': ''});
    expect(calls, ['create ', 'name tmp_new Gate']);
  });

  test('a total is read once, and again only to see further back', () async {
    await begin([_task('a', running: true)]);
    expect(bridge.rows('totals').map((r) => r['label']), [
      'today',
      'this_week',
    ]);
    expect(api.asked, hasLength(1));
    expect(bridge.rows('totals').last['seconds'], isNotNull);
    await bridge.choose!('refresh', const {});
    await settle();
    expect(api.asked, hasLength(1));

    await bridge.choose!('toggleTotal', about('lastMonth'));
    await settle();
    expect(bridge.rows('totals'), hasLength(3));
    expect(api.asked, hasLength(2));
    expect(api.asked.last, lessThan(api.asked.first!));
    expect(bridge.rows('totals').last['seconds'], isNotNull);
  });

  test('offline, a total says it is not known', () async {
    api.offline = true;
    await begin([_task('a', running: true)]);
    expect(bridge.rows('totals').last['seconds'], isNull);
    expect(totalsFetch, isNull);
    // Fewer totals need less; the failure must not be retried for ever.
    await bridge.choose!('toggleTotal', about('thisWeek'));
    await settle();
    await bridge.choose!('refresh', const {});
    await settle();
    expect(api.asked, hasLength(1));
  });

  test("the totals are the user's own, whatever the task's state", () async {
    totals.value = 'today';
    final today = DateTime.now();
    final at = DateTime(today.year, today.month, today.day);
    Task worked(String id, {String userId = 'me', String assigned = ''}) =>
        _task(id, userId: userId, assigned: assigned, start: at);
    await begin([
      _task('running', running: true, start: at),
      worked('mine'),
      worked('given', userId: 'them', assigned: 'me'),
      worked('handed-out', assigned: 'them'),
      worked('theirs', userId: 'them'),
    ]);
    final seen = await tasks
        .watchWorkedSince(companyId: 'co', since: at, userId: 'me')
        .first;
    expect({for (final t in seen) t.id}, {'running', 'mine', 'given'});
  });

  test('locked, no totals show', () async {
    await begin([_task('a', running: true)]);
    locked.value = true;
    await settle();
    expect(bridge.rows('totals'), isEmpty);
  });

  test('Settings opens the settings', () async {
    await begin([_task('a', running: true)]);
    await bridge.choose!('settings', about(''));
    expect(calls, ['settings']);
  });

  test('a task open in its editor is never started behind its form', () async {
    await begin([_task('a', running: true), _task('b')]);
    timer.setEditingTask('b');
    await settle();
    expect(bridge.ids('recents'), isEmpty);
    await bridge.choose!('start', about('b'));
    expect(calls, isEmpty);
    expect(bridge.windows, 1);
  });

  test('a task open in its editor is stopped there', () async {
    await begin([_task('a', running: true)]);
    timer.setEditingTask('a');
    await settle();
    expect(bridge.rows('timers').single['editing'], isTrue);
    await bridge.choose!('stop', about('a', since: _started));
    await bridge.choose!('stopAll', about(''));
    expect((await read('a')).isRunning, isTrue);
  });

  test(
    'locked, it names nothing and starts nothing, but still stops',
    () async {
      await begin([
        _task('a', running: true, description: 'Secret merger'),
        _task('b', description: 'Secret recent'),
      ]);
      locked.value = true;
      await settle();
      expect(bridge.visible, isTrue);
      expect('${bridge.state}', isNot(contains('Secret')));
      await bridge.choose!('start', about('b'));
      await bridge.choose!('newTask', about(''));
      expect(calls, isEmpty);
      await bridge.choose!('stop', about('a', since: _started));
      expect((await read('a')).isRunning, isFalse);
    },
  );

  test('gone on a sign-out, without task access, or switched off', () async {
    await begin([_task('a', running: true)]);
    expect(bridge.visible, isTrue);

    session.value = null;
    await settle();
    expect(bridge.visible, isFalse);

    session.value = _session();
    await settle();
    expect(bridge.visible, isTrue);

    session.value = _session(admin: false);
    await settle();
    expect(bridge.visible, isFalse);

    session.value = _session();
    await settle();
    // Dragged off the menu bar.
    await bridge.choose!('removed', const {});
    await settle();
    expect(enabled.value, isFalse);
    expect(bridge.visible, isFalse);
  });

  test('switching the animations off reaches the icon at once', () async {
    await begin([_task('a', running: true)]);
    expect(bridge.state['animated'], isTrue);
    animated.value = false;
    await settle();
    expect(bridge.state['animated'], isFalse);
    expect(bridge.visible, isTrue);
  });

  test("another company shows its own timers, not the last one's", () async {
    await tasks.save(companyId: 'co2', task: _task('z', running: true));
    await begin([_task('a', running: true)]);
    session.value = _session(company: 'co2');
    await settle();
    expect(bridge.ids('timers'), ['z']);
    expect(bridge.state['companyId'], 'co2');
  });

  test('nothing is sent while nothing changes', () async {
    await begin([_task('a', running: true)]);
    final before = bridge.updates;
    session.value = _session();
    await settle();
    expect(bridge.updates, before);
  });

  test('using the menu asks for news at most once a minute', () async {
    await begin([_task('a', running: true)]);
    await bridge.choose!('refresh', const {});
    await bridge.choose!('refresh', const {});
    expect(calls, ['refresh']);
  });

  group('the state', () {
    test('the idle icon goes after a fortnight without a timer', () {
      const today = Date(2026, 12, 20);
      expect(keepsIdleIcon('', today: today), isFalse);
      expect(keepsIdleIcon('2026-12-06', today: today), isTrue);
      expect(keepsIdleIcon('2026-12-05', today: today), isFalse);
    });

    test('recent means worked on, not edited', () {
      final ordered = recentlyTimed([
        _task('renamed', start: DateTime.utc(2026, 11, 1, 12)),
        _task('worked', start: DateTime.utc(2026, 12, 7, 12)),
      ]);
      expect([for (final t in ordered) t.id], ['worked', 'renamed']);
    });

    test('a long name is cut, and a newline never reaches the menu', () async {
      await begin([
        _task('a', running: true, description: 'One\ntwo ${'x' * 60}'),
      ]);
      final title = bridge.rows('timers').single['title']! as String;
      expect(title, startsWith('One two x'));
      expect(title.length, kMenuBarTitleLength);
      expect(title, endsWith('…'));
    });
  });
}
