import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/home_widgets/home_widget_commands.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimerCancelResult, TimerReopenResult, TimerStopResult;
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/home_widgets/watch_state.dart';
import 'package:admin/domain/home_widgets/widget_command.dart';

/// The watch's commands on the phone (docs/watch-apps.md): every one stamped
/// at the tap, checked against what the phone offered, applied through the
/// same primitives as the Lock Screen's, and reported back — a refused one
/// with the span it leaves unrecorded.

class _FakeBridge extends HomeWidgetBridge {
  _FakeBridge() : super(supported: true);

  final Map<String, Object?> files = {};

  @override
  Future<List<({String fileId, WidgetCommand? command})>>
  takeCommands() async => [
    for (final e in files.entries)
      (fileId: e.key, command: WidgetCommand.read(e.value, e.key)),
  ];

  @override
  Future<void> deleteCommand(String fileId) async => files.remove(fileId);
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
final _tap = DateTime.utc(2026, 10, 14, 11, 15);
final _since = DateTime.utc(2026, 10, 14, 9);
final _booked = DateTime.utc(2026, 10, 14, 11);
final _bookedEnd = DateTime.utc(2026, 10, 14, 13);

/// What the phone offered the wrist: a plain start of t2 and t3 until
/// tomorrow night, t4's booking both ways until its end, and the pin p5
/// (task t5, not in the recent list) until tomorrow night.
final _offers = parseWatchOffers(
  recordWatchOffers(
    const {},
    TimerSurface(
      enabled: true,
      watch: true,
      recent: [
        TimerSurfaceTask(
          companyId: 'co1',
          taskId: 't2',
          wristUntil: DateTime.utc(2026, 10, 15, 23),
        ),
        TimerSurfaceTask(
          companyId: 'co1',
          taskId: 't3',
          wristUntil: DateTime.utc(2026, 10, 15, 23),
        ),
        TimerSurfaceTask(
          companyId: 'co1',
          taskId: 't4',
          booking: TimerSurfaceBooking(start: _booked, end: _bookedEnd),
          answers: [
            TimerSurfaceAnswer(
              answer: 'booking',
              startAt: _booked,
              wristUntil: _bookedEnd,
            ),
            TimerSurfaceAnswer(answer: 'now', wristUntil: _bookedEnd),
          ],
        ),
      ],
      pins: [
        TimerSurfacePin(
          companyId: 'co1',
          taskId: 't5',
          pin: 'p5',
          title: 'Standup',
          wristUntil: DateTime.utc(2026, 10, 15, 23),
        ),
      ],
    ),
    _now,
  ),
);

class _Rig {
  _Rig({AuthSession? session, DateTime? now})
    : session = ValueNotifier(session ?? _session()),
      clock = now ?? _now;

  final bridge = _FakeBridge();
  final ValueNotifier<AuthSession?> session;
  final DateTime clock;
  final List<String> log = [];
  final List<({String taskId, DateTime stopAt, DateTime runningSince})> stops =
      [];
  final List<({String taskId, DateTime startAt, String? answer})> starts = [];

  /// The pin each quick start named ('' for none).
  final List<String> pins = [];
  final List<
    ({
      String taskId,
      DateTime runningSince,
      DateTime? bookedEnd,
      DateTime? startedAt,
      DateTime? restoreStop,
    })
  >
  cancels = [];
  final List<WatchCommandResult> recorded = [];
  QuickStartResult startResult = QuickStartResult.started;
  TimerStopResult stopResult = TimerStopResult.stopped;

  /// Where a start ran from, read after it.
  DateTime? runningSince;

  /// The task's last entry before a start.
  TaskLastEntry? lastBefore;
  int _lastCalls = 0;

