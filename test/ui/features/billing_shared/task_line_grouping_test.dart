import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/company_settings_api_model.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';

/// Noon UTC on a day in March 2026, so the entry's local day is the same
/// from UTC-11 to UTC+10 (CI runs in UTC; the dev machines don't).
int _noon(int day, {int plusHours = 0}) =>
    DateTime.utc(2026, 3, day, 12 + plusHours).millisecondsSinceEpoch ~/ 1000;

String _entry(int start, int hours, {bool billable = true}) =>
    '[$start,${start + hours * 3600},"",$billable]';

Task _task(
  String id, {
  String projectId = '',
  String assignedUserId = '',
  String userId = '',
  List<String> entries = const [],
  int? estimatedDuration,
}) => Task.fromApi(
  TaskApi(
    id: id,
    description: id,
    projectId: projectId,
    assignedUserId: assignedUserId,
    userId: userId,
    estimatedDuration: estimatedDuration,
    timeLog: '[${entries.join(',')}]',
  ),
);

Project _project(String id, String name) =>
    Project.fromApi(ProjectApi(id: id, name: name));

final _now = DateTime.utc(2026, 4, 1, 12);

Company _company({bool showProject = false, bool header = true}) => Company(
  id: 'co',
  invoiceTaskProject: showProject,
  invoiceTaskProjectHeader: header,
  settings: const CompanySettingsApi(),
);

String? _heading(String notes) =>
    RegExp(r'^<div class="project-header">(.*?)</div>').firstMatch(notes)?[1];

