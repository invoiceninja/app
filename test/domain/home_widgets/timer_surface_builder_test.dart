import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/home_widgets/timer_surface_builder.dart';
import 'package:admin/domain/home_widgets/widget_snapshot.dart';
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

/// The snapshot's `timer` block (docs/timer-everywhere.md): what the Live
/// Activity, the Android Live Update and the Controls are told. Every time
/// here is the device's local time, so the day boundaries hold in any zone.

final _now = DateTime(2026, 10, 14, 11, 6);
final _since = DateTime(2026, 10, 14, 9, 42);

Task _task(
  String id, {
  List<TimeEntry> log = const [],
  String description = '',
  String clientId = '',
  String projectId = '',
  int estimate = 0,
  Date? dueDate,
}) => emptyTask().copyWith(
  id: id,
  description: description.isEmpty ? 'Task $id' : description,
  clientId: clientId,
  projectId: projectId,
  estimatedSeconds: estimate,
  dueDate: dueDate,
  timeLog: log,
);

TimeEntry _entry(DateTime start, [DateTime? stop]) =>
    TimeEntry(start: start, stop: stop);

TimerSurface _build({
  bool enabled = true,
  bool appLock = false,
  bool lockScreenNames = false,
  StillOnItAfter stillOnIt = StillOnItAfter.hours6,
  String active = 'co1',
  required List<TimerSurfaceCompanyInput> companies,
  Map<String, DateTime> keepGoing = const {},
  String? inForm,
  DateTime? now,
  bool watch = false,
}) => buildTimerSurface(
  enabled: enabled,
  appLock: appLock,
  lockScreenNames: lockScreenNames,
  animate: true,
  stillOnItAfter: stillOnIt,
  activeCompanyId: active,
  companies: companies,
  now: now ?? _now,
  keepGoing: keepGoing,
  inFormTaskId: inForm,
  watch: watch,
);

bool _yes(Task _) => true;

/// One running task (2 h 10 m worked yesterday, an estimate of 3 h), and a
/// task finished this morning (8:00–9:00).
TimerSurfaceCompanyInput _oneRunning({String id = 'co1'}) =>
    TimerSurfaceCompanyInput(
      id: id,
      running: [
        _task(
          't1',
          description: 'Homepage hero redesign',
          clientId: 'c1',
          projectId: 'p1',
          estimate: 3 * 3600,
          log: [
            _entry(DateTime(2026, 10, 13, 14), DateTime(2026, 10, 13, 16, 10)),
            _entry(_since),
          ],
        ),
      ],
      recent: [
        _task(
          't2',
          log: [_entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9))],
        ),
      ],
      clientNames: const {'c1': 'Bramble & Oak Coffee'},
      projectNames: const {'p1': 'Website'},
      canEdit: _yes,
    );

