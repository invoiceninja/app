import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/logged_here.dart';

DateTime _at(int hour, [int minute = 0]) =>
    DateTime.utc(2026, 12, 22, hour, minute);
TimeEntry _e(int from, int? to) =>
    TimeEntry(start: _at(from), stop: to == null ? null : _at(to));
int _s(int hour) => _at(hour).millisecondsSinceEpoch ~/ 1000;

Task _task(
  String id,
  List<TimeEntry> log, {
  String assigned = '',
  String client = 'acme',
  String description = 'Logo',
}) => Task(
  id: id,
  number: '0007',
  description: description,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: client,
  projectId: '',
  statusId: '',
  statusOrder: 0,
  assignedUserId: assigned,
  timeLog: log,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  isDeleted: false,
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
);

/// docs/automatic-timesheets.md § Time on a task that isn't yours.
void main() {
  String save(
    String stored,
    List<TimeEntry> before,
    List<TimeEntry> after, {
    String task = 't1',
    Map<String, String> realIds = const {},
  }) => recordLoggedHere(
    stored,
    companyId: 'co',
    saved: [(taskId: task, before: before, after: after)],
    realIds: realIds,
  );

  List<(String, int, bool)> read(String stored) => [
    for (final e in parseLoggedHere(stored)) (e.taskId, e.start, e.timed),
  ];

  group('what is noted', () {
    test('an entry added here, and whether a timer made it', () {
      var s = save('', [_e(8, 9)], [_e(8, 9), _e(10, 11)]);
      expect(read(s), [('t1', _s(10), false)]);
      s = save(s, [_e(10, 11)], [_e(10, 11), _e(12, null)]);
      expect(read(s), [('t1', _s(10), false), ('t1', _s(12), true)]);
      // Stopped, it is still the timer's.
      s = save(s, [_e(12, null)], [_e(12, 13)]);
      expect(read(s).last, ('t1', _s(12), true));
    });

    test('nothing for a save that leaves the starts alone', () {
      expect(save('', [_e(8, 9)], [_e(8, 10)]), '');
    });

    test('one moved to another start stays whose it was', () {
      final mine = save('', const [], [_e(10, null)]);
      expect(read(save(mine, [_e(10, 11)], [_e(9, 11)])), [
        ('t1', _s(9), true),
      ]);
      // Someone else's put right is not the user's.
      expect(save('', [_e(10, 11)], [_e(9, 11)]), '');
    });

    test('one deleted in the save that adds the user\'s own is not it, '
        'moved', () {
      final s = save('', [_e(8, 9)], [_e(14, 16)]);
      expect(read(s), [('t1', _s(14), false)]);
      // Given another start and end, it still has some of its time.
      expect(save('', [_e(8, 10)], [_e(9, 12)]), '');
    });

    test('one taken off is forgotten', () {
      final mine = save('', const [], [_e(10, 11)]);
      expect(save(mine, [_e(10, 11)], const []), '');
    });

    test('time moved to another task stays whose it was', () {
      final moved = [
        (taskId: 't2', before: <TimeEntry>[], after: [_e(8, 9), _e(10, 11)]),
        (taskId: 't1', before: [_e(8, 9), _e(10, 11)], after: <TimeEntry>[]),
      ];
      final mine = save('', [_e(8, 9)], [_e(8, 9), _e(10, 11)]);
      expect(read(recordLoggedHere(mine, companyId: 'co', saved: moved)), [
        ('t2', _s(10), false),
      ]);
    });

    test('a task made offline is known by its real id once it has one', () {
      final made = save('', const [], [_e(10, 11)], task: 'tmp_1');
      final s = save(
        made,
        [_e(10, 11)],
        [_e(9, 11)],
        task: 'real',
        realIds: {'tmp_1': 'real'},
      );
      expect(read(s), [('real', _s(9), false)]);
    });

    test('a create saved again is noted once, and still the timer\'s', () {
      final made = save('', const [], [_e(10, null)], task: 'tmp_1');
      expect(read(save(made, const [], [_e(10, 11)], task: 'tmp_1')), [
        ('tmp_1', _s(10), true),
      ]);
    });

    test('the newest are kept, and those from before a day go', () {
      var s = '';
      for (var i = 0; i < kLoggedHereKept + 5; i++) {
        s = save(s, const [], [
          TimeEntry(
            start: _at(0).add(Duration(minutes: i)),
            stop: _at(23),
          ),
        ], task: 't$i');
      }
      expect(parseLoggedHere(s), hasLength(kLoggedHereKept));
      expect(parseLoggedHere(s).first.taskId, 't5');
      expect(parseLoggedHere(pruneLoggedHere(s, _at(1))).first.taskId, 't60');
      expect(pruneLoggedHere(s, _at(23)), '');
    });

    test('anything unreadable is nothing', () {
      for (final bad in ['', 'x', '{}', '[1,["co"],["co","t","x",1]]']) {
        expect(parseLoggedHere(bad), isEmpty, reason: bad);
      }
    });
  });

  group('whose the time is', () {
    LoggedHere here(int hour, {bool timed = false}) =>
        (companyId: 'co', taskId: 't1', start: _s(hour), timed: timed);
    LoggedOnOthers of(Task task, List<LoggedHere> here) =>
        loggedOnOthers([task], here: here, now: _at(18));

    test('a timer started here is the user\'s on anyone\'s task', () {
      final r = of(_task('t1', [_e(10, null)], assigned: 'jo'), [
        here(10, timed: true),
      ]);
      expect(r.ours, [(start: _at(10), end: _at(18))]);
      expect(r.maybe, isEmpty);
    });

    test('entered here, it is theirs on a task nobody has and may be on a '
        'colleague\'s', () {
      expect(of(_task('t1', [_e(10, 11)]), [here(10)]).ours, hasLength(1));
      final r = of(_task('t1', [_e(10, 11)], assigned: 'jo'), [here(10)]);
      expect(r.ours, isEmpty);
      expect(r.maybe.single.here, isTrue);
    });

    test('from elsewhere, it may be on a task nobody has and is not on a '
        'colleague\'s', () {
      final r = of(_task('t1', [_e(10, 11)]), const []);
      expect(r.ours, isEmpty);
      expect((r.maybe.single.here, r.maybe.single.task), (false, 'Logo'));
      final theirs = of(_task('t1', [_e(10, 11)], assigned: 'jo'), const []);
      expect(theirs.ours, isEmpty);
      expect(theirs.maybe, isEmpty);
    });

    test('a task with no name goes by its number', () {
      expect(
        of(
          _task('t1', [_e(10, 11)], description: ''),
          const [],
        ).maybe.single.task,
        '#0007',
      );
    });
  });

  group('what may be a draft\'s time', () {
    final day = [(start: _at(10), end: _at(12))];
    PerhapsLogged? of(TimeEntry e, String client, {bool here = false}) =>
        perhapsLogged(
          loggedOnOthers(
            [
              _task('t1', [e], assigned: here ? 'jo' : ''),
            ],
            here: [
              if (here)
                (
                  companyId: 'co',
                  taskId: 't1',
                  start: e.start!.millisecondsSinceEpoch ~/ 1000,
                  timed: false,
                ),
            ],
            now: _at(18),
          ).maybe,
          day,
          clientIds: {client},
        );

    test('others\' time only for the same client', () {
      expect(of(_e(11, 13), 'acme'), isNotNull);
      expect(of(_e(11, 13), 'globex'), isNull);
      expect(of(_e(11, 13), ''), isNull);
    });

    test('time entered here for any', () {
      expect(of(_e(11, 13), 'globex', here: true), isNotNull);
    });

    test('only the part of the draft it covers', () {
      expect(of(_e(11, 13), 'acme')!.spans, [(start: _at(11), end: _at(12))]);
    });

    test('five minutes of it or more', () {
      TimeEntry until(int minute) =>
          TimeEntry(start: _at(9), stop: _at(10, minute));
      expect(of(until(4), 'acme'), isNull);
      expect(of(until(5), 'acme'), isNotNull);
    });
  });
}
