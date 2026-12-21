import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/home_widgets/home_widget_commands.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimerReopenResult, TimerStopResult;
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart'
    show kQuickStartMaxValidity, kWristQuickStartMaxValidity;
import 'package:admin/domain/home_widgets/widget_command.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

/// The running timer's commands from outside the app
/// (docs/timer-everywhere.md): Stop all, a quick start, Undo Stop and Keep
/// going — each applied once, at the tap's time, only for the user and the
/// company it was made in — and the commands-only drain an Android Stop runs.

class _FakeBridge extends HomeWidgetBridge {
  _FakeBridge() : super(supported: true);

  final Map<String, Object?> files = {};
  final List<String> deleted = [];

  @override
  Future<List<({String fileId, WidgetCommand? command})>>
  takeCommands() async => [
    for (final e in files.entries)
      (fileId: e.key, command: WidgetCommand.tryParse(e.value)),
  ];

  @override
  Future<void> deleteCommand(String fileId) async {
    deleted.add(fileId);
    files.remove(fileId);
  }
}

AuthCompany _company(String id) => AuthCompany(
  id: id,
  name: id,
  displayName: id,
  permissions: '',
  isAdmin: true,
  isOwner: false,
);

AuthSession _session({String company = 'co1'}) => AuthSession(
  baseUrl: '',
  isHosted: false,
  accountId: '',
  userId: 'u1',
  currentCompanyId: company,
  companies: [_company('co1'), _company('co2')],
);

final _now = DateTime.utc(2026, 10, 14, 12);
final _start = DateTime.utc(2026, 10, 14, 9);
final _tap = DateTime.utc(2026, 10, 14, 11, 15);

typedef _StopCall = ({
  String companyId,
  String taskId,
  DateTime stopAt,
  DateTime runningSince,
  bool Function(Task task) only,
});

class _Rig {
  _Rig({AuthSession? session}) : session = ValueNotifier(session ?? _session());

  final bridge = _FakeBridge();
  final ValueNotifier<AuthSession?> session;
  final List<_StopCall> stops = [];
  final List<({String companyId, String taskId, DateTime startAt})> starts = [];
  final List<({String taskId, DateTime runningSince})> reopens = [];
  final List<String> startPins = [];
  final List<WidgetCommand> keptGoing = [];
  final List<String> synced = [];
  final List<(WidgetCommand, WidgetCommandOutcome)> outcomes = [];
  TimerStopResult Function(String taskId) stopResult = (_) =>
      TimerStopResult.stopped;
  QuickStartResult startResult = QuickStartResult.started;
  TimerReopenResult reopenResult = TimerReopenResult.reopened;
  String? inForm;
  int unsent = 0;

  /// What `onStopped` was told: the panel's Just stopped.
  final List<({String taskId, DateTime since, DateTime stoppedAt})> noted = [];

  /// The task's last entry as the app sees it after a start: a start that
  /// resumed a rounded entry runs from that entry's start.
  TaskLastEntry? Function(String taskId) lastEntry = (_) => null;

  late final commands = HomeWidgetCommands(
    bridge: bridge,
    session: session,
    now: () => _now,
    stopTimer:
        ({
          required String companyId,
          required String taskId,
          required DateTime stopAt,
          required DateTime runningSince,
          required bool Function(Task task) only,
          required bool Function() stillCurrent,
        }) async {
          stops.add((
            companyId: companyId,
            taskId: taskId,
            stopAt: stopAt,
            runningSince: runningSince,
            only: only,
          ));
          return stopResult(taskId);
        },
    quickStart:
        ({
          required String companyId,
          required String taskId,
          required DateTime startAt,
          required bool Function() stillCurrent,
          String pin = '',
        }) async {
          startPins.add(pin);
          starts.add((companyId: companyId, taskId: taskId, startAt: startAt));
          return startResult;
        },
    reopenTimer:
        ({
          required String companyId,
          required String taskId,
          required DateTime runningSince,
          required bool Function(Task task) only,
        }) async {
          reopens.add((taskId: taskId, runningSince: runningSince));
          return reopenResult;
        },
    keepGoing: (command) async => keptGoing.add(command),
    lastEntry: (companyId, taskId) async => lastEntry(taskId),
    inForm: () => inForm,
    syncOutbox: (companyId) async => synced.add(companyId),
    unsentFor: (companyId, taskIds) async => unsent,
    onOutcome: (command, outcome) => outcomes.add((command, outcome)),
    onStopped:
        ({
          required String companyId,
          required String taskId,
          required DateTime since,
          required DateTime stoppedAt,
        }) => noted.add((taskId: taskId, since: since, stoppedAt: stoppedAt)),
  );
}