void main() {
  test('switched off, it names nothing', () {
    final s = _build(enabled: false, companies: [_oneRunning()]);
    expect(s.toJson(), {'v': kTimerContractVersion, 'enabled': false});
  });

  test('a signed-out snapshot carries the block off', () {
    final json = const WidgetSnapshot.signedOut().toJson(
      writtenAt: DateTime.utc(2026),
    );
    expect(json['timer'], {'v': 1, 'enabled': false});
  });

  group('one timer', () {
    late Map<String, Object?> json;
    late Map<String, Object?> timer;
    setUp(() {
      json = _build(companies: [_oneRunning()]).toJson();
      timer = (json['timers']! as List).single as Map<String, Object?>;
    });

    test('the session is the big number (D4); the task counts from what was '
        'worked before it', () {
      expect(timer['runningSince'], _since.millisecondsSinceEpoch);
      expect(timer['workedSoFar'], (2 * 60 + 10) * 60);
      expect(timer['estimate'], 3 * 3600);
    });

    test("Today's base: finished work today, and with one timer the "
        'moment Today counts up from', () {
      expect(json['day'], '2026-10-14');
      expect(json['todayDone'], 3600);
      expect(
        json['todayStart'],
        _since.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
      );
    });

    test('names it, with its client and project', () {
      expect(json['names'], isTrue);
      expect(json['lockScreenNames'], isFalse);
      expect(timer['title'], 'Homepage hero redesign');
      expect(timer['client'], 'Bramble & Oak Coffee');
      expect(timer['project'], 'Website');
      expect(timer['canStop'], isTrue);
      expect(timer['inForm'], isFalse);
      expect(json['runningCount'], 1);
    });

    test('asks "Still on it?" the threshold after the start', () {
      expect(
        timer['stillOnItAt'],
        _since.add(const Duration(hours: 6)).millisecondsSinceEpoch,
      );
      expect(json['stillOnItAfter'], 6 * 3600);
    });

    test('the first start of the day is the native side\'s to work out from '
        'the last one', () {
      expect(json['lastStartDay'], '2026-10-14');
    });
  });

  test(
    'a session that began before midnight counts in Today from midnight',
    () {
      final start = DateTime(2026, 10, 13, 23, 40);
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            running: [
              _task('t1', log: [_entry(start)]),
            ],
          ),
        ],
        now: DateTime(2026, 10, 14, 0, 30),
      );
      expect(s.todayStart, DateTime(2026, 10, 14));
      expect(s.todayDone, 0);
    },
  );

  test('a Keep going moves the question on; Never asks nothing', () {
    final asked = _since.add(const Duration(hours: 6, minutes: 1));
    final kept = _build(
      companies: [_oneRunning()],
      keepGoing: {keepGoingKey('co1', 't1', _since): asked},
    );
    expect(kept.timers.single.stillOnItAt, asked.add(const Duration(hours: 6)));
    final never = _build(
      companies: [_oneRunning()],
      stillOnIt: StillOnItAfter.never,
    ).toJson();
    expect(never.containsKey('stillOnItAfter'), isFalse);
    expect(
      ((never['timers']! as List).single as Map).containsKey('stillOnItAt'),
      isFalse,
    );
  });

  test('a Keep going for an earlier session of the task is ignored', () {
    final s = _build(
      companies: [_oneRunning()],
      keepGoing: {
        keepGoingKey('co1', 't1', DateTime(2026, 10, 13, 14)): DateTime(
          2026,
          10,
          13,
          20,
        ),
      },
    );
    expect(s.timers.single.stillOnItAt, _since.add(const Duration(hours: 6)));
  });

  test('App Lock names nothing, and overrides Show names', () {
    final json = _build(
      appLock: true,
      lockScreenNames: true,
      companies: [_oneRunning()],
    ).toJson();
    expect(json['names'], isFalse);
    expect(json['lockScreenNames'], isFalse);
    final timer = (json['timers']! as List).single as Map;
    expect([timer['title'], timer['client'], timer['project']], ['', '', '']);
    final recent = (json['recent']! as List).single as Map;
    expect(recent['title'], '');
  });

  test('Show names reaches the Lock Screen flag', () {
    expect(
      _build(lockScreenNames: true, companies: [_oneRunning()]).lockScreenNames,
      isTrue,
    );
  });

  test('two timers in two companies: newest first, each with its company, '
      'and no single Today countup', () {
    final later = DateTime(2026, 10, 14, 10, 53);
    final s = _build(
      companies: [
        _oneRunning(),
        TimerSurfaceCompanyInput(
          id: 'co2',
          running: [
            _task('t9', log: [_entry(later)]),
          ],
          canEdit: (_) => false,
        ),
      ],
    );
    expect(s.runningCount, 2);
    expect([for (final t in s.timers) t.companyId], ['co2', 'co1']);
    expect(s.timers.first.runningSince, later);
    expect(s.timers.first.canStop, isFalse);
    expect(s.todayStart, isNull);
    expect(s.todayDone, 3600);
  });

  test('the task open in its form is marked, in the active company only', () {
    final s = _build(
      companies: [
        _oneRunning(),
        _oneRunning(id: 'co2'),
      ],
      inForm: 't1',
    );
    final byCompany = {for (final t in s.timers) t.companyId: t.inForm};
    expect(byCompany, {'co1': true, 'co2': false});
  });

  test('more than three running: three listed, all counted', () {
    final s = _build(
      companies: [
        TimerSurfaceCompanyInput(
          id: 'co1',
          running: [
            for (var i = 0; i < 5; i++)
              _task('t$i', log: [_entry(_since.add(Duration(minutes: i)))]),
          ],
        ),
      ],
    );
    expect(s.timers, hasLength(kTimerSurfaceMaxTimers));
    expect(s.runningCount, 5);
  });

  group('quick start', () {
    test('a plain start is valid until local midnight', () {
      final until = quickStartUntil(
        _task('t2', log: [_entry(DateTime(2026, 10, 14, 8), _since)]),
        now: DateTime(2026, 10, 14, 15),
        canEdit: true,
      );
      expect(until, DateTime(2026, 10, 15));
    });

    test('a booking ahead is not quick: a start would claim it, a question '
        'only the app asks', () {
      final booking = DateTime(2026, 10, 14, 15);
      final task = _task(
        't2',
        dueDate: const Date(2026, 10, 15),
        log: [_entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9))],
      );
      expect(
        quickStartUntil(
          task.copyWith(
            timeLog: [
              ...task.timeLog,
              _entry(booking, booking.add(const Duration(hours: 1))),
            ],
          ),
          now: _now,
          canEdit: true,
        ),
        isNull,
      );
    });

    test('a block worked across now is in the way: no quick start', () {
      expect(
        quickStartUntil(
          _task(
            't2',
            log: [
              _entry(DateTime(2026, 10, 14, 9), DateTime(2026, 10, 14, 17)),
            ],
          ),
          now: _now,
          canEdit: true,
        ),
        isNull,
      );
    });

    test('never for a task the user may not edit, one not on the server, or '
        'an invoiced one', () {
      final task = _task(
        't2',
        log: [_entry(DateTime(2026, 10, 13, 8), _since)],
      );
      expect(quickStartUntil(task, now: _now, canEdit: false), isNull);
      expect(
        quickStartUntil(task.copyWith(id: 'tmp_abc'), now: _now, canEdit: true),
        isNull,
      );
      expect(
        quickStartUntil(
          task.copyWith(invoiceId: 'inv1'),
          now: _now,
          canEdit: true,
        ),
        isNull,
      );
    });

    test('never later than twelve hours on, down to the hour', () {
      final early = DateTime(2026, 10, 14, 0, 30);
      expect(
        quickStartUntil(_task('t2'), now: early, canEdit: true),
        DateTime(2026, 10, 14, 12),
      );
    });

    test('the recent list: the active company only, newest work first, with '
        'its validity', () {
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            recent: [
              _task(
                'old',
                log: [
                  _entry(DateTime(2026, 10, 12, 8), DateTime(2026, 10, 12, 9)),
                ],
              ),
              _task(
                'new',
                log: [
                  _entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9)),
                ],
              ),
            ],
            canEdit: _yes,
          ),
          TimerSurfaceCompanyInput(
            id: 'co2',
            recent: [_task('elsewhere')],
            canEdit: _yes,
          ),
        ],
      );
      final json = s.toJson()['recent']! as List;
      expect([for (final r in json) (r as Map)['taskId']], ['new', 'old']);
      expect((json.first as Map)['quickStart'], isTrue);
      expect(
        (json.first as Map)['validUntil'],
        // Twelve hours on (11:06 → 23:00) comes before midnight here.
        DateTime(2026, 10, 14, 23).millisecondsSinceEpoch,
      );
    });

    test('one that would ask a question is listed, not quick', () {
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(id: 'co1', recent: [_task('t2')]),
        ],
      );
      final recent = (s.toJson()['recent']! as List).single as Map;
      expect(recent['quickStart'], isFalse);
      expect(recent.containsKey('validUntil'), isFalse);
    });
  });

  // docs/pinned-timers.md: Siri's Start (a pin) and Android's launcher
  // shortcuts start a pin as the menu bar does.
  group('pins', () {
    final worked = [
      _entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9)),
    ];
    PinnedTimer pin(String id, String task, {String label = ''}) => PinnedTimer(
      id: id,
      companyId: 'co1',
      taskId: task,
      description: 'Standup',
      label: label,
    );

    test('a running pin carries its session start, for the launcher\'s '
        'Stop; one with a status colour carries it', () {
      final since = DateTime(2026, 10, 14, 9, 30);
      final a = _task(
        'a',
        log: [...worked, _entry(since)],
      ).copyWith(statusId: 's1');
      final b = _task('b', log: worked).copyWith(statusId: 's2');
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            pins: [
              (pin: pin('p1', 'a'), task: a),
              (pin: pin('p2', 'b'), task: b),
            ],
            statusColors: const {'s1': '#7C3AED'},
            canEdit: _yes,
          ),
        ],
      );
      final pins = (s.toJson()['pins']! as List).cast<Map<String, Object?>>();
      expect(pins[0]['running'], isTrue);
      expect(pins[0]['runningSince'], since.millisecondsSinceEpoch);
      expect(pins[0]['color'], '#7C3AED');
      expect(pins[1].containsKey('running'), isFalse);
      expect(pins[1].containsKey('runningSince'), isFalse);
      expect(
        pins[1].containsKey('color'),
        isFalse,
        reason: 'no colour of its own',
      );
    });

    test('a running pin open in its edit form says so, for the launcher '
        'shortcut to offer no Stop', () {
      final a = _task(
        'a',
        log: [...worked, _entry(DateTime(2026, 10, 14, 9, 30))],
      );
      final b = _task('b', log: worked);
      Map<String, Object?> first(String? inForm) =>
          ((_build(
                        inForm: inForm,
                        companies: [
                          TimerSurfaceCompanyInput(
                            id: 'co1',
                            pins: [
                              (pin: pin('p1', 'a'), task: a),
                              (pin: pin('p2', 'b'), task: b),
                            ],
                            canEdit: _yes,
                          ),
                        ],
                      ).toJson()['pins']!
                      as List)
                  .first
              as Map<String, Object?>);
      expect(first('a')['inForm'], isTrue);
      expect(first(null).containsKey('inForm'), isFalse);
      // Not running: never in form, whatever is open.
      expect(
        (_build(
                  inForm: 'b',
                  companies: [
                    TimerSurfaceCompanyInput(
                      id: 'co1',
                      pins: [(pin: pin('p2', 'b'), task: b)],
                      canEdit: _yes,
                    ),
                  ],
                ).toJson()['pins']!
                as List)
            .cast<Map<String, Object?>>()
            .single
            .containsKey('inForm'),
        isFalse,
      );
    });

    test('pins that read alike carry what tells them apart: the client, '
        'else the description', () {
      final a = _task('a', description: 'Standup', clientId: 'c1', log: worked);
      final b = _task('b', description: 'Standup', clientId: 'c2', log: worked);
      final c = _task('c', description: 'Review', log: worked);
      PinnedTimer described(String id, String task, String description) =>
          PinnedTimer(
            id: id,
            companyId: 'co1',
            taskId: task,
            description: description,
          );
      Map<String, Object?> at(TimerSurface s, int i) =>
          (s.toJson()['pins']! as List)[i] as Map<String, Object?>;
      final byClient = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            pins: [
              (pin: pin('p1', 'a'), task: a),
              (pin: pin('p2', 'b'), task: b),
              (pin: pin('p3', 'c'), task: c),
            ],
            clientNames: const {'c1': 'Acme', 'c2': 'Globex'},
            canEdit: _yes,
          ),
        ],
      );
      expect(at(byClient, 0)['detail'], 'Acme');
      expect(at(byClient, 1)['detail'], 'Globex');
      expect(at(byClient, 2).containsKey('detail'), isFalse);
      // The same task twice: told apart by each pin's description.
      final sameTask = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            pins: [
              (pin: described('p1', 'a', 'Morning'), task: a),
              (pin: described('p2', 'a', 'Evening'), task: a),
            ],
            clientNames: const {'c1': 'Acme'},
            canEdit: _yes,
          ),
        ],
      );
      expect(at(sameTask, 0)['detail'], 'Morning');
      expect(at(sameTask, 1)['detail'], 'Evening');
    });

    test('the active company\'s, in order, named by the label else the task, '
        'with the quick-start rule; none the user may not edit', () {
      final a = _task('a', description: 'Client calls', log: worked);
      final b = _task('b', description: 'Design review', log: worked);
      // Booked ahead: a start would claim the booking, so it opens the app.
      final c = _task(
        'c',
        description: 'Site visit',
        log: [_entry(DateTime(2026, 10, 14, 15), DateTime(2026, 10, 14, 16))],
      );
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            pins: [
              (pin: pin('p1', 'a', label: 'Daily standup'), task: a),
              (pin: pin('p2', 'b'), task: b),
              (pin: pin('p3', 'c'), task: c),
            ],
            canEdit: (t) => t.id != 'b',
          ),
          TimerSurfaceCompanyInput(
            id: 'co2',
            pins: [(pin: pin('p4', 'z'), task: _task('z', log: worked))],
            canEdit: _yes,
          ),
        ],
      );
      final pins = s.toJson()['pins']! as List;
      expect(pins, [
        {
          'companyId': 'co1',
          'taskId': 'a',
          'pin': 'p1',
          'title': 'Daily standup',
          'quickStart': true,
          'validUntil': DateTime(2026, 10, 14, 23).millisecondsSinceEpoch,
        },
        {
          'companyId': 'co1',
          'taskId': 'c',
          'pin': 'p3',
          'title': 'Site visit',
          'quickStart': false,
        },
      ]);
    });

    test('for a watch, each pin not running carries the wrist\'s one-tap '
        'start (docs/watch-apps.md); without one, none does', () {
      final input = TimerSurfaceCompanyInput(
        id: 'co1',
        pins: [
          (pin: pin('p1', 'a'), task: _task('a', log: worked)),
          (pin: pin('run', 'r'), task: _task('r', log: [_entry(_since)])),
        ],
        canEdit: _yes,
      );
      final pins =
          _build(watch: true, companies: [input]).toJson()['pins']! as List;
      expect(
        (pins.first as Map)['wristUntil'],
        DateTime(2026, 10, 15, 23).millisecondsSinceEpoch,
      );
      expect((pins.last as Map).containsKey('wristUntil'), isFalse);
      final phone = _build(companies: [input]).toJson()['pins']! as List;
      expect((phone.first as Map).containsKey('wristUntil'), isFalse);
    });

    test('a name is cut to kTimerSurfaceTitleMax characters, so the watch '
        'projection stays small', () {
      final long = 'Ä' * 500;
      final s = _build(
        watch: true,
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            recent: [_task('a', description: long, log: worked)],
            pins: [
              (pin: pin('p1', 'b', label: long), task: _task('b', log: worked)),
            ],
            canEdit: _yes,
          ),
        ],
      ).toJson();
      final pinTitle = ((s['pins']! as List).single as Map)['title']! as String;
      final recentTitle =
          ((s['recent']! as List).single as Map)['title']! as String;
      for (final title in [pinTitle, recentTitle]) {
        expect(title.runes.length, kTimerSurfaceTitleMax);
        expect(title, endsWith('…'));
      }
      expect(surfaceTitle('Short'), 'Short');
    });

    test('a name is cut by what a reader counts as one character: a family '
        'emoji or a flag is never split (review R5)', () {
      const family = '👨‍👩‍👧‍👦';
      const flag = '🇩🇪';
      for (final unit in [family, flag]) {
        final cut = surfaceTitle(unit * 300);
        expect(cut.characters.last, '…');
        final kept = cut.characters.skipLast(1);
        expect(kept, isNotEmpty);
        expect(kept.every((c) => c == unit), isTrue);
        expect(cut.runes.length, lessThanOrEqualTo(kTimerSurfaceTitleMax));
      }
      // A plain name of exactly the cap is left whole; one more is cut.
      final whole = 'a' * kTimerSurfaceTitleMax;
      expect(surfaceTitle(whole), whole);
      expect(
        surfaceTitle('${whole}b').characters.length,
        kTimerSurfaceTitleMax,
      );
    });

    test('a name of combining marks is cut by its size too, so one '
        'cluster cannot grow the projection (review round 3, F7)', () {
      // One cluster: a base letter carrying 5000 combining marks.
      final zalgo = 'Z${'\u0301' * 5000} tail';
      final cut = surfaceTitle(zalgo);
      expect(cut.runes.length, lessThanOrEqualTo(kTimerSurfaceTitleMax));
      expect(cut.endsWith('…'), isTrue);
      expect(cut.startsWith('Z'), isTrue, reason: 'it keeps its start');
      final many = List.filled(200, 'a${'\u0301' * 40}').join();
      expect(
        surfaceTitle(many).runes.length,
        lessThanOrEqualTo(kTimerSurfaceTitleMax),
      );
    });

    test('none under App Lock: a pin is known by its name', () {
      final s = _build(
        appLock: true,
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            pins: [(pin: pin('p1', 'a'), task: _task('a', log: worked))],
            canEdit: _yes,
          ),
        ],
      );
      expect(s.toJson()['pins'], isEmpty);
    });

    test('with the Live Activity and the notification off and no watch, '
        'only the pins are written', () {
      final input = TimerSurfaceCompanyInput(
        id: 'co1',
        pins: [(pin: pin('p1', 'a'), task: _task('a', log: worked))],
        canEdit: _yes,
      );
      final s = _build(enabled: false, companies: [input]);
      expect(s.toJson(), {
        'v': kTimerContractVersion,
        'enabled': false,
        'names': true,
        'pins': [
          {
            'companyId': 'co1',
            'taskId': 'a',
            'pin': 'p1',
            'title': 'Task a',
            'quickStart': true,
            'validUntil': DateTime(2026, 10, 14, 23).millisecondsSinceEpoch,
          },
        ],
      });
      // No pins: the block is off, as before.
      expect(
        _build(
          enabled: false,
          companies: [TimerSurfaceCompanyInput(id: 'co1', canEdit: _yes)],
        ).toJson(),
        {'v': kTimerContractVersion, 'enabled': false},
      );
      // Under App Lock, none.
      expect(
        _build(enabled: false, appLock: true, companies: [input]).toJson(),
        {'v': kTimerContractVersion, 'enabled': false},
      );
    });

    test('a running pin stays listed with no quick start; an invoiced one is '
        'left out; five at most', () {
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            pins: [
              (pin: pin('run', 'r'), task: _task('r', log: [_entry(_since)])),
              (
                pin: pin('inv', 'i'),
                task: _task('i', log: worked).copyWith(invoiceId: 'x'),
              ),
              for (var i = 0; i < 7; i++)
                (pin: pin('p$i', 't$i'), task: _task('t$i', log: worked)),
            ],
            canEdit: _yes,
          ),
        ],
      );
      final pins = s.toJson()['pins']! as List;
      expect(
        [for (final p in pins) (p as Map)['pin']],
        ['run', 'p0', 'p1', 'p2', 'p3'],
      );
      expect((pins.first as Map)['quickStart'], isFalse);
    });
  });

  // docs/timer-everywhere.md § Siri and the Task Timer Control.
  group('for Siri', () {
    TimerSurface forSiri({
      bool enabled = false,
      bool appLock = false,
      bool lockScreenNames = true,
      List<Task> recent = const [],
      List<Task> running = const [],
      List<Task> booked = const [],
      List<({PinnedTimer pin, Task task})> pins = const [],
    }) => buildTimerSurface(
      enabled: enabled,
      siri: true,
      appLock: appLock,
      lockScreenNames: lockScreenNames,
      animate: true,
      stillOnItAfter: StillOnItAfter.hours6,
      activeCompanyId: 'co1',
      companies: [
        TimerSurfaceCompanyInput(
          id: 'co1',
          running: running,
          recent: recent,
          booked: booked,
          pins: pins,
          canEdit: _yes,
        ),
      ],
      now: _now,
    );
    final worked = [
      _entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9, 30)),
    ];

    test('the block is filled with the Live Activity off, and says so, with '
        'what Siri\'s start shows before the app applies it', () {
      final s = forSiri(
        recent: [_task('t1', log: worked, estimate: 7200)],
        running: [
          _task('t2', log: [_entry(_since)]),
        ],
      );
      final j = s.toJson();
      expect(j['enabled'], isFalse);
      expect(j['siri'], isTrue);
      expect(j['lockScreenNames'], isTrue);
      expect((j['timers']! as List).single, containsPair('taskId', 't2'));
      final r = (j['recent']! as List).single as Map;
      expect(r['quickStart'], isTrue);
      expect(r['worked'], 90 * 60);
      expect(r['estimate'], 7200);
      // Siri's own validity is the watch's (D15): past midnight, so the
      // first start of the morning works from last night's snapshot; the
      // Live Activity's stays capped at midnight.
      expect(
        r['validUntil'],
        DateTime(2026, 10, 14, 23).millisecondsSinceEpoch,
      );
      expect(r['siriUntil'], DateTime(2026, 10, 15, 23).millisecondsSinceEpoch);
      // No watch: the wrist's own fields stay out.
      expect(r.containsKey('wristUntil'), isFalse);
      expect(r.containsKey('answers'), isFalse);
      expect(j.containsKey('watch'), isFalse);
    });

    test('with the Live Activity off and Hide names, no task name is written '
        'for Siri, which would not say it; the pins keep theirs', () {
      final pins = [
        (
          pin: PinnedTimer(
            id: 'p1',
            companyId: 'co1',
            taskId: 't1',
            description: '',
            label: 'Standup',
          ),
          task: _task('t1', log: worked),
        ),
      ];
      final hidden = forSiri(
        lockScreenNames: false,
        recent: [_task('t1', log: worked)],
        running: [
          _task('t2', log: [_entry(_since)]),
        ],
        pins: pins,
      ).toJson();
      expect(hidden['names'], isTrue);
      expect(((hidden['recent']! as List).single as Map)['title'], '');
      expect(((hidden['timers']! as List).single as Map)['title'], '');
      expect(((hidden['pins']! as List).single as Map)['title'], 'Standup');
      // With the Live Activity on, the names are there for the unlocked
      // Island, as before.
      final shown = forSiri(
        enabled: true,
        lockScreenNames: false,
        recent: [_task('t1', log: worked)],
      ).toJson();
      expect(((shown['recent']! as List).single as Map)['title'], 'Task t1');
    });

    test('a booked task says when its booking begins, with no answers', () {
      final booking = _entry(
        DateTime(2026, 10, 14, 14),
        DateTime(2026, 10, 14, 16),
      );
      final s = forSiri(
        booked: [
          _task('t5', log: [booking]),
        ],
        pins: [
          (
            pin: PinnedTimer(
              id: 'p1',
              companyId: 'co1',
              taskId: 't5',
              description: '',
            ),
            task: _task('t5', log: [booking]),
          ),
        ],
      );
      final r = s.recent.single;
      expect(r.quickStartUntil, isNull);
      expect(r.booking?.start, booking.start);
      expect(r.answers, isEmpty);
      final p = (s.toJson()['pins']! as List).single as Map;
      expect(p['quickStart'], isFalse);
      expect(
        (p['booking']! as Map)['start'],
        booking.start!.millisecondsSinceEpoch,
      );
      expect(p['worked'], 0);
    });

    test('a running pin carries no worked time, which would change the '
        'block at every rebuild', () {
      final running = _task('t1', log: [...worked, _entry(_since)]);
      final s = forSiri(
        running: [running],
        pins: [
          (
            pin: PinnedTimer(
              id: 'p1',
              companyId: 'co1',
              taskId: 't1',
              description: '',
            ),
            task: running,
          ),
        ],
      );
      final p = (s.toJson()['pins']! as List).single as Map;
      expect(p.containsKey('worked'), isFalse);
      expect(p['quickStart'], isFalse);
    });

    test('under App Lock it is filled, naming nothing and with no pins', () {
      final s = forSiri(
        appLock: true,
        recent: [_task('t1', log: worked)],
        pins: [
          (
            pin: PinnedTimer(
              id: 'p1',
              companyId: 'co1',
              taskId: 't1',
              description: '',
            ),
            task: _task('t1', log: worked),
          ),
        ],
      );
      final j = s.toJson();
      expect(j['names'], isFalse);
      expect(j['lockScreenNames'], isFalse);
      expect(((j['recent']! as List).single as Map)['title'], '');
      expect(j['pins'], isEmpty);
    });

    test('without Siri the same block is only the pins', () {
      final s = buildTimerSurface(
        enabled: false,
        appLock: false,
        lockScreenNames: true,
        animate: true,
        stillOnItAfter: StillOnItAfter.hours6,
        activeCompanyId: 'co1',
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            recent: [_task('t1', log: worked)],
            canEdit: _yes,
          ),
        ],
        now: _now,
      );
      expect(s.toJson(), {'v': kTimerContractVersion, 'enabled': false});
    });
  });

  // docs/timer-everywhere.md § The Quick Settings tile.
  group('for the Quick Settings tile', () {
    final worked = [
      _entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9, 30)),
    ];
    TimerSurface forTile({
      bool enabled = false,
      bool appLock = false,
      List<Task> recent = const [],
      List<Task> running = const [],
    }) => buildTimerSurface(
      enabled: enabled,
      tile: true,
      appLock: appLock,
      // Android ignores Show names; the tile names by App Lock alone.
      lockScreenNames: false,
      animate: true,
      stillOnItAfter: StillOnItAfter.hours6,
      activeCompanyId: 'co1',
      companies: [
        TimerSurfaceCompanyInput(
          id: 'co1',
          running: running,
          recent: recent,
          canEdit: _yes,
        ),
      ],
      now: _now,
    );

    test('the block is filled with the notification off, names the tasks, '
        'and carries the Resume\'s validity past midnight', () {
      final j = forTile(
        recent: [_task('t1', log: worked, estimate: 7200)],
        running: [
          _task('t2', log: [_entry(_since)]),
        ],
      ).toJson();
      expect(j['enabled'], isFalse);
      expect(j['tile'], isTrue);
      expect(j.containsKey('siri'), isFalse);
      expect(j['names'], isTrue);
      expect(((j['timers']! as List).single as Map)['title'], 'Task t2');
      final r = (j['recent']! as List).single as Map;
      expect(r['title'], 'Task t1');
      expect(r['quickStart'], isTrue);
      expect(r['worked'], 90 * 60);
      expect(r['estimate'], 7200);
      expect(r['siriUntil'], DateTime(2026, 10, 15, 23).millisecondsSinceEpoch);
      // No watch: the wrist's own fields stay out.
      expect(r.containsKey('wristUntil'), isFalse);
      expect(r.containsKey('booking'), isFalse);
    });

    test('under App Lock it names nothing', () {
      final j = forTile(
        appLock: true,
        recent: [_task('t1', log: worked)],
      ).toJson();
      expect(j['names'], isFalse);
      expect(((j['recent']! as List).single as Map)['title'], '');
    });
  });

  // docs/watch-apps.md: what the wrist may start, worked out in advance.
  group('for a watch', () {
    TimerSurface watched(
      List<Task> recent, {
      List<Task> booked = const [],
      bool enabled = true,
      bool appLock = false,
      bool Function(Task)? canEdit,
    }) => buildTimerSurface(
      enabled: enabled,
      watch: true,
      appLock: appLock,
      lockScreenNames: false,
      animate: true,
      stillOnItAfter: StillOnItAfter.hours6,
      activeCompanyId: 'co1',
      companies: [
        TimerSurfaceCompanyInput(
          id: 'co1',
          recent: recent,
          booked: booked,
          canEdit: canEdit ?? _yes,
        ),
      ],
      now: _now,
    );

    test('the block is filled with the Live Activity off, and says so', () {
      final s = watched([], enabled: false);
      expect(s.enabled, isFalse);
      expect(s.watch, isTrue);
      final j = s.toJson();
      expect(j['enabled'], isFalse);
      expect(j['watch'], isTrue);
      expect(j, contains('timers'));
      final off = buildTimerSurface(
        enabled: false,
        appLock: false,
        lockScreenNames: false,
        animate: true,
        stillOnItAfter: StillOnItAfter.hours6,
        activeCompanyId: 'co1',
        companies: const [],
        now: _now,
      );
      expect(off.toJson(), {'v': 1, 'enabled': false});
    });

    test('a plain start lasts past midnight, up to 36 hours on the hour, '
        'with when it was last worked (D15)', () {
      final done = DateTime(2026, 10, 14, 8, 40);
      final s = watched([
        _task('t1', log: [_entry(DateTime(2026, 10, 14, 8), done)]),
      ]);
      final r = s.recent.single;
      expect(r.quickStartUntil, DateTime(2026, 10, 14, 23));
      expect(r.wristUntil, DateTime(2026, 10, 15, 23));
      expect(r.lastWorked, done);
      expect(r.answers, isEmpty);
      expect(r.booking, isNull);
    });

    test('a booking under way offers From the booking and From now, until '
        'its window closes (D4)', () {
      final booking = _entry(
        DateTime(2026, 10, 14, 10, 30),
        DateTime(2026, 10, 14, 12, 30),
      );
      final s = watched(
        [],
        booked: [
          _task('t4', log: [booking], dueDate: const Date(2026, 10, 14)),
        ],
      );
      final r = s.recent.single;
      expect(r.wristUntil, isNull);
      expect(r.quickStartUntil, isNull);
      expect(r.booking?.start, booking.start);
      expect(r.booking?.end, booking.stop);
      expect(r.answers.map((a) => a.answer), ['booking', 'now']);
      expect(r.answers.first.startAt, booking.start);
      expect(r.answers.last.startAt, isNull);
      expect(r.answers.every((a) => a.wristUntil == booking.stop), isTrue);
      final j = (s.toJson()['recent']! as List).single as Map;
      expect((j['answers']! as List).length, 2);
      expect(
        (j['booking']! as Map)['start'],
        booking.start!.millisecondsSinceEpoch,
      );
    });

    test('a booking later today has the one answer, until it begins', () {
      final booking = _entry(
        DateTime(2026, 10, 14, 14),
        DateTime(2026, 10, 14, 16),
      );
      final r = watched(
        [],
        booked: [
          _task('t5', log: [booking]),
        ],
      ).recent.single;
      expect(r.answers.map((a) => a.answer), ['now']);
      expect(r.answers.single.wristUntil, booking.start);
    });

    test('another day, two bookings or a task it may not edit: no answers, '
        'so it goes to the phone', () {
      final tomorrow = _entry(
        DateTime(2026, 10, 15, 9),
        DateTime(2026, 10, 15, 10),
      );
      final later = _entry(
        DateTime(2026, 10, 14, 14),
        DateTime(2026, 10, 14, 15),
      );
      final s = watched(
        [],
        booked: [
          _task('a', log: [tomorrow]),
          _task('b', log: [later, tomorrow]),
        ],
      );
      expect(s.recent.every((r) => r.answers.isEmpty), isTrue);
      final locked = watched(
        [],
        booked: [
          _task('c', log: [later]),
        ],
        canEdit: (_) => false,
      );
      expect(locked.recent.single.answers, isEmpty);
    });

    test('a booked task also in the recent list is listed once', () {
      final booking = _entry(
        DateTime(2026, 10, 14, 14),
        DateTime(2026, 10, 14, 16),
      );
      final t = _task('t5', log: [booking]);
      expect(watched([t], booked: [t]).recent, hasLength(1));
    });

    test('without a watch nothing of this is written', () {
      final s = _build(
        companies: [
          TimerSurfaceCompanyInput(
            id: 'co1',
            recent: [
              _task(
                't1',
                log: [
                  _entry(DateTime(2026, 10, 14, 8), DateTime(2026, 10, 14, 9)),
                ],
              ),
            ],
            canEdit: _yes,
          ),
        ],
      );
      final j = (s.toJson()['recent']! as List).single as Map;
      expect(j.keys, isNot(contains('wristUntil')));
      expect(j.keys, isNot(contains('lastWorked')));
      expect(s.toJson(), isNot(contains('watch')));
    });
  });

  test('the Keep going store keeps the newest twenty and reads back', () {
    var stored = '';
    for (var i = 0; i < 25; i++) {
      stored = recordKeepGoing(
        parseKeepGoing(stored),
        'k$i',
        DateTime.utc(2026, 10, 14, 0, i),
      );
    }
    final back = parseKeepGoing(stored);
    expect(back, hasLength(kKeepGoingKept));
    expect(back.containsKey('k24'), isTrue);
    expect(back.containsKey('k0'), isFalse);
    expect(parseKeepGoing('not json'), isEmpty);
  });

  test('"Still on it?" is stored by name, six hours when unset', () {
    expect(StillOnItAfter.parse(null), StillOnItAfter.hours6);
    expect(StillOnItAfter.parse('2').after, const Duration(hours: 2));
    expect(StillOnItAfter.parse('never').after, isNull);
  });
}