  late final commands = HomeWidgetCommands(
    bridge: bridge,
    session: session,
    now: () => clock,
    stopTimer:
        ({
          required String companyId,
          required String taskId,
          required DateTime stopAt,
          required DateTime runningSince,
          required bool Function(Task task) only,
          required bool Function() stillCurrent,
        }) async {
          log.add('stop $taskId');
          stops.add((
            taskId: taskId,
            stopAt: stopAt,
            runningSince: runningSince,
          ));
          return stopResult;
        },
    quickStart:
        ({
          required String companyId,
          required String taskId,
          required DateTime startAt,
          required bool Function() stillCurrent,
          String pin = '',
        }) async {
          log.add('start $taskId');
          starts.add((taskId: taskId, startAt: startAt, answer: null));
          pins.add(pin);
          return startResult;
        },
    answerStart:
        ({
          required String companyId,
          required String taskId,
          required DateTime startAt,
          required String answer,
          required DateTime bookedStart,
          required bool Function() stillCurrent,
        }) async {
          log.add('start $taskId $answer');
          starts.add((taskId: taskId, startAt: startAt, answer: answer));
          return startResult;
        },
    reopenTimer:
        ({
          required String companyId,
          required String taskId,
          required DateTime runningSince,
          required bool Function(Task task) only,
        }) async {
          log.add('undo $taskId');
          return TimerReopenResult.reopened;
        },
    cancelStart:
        ({
          required String companyId,
          required String taskId,
          required DateTime runningSince,
          DateTime? bookedStart,
          DateTime? bookedEnd,
          DateTime? startedAt,
          DateTime? restoreStop,
          required bool Function(Task task) only,
        }) async {
          log.add('cancel $taskId');
          cancels.add((
            taskId: taskId,
            runningSince: runningSince,
            bookedEnd: bookedEnd,
            startedAt: startedAt,
            restoreStop: restoreStop,
          ));
          return TimerCancelResult.cancelled;
        },
    keepGoing: (_) async => log.add('keepGoing'),
    // Read before a start, then after it.
    lastEntry: (companyId, taskId) async {
      final first = _lastCalls.isEven;
      _lastCalls++;
      return first ? lastBefore : (start: runningSince, stop: null);
    },
    watchOffers: () => _offers,
    watchResults: () => recorded,
    recordWatchResults: (results) async => recorded.addAll(results),
  );

  void queue(WidgetCommand c) => bridge.files[c.id] = c.toJson();

