import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/quick_entry.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/ui/features/tasks/timer_panel/quick_entry.dart' as ui;

/// Tuesday 17 March 2026.
const _today = Date(2026, 3, 17);

QuickEntryTime _parse(String text, {bool dayFirst = false}) =>
    parseQuickEntry(text, today: _today, dayFirst: dayFirst);

const _clients = [
  QuickEntryName(id: 'acme', name: 'Acme Corp'),
  QuickEntryName(id: 'labs', name: 'Acme Labs'),
  QuickEntryName(id: 'globex', name: 'Globex'),
];
const _projects = [
  QuickEntryName(id: 'web', name: 'Website', clientId: 'acme'),
  QuickEntryName(id: 'plant', name: 'Plant 2', clientId: 'globex'),
];
final _tasks = [
  QuickEntryName(
    id: 'home',
    name: 'Homepage redesign',
    clientId: 'acme',
    projectId: 'web',
    lastUsed: DateTime(2026, 3, 16),
  ),
  const QuickEntryName(
    id: 'panel',
    name: 'Panel upgrade',
    clientId: 'globex',
    projectId: 'plant',
  ),
  const QuickEntryName(id: 'sync', name: 'Weekly sync'),
];

QuickEntryMatch _match(String text, {List<QuickEntryName>? clients}) =>
    matchQuickEntry(
      _parse(text),
      clients: clients ?? _clients,
      projects: _projects,
      tasks: _tasks,
    );