Map<String, Object?> _json(WidgetCommand c) => c.toJson();

WidgetCommand _stopAll({
  String id = 'all',
  List<(String, String)> timers = const [('co1', 't1'), ('co1', 't2')],
}) => WidgetCommand(
  id: id,
  kind: WidgetCommandKind.stopAll,
  userId: 'u1',
  timers: [
    for (final (company, task) in timers)
      WidgetCommandTimer(
        companyId: company,
        taskId: task,
        runningSince: _start,
      ),
  ],
  at: _tap,
);

WidgetCommand _quickStart({String id = 'q1', String company = 'co1'}) =>
    WidgetCommand(
      id: id,
      kind: WidgetCommandKind.quickStart,
      userId: 'u1',
      companyId: company,
      taskId: 't1',
      at: _tap,
    );

WidgetCommand _undo({DateTime? at, DateTime? stoppedAt}) => WidgetCommand(
  id: 'u1',
  kind: WidgetCommandKind.undoStop,
  userId: 'u1',
  companyId: 'co1',
  taskId: 't1',
  runningSince: _start,
  stoppedAt: stoppedAt ?? _tap,
  at: at ?? _tap.add(const Duration(minutes: 2)),
);

WidgetCommand _keepGoing() => WidgetCommand(
  id: 'k1',
  kind: WidgetCommandKind.keepGoing,
  userId: 'u1',
  companyId: 'co2',
  taskId: 't1',
  runningSince: _start,
  at: _tap,
);