  WatchCommandResult result(String id) => recorded.lastWhere((r) => r.id == id);
}

WidgetCommand _cmd(
  String id,
  WidgetCommandKind kind, {
  String companyId = 'co1',
  String taskId = 't1',
  DateTime? at,
  DateTime? runningSince,
  DateTime? stopAt,
  DateTime? switchAt,
  DateTime? stoppedAt,
  String? answer,
  DateTime? bookedStart,
  DateTime? bookedEnd,
  WidgetCommandTimer? from,
  List<WidgetCommand> commands = const [],
  String source = kWidgetCommandSourceWatch,
  String pin = '',
}) => WidgetCommand(
  id: id,
  kind: kind,
  userId: 'u1',
  companyId: companyId,
  taskId: taskId,
  at: at ?? _tap,
  runningSince: runningSince,
  stopAt: stopAt,
  switchAt: switchAt,
  stoppedAt: stoppedAt,
  answer: answer,
  bookedStart: bookedStart,
  bookedEnd: bookedEnd,
  from: from,
  commands: commands,
  source: source,
  pin: pin,
);

void main() {
  group('a start from the wrist', () {
    test('an offered quick start runs from the tap, and its result says '
        'where it began', () async {
      final rig = _Rig()..runningSince = _tap;
      rig.queue(_cmd('s1', WidgetCommandKind.quickStart, taskId: 't2'));
      await rig.commands.run();
      expect(rig.starts.single.startAt, _tap);
      final r = rig.result('s1');
      expect(r.outcome, WatchOutcome.applied);
      expect(r.from, _tap);
      expect(r.runningSince, _tap);
      expect(rig.bridge.files, isEmpty);
    });

    test('a pinned timer the phone offered starts with its pin, though its '
        'task is not in the recent list', () async {
      final rig = _Rig()..runningSince = _tap;
      rig.queue(
        _cmd('s1p', WidgetCommandKind.quickStart, taskId: 't5', pin: 'p5'),
      );
      await rig.commands.run();
      expect(rig.starts.single.taskId, 't5');
      expect(rig.pins, ['p5']);
      expect(rig.result('s1p').outcome, WatchOutcome.applied);
    });

    test('a start the phone never offered writes nothing and reports the '
        'span from its tap', () async {
      final rig = _Rig();
      rig.queue(_cmd('s2', WidgetCommandKind.quickStart, taskId: 't9'));
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      final r = rig.result('s2');
      expect(r.outcome, WatchOutcome.refused);
      expect(r.reason, WatchRefusal.missing);
      expect(r.from, _tap);
      expect(rig.bridge.files, isEmpty);
    });

    test('tapped after its wristUntil: refused as expired', () async {
      final rig = _Rig(now: DateTime.utc(2026, 10, 16, 1));
      rig.queue(
        _cmd(
          's3',
          WidgetCommandKind.quickStart,
          taskId: 't2',
          at: DateTime.utc(2026, 10, 16),
        ),
      );
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      expect(rig.result('s3').reason, WatchRefusal.expired);
    });

    test('the wrist\'s 36 hours: a start reaching the phone 20 hours after '
        'its tap still runs from the tap (D15)', () async {
      final tap = DateTime.utc(2026, 10, 14, 6);
      final rig = _Rig(now: tap.add(const Duration(hours: 20)));
      rig.queue(
        _cmd('s4', WidgetCommandKind.quickStart, taskId: 't2', at: tap),
      );
      await rig.commands.run();
      expect(rig.starts.single.startAt, tap);
      // A Lock Screen quick start of the same age is too old.
      final lock = _Rig(now: tap.add(const Duration(hours: 20)));
      lock.queue(
        _cmd(
          's5',
          WidgetCommandKind.quickStart,
          taskId: 't2',
          at: tap,
          source: '',
        ),
      );
      await lock.commands.run();
      expect(lock.starts, isEmpty);
    });

    test('a start the phone re-plans differently is refused, nothing '
        'written, the span reported', () async {
      final rig = _Rig()..startResult = QuickStartResult.refused;
      rig.queue(_cmd('s6', WidgetCommandKind.quickStart, taskId: 't2'));
      await rig.commands.run();
      final r = rig.result('s6');
      expect(r.outcome, WatchOutcome.refused);
      expect(r.reason, WatchRefusal.changed);
      expect(r.from, _tap);
    });

    test('a booked answer goes to the answer start, From the booking\'s span '
        'beginning at the booking', () async {
      final rig = _Rig()..startResult = QuickStartResult.refused;
      rig.queue(
        _cmd(
          's7',
          WidgetCommandKind.quickStart,
          taskId: 't4',
          answer: 'booking',
          bookedStart: _booked,
        ),
      );
      await rig.commands.run();
      expect(rig.starts.single.answer, 'booking');
      final r = rig.result('s7');
      expect(r.reason, WatchRefusal.booking);
      expect(r.from, _booked);
    });

    test('an answer for a booking it wasn\'t offered for is refused before '
        'anything runs', () async {
      final rig = _Rig();
      rig.queue(
        _cmd(
          's8',
          WidgetCommandKind.quickStart,
          taskId: 't4',
          answer: 'now',
          bookedStart: DateTime.utc(2026, 10, 14, 8),
        ),
      );
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      expect(rig.result('s8').reason, WatchRefusal.booking);
    });

    test('a start for another company waits for it', () async {
      final rig = _Rig(session: _session(company: 'co2'));
      rig.queue(_cmd('s9', WidgetCommandKind.quickStart, taskId: 't2'));
      await rig.commands.run();
      expect(rig.starts, isEmpty);
      expect(rig.result('s9').outcome, WatchOutcome.waiting);
      expect(rig.bridge.files, contains('s9'));
    });
  });

  group('stops', () {
    test('Stopped at… stops at its time, not the tap', () async {
      final rig = _Rig();
      final at = DateTime.utc(2026, 10, 14, 10, 50);
      rig.queue(
        _cmd('t1', WidgetCommandKind.stop, runningSince: _since, stopAt: at),
      );
      await rig.commands.run();
      expect(rig.stops.single.stopAt, at);
      expect(rig.result('t1').outcome, WatchOutcome.applied);
    });

    test('a stop of a session changed elsewhere reports its span', () async {
      final rig = _Rig()..stopResult = TimerStopResult.changedElsewhere;
      rig.queue(_cmd('t2', WidgetCommandKind.stop, runningSince: _since));
      await rig.commands.run();
      final r = rig.result('t2');
      expect(r.outcome, WatchOutcome.refused);
      expect(r.reason, WatchRefusal.changed);
      expect(r.from, _since);
      expect(r.to, _tap);
    });

    test('a stop of a timer the wrist started is matched to where the phone '
        'started it (a resumed, rounded entry)', () async {
      final rounded = DateTime.utc(2026, 10, 14, 11);
      final rig = _Rig()..runningSince = rounded;
      rig.queue(_cmd('t3', WidgetCommandKind.quickStart, taskId: 't2'));
      rig.queue(
        _cmd(
          't4',
          WidgetCommandKind.stop,
          taskId: 't2',
          runningSince: _tap,
          at: _tap.add(const Duration(minutes: 30)),
        ),
      );
      await rig.commands.run();
      expect(rig.stops.single.runningSince, rounded);
    });
  });

  group('a switch', () {
    final from = WidgetCommandTimer(
      companyId: 'co1',
      taskId: 't1',
      runningSince: _since,
    );

    test('starts the new task first, then stops the old one at the same '
        'moment', () async {
      final rig = _Rig();
      final at = DateTime.utc(2026, 10, 14, 11, 5);
      rig.queue(
        _cmd(
          'w1',
          WidgetCommandKind.switchTo,
          taskId: 't2',
          from: from,
          switchAt: at,
        ),
      );
      await rig.commands.run();
      expect(rig.log, ['start t2', 'stop t1']);
      expect(rig.starts.single.startAt, at);
      expect(rig.stops.single.stopAt, at);
      expect(rig.result('w1').outcome, WatchOutcome.applied);
    });

    test('a refused start writes nothing: the old timer runs on', () async {
      final rig = _Rig()..startResult = QuickStartResult.refused;
      rig.queue(
        _cmd('w2', WidgetCommandKind.switchTo, taskId: 't2', from: from),
      );
      await rig.commands.run();
      expect(rig.stops, isEmpty);
      expect(rig.result('w2').outcome, WatchOutcome.refused);
      expect(rig.bridge.files, isEmpty);
    });

    test('a switch the phone never offered stops nothing', () async {
      final rig = _Rig();
      rig.queue(
        _cmd('w3', WidgetCommandKind.switchTo, taskId: 't9', from: from),
      );
      await rig.commands.run();
      expect(rig.log, isEmpty);
    });

    test('an old timer in another company: the start now, its stop when that '
        'company opens, the start not made twice', () async {
      final rig = _Rig();
      rig.queue(
        _cmd(
          'w4',
          WidgetCommandKind.switchTo,
          taskId: 't2',
          from: WidgetCommandTimer(
            companyId: 'co2',
            taskId: 't7',
            runningSince: _since,
          ),
        ),
      );
      await rig.commands.run();
      expect(rig.log, ['start t2']);
      expect(rig.bridge.files, contains('w4'));
      rig.session.value = _session(company: 'co2');
      await rig.commands.run();
      expect(rig.log, ['start t2', 'stop t7']);
      expect(rig.bridge.files, isEmpty);
    });
  });

  // The independent review of the phone-side commits.
  group('review fixes', () {
    WidgetCommand cancel(String id, {DateTime? at, DateTime? since}) => _cmd(
      id,
      WidgetCommandKind.cancelStart,
      taskId: 't2',
      runningSince: since ?? _tap,
      at: at ?? _tap.add(const Duration(seconds: 8)),
    );

    test('1: a Cancel of a start that resumed a rounded entry puts that '
        'entry\'s stop back, never removes it', () async {
      final rounded = DateTime.utc(2026, 10, 14, 11);
      final stopped = DateTime.utc(2026, 10, 14, 11, 7);
      final rig = _Rig()
        ..lastBefore = (start: rounded, stop: stopped)
        ..runningSince = rounded;
      rig.queue(_cmd('r1', WidgetCommandKind.quickStart, taskId: 't2'));
      rig.queue(cancel('r2'));
      await rig.commands.run();
      final c = rig.cancels.single;
      expect(c.runningSince, rounded);
      expect(c.startedAt, _tap);
      expect(c.restoreStop, stopped);
      expect(rig.result('r1').priorStop, stopped);
    });

    test('2: a Cancel past the first seconds after its start is refused, '
        'nothing taken back', () async {
      final rig = _Rig()..runningSince = _tap;
      rig.queue(_cmd('r3', WidgetCommandKind.quickStart, taskId: 't2'));
      rig.queue(cancel('r4', at: _tap.add(const Duration(minutes: 5))));
      await rig.commands.run();
      expect(rig.cancels, isEmpty);
      expect(rig.result('r4').outcome, WatchOutcome.refused);
      expect(rig.result('r4').reason, WatchRefusal.expired);
    });

    test('2: a Cancel of a start this watch never made is refused', () async {
      final rig = _Rig();
      rig.queue(cancel('r5', since: DateTime.utc(2026, 10, 14, 9)));
      await rig.commands.run();
      expect(rig.cancels, isEmpty);
      expect(rig.result('r5').outcome, WatchOutcome.refused);
    });

    test('2: a cancelStart from anywhere but the watch is discarded', () async {
      final rig = _Rig()..runningSince = _tap;
      rig.queue(_cmd('r6', WidgetCommandKind.quickStart, taskId: 't2'));
      rig.queue(
        _cmd(
          'r7',
          WidgetCommandKind.cancelStart,
          taskId: 't2',
          runningSince: _tap,
          at: _tap.add(const Duration(seconds: 2)),
          source: '',
        ),
      );
      await rig.commands.run();
      expect(rig.cancels, isEmpty);
    });

    test('5: a command the relay took but the app can\'t read still gets a '
        'result, keyed by its id', () async {
      final rig = _Rig();
      rig.bridge.files['u1'] = {
        'v': 1,
        'id': 'u1',
        'kind': 'stop',
        'userId': 'u1',
        'source': 'watch',
        'companyId': 'co1',
        'taskId': 't1',
        // No runningSince: the relay's envelope check passes it.
        'at': _tap.millisecondsSinceEpoch,
      };
      await rig.commands.run();
      final r = rig.result('u1');
      expect(r.outcome, WatchOutcome.refused);
      expect(r.reason, WatchRefusal.unreadable);
      expect(r.kind, 'stop');
      expect(rig.bridge.files, isEmpty);
    });

    test('5: a Stopped at… ahead of a tap the relay clamped is clamped too, '
        'not dropped', () async {
      final rig = _Rig();
      rig.bridge.files['u2'] = {
        'v': 1,
        'id': 'u2',
        'kind': 'stop',
        'userId': 'u1',
        'source': 'watch',
        'companyId': 'co1',
        'taskId': 't1',
        'runningSince': _since.millisecondsSinceEpoch,
        'stopAt': _tap.add(const Duration(seconds: 40)).millisecondsSinceEpoch,
        'at': _tap.millisecondsSinceEpoch,
      };
      await rig.commands.run();
      expect(rig.stops.single.stopAt, _tap);
    });

    test('6: an Undo Stop applied past its window (waiting days for its '
        'company) is refused', () async {
      final stoppedAt = _tap.subtract(const Duration(minutes: 1));
      final rig = _Rig(now: _tap.add(const Duration(days: 2)));
      rig.queue(
        _cmd(
          'r8',
          WidgetCommandKind.undoStop,
          runningSince: _since,
          stoppedAt: stoppedAt,
        ),
      );
      await rig.commands.run();
      expect(rig.log, isEmpty);
      expect(rig.result('r8').reason, WatchRefusal.expired);
    });
  });

  group('batches', () {
    test('Wrong task?: the cancel, then the right task from the original '
        'tap', () async {
      final rig = _Rig()..runningSince = _tap;
      final correction = _tap.add(const Duration(seconds: 8));
      rig.queue(_cmd('b0', WidgetCommandKind.quickStart, taskId: 't2'));
      rig.queue(
        _cmd(
          'b1',
          WidgetCommandKind.batch,
          at: correction,
          commands: [
            _cmd(
              'b1-1',
              WidgetCommandKind.cancelStart,
              taskId: 't2',
              runningSince: _tap,
              at: correction,
            ),
            _cmd('b1-2', WidgetCommandKind.quickStart, taskId: 't3'),
          ],
        ),
      );
      await rig.commands.run();
      expect(rig.log, ['start t2', 'cancel t2', 'start t3']);
      expect(rig.starts.last.startAt, _tap);
      expect(rig.result('b1-1').outcome, WatchOutcome.applied);
      expect(rig.result('b1-2').outcome, WatchOutcome.applied);
      expect(rig.bridge.files, isEmpty);
    });

    test('Wrong task? may pick a pinned timer: its start names the pin and '
        'keeps the original tap', () async {
      final rig = _Rig()..runningSince = _tap;
      final correction = _tap.add(const Duration(seconds: 6));
      rig.queue(_cmd('p0', WidgetCommandKind.quickStart, taskId: 't2'));
      rig.queue(
        _cmd(
          'p1',
          WidgetCommandKind.batch,
          at: correction,
          commands: [
            _cmd(
              'p1-1',
              WidgetCommandKind.cancelStart,
              taskId: 't2',
              runningSince: _tap,
              at: correction,
            ),
            _cmd('p1-2', WidgetCommandKind.quickStart, taskId: 't5', pin: 'p5'),
          ],
        ),
      );
      await rig.commands.run();
      expect(rig.log, ['start t2', 'cancel t2', 'start t5']);
      expect(rig.starts.last.startAt, _tap);
      expect(rig.pins, ['', 'p5']);
      expect(rig.result('p1-2').outcome, WatchOutcome.applied);
    });

    test('Change end time: the Undo, then the stop at its new end', () async {
      final rig = _Rig(now: _tap.add(const Duration(minutes: 1)));
      final end = DateTime.utc(2026, 10, 14, 10, 30);
      rig.queue(
        _cmd(
          'b2',
          WidgetCommandKind.batch,
          commands: [
            _cmd(
              'b2-1',
              WidgetCommandKind.undoStop,
              runningSince: _since,
              stoppedAt: _tap.subtract(const Duration(minutes: 2)),
            ),
            _cmd(
              'b2-2',
              WidgetCommandKind.stop,
              runningSince: _since,
              stopAt: end,
            ),
          ],
        ),
      );
      await rig.commands.run();
      expect(rig.log, ['undo t1', 'stop t1']);
      expect(rig.stops.single.stopAt, end);
    });

    test('a cancel of a claimed booking puts it back', () async {
      final rig = _Rig()..runningSince = _booked;
      rig.queue(
        _cmd(
          'b30',
          WidgetCommandKind.quickStart,
          taskId: 't4',
          answer: 'booking',
          bookedStart: _booked,
        ),
      );
      rig.queue(
        _cmd(
          'b3',
          WidgetCommandKind.cancelStart,
          taskId: 't4',
          at: _tap.add(const Duration(seconds: 5)),
          runningSince: _booked,
          bookedStart: _booked,
          bookedEnd: _bookedEnd,
        ),
      );
      await rig.commands.run();
      expect(rig.cancels.single.bookedEnd, _bookedEnd);
    });
  });

  test('a drain hands the watch results to the native relay', () async {
    final rig = _Rig();
    rig.queue(_cmd('d1', WidgetCommandKind.quickStart, taskId: 't9'));
    final drained = await rig.commands.drainCommandsOnly();
    final json = drained.toJson();
    final results = json['results']! as List;
    expect((results.single as Map)['id'], 'd1');
    expect((results.single as Map)['outcome'], 'refused');
    expect((await rig.commands.drainCommandsOnly()).results, isEmpty);
  });

  test('a command from the Lock Screen reports nothing to the watch', () async {
    final rig = _Rig();
    rig.queue(
      _cmd('l1', WidgetCommandKind.stop, runningSince: _since, source: ''),
    );
    await rig.commands.run();
    expect(rig.stops, hasLength(1));
    expect(rig.recorded, isEmpty);
  });
}