void main() {
  group('TaskLineGrouping', () {
    test('a stored id reads back, and anything else is one line per task', () {
      for (final g in TaskLineGrouping.values) {
        expect(TaskLineGrouping.fromId(g.id), g);
      }
      expect(TaskLineGrouping.fromId(null), TaskLineGrouping.perTask);
      expect(TaskLineGrouping.fromId('nonsense'), TaskLineGrouping.perTask);
    });
  });

  group('clusterIntoRuns', () {
    test('runs follow runOrder, items keep their order inside a run', () {
      final runs = clusterIntoRuns<String>(
        ['b1', 'a1', 'b2', 'a2', 'c1'],
        keyOf: (s) => s[0],
        headingOf: (k) => k.toUpperCase(),
        runOrder: (k) => k == 'c' ? '0' : k,
      );
      expect(runs.map((r) => r.key), ['c', 'a', 'b']);
      expect(runs.map((r) => r.heading), ['C', 'A', 'B']);
      expect(runs[1].items, ['a1', 'a2']);
      expect(runs[2].items, ['b1', 'b2']);
    });

    test('equal run orders keep first-seen order', () {
      final runs = clusterIntoRuns<String>(
        ['y', 'x'],
        keyOf: (s) => s,
        headingOf: (_) => null,
        runOrder: (_) => '',
      );
      expect(runs.map((r) => r.key), ['y', 'x']);
    });
  });

  group('tasksToLineItems, one line per day', () {
    test('splits a task over its days, every line keeping the task id', () {
      final task = _task(
        'design',
        entries: [_entry(_noon(2), 2), _entry(_noon(3), 3)],
      );
      final lines = tasksToLineItems(
        [task],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines, hasLength(2));
      // Linking needs every line to carry its task (InvoiceService::
      // linkEntities): splitting is safe where merging is not.
      expect(lines.map((l) => l.taskId), ['design', 'design']);
      expect(lines.map((l) => l.quantity), [
        Decimal.parse('2'),
        Decimal.parse('3'),
      ]);
      expect(lines.map((l) => _heading(l.notes)), [null, null]);
      expect(lines[0].notes, contains('task-time-details'));
      expect(lines[0].notes, isNot(equals(lines[1].notes)));
    });

    test('a day with a stray second is no 0.000 line; the hours still add '
        'up', () {
      final start = _noon(3);
      final task = _task(
        't',
        entries: [_entry(_noon(2), 2), '[$start,${start + 1},"",true]'],
      );
      final lines = tasksToLineItems(
        [task],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines.map((l) => l.quantity), [Decimal.parse('2')]);
    });

    test('dates the line even with no company to print it', () {
      final lines = tasksToLineItems(
        [
          _task('t', entries: [_entry(_noon(2), 1)]),
        ],
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(
        lines.single.notes,
        't\n<div class="task-time-details">2026-03-02</div>',
      );
    });

    test('orders by day, every task worked that day together', () {
      final a = _task('a', entries: [_entry(_noon(2), 1), _entry(_noon(4), 1)]);
      final b = _task('b', entries: [_entry(_noon(2, plusHours: -2), 1)]);
      final lines = tasksToLineItems(
        [a, b],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines.map((l) => l.taskId), ['b', 'a', 'a']);
    });

    test('the days add up to the task, whatever each day rounds to', () {
      // 20 min a day for three days: 0.333 each, 1.000 in all.
      final task = _task(
        't',
        entries: [
          '[${_noon(2)},${_noon(2) + 1200},"",true]',
          '[${_noon(3)},${_noon(3) + 1200},"",true]',
          '[${_noon(4)},${_noon(4) + 1200},"",true]',
        ],
      );
      final lines = tasksToLineItems(
        [task],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines.map((l) => l.quantity.toString()), [
        '0.333',
        '0.333',
        '0.334',
      ]);
      expect(
        lines.fold(Decimal.zero, (sum, l) => sum + l.quantity),
        tasksToLineItems(
          [task],
          company: _company(),
          now: _now,
        ).single.quantity,
      );
    });

    test('a day with only non-billable time gets no line', () {
      final task = _task(
        't',
        entries: [_entry(_noon(2), 1), _entry(_noon(3), 2, billable: false)],
      );
      final lines = tasksToLineItems(
        [task],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines, hasLength(1));
      expect(lines.single.quantity, Decimal.one);
    });

    test('a task with no worked time stays one line, billed on its estimate, '
        'after the days', () {
      final booked = _task('booked', estimatedDuration: 7200);
      final worked = _task('worked', entries: [_entry(_noon(2), 1)]);
      final lines = tasksToLineItems(
        [booked, worked],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines.map((l) => l.taskId), ['worked', 'booked']);
      expect(lines.last.quantity, Decimal.parse('2'));
      expect(_heading(lines.last.notes), isNull);
    });

    test('a task whose logged time is all non-billable stays one line, at no '
        'hours (invoiceninja/app#265)', () {
      final task = _task(
        't',
        estimatedDuration: 7200,
        entries: [_entry(_noon(2), 1, billable: false)],
      );
      final lines = tasksToLineItems(
        [task],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines.single.taskId, 't');
      expect(lines.single.quantity, Decimal.zero);
    });

    test('the project moves to the item column, since a day heads the run', () {
      final task = _task('t', projectId: 'p', entries: [_entry(_noon(2), 1)]);
      final lines = tasksToLineItems(
        [task],
        projectsById: {'p': _project('p', 'Website')},
        company: _company(showProject: true),
        now: _now,
        grouping: TaskLineGrouping.perDay,
      );
      expect(lines.single.productKey, 'Website');
      expect(lines.single.notes, isNot(contains('Website')));
    });
  });

  group('tasksToLineItems, by project', () {
    test('heads each project whatever the company settings say, and names '
        'the project-less run', () {
      final lines = tasksToLineItems(
        [
          _task('none', entries: [_entry(_noon(2), 1)]),
          _task('w2', projectId: 'w', entries: [_entry(_noon(3), 1)]),
          _task('w1', projectId: 'w', entries: [_entry(_noon(2), 1)]),
        ],
        projectsById: {'w': _project('w', 'Website')},
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.byProject,
        noProjectLabel: 'No project',
      );
      expect(lines.map((l) => l.taskId), ['w1', 'w2', 'none']);
      expect(lines.map((l) => _heading(l.notes)), [
        'Website',
        null,
        'No project',
      ]);
      expect(lines.first.productKey, '');
    });
  });

  group('tasksToLineItems, by person', () {
    test('runs by name, the assignee before the creator, nobody last', () {
      final lines = tasksToLineItems(
        [
          _task('nobody', entries: [_entry(_noon(2), 1)]),
          _task('zoe1', assignedUserId: 'u2', entries: [_entry(_noon(2), 1)]),
          _task(
            'amy1',
            assignedUserId: 'u1',
            userId: 'u2',
            entries: [_entry(_noon(3), 1)],
          ),
          _task('zoe2', userId: 'u2', entries: [_entry(_noon(4), 1)]),
        ],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.byPerson,
        personNames: {'u1': 'Amy', 'u2': 'Zoe'},
        unassignedLabel: 'Unassigned',
      );
      expect(lines.map((l) => l.taskId), ['amy1', 'zoe1', 'zoe2', 'nobody']);
      expect(lines.map((l) => _heading(l.notes)), [
        'Amy',
        'Zoe',
        null,
        'Unassigned',
      ]);
    });

    test('a heading is escaped: it may be anyone\'s name', () {
      final lines = tasksToLineItems(
        [
          _task('t', assignedUserId: 'u', entries: [_entry(_noon(2), 1)]),
        ],
        company: _company(),
        now: _now,
        grouping: TaskLineGrouping.byPerson,
        personNames: {'u': 'Ann <Smith>'},
      );
      expect(_heading(lines.single.notes), 'Ann &lt;Smith&gt;');
    });

    test('with no company, the heading still leads the notes', () {
      final lines = tasksToLineItems(
        [
          _task('t', assignedUserId: 'u', entries: [_entry(_noon(2), 1)]),
        ],
        now: _now,
        grouping: TaskLineGrouping.byPerson,
        personNames: {'u': 'Amy'},
      );
      expect(_heading(lines.single.notes), 'Amy');
      expect(lines.single.notes, endsWith('t'));
    });
  });

  test('one line per task is what it always was', () {
    final tasks = [
      _task('a', entries: [_entry(_noon(2), 1), _entry(_noon(3), 1)]),
    ];
    final before = tasksToLineItems(tasks, company: _company(), now: _now);
    expect(before, hasLength(1));
    expect(before.single.quantity, Decimal.parse('2'));
    expect(_heading(before.single.notes), isNull);
  });

  test('by person: someone the user list does not name still heads their '
      'run, never filed under the person before', () {
    final lines = tasksToLineItems(
      [
        _task('a', assignedUserId: 'u1', entries: [_entry(_noon(2), 1)]),
        _task('gone', assignedUserId: 'u9', entries: [_entry(_noon(2), 1)]),
      ],
      company: _company(),
      now: _now,
      grouping: TaskLineGrouping.byPerson,
      personNames: {'u1': 'Amy'},
      unknownPersonLabel: 'Unknown user',
    );
    expect(lines.map((l) => _heading(l.notes)), ['Amy', 'Unknown user']);
  });

  test('by project: a project that could not be loaded is not "No project", '
      'and the heading is not repeated in the item column', () {
    final lines = tasksToLineItems(
      [
        _task('w', projectId: 'p', entries: [_entry(_noon(2), 1)]),
        _task('x', projectId: 'missing', entries: [_entry(_noon(2), 1)]),
      ],
      projectsById: {'p': _project('p', 'Website')},
      company: _company(showProject: true, header: false),
      now: _now,
      grouping: TaskLineGrouping.byProject,
      noProjectLabel: 'No project',
    );
    expect(lines.map((l) => _heading(l.notes)), ['Website', null]);
    expect(lines.first.productKey, '');
  });
}