void main() {
  group('parsing', () {
    test('every new kind round-trips through its file', () {
      for (final c in [_stopAll(), _quickStart(), _undo(), _keepGoing()]) {
        final back = WidgetCommand.tryParse(_json(c))!;
        expect(back.toJson(), c.toJson(), reason: c.kind.wire);
      }
    });

    test('a Stop all with no timers, or a timer missing its start, is '
        'refused', () {
      final empty = _json(_stopAll())..['timers'] = <Object?>[];
      expect(WidgetCommand.tryParse(empty), isNull);
      final broken = _json(_stopAll())
        ..['timers'] = [
          {'companyId': 'co1', 'taskId': 't1'},
        ];
      expect(WidgetCommand.tryParse(broken), isNull);
    });

    test('an Undo Stop needs the stop it undoes; a Keep going its session', () {
      expect(
        WidgetCommand.tryParse(_json(_undo())..remove('stoppedAt')),
        isNull,
      );
      expect(
        WidgetCommand.tryParse(_json(_keepGoing())..remove('runningSince')),
        isNull,
      );
    });
  });

  group('Stop all', () {
    test('stops each timer at the tap, guarded by the start shown', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(_stopAll());
      await rig.commands.run();
      expect(rig.stops.map((s) => s.taskId), ['t1', 't2']);
      expect(rig.stops.every((s) => s.stopAt == _tap), isTrue);
      expect(rig.stops.every((s) => s.runningSince == _start), isTrue);
      expect(rig.bridge.deleted, ['f']);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.applied);
    });

    test('tells the panel each timer it stopped, at the tap, and not one '
        'it did not', () async {
      final rig = _Rig()
        ..stopResult = (id) =>
            id == 't2' ? TimerStopResult.notRunning : TimerStopResult.stopped;
      rig.bridge.files['f'] = _json(_stopAll());
      await rig.commands.run();
      expect(rig.noted.map((n) => n.taskId), ['t1']);
      expect(rig.noted.single.since, _start);
      expect(rig.noted.single.stoppedAt, _tap);
    });

    test('leaves the task open in its edit form running (D8)', () async {
      final rig = _Rig()..inForm = 't2';
      rig.bridge.files['f'] = _json(_stopAll());
      await rig.commands.run();
      Task task(String id) => emptyTask().copyWith(id: id);
      expect(rig.stops[0].only(task('t1')), isTrue);
      expect(rig.stops[1].only(task('t2')), isFalse);
    });

    test('another company\'s timer keeps the command; the ones stopped '
        'already are not stopped twice', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(
        _stopAll(timers: [('co1', 't1'), ('co2', 't9')]),
      );
      await rig.commands.run();
      expect(rig.stops.map((s) => s.taskId), ['t1']);
      expect(rig.bridge.deleted, isEmpty);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.deferred);

      rig.session.value = _session(company: 'co2');
      await rig.commands.run();
      expect(rig.stops.map((s) => s.taskId), ['t1', 't9']);
      expect(rig.bridge.deleted, ['f']);
      expect(rig.outcomes.last.$2, WidgetCommandOutcome.applied);
    });

    test('a timer restarted elsewhere is reported', () async {
      final rig = _Rig()
        ..stopResult = (id) => id == 't2'
            ? TimerStopResult.changedElsewhere
            : TimerStopResult.stopped;
      rig.bridge.files['f'] = _json(_stopAll());
      await rig.commands.run();
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.changedElsewhere);
    });
  });

  group('quick start', () {
    test('starts at the time of the tap, once', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(_quickStart());
      await rig.commands.run();
      await rig.commands.run();
      expect(rig.starts, hasLength(1));
      expect(rig.starts.single.startAt, _tap);
      expect(rig.bridge.deleted, ['f']);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.applied);
    });

    test('a start that is no longer plain is reported, not retried', () async {
      final rig = _Rig()..startResult = QuickStartResult.refused;
      rig.bridge.files['f'] = _json(_quickStart());
      await rig.commands.run();
      expect(rig.bridge.deleted, ['f']);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.changedElsewhere);
    });

    test('running already is no news', () async {
      final rig = _Rig()..startResult = QuickStartResult.running;
      rig.bridge.files['f'] = _json(_quickStart());
      await rig.commands.run();
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.skipped);
    });

    test('for another company it waits — the outbox is the active '
        "company's", () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(_quickStart(company: 'co2'));
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      expect(rig.bridge.deleted, isEmpty);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.deferred);
    });

    test('a quick start is not dropped after ten minutes like an open-the-'
        'app start: its clock has run since the tap', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(
        WidgetCommand(
          id: 'q',
          kind: WidgetCommandKind.quickStart,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          at: _now.subtract(const Duration(hours: 3)),
        ),
      );
      await rig.commands.run();
      expect(rig.starts, hasLength(1));
    });
    test("a pinned timer's quick start names its pin to the start", () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(
        WidgetCommand(
          id: 'q',
          kind: WidgetCommandKind.quickStart,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          at: _tap,
          pin: 'p1',
        ),
      );
      await rig.commands.run();
      expect(rig.starts, hasLength(1));
      expect(rig.startPins, ['p1']);
    });

    test('a quick start that waited past its validity (a company switch '
        'left it queued) is dropped, never started days back', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(
        WidgetCommand(
          id: 'q',
          kind: WidgetCommandKind.quickStart,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          at: _now.subtract(
            kQuickStartMaxValidity + const Duration(minutes: 1),
          ),
        ),
      );
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      expect(rig.bridge.deleted, ['f']);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.expired);
    });
  });

  group('from Siri or the Task Timer Control', () {
    for (final source in [
      kWidgetCommandSourceSiri,
      kWidgetCommandSourceControl,
    ]) {
      test('$source: a quick start applied 13 hours after its tap (the app '
          'never ran) starts at its tap, as the iPhone showed it', () async {
        final rig = _Rig();
        final tap = _now.subtract(const Duration(hours: 13));
        rig.bridge.files['f'] = _json(
          WidgetCommand(
            id: 'q',
            kind: WidgetCommandKind.quickStart,
            userId: 'u1',
            companyId: 'co1',
            taskId: 't1',
            at: tap,
            source: source,
          ),
        );
        await rig.commands.run();
        expect(rig.starts.single.startAt, tap);
      });
    }

    test('a start that resumed a rounded entry is still found by the Stop all '
        'queued after it, which names the session by its tap', () async {
      final rig = _Rig();
      final tap = _now.subtract(const Duration(hours: 2));
      // Resumed: the entry stopped a minute before the tap runs on.
      final resumedFrom = tap.subtract(const Duration(hours: 1));
      rig.lastEntry = (_) => (start: resumedFrom, stop: null);
      rig.bridge.files['a'] = _json(
        WidgetCommand(
          id: 'q',
          kind: WidgetCommandKind.quickStart,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          at: tap,
          source: kWidgetCommandSourceSiri,
        ),
      );
      rig.bridge.files['b'] = _json(
        WidgetCommand(
          id: 's',
          kind: WidgetCommandKind.stopAll,
          userId: 'u1',
          at: tap.add(const Duration(hours: 1)),
          source: kWidgetCommandSourceSiri,
          timers: [
            WidgetCommandTimer(
              companyId: 'co1',
              taskId: 't1',
              runningSince: tap,
            ),
          ],
        ),
      );
      await rig.commands.run();
      expect(rig.starts.single.startAt, tap);
      expect(rig.stops.single.runningSince, resumedFrom);
      expect(
        rig.outcomes.map((o) => o.$2),
        everyElement(WidgetCommandOutcome.applied),
      );
    });

    test('it is still dropped past the stops\' week', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(
        WidgetCommand(
          id: 'q',
          kind: WidgetCommandKind.quickStart,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          at: _now.subtract(kWidgetCommandMaxAge + const Duration(minutes: 1)),
          source: kWidgetCommandSourceSiri,
        ),
      );
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.expired);
    });
  });

  // docs/timer-everywhere.md § The Quick Settings tile.
  group('from the Quick Settings tile', () {
    WidgetCommand tileStart({required DateTime at}) => WidgetCommand(
      id: 'q',
      kind: WidgetCommandKind.quickStart,
      userId: 'u1',
      companyId: 'co1',
      taskId: 't1',
      at: at,
      source: kWidgetCommandSourceTile,
    );

    test('a Resume waits for the app as long as the watch\'s, and starts at '
        'its tap', () async {
      final rig = _Rig();
      final tap = _now.subtract(const Duration(hours: 20));
      rig.bridge.files['f'] = _json(tileStart(at: tap));
      await rig.commands.run();
      expect(rig.starts.single.startAt, tap);

      final stale = _Rig();
      stale.bridge.files['f'] = _json(
        tileStart(
          at: _now.subtract(
            kWristQuickStartMaxValidity + const Duration(minutes: 1),
          ),
        ),
      );
      await stale.commands.run();
      expect(stale.starts, isEmpty);
      expect(stale.outcomes.single.$2, WidgetCommandOutcome.expired);
    });

    test('a drain answers where a resumed start really began, for the '
        'notification and the tile, and a Stop queued after it by its tap '
        'still finds it', () async {
      final rig = _Rig();
      final tap = _now.subtract(const Duration(minutes: 30));
      final resumedFrom = tap.subtract(const Duration(minutes: 40));
      final priorStop = tap.subtract(const Duration(minutes: 20));
      // Read before the start (the entry it resumes), then after it.
      var calls = 0;
      rig.lastEntry = (_) => calls++ == 0
          ? (start: resumedFrom, stop: priorStop)
          : (start: resumedFrom, stop: null);
      rig.bridge.files['a'] = _json(tileStart(at: tap));
      rig.bridge.files['b'] = _json(
        WidgetCommand(
          id: 's',
          kind: WidgetCommandKind.stop,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          runningSince: tap,
          at: tap.add(const Duration(minutes: 10)),
          source: kWidgetCommandSourceTile,
        ),
      );
      final result = await rig.commands.drainCommandsOnly();
      expect(rig.stops.single.runningSince, resumedFrom);
      final results = result.toJson()['results']! as List;
      final start = results.firstWhere((r) => (r as Map)['id'] == 'q') as Map;
      expect(start['outcome'], 'applied');
      expect(start['runningSince'], resumedFrom.millisecondsSinceEpoch);
      expect(start['priorStop'], priorStop.millisecondsSinceEpoch);
    });

    test('a refused Resume says so in the drain\'s reply', () async {
      final rig = _Rig()..startResult = QuickStartResult.refused;
      rig.bridge.files['a'] = _json(
        tileStart(at: _now.subtract(const Duration(minutes: 1))),
      );
      final result = await rig.commands.drainCommandsOnly();
      final r = (result.toJson()['results']! as List).single as Map;
      expect(r['id'], 'q');
      expect(r['outcome'], 'refused');
    });
  });

  group('Undo Stop', () {
    test('reopens the session it names', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(_undo());
      await rig.commands.run();
      expect(rig.reopens.single.runningSince, _start);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.applied);
    });

    test('tapped in time but applied when the app next runs, long after, '
        'still reopens (iOS applies a Lock Screen Undo only then; only a '
        "watch's is capped when applied)", () async {
      final rig = _Rig();
      expect(_now.difference(_tap), greaterThan(const Duration(minutes: 15)));
      rig.bridge.files['f'] = _json(_undo());
      await rig.commands.run();
      expect(rig.reopens, hasLength(1));
    });

    test('later than the stopped card lives is discarded', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(
        _undo(at: _tap.add(const Duration(minutes: 16))),
      );
      await rig.commands.run();
      expect(rig.reopens, isEmpty);
      expect(rig.bridge.deleted, ['f']);
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.discarded);
    });

    test('a session changed since is reported', () async {
      final rig = _Rig()..reopenResult = TimerReopenResult.changedElsewhere;
      rig.bridge.files['f'] = _json(_undo());
      await rig.commands.run();
      expect(rig.outcomes.single.$2, WidgetCommandOutcome.changedElsewhere);
    });

    test('a Stop and its Undo queued together apply in tap order', () async {
      final rig = _Rig();
      rig.bridge.files['a-stop'] = _json(
        WidgetCommand(
          id: 's',
          kind: WidgetCommandKind.stop,
          userId: 'u1',
          companyId: 'co1',
          taskId: 't1',
          runningSince: _start,
          at: _tap,
        ),
      );
      rig.bridge.files['b-undo'] = _json(_undo());
      await rig.commands.run();
      expect(rig.stops.single.stopAt, _tap);
      expect(rig.reopens, hasLength(1));
    });
  });

  test('Keep going is recorded in any company — it writes nothing to the '
      'server', () async {
    final rig = _Rig();
    rig.bridge.files['f'] = _json(_keepGoing());
    await rig.commands.run();
    expect(rig.keptGoing.single.runningSince, _start);
    expect(rig.keptGoing.single.at, _tap);
    expect(rig.bridge.deleted, ['f']);
  });

  group('commands-only drain (D3)', () {
    test('applies the queue, sends the outbox, and says it synced', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(_stopAll(timers: [('co1', 't1')]));
      final result = await rig.commands.drainCommandsOnly();
      expect(rig.stops, hasLength(1));
      expect(rig.synced, ['co1']);
      expect(result.synced, isTrue);
      expect(result.toJson(), {
        'signedIn': true,
        'synced': true,
        'waiting': 0,
        'unsent': 0,
        'notApplied': <String>[],
      });
    });

    test('a Stop the timer changed under says so by id, once, instead of '
        'reading as synced with nothing sent', () async {
      final rig = _Rig()
        ..stopResult = ((_) => TimerStopResult.changedElsewhere);
      rig.bridge.files['f'] = _json(
        _stopAll(id: 'gone', timers: [('co1', 't1')]),
      );
      final result = await rig.commands.drainCommandsOnly();
      expect(rig.bridge.deleted, ['f']);
      expect(rig.synced, isEmpty);
      expect(result.notApplied, ['gone']);
      expect(result.toJson()['notApplied'], ['gone']);
      // Told once: the next drain has nothing to say.
      expect((await rig.commands.drainCommandsOnly()).notApplied, isEmpty);
    });

    test(
      'offline: the stop is queued in the outbox, and the drain says so',
      () async {
        final rig = _Rig()..unsent = 1;
        rig.bridge.files['f'] = _json(_stopAll(timers: [('co1', 't1')]));
        final result = await rig.commands.drainCommandsOnly();
        expect(rig.bridge.deleted, ['f']);
        expect(result.synced, isFalse);
        expect(result.unsent, 1);
      },
    );

    test('a command waiting for another company is counted', () async {
      final rig = _Rig();
      rig.bridge.files['f'] = _json(_quickStart(company: 'co2'));
      final result = await rig.commands.drainCommandsOnly();
      expect(rig.synced, isEmpty);
      expect(result.waiting, 1);
      expect(result.synced, isFalse);
    });

    test('nothing to send sends nothing', () async {
      final rig = _Rig();
      final result = await rig.commands.drainCommandsOnly();
      expect(rig.synced, isEmpty);
      expect(result.synced, isTrue);
    });

    test('signed out, nothing is applied', () async {
      final rig = _Rig()..session.value = null;
      rig.bridge.files['f'] = _json(_quickStart());
      final result = await rig.commands.drainCommandsOnly();
      expect(rig.starts, isEmpty);
      expect(result.signedIn, isFalse);
    });
  });
}