void main() {
  group('the time words', () {
    test('durations in every form people type', () {
      for (final (text, minutes) in [
        ('2h', 120),
        ('1.5h', 90),
        ('1,5h', 90),
        ('90m', 90),
        ('45min', 45),
        ('1:30', 90),
        ('1h15', 75),
        ('1h15m', 75),
        ('2hours', 120),
      ]) {
        expect(_parse(text).duration, Duration(minutes: minutes), reason: text);
      }
    });

    test('a time range: am / pm, 24-hour, and an end before its start read '
        'in the afternoon', () {
      for (final (text, start, end) in [
        ('9-11:30', 9 * 60, 11 * 60 + 30),
        ('9am-11:30am', 9 * 60, 11 * 60 + 30),
        ('14:00-15:30', 14 * 60, 15 * 60 + 30),
        ('9-1', 9 * 60, 13 * 60),
        ('1-3pm', 13 * 60, 15 * 60),
        ('11am-1pm', 11 * 60, 13 * 60),
        ('9–10', 9 * 60, 10 * 60),
      ]) {
        expect(_parse(text).range, (
          startMinute: start,
          endMinute: end,
        ), reason: text);
      }
      expect(_parse('10pm-1am').range, isNull, reason: 'past midnight');
      expect(_parse('9:75-10').range, isNull);
    });

    test('a range beats a duration beside it', () {
      final t = _parse('2h 9-10');
      expect(t.duration, isNull);
      expect(t.range, (startMinute: 540, endMinute: 600));
    });

    test('days: today, yesterday, the last weekday, +n, and a date that is '
        'never in the future', () {
      expect(_parse('today').day, _today);
      expect(_parse('yesterday').day, const Date(2026, 3, 16));
      expect(_parse('monday').day, const Date(2026, 3, 16));
      expect(_parse('tue').day, _today, reason: 'today is a Tuesday');
      expect(_parse('wed').day, const Date(2026, 3, 11));
      expect(_parse('-2').day, const Date(2026, 3, 15));
      expect(_parse('3/14').day, const Date(2026, 3, 14));
      expect(_parse('14/3', dayFirst: true).day, const Date(2026, 3, 14));
      expect(_parse('12/24').day, const Date(2025, 12, 24));
      expect(_parse('2/31').day, isNull);
      expect(_parse('nothing').day, isNull);
    });

    test('nb marks it not billable; without time it is a search', () {
      final t = _parse('2h nb homepage');
      expect(t.billable, isFalse);
      expect(t.logsTime, isTrue);
      expect(_parse('homepage').logsTime, isFalse);
    });

    test('every token keeps its place in the text, for tinting', () {
      final t = _parse('2h acme  homepage yesterday');
      expect(t.tokens.map((k) => (k.start, k.end, k.part)), [
        (0, 2, QuickEntryPart.duration),
        (3, 7, QuickEntryPart.words),
        (9, 17, QuickEntryPart.words),
        (18, 27, QuickEntryPart.day),
      ]);
    });
  });

  test('the help\'s date example parses as the company writes dates', () {
    // quickEntryExamples lives with the help (lib/ui); its date line, day
    // first, must still read as 14 May.
    for (final dayFirst in [false, true]) {
      final example = ui
          .quickEntryExamples(dayFirst: dayFirst)
          .firstWhere((e) => e.$2 == 'quick_entry_example_date')
          .$1;
      final t = _parse(example, dayFirst: dayFirst);
      expect(t.day, const Date(2025, 5, 14), reason: example);
    }
  });

  group('the names', () {
    test('"2h acme homepage": the client, then its task, which brings its '
        'project', () {
      final m = _match('2h acme homepage');
      expect(m.client?.name.id, 'acme');
      expect(m.client?.others, 1, reason: 'Acme Labs matched as well');
      expect(m.task?.name.id, 'home');
      expect(m.project?.name.id, 'web');
      expect(m.leftover, '');
      expect(m.createsTask, isFalse);
      expect(m.tokens.map((t) => t.part), [
        QuickEntryPart.duration,
        QuickEntryPart.client,
        QuickEntryPart.task,
      ]);
    });

    test('a task named in full beats a client whose name only starts with '
        'a word', () {
      final m = matchQuickEntry(
        _parse('2h design review'),
        clients: const [QuickEntryName(id: 'studio', name: 'Design Studio')],
        projects: const [],
        tasks: const [QuickEntryName(id: 'dr', name: 'Design review')],
      );
      expect(m.task?.name.id, 'dr');
      expect(m.client, isNull);
      expect(m.createsTask, isFalse);
    });

    test("another client's task named in full is found, with its client", () {
      final m = matchQuickEntry(
        _parse('1h support tickets'),
        clients: const [
          QuickEntryName(id: 'tech', name: 'Tech Support Inc'),
          QuickEntryName(id: 'acme', name: 'Acme Corp'),
        ],
        projects: const [],
        tasks: const [
          QuickEntryName(id: 'st', name: 'Support tickets', clientId: 'acme'),
        ],
      );
      expect(m.task?.name.id, 'st');
      expect(m.client?.name.id, 'acme');
    });

    test('"acme homepage" finds Acme Corp\'s task even when Acme Labs was '
        'worked on later', () {
      final m = _match(
        '2h acme homepage',
        clients: [
          const QuickEntryName(id: 'acme', name: 'Acme Corp'),
          QuickEntryName(
            id: 'labs',
            name: 'Acme Labs',
            lastUsed: DateTime(2026, 3, 17),
          ),
        ],
      );
      expect(m.task?.name.id, 'home');
      expect(m.client?.name.id, 'acme');
      expect(m.leftover, '');
    });

    test('a client typed beside a task named in full keeps the client: '
        '"2h acme design review" is a new task for Acme', () {
      final m = matchQuickEntry(
        _parse('2h acme design review'),
        clients: const [
          QuickEntryName(id: 'acme', name: 'Acme Corp'),
          QuickEntryName(id: 'studio', name: 'Design Studio'),
        ],
        projects: const [],
        tasks: const [
          QuickEntryName(id: 'dr', name: 'Design review', clientId: 'studio'),
        ],
      );
      expect(m.client?.name.id, 'acme');
      expect(m.task, isNull);
      expect(m.leftover, 'design review');
    });

    test('a tie goes to the most recently used', () {
      final m = _match(
        '2h acme',
        clients: [
          QuickEntryName(
            id: 'labs',
            name: 'Acme Labs',
            lastUsed: DateTime(2026, 3, 17),
          ),
          QuickEntryName(
            id: 'acme',
            name: 'Acme Corp',
            lastUsed: DateTime(2026, 3, 1),
          ),
        ],
      );
      expect(m.client?.name.id, 'labs');
      expect(m.client?.isAmbiguous, isTrue);
    });

    test('"9-11:30 panel upgrade yesterday": a whole task name, its client '
        'filled in', () {
      final m = _match('9-11:30 panel upgrade yesterday');
      expect(m.task?.name.id, 'panel');
      expect(m.client?.name.id, 'globex');
      expect(m.project?.name.id, 'plant');
      expect(m.leftover, '');
    });

    test('words no name takes are the description, joiners trimmed', () {
      final m = _match('2h on homepage fixing the menu');
      expect(m.task?.name.id, 'home');
      expect(m.leftover, 'fixing the menu');
    });

    test('nothing matched: a new task named by the words', () {
      final m = _match('30m invoice cleanup');
      expect(m.createsTask, isTrue);
      expect(m.client, isNull);
      expect(m.leftover, 'invoice cleanup');
    });

    test('a client with no matching task: a new task for that client', () {
      final m = _match('1h globex site visit');
      expect(m.client?.name.id, 'globex');
      expect(m.createsTask, isTrue);
      expect(m.leftover, 'site visit');
    });

    test('a task is matched only within a named client', () {
      final m = _match('1h globex homepage');
      expect(m.task, isNull, reason: 'Homepage redesign is Acme\'s');
      expect(m.leftover, 'homepage');
    });

    test('one or two letters match only a whole name', () {
      expect(_match('1h ac').client, isNull);
      expect(_match('1h weekly').task?.name.id, 'sync');
    });
  });

  group('placing it', () {
    final now = DateTime(2026, 3, 17, 12, 30);
    List<(int, int)> hours(List<TimeEntry> log) => [
      for (final e in log)
        (
          e.start!.hour * 60 + e.start!.minute,
          e.stop!.hour * 60 + e.stop!.minute,
        ),
    ];

    test('a duration today ends now', () {
      final placed = placeQuickEntry(
        time: _parse('2h'),
        log: const [],
        now: now,
      );
      expect(hours(placed.log!), [(10 * 60 + 30, 12 * 60 + 30)]);
    });

    test('a range yesterday is placed as given, not billable carried', () {
      final placed = placeQuickEntry(
        time: _parse('9-11:30 yesterday nb'),
        log: const [],
        now: now,
        description: 'Panel',
      );
      final e = placed.log!.single;
      expect(e.start, DateTime(2026, 3, 16, 9));
      expect(e.stop, DateTime(2026, 3, 16, 11, 30));
      expect(e.billable, isFalse);
      expect(e.description, 'Panel');
    });

    test('a range over the task\'s own time is refused, offering the same '
        'length after the day\'s last entry', () {
      final placed = placeQuickEntry(
        time: _parse('10-11'),
        log: [
          TimeEntry(
            start: DateTime(2026, 3, 17, 9),
            stop: DateTime(2026, 3, 17, 10, 30),
          ),
        ],
        now: now,
      );
      expect(placed.log, isNull);
      expect(placed.problem?.kind, TimeLogProblemKind.overlap);
      expect(placed.laterStart, DateTime(2026, 3, 17, 10, 30));
    });
  });
}
