import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/entity_type.dart';

/// Tasks, timers, projects and archives: the changes of
/// docs/ai-assistant-actions.md #22, #23, #25, #26 and #28.
///
/// Every time here is this device's own (`DateTime(...)`), and around noon, so
/// its day is the same wherever the tests run.
final _now = DateTime(2026, 12, 4, 12, 30, 20);

int _s(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// [from] to [to] (hours before now; null for running) as a time log.
String _log(List<(num from, num? to)> entries, {bool billable = true}) =>
    jsonEncode([
      for (final (from, to) in entries)
        [
          _s(_now.subtract(Duration(minutes: (from * 60).round()))),
          if (to == null)
            0
          else
            _s(_now.subtract(Duration(minutes: (to * 60).round()))),
          '',
          billable,
        ],
    ]);

Map<String, Object?> _task(
  String id, {
  String log = '',
  String invoice = '',
  bool deleted = false,
  int archivedAt = 0,
  String client = 'C1',
  String? due,
  int? estimate,
}) => {
  'id': id,
  'number': '00$id',
  'description': 'Rigging\nand more',
  'client_id': client,
  'project_id': 'P1',
  'invoice_id': invoice,
  'time_log': log,
  'is_deleted': deleted,
  'archived_at': archivedAt,
  'user_id': 'u1',
  'assigned_user_id': '',
  'due_date': due ?? '',
  'estimated_duration': estimate,
};

const _project = <String, Object?>{
  'id': 'P1',
  'name': 'Airship',
  'number': '0007',
  'client_id': 'C1',
  'task_rate': 0,
};

const _client = <String, Object?>{'id': 'C1', 'name': 'Acme'};

/// A server: its records by `tool:id`, and the rows each list answers.
class _Server {
  _Server({
    Map<String, Map<String, Object?>> records = const {},
    Map<String, List<Map<String, Object?>>> lists = const {},
  }) : records = {...records},
       lists = {
         for (final e in lists.entries) e.key: [...e.value],
       };

  final Map<String, Map<String, Object?>> records;
  final Map<String, List<Map<String, Object?>>> lists;
  AssistantWriteCallResult Function(McpCall call)? answer;
  Set<String> unreadable = {};
  Set<String> denied = {};
  final reads = <McpCall>[];
  final writes = <McpCall>[];
}

class _Reads implements AssistantToolPort {
  _Reads(this.server);
  final _Server server;

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    // As the port checks it.
    expect(checkMcpFloor(call), isNull, reason: '$call');
    server.reads.add(call);
    if (call.operation == 'index') {
      if (server.unreadable.contains(call.tool)) {
        return const AssistantToolFailed('Offline.');
      }
      if (server.denied.contains(call.tool)) {
        return const AssistantToolFailed('Not allowed.', denied: true);
      }
      final rows = server.lists[call.tool] ?? const [];
      final page = int.parse(call.query['page'] ?? '1');
      return AssistantToolSucceeded({
        'data': rows.skip((page - 1) * 25).take(25).toList(),
      });
    }
    final key = '${call.tool}:${call.parameters.values.single}';
    if (server.unreadable.contains(key)) {
      return const AssistantToolFailed('Offline.');
    }
    final record = server.records[key];
    return record == null
        ? const AssistantToolFailed(kAssistantNoSuchRecord)
        : AssistantToolSucceeded({'data': record});
  }
}

class _Writes implements AssistantWriteCallPort {
  _Writes(this.server);
  final _Server server;

  @override
  Future<AssistantWriteCallResult> run(McpCall call) async {
    expect(checkMcpFloor(call), isNull, reason: '$call');
    server.writes.add(call);
    return server.answer?.call(call) ??
        AssistantWriteCallDone({
          'data': {'id': 'N1', 'number': '0012', ...call.data},
        });
  }
}

class _Log implements AssistantWriteLog {
  final begun = <(String, List<String>)>[];
  final finished = <(String, List<String>, List<String>)>[];
  @override
  Future<String> begin({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  }) async {
    begun.add((tool, ids));
    return 'w1';
  }

  @override
  Future<void> finish(
    String writeId, {
    required String outcome,
    List<String> executedIds = const [],
    List<String> skippedIds = const [],
  }) async => finished.add((outcome, executedIds, skippedIds));
}

const _people = {
  'u1': 'Sam Self',
  'u2': 'Jane Doe',
  'u3': 'Jane Roe',
  'u4': 'x@y.co',
};

class _Harness {
  _Harness(
    this.server, {
    AssistantTaskDefaults task = const AssistantTaskDefaults(
      userId: 'u1',
      statuses: {'S1': 'Backlog', 'S2': 'In progress'},
      people: _people,
      rate: '60',
      currencyId: '3',
    ),
    AssistantWriteGates gates = const AssistantWriteGates(
      canCreatePayment: true,
      maySendEmails: true,
      userId: 'u1',
    ),
    Set<String> unsynced = const {},
    Set<String> open = const {},
    bool Function(AssistantDocFacts)? mayEdit,
    DateTime Function()? now,
  }) {
    service = AssistantWriteService(
      reads: _Reads(server),
      writes: _Writes(server),
      log: log,
      gates: () => gates,
      checks: (doc, records) async {
        checked.add(doc);
        return AssistantPlanChecks(
          mayEdit: mayEdit ?? (_) => true,
          filesEInvoices: true,
          isVerifactu: true,
          unsynced: unsynced,
          openInEditor: open,
        );
      },
      refresh: (doc, outcome) async => fresh.add((doc, outcome)),
      recordDefaults: (doc) async => const AssistantRecordDefaults(
        currencyId: '1',
        currencies: {'1': (name: 'US Dollar', decimals: 2)},
      ),
      taskDefaults: (clientId) async {
        taskClients.add(clientId);
        return task;
      },
      projectLines: (project, tasks, expenses) async => [
        for (final e in expenses)
          {
            'notes': 'Taxi',
            'cost': '40',
            'quantity': '1',
            'expense_id': e['id'],
          },
        for (final t in tasks)
          {
            'notes': '${t['description']}',
            'cost': '100',
            'quantity': '1.5',
            'type_id': '2',
            'task_id': t['id'],
            'product_cost': '0',
            'product_key': '',
          },
      ],
      today: () => const Date(2026, 12, 4),
      now: now ?? () => _now,
    );
  }

  final _Server server;
  final log = _Log();
  final fresh = <(AssistantDoc, AssistantWriteOutcome)>[];
  final checked = <AssistantDoc>[];
  final taskClients = <String>[];
  late final AssistantWriteService service;
}

AssistantPendingWrite _write(String tool, Map<String, Object?> input) =>
    AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: tool,
      call: mapAssistantToolCall(
        tool,
        input,
        phase: AssistantPhase.pitchWrites,
        today: const Date(2026, 12, 4),
      ),
      input: input,
      tainted: const {},
    );

Map<String, String?> _reasons(AssistantBulkPlan plan) => {
  for (final r in plan.rows) r.record.id: r.skipReasonKey,
};

void main() {
  group('time worked', () {
    ({DateTime start, DateTime end, String? problem}) worked({
      Date? day,
      String? start,
      String? end,
      int? minutes,
      DateTime? now,
    }) => assistantTimeWorked((
      day: day,
      start: start,
      end: end,
      minutes: minutes,
    ), now: now ?? _now);

    test('is when the user said it was, on this device\'s clock', () {
      final t = worked(
        day: const Date(2026, 12, 3),
        start: '9:00',
        end: '11:30',
      );
      expect(
        (t.start, t.end, t.problem),
        (DateTime(2026, 12, 3, 9), DateTime(2026, 12, 3, 11, 30), null),
      );
      // Today, to the minute.
      final today = worked(start: '09:00', end: '12:30');
      expect((today.end, today.problem), (DateTime(2026, 12, 4, 12, 30), null));
      // From or until.
      expect(
        worked(start: '09:00', minutes: 45).end,
        DateTime(2026, 12, 4, 9, 45),
      );
      expect(
        worked(end: '10:00', minutes: 45).start,
        DateTime(2026, 12, 4, 9, 15),
      );
    });

    test('since a time is until now', () {
      final t = worked(start: '9:00');
      expect(
        (t.start, t.end, t.problem),
        (DateTime(2026, 12, 4, 9), DateTime(2026, 12, 4, 12, 30), null),
      );
      // Through the night.
      final night = worked(day: const Date(2026, 12, 3), start: '22:00');
      expect(
        (night.start, night.end, night.problem),
        (DateTime(2026, 12, 3, 22), DateTime(2026, 12, 4, 12, 30), null),
      );
      // Not a time still to come, nor days.
      for (final later in ['12:30', '14:00']) {
        expect(worked(start: later).problem, contains('not come yet'));
      }
      expect(
        worked(day: const Date(2026, 12, 3), start: '12:30').problem,
        contains('over a day'),
      );
      expect(
        worked(day: const Date(2026, 12, 5), start: '09:00').problem,
        isNotNull,
      );
      // As the model asks for it; only when it was stopped says nothing.
      expect(
        _write('create_task', {
          'description': 'Rig',
          'start_time': '09:00',
        }).call.data['time'],
        {'start': '09:00', 'billable': true},
      );
      expect(
        () =>
            _write('create_task', {'description': 'Rig', 'end_time': '09:00'}),
        throwsA(isA<AssistantToolRefusal>()),
      );
    });

    test('past midnight ends the next day', () {
      final t = worked(
        day: const Date(2026, 12, 2),
        start: '22:00',
        end: '02:00',
      );
      expect(t.problem, isNull);
      expect(
        (t.start, t.end),
        (DateTime(2026, 12, 2, 22), DateTime(2026, 12, 3, 2)),
      );
    });

    test('with only a length just ended, or began at 9 another day', () {
      final today = worked(minutes: 90);
      expect(
        (today.start, today.end),
        (DateTime(2026, 12, 4, 11), DateTime(2026, 12, 4, 12, 30)),
      );
      expect(worked(minutes: 13 * 60).problem, contains('longer than today'));
      final before = worked(day: const Date(2026, 12, 1), minutes: 90);
      expect(
        (before.start, before.end),
        (DateTime(2026, 12, 1, 9), DateTime(2026, 12, 1, 10, 30)),
      );
    });

    test('is never in the future, which is a booking, nor nothing', () {
      for (final t in [
        worked(start: '12:00', end: '12:31'),
        worked(start: '13:00', end: '14:00'),
        worked(start: '12:00', minutes: 60),
        worked(day: const Date(2026, 12, 5), minutes: 30),
        // Tonight until tomorrow.
        worked(start: '23:00', end: '01:00'),
      ]) {
        expect(t.problem, contains('not over yet'));
      }
      expect(worked(start: '09:00', end: '09:00').problem, isNotNull);
    });

    test('where the clocks change is what passed, and a time they skip is '
        'none', () {
      // Whatever this machine's zone does: the change, if it has one, is found
      // by looking.
      for (var d = DateTime(2026, 1, 1); d.year == 2026;) {
        final next = DateTime(d.year, d.month, d.day + 1);
        final hours = next.difference(d).inHours;
        final t = worked(
          day: Date(d.year, d.month, d.day),
          start: '00:00',
          end: '23:00',
        );
        if (t.problem == null) {
          expect(t.end.difference(t.start).inHours, hours - 1, reason: '$d');
        }
        d = next;
      }
      for (var h = 0; h < 24; h++) {
        final clock = '${'$h'.padLeft(2, '0')}:30';
        final at = DateTime(2026, 3, 8, h, 30);
        final t = worked(
          day: const Date(2026, 3, 8),
          start: clock,
          minutes: 10,
        );
        expect(t.problem, at.hour == h ? isNull : contains('skip'));
      }
    });

    test('is rounded as the server rounds it', () {
      int end(int length, int seconds, {bool up = true}) =>
          assistantRoundedEnd(1000, 1000 + length, seconds: seconds, up: up) -
          1000;
      expect([end(901, 1), end(901, 0)], [901, 901]);
      expect([end(1, 900), end(900, 900), end(901, 900)], [900, 900, 1800]);
      expect(
        [
          end(899, 900, up: false),
          end(900, 900, up: false),
          end(1000, 900, up: false),
          end(1800, 900, up: false),
        ],
        // What is no longer than one step is nothing (`roundTimeLog`).
        [0, 0, 900, 1800],
      );
    });
  });

  group('a new task', () {
    _Server server() =>
        _Server(records: {'projects:P1': _project, 'clients:C1': _client});
    Future<AssistantRecordPlan> plan(
      Map<String, Object?> input, {
      _Server? on,
      _Harness? harness,
    }) async =>
        (await (harness ?? _Harness(on ?? server())).service.recordPlanFor(
          _write('create_task', {'description': 'Rig', ...input}),
        ))!;

    test('has its project\'s client, and the rate it would bill at', () async {
      final h = _Harness(server());
      final p = await plan({'project_id': 'P1'}, harness: h);
      expect(p.problem, isNull);
      expect(p.draft.data, {
        'description': 'Rig',
        'project_id': 'P1',
        'client_id': 'C1',
      });
      expect(
        (p.draft.shown['client'], p.draft.shown['project']),
        ('Acme', 'Airship'),
      );
      // The client's, in its currency; nothing is sent, the server fills it in.
      expect((p.draft.shown['rate'], p.draft.currencyId), ('60', '3'));
      expect(h.taskClients, ['C1']);
      // The project's own, else what the user said.
      final own = server()
        ..records['projects:P1'] = {..._project, 'task_rate': 75};
      expect(
        (await plan({'project_id': 'P1'}, on: own)).draft.shown['rate'],
        '75',
      );
      final said = await plan({'project_id': 'P1', 'rate': 80}, on: own);
      expect((said.draft.shown['rate'], said.draft.data['rate']), ('80', 80));
      // For nobody.
      final none = await plan({});
      expect(none.draft.data, {'description': 'Rig'});
    });

    test('is no other client\'s than its project\'s', () async {
      final other = server()
        ..records['clients:C2'] = const {'id': 'C2', 'name': 'Zebra'};
      final p = await plan({'project_id': 'P1', 'client_id': 'C2'}, on: other);
      expect(p.problem?.key, 'assistant_expense_project');
      // A client the model never gave is its project's to leave out.
      final hidden = server()..records.remove('clients:C1');
      final blamed = await plan({'project_id': 'P1'}, on: hidden);
      expect(blamed.problem?.labelKey, 'project');
      expect(blamed.problem?.text, contains('leave the project out'));
    });

    test('its status and who does it go by name, and only one name', () async {
      final p = await plan({
        'status': 'in PROGRESS',
        'assigned_to': 'Jane doe',
      });
      expect(
        (p.draft.data['status_id'], p.draft.data['assigned_user_id']),
        ('S2', 'u2'),
      );
      expect(
        (p.draft.shown['status'], p.draft.shown['assigned_to']),
        ('In progress', 'Jane Doe'),
      );
      // Whom the server may email: said; the user themselves is no surprise.
      expect(p.draft.flags.single.key, 'assistant_task_emails');
      expect(p.draft.flags.single.params, {'person': 'Jane Doe'});
      final mine = await plan({'assigned_to': 'me'});
      expect(mine.draft.data['assigned_user_id'], 'u1');
      expect(mine.draft.flags, isEmpty);
      expect(
        (await plan({'assigned_to': 'Roe'})).draft.data['assigned_user_id'],
        'u3',
      );

      // Two of them, none, or an email: never a guess, and the model is told
      // no one's name.
      for (final name in ['Jane', 'Bob', 'x@y.co.uk', 'y']) {
        final p = await plan({'assigned_to': name});
        expect(p.problem?.key, 'assistant_task_person', reason: name);
        expect(p.problem!.text, isNot(contains('Doe')));
        expect(p.draft.data, isNot(contains('assigned_user_id')));
      }
      final status = await plan({'status': 'Shipped'});
      expect(status.problem?.key, 'assistant_task_status');
      expect(status.problem?.text, contains('Backlog, In progress'));
    });

    test('with time worked sends that one entry, and shows it as the server '
        'rounds it', () async {
      final p = await plan({'start_time': '09:00', 'end_time': '09:40'});
      final start = _s(DateTime(2026, 12, 4, 9));
      expect(
        p.draft.data['time_log'],
        jsonEncode([
          [start, start + 2400, '', true],
        ]),
      );
      expect(p.draft.shown['time'], {'start': start, 'end': start + 2400});
      expect(p.draft.startsTimer, isFalse);
      expect(p.draft.notes.single.key, 'assistant_task_no_timer');
      expect(checkMcpFloor(p.call, tool: 'create_task'), isNull);

      Future<AssistantRecordPlan> rounded({
        required bool up,
        int minutes = 40,
        bool billable = true,
      }) => plan(
        {'minutes': minutes, if (!billable) 'billable': false},
        harness: _Harness(
          server(),
          task: AssistantTaskDefaults(roundSeconds: 900, roundUp: up),
        ),
      );
      final up = await rounded(up: true, billable: false);
      final sent =
          (jsonDecode(up.draft.data['time_log']! as String) as List).single
              as List;
      expect([sent[1] as int, sent[3]], [(sent[0] as int) + 2400, false]);
      final shown = up.draft.shown['time']! as Map;
      expect((shown['end'] as int) - (shown['start'] as int), 2700);
      expect(
        [for (final n in up.draft.notes) n.key],
        [
          'assistant_task_rounded',
          'assistant_task_unbillable',
          'assistant_task_no_timer',
        ],
      );
      // Rounded down to nothing is not logged at all.
      final gone = await rounded(up: false, minutes: 10);
      expect(gone.problem?.key, 'assistant_task_rounds_away');
    });

    test('since a time is logged until its card was drawn', () async {
      var now = _now;
      final h = _Harness(server(), now: () => now);
      final write = _write('create_task', {
        'description': 'Rig',
        'start_time': '09:00',
      });
      final approved = (await h.service.recordPlanFor(write))!;
      expect(approved.problem, isNull);
      expect(
        approved.draft.data['time_log'],
        jsonEncode([
          [
            _s(DateTime(2026, 12, 4, 9)),
            _s(DateTime(2026, 12, 4, 12, 30)),
            '',
            true,
          ],
        ]),
      );
      now = now.add(const Duration(minutes: 7));
      await h.service.run(write, card: AssistantCardData(record: approved));
      expect(h.server.writes.single.data, approved.draft.data);
    });

    test('time that isn\'t over yet goes back to the model', () async {
      final p = await plan({'start_time': '12:00', 'end_time': '18:00'});
      expect(p.problem?.key, 'assistant_task_time');
      expect(p.problem?.text, contains('not over yet'));
      expect(p.draft.data, isNot(contains('time_log')));
    });

    test('keeps the time its card showed, however long it waited', () async {
      var now = _now;
      final h = _Harness(server(), now: () => now);
      final write = _write('create_task', {
        'description': 'Rig',
        'minutes': 30,
      });
      final approved = await h.service.recordPlanFor(write);
      now = now.add(const Duration(minutes: 7));
      final outcome = await h.service.run(
        write,
        card: AssistantCardData(record: approved),
      );
      expect(outcome.status, AssistantWriteStatus.done);
      expect(h.server.writes.single.data, approved!.draft.data);
      expect(outcome.modelText, contains('no timer is running'));
    });

    test('starts its timer only if asked, as it is saved', () async {
      var now = _now;
      final h = _Harness(server(), now: () => now);
      final write = _write('create_task', {
        'description': 'Rig',
        'project_id': 'P1',
        'start_timer': true,
      });
      final approved = (await h.service.recordPlanFor(write))!;
      expect(approved.draft.data, isNot(contains('time_log')));
      expect(approved.draft.shown['timer'], isTrue);
      now = now.add(const Duration(minutes: 7));
      final outcome = await h.service.run(
        write,
        card: AssistantCardData(record: approved),
      );
      expect(
        h.server.writes.single.data['time_log'],
        jsonEncode([
          [_s(now), 0, '', true],
        ]),
      );
      expect(outcome.modelText, contains('its timer is running'));
      expect(outcome.touched, {
        AssistantDoc.project: ['P1'],
      });
      await pumpEventQueue();
      expect(h.fresh.single.$1, AssistantDoc.task);
    });

    test('links one like it, not billed yet', () async {
      Map<String, Object?> row(String id, Map<String, Object?> over) => {
        'id': id,
        'number': '1$id',
        'description': 'rig',
        'client_id': 'C1',
        'project_id': 'P1',
        'invoice_id': '',
        ...over,
      };
      final s = server()
        ..lists['tasks'] = [
          row('T1', const {}),
          row('T2', const {'invoice_id': 'I1'}),
          row('T3', const {'description': 'Rigging'}),
          row('T4', const {'client_id': 'C2'}),
          row('T5', const {'project_id': ''}),
        ];
      final p = await plan({'project_id': 'P1'}, on: s);
      expect(
        [for (final x in p.similar) (x.id, x.label)],
        [('T1', '1T1 · rig')],
      );
    });

    test('whose answer was lost is the new one with its time', () async {
      final start = _s(DateTime(2026, 12, 4, 9));
      Map<String, Object?> row(String id, {int? from, String user = 'u1'}) => {
        'id': id,
        'user_id': user,
        'description': 'Rig',
        'client_id': '',
        'project_id': '',
        // Rounded by the server.
        'time_log': jsonEncode([
          [from ?? start, start + 3600, '', true],
        ]),
      };
      for (final (rows, found) in [
        ([row('T1')], 'T1'),
        ([row('T1', from: start + 60)], null),
        ([row('T1', user: 'u2')], null),
      ]) {
        final s = _Server();
        s.answer = (_) {
          s.lists['tasks'] = rows;
          return const AssistantWriteCallUnknown();
        };
        final h = _Harness(s);
        final write = _write('create_task', {
          'description': 'Rig',
          'start_time': '09:00',
          'end_time': '09:50',
        });
        final outcome = await h.service.run(
          write,
          card: AssistantCardData(record: await h.service.recordPlanFor(write)),
        );
        expect(outcome.recordIds, [?found]);
        expect(s.writes, hasLength(1));
      }
    });
  });

  group('a new project', () {
    final write = _write('create_project', {
      'name': 'Airship',
      'client_id': 'C1',
      'budgeted_hours': 40,
      'notes': 'Quietly',
    });

    test('is the client\'s, with notes only the team sees', () async {
      final h = _Harness(
        _Server(
          records: {
            'clients:C1': {
              ..._client,
              'settings': {'currency_id': '3'},
            },
          },
          lists: {
            'projects': [
              {'id': 'P1', 'name': 'The Airship', 'client_id': 'C1'},
              {'id': 'P2', 'name': 'Airship', 'client_id': 'C2'},
              {'id': 'P3', 'name': 'Website', 'client_id': 'C1'},
            ],
          },
        ),
      );
      final p = (await h.service.recordPlanFor(write))!;
      expect(p.problem, isNull);
      expect(p.draft.data, {
        'name': 'Airship',
        'client_id': 'C1',
        'budgeted_hours': 40,
        'private_notes': 'Quietly',
      });
      expect((p.draft.shown['client'], p.draft.currencyId), ('Acme', '3'));
      expect([for (final s in p.similar) s.id], ['P1']);
      final outcome = await h.service.run(
        write,
        card: AssistantCardData(record: p),
      );
      expect(outcome.status, AssistantWriteStatus.done);
      expect(outcome.numbers, {'N1': 'Airship'});
      expect(
        checkMcpFloor(h.server.writes.single, tool: 'create_project'),
        isNull,
      );
    });

    test('for a client who isn\'t there is not saved', () async {
      final p = await _Harness(_Server()).service.recordPlanFor(write);
      expect(
        (p!.problem?.key, p.problem?.labelKey),
        ('assistant_record_missing', 'client'),
      );
    });
  });

  group('several records of one kind at once', () {
    test('the next is no second one of the first', () async {
      final s = _Server();
      final h = _Harness(s);
      final first = _write('create_expense', {'amount': 20, 'vendor_id': 'V1'});
      final second = _write('create_expense', {
        'amount': 20,
        'vendor_id': 'V1',
      });
      s.records['vendors:V1'] = const {'id': 'V1', 'name': 'Cabs'};
      // Both proposed, and drawn, in one reply.
      final cards = [
        await h.service.recordPlanFor(first),
        await h.service.recordPlanFor(second),
      ];
      var n = 0;
      s.answer = (call) {
        final row = {
          'id': 'E${++n}',
          'number': '000$n',
          'user_id': 'u1',
          ...call.data,
        };
        (s.lists['expenses'] ??= []).add(row);
        return AssistantWriteCallDone({'data': row});
      };
      for (final (i, write) in [first, second].indexed) {
        final outcome = await h.service.run(
          write,
          card: AssistantCardData(record: cards[i]),
        );
        expect(outcome.status, AssistantWriteStatus.done, reason: '$i');
      }
      expect(s.writes, hasLength(2));

      // One somebody else added is.
      final third = await h.service.recordPlanFor(first);
      s.lists['expenses']!.add({...s.lists['expenses']!.first, 'id': 'E9'});
      final outcome = await h.service.run(
        first,
        card: AssistantCardData(record: third),
      );
      expect(outcome.reasonKey, 'assistant_record_since');
    });

    test('an expense of no vendor is told apart by what it was for', () async {
      Future<List<String>> like(
        Map<String, Object?> input,
        Map<String, Object?> row,
      ) async {
        final h = _Harness(
          _Server(
            lists: {
              'expenses': [
                {
                  'id': 'E1',
                  'number': '1',
                  'date': '2026-12-04',
                  'amount': 20,
                  ...row,
                },
              ],
            },
            records: {
              'expense_categories:K1': const {'id': 'K1', 'name': 'Travel'},
            },
          ),
        );
        final p = await h.service.recordPlanFor(
          _write('create_expense', {'amount': 20, ...input}),
        );
        return [for (final s in p!.similar) s.id];
      }

      const taxi = {'public_notes': 'Taxi', 'category_id': '', 'vendor_id': ''};
      expect(await like({'description': 'Lunch'}, taxi), isEmpty);
      expect(await like({'description': 'Taxi'}, taxi), ['E1']);
      expect(
        await like(
          {'description': 'Cab', 'category_id': 'K1'},
          {...taxi, 'category_id': 'K1'},
        ),
        ['E1'],
      );
      expect(
        await like({'description': 'Taxi'}, {...taxi, 'vendor_id': 'V1'}),
        isEmpty,
      );
    });
  });

  test('a name is looked for as it is typed too', () async {
    Future<List<String?>> filters(String name) async {
      final h = _Harness(_Server());
      await h.service.recordPlanFor(_write('create_client', {'name': name}));
      return [
        for (final call in h.server.reads)
          if (call.tool == 'clients') call.query['filter'],
      ];
    }

    expect(await filters("L'Oréal"), ["L'Oréal", 'loréal']);
    expect(await filters("D'Angelo Foods"), ["D'Angelo Foods", 'dangel']);
    // Never a letter, which lists everyone.
    expect(await filters('H&M'), ['H&M']);
    expect(await filters('Acme'), ['acme']);
  });

  group('an expense', () {
    test('is not paid where the user says so, whatever the settings', () async {
      Future<Map<String, Object?>> data(Map<String, Object?> input) async {
        final spec = kAssistantRecords['create_expense']!;
        final write = _write('create_expense', {'amount': 5, ...input});
        final p = planRecord(
          spec,
          AssistantRecordInputs(
            data: write.call.data,
            today: const Date(2026, 12, 4),
            defaults: const AssistantRecordDefaults(
              marksPaid: true,
              paymentTypeId: '1',
            ),
          ),
        );
        expect(checkMcpFloor(p.call, tool: 'create_expense'), isNull);
        return p.draft.data;
      }

      expect((await data({}))['payment_date'], '2026-12-04');
      expect((await data({'paid': true}))['payment_date'], '2026-12-04');
      final unpaid = await data({'paid': false});
      expect(unpaid.keys, isNot(contains('payment_date')));
      expect(unpaid.keys, isNot(contains('payment_type_id')));
      expect(unpaid.keys, isNot(contains('paid')));
    });
  });

  group('timers', () {
    test('what is started is what the app itself would start', () async {
      final tomorrow = _now.add(const Duration(days: 1));
      final records = {
        for (final t in [
          _task('NEW'),
          _task('EMPTY', log: '[]'),
          _task('OLD', log: _log([(5, 4), (3, 2)])),
          _task('RUN', log: _log([(5, 4), (1, null)])),
          _task('INV', invoice: 'I1'),
          _task('DEL', deleted: true),
          _task('ARC', archivedAt: 1),
          // Booked ahead, rounded up past now, and due today with its booking
          // over, which Start claims.
          _task(
            'AHEAD',
            log: jsonEncode([
              [_s(tomorrow), _s(tomorrow) + 3600, '', true],
            ]),
          ),
          _task('TAIL', log: _log([(1, -0.2)])),
          _task('LATE', log: _log([(3, 2)]), due: '2026-12-04', estimate: 3600),
          _task('MINE'),
        ])
          'tasks:${t['id']}': t,
      };
      final h = _Harness(
        _Server(records: records),
        mayEdit: (t) => t.id != 'MINE',
      );
      final plan = (await h.service.planFor(
        _write('start_tasks', {
          'task_ids': [
            'NEW',
            'EMPTY',
            'OLD',
            'RUN',
            'INV',
            'DEL',
            'ARC',
            'AHEAD',
            'TAIL',
            'LATE',
            'MINE',
            'GONE',
          ],
        }),
      ))!;
      expect(_reasons(plan), {
        'NEW': null,
        'EMPTY': null,
        'OLD': null,
        'RUN': 'assistant_task_running',
        'INV': 'assistant_task_invoiced',
        'DEL': 'assistant_skip_deleted',
        'ARC': 'assistant_task_archived',
        'AHEAD': 'assistant_task_booked',
        'TAIL': 'assistant_task_booked',
        'LATE': 'assistant_task_booked',
        'MINE': 'assistant_skip_no_edit',
      });
      expect(plan.missing, ['GONE']);
    });

    test('only what runs is stopped, whatever else it is', () async {
      final running = _log([(1.5, null)]);
      final records = {
        for (final t in [
          _task('RUN', log: running),
          _task('ARC', log: running, archivedAt: 1),
          _task('INV', log: running, invoice: 'I1'),
          _task('NEW'),
          _task('OLD', log: _log([(3, 2)])),
          _task('DEL', log: running, deleted: true),
        ])
          'tasks:${t['id']}': t,
      };
      final h = _Harness(_Server(records: records));
      final plan = (await h.service.planFor(
        _write('stop_tasks', {
          'task_ids': ['RUN', 'ARC', 'INV', 'NEW', 'OLD', 'DEL'],
        }),
      ))!;
      expect(_reasons(plan), {
        'RUN': null,
        'ARC': null,
        'INV': null,
        'NEW': 'assistant_task_not_running',
        'OLD': 'assistant_task_not_running',
        'DEL': 'assistant_skip_deleted',
      });
      expect(
        plan.rows.first.record.runningBy(plan.now!),
        const Duration(minutes: 90),
      );
    });

    test('a colleague\'s is said to be', () async {
      final h = _Harness(
        _Server(
          records: {
            'tasks:MINE': _task('MINE'),
            'tasks:THEIRS': {..._task('THEIRS'), 'assigned_user_id': 'u2'},
            'tasks:GIVEN': {
              ..._task('GIVEN'),
              'user_id': 'u2',
              'assigned_user_id': 'u1',
            },
          },
        ),
      );
      final plan = (await h.service.planFor(
        _write('start_tasks', {
          'task_ids': ['MINE', 'THEIRS', 'GIVEN'],
        }),
      ))!;
      expect(
        {for (final r in plan.rows) r.record.id: r.warnings},
        {
          'MINE': isEmpty,
          'THEIRS': ['assistant_task_not_yours'],
          'GIVEN': isEmpty,
        },
      );
    });

    test('a start is told by its time log, an answer lost or not', () async {
      for (final lost in [false, true]) {
        final s = _Server(
          records: {'tasks:A': _task('A'), 'tasks:B': _task('B')},
        );
        final h = _Harness(s);
        final write = _write('start_tasks', {
          'task_ids': ['A', 'B'],
        });
        final card = AssistantCardData(plan: await h.service.planFor(write));
        s.answer = (call) {
          expect(call.data, {
            'action': 'start',
            'ids': ['A', 'B'],
          });
          s.records['tasks:A'] = _task('A', log: _log([(0, null)]));
          return lost
              ? const AssistantWriteCallUnknown()
              : AssistantWriteCallDone({
                  'data': [s.records['tasks:A'], s.records['tasks:B']],
                });
        };
        final outcome = await h.service.run(write, card: card);
        expect(outcome.recordIds, ['A']);
        // Nothing unchanged is called done; nor, its answer lost, skipped.
        expect(outcome.unknownIds, lost ? ['B'] : isEmpty);
        expect(outcome.skipped.keys, lost ? isEmpty : ['B']);
        expect(outcome.modelText, contains('Started the timer of task: 00A.'));
        expect('${h.log.begun.single}', '(start_tasks, [A, B])');
        await pumpEventQueue();
        expect(h.fresh.single.$1, AssistantDoc.task);
      }
    });

    test('a stop says how long was logged, as the server saved it', () async {
      final s = _Server(
        records: {
          'tasks:A': _task('A', log: _log([(1, null)])),
        },
      );
      final h = _Harness(s);
      final write = _write('stop_tasks', {
        'task_ids': ['A'],
      });
      final card = AssistantCardData(plan: await h.service.planFor(write));
      s.answer = (_) => AssistantWriteCallDone({
        'data': [
          _task('A', log: _log([(1, -0.25)])),
        ],
      });
      final outcome = await h.service.run(write, card: card);
      expect(outcome.times, {'A': const Duration(minutes: 75)});
      expect(outcome.modelText, contains('00A (1:15 logged)'));
    });

    test('one whose time changed since its card is left alone', () async {
      final s = _Server(
        records: {
          'tasks:A': _task('A', log: _log([(1, null)])),
        },
      );
      final h = _Harness(s);
      final write = _write('stop_tasks', {
        'task_ids': ['A'],
      });
      final card = AssistantCardData(plan: await h.service.planFor(write));
      // Stopped and started again elsewhere.
      s.records['tasks:A'] = _task('A', log: _log([(1, 0.5), (0.1, null)]));
      final outcome = await h.service.run(write, card: card);
      expect(outcome.status, AssistantWriteStatus.notDone);
      expect(outcome.skipped, {'A': 'assistant_skip_changed'});
      expect(s.writes, isEmpty);
    });
  });

  group('billing a project', () {
    final write = _write('invoice_project', {'project_id': 'P1'});
    final worked = _log([(3, 1.5)]);

    _Server server({
      List<Map<String, Object?>>? tasks,
      List<Map<String, Object?>>? expenses,
    }) => _Server(
      records: {
        'projects:P1': _project,
        'clients:C1': _client,
        for (final t in tasks ?? [_task('T1', log: worked)])
          'tasks:${t['id']}': t,
        'expenses:E1': const {'id': 'E1', 'client_id': 'C1'},
      },
      lists: {
        'tasks': tasks ?? [_task('T1', log: worked)],
        'expenses':
            expenses ??
            const [
              {
                'id': 'E1',
                'number': '0001',
                'client_id': 'C1',
                'currency_id': '3',
                'invoice_id': '',
              },
            ],
      },
    );

    test('is one invoice of its unbilled time and expenses', () async {
      final h = _Harness(server());
      final p = (await h.service.projectPlanFor(write))!;
      expect(p.problem, isNull);
      expect((p.name, p.clientId), ('Airship', 'C1'));
      expect(p.taskIds, ['T1']);
      expect(p.expenseIds, ['E1']);
      expect(p.data, {
        'client_id': 'C1',
        'project_id': 'P1',
        'is_amount_discount': false,
        'line_items': [
          {'notes': 'Taxi', 'cost': '40', 'quantity': '1', 'expense_id': 'E1'},
          {
            'notes': 'Rigging\nand more',
            'cost': '100',
            'quantity': '1.5',
            'type_id': '2',
            'task_id': 'T1',
          },
        ],
      });
      // Only what the server says is unbilled is read.
      final lists = {
        for (final c in h.server.reads)
          if (c.operation == 'index') c.tool: c.query,
      };
      expect(lists['tasks'], containsPair('client_status', 'uninvoiced'));
      expect(lists['expenses'], containsPair('client_status', 'pending'));
      for (final query in lists.values) {
        expect((query['project_id'], query['status']), ('P1', 'active'));
      }
    });

    test('leaves out what can\'t be billed now, and says so', () async {
      final h = _Harness(
        server(
          tasks: [
            _task('T1', log: worked),
            _task('RUN', log: _log([(1, null)])),
            _task('SYNC', log: worked),
            _task('OPEN', log: worked),
            _task('OTHER', log: worked, client: 'C2'),
            // Nothing to say about these.
            _task('NONE'),
            _task('FREE', log: _log([(3, 2)], billable: false)),
            _task('DONE', log: worked, invoice: 'I1'),
            _task('GONE', log: worked, deleted: true),
            _task('OLD', log: worked, archivedAt: 1),
          ],
          expenses: const [],
        ),
        unsynced: {'SYNC'},
        open: {'OPEN'},
      );
      final p = (await h.service.projectPlanFor(write))!;
      expect(p.taskIds, ['T1']);
      expect(
        {for (final w in p.leftOut) w.id: w.reasonKey},
        {
          'RUN': 'assistant_task_stop_first',
          'SYNC': 'assistant_unsynced',
          'OPEN': 'assistant_open_editor',
          'OTHER': 'assistant_project_other_client',
        },
      );
      expect(h.checked, [AssistantDoc.task, AssistantDoc.expense]);
    });

    test(
      'that has nothing to bill, or can\'t be read, is not billed',
      () async {
        Future<String?> problem(_Server s) async =>
            (await _Harness(s).service.projectPlanFor(write))!.problem?.key;
        final empty = server(tasks: const [], expenses: const []);
        expect(await problem(empty), 'assistant_project_nothing');
        final running = await _Harness(
          server(
            tasks: [
              _task('R', log: _log([(1, null)])),
            ],
            expenses: const [],
          ),
        ).service.projectPlanFor(write);
        expect(running!.problem?.text, contains('offer to stop them'));
        expect(await problem(_Server()), 'assistant_project_missing');
        expect(
          await problem(
            server()
              ..records['projects:P1'] = {..._project, 'is_deleted': true},
          ),
          'assistant_project_missing',
        );
        expect(
          await problem(
            server()..records['projects:P1'] = {..._project, 'client_id': ''},
          ),
          'assistant_project_no_client',
        );
        expect(
          await problem(
            server(
              tasks: [for (var i = 0; i < 130; i++) _task('T$i', log: worked)],
            ),
          ),
          'assistant_project_too_much',
        );
        for (final list in ['tasks', 'expenses', 'projects:P1']) {
          expect(
            _Harness(
              server()..unreadable = {list},
            ).service.projectPlanFor(write),
            throwsA(isA<AssistantReadFailed>()),
          );
        }
      },
    );

    test('leaves out an expense in another currency, not converted', () async {
      // The client is billed in 3, and the company in 1.
      final p = (await _Harness(
        server(
          expenses: [
            for (final (id, currency, to, amount) in [
              ('SAME', '3', '', 0),
              ('CONV', '2', '3', 12.5),
              ('OTHER', '2', '', 0),
              // Which is how the server saves one it has a rate for.
              ('RATE', '2', '3', 0),
              ('AWAY', '3', '1', 12.5),
              ('BLANK', '', '', 0),
            ])
              {
                'id': id,
                'number': id,
                'client_id': 'C1',
                'currency_id': currency,
                'invoice_currency_id': to,
                'foreign_amount': amount,
              },
          ],
        ),
      ).service.projectPlanFor(write))!;
      expect(p.expenseIds, ['SAME', 'CONV']);
      expect(
        {for (final w in p.leftOut) w.id: w.reasonKey},
        {
          for (final id in ['OTHER', 'RATE', 'AWAY', 'BLANK'])
            id: 'assistant_project_currency',
        },
      );
      // Nothing else to bill.
      final none = await _Harness(
        server(
          tasks: const [],
          expenses: const [
            {'id': 'E1', 'client_id': 'C1', 'currency_id': '2'},
          ],
        ),
      ).service.projectPlanFor(write);
      expect(none!.problem?.key, 'assistant_project_none_ready');
      expect(none.problem?.text, contains('another currency'));
    });

    test('says so where the user sees only their own work', () async {
      AssistantWriteGates gates(Set<EntityType> ownOnly) => AssistantWriteGates(
        ownOnly: ownOnly,
        canCreatePayment: true,
        maySendEmails: true,
      );
      Future<AssistantProjectInvoicePlan> plan(
        Set<EntityType> ownOnly, {
        Set<String> denied = const {},
      }) async => (await _Harness(
        server()..denied = denied,
        gates: gates(ownOnly),
      ).service.projectPlanFor(write))!;

      expect((await plan(const {})).ownOnlyKey, isNull);
      expect(
        (await plan({EntityType.task})).ownOnlyKey,
        'assistant_project_own_tasks',
      );
      expect(
        (await plan({EntityType.expense})).ownOnlyKey,
        'assistant_project_own_expenses',
      );
      expect(
        (await plan({EntityType.task, EntityType.expense})).ownOnlyKey,
        'assistant_project_own_work',
      );
      // Refused outright, all the more.
      final refused = await plan(const {}, denied: {'expenses'});
      expect(refused.expenseIds, isEmpty);
      expect(refused.ownOnlyKey, 'assistant_project_own_expenses');

      // Those without the permission to see all of them.
      final held = {'view_task', 'view_invoice'};
      expect(assistantOwnOnly(held.contains), {
        EntityType.recurringInvoice,
        EntityType.expense,
      });
    });

    test('reads every page, and bills each once', () async {
      final tasks = [for (var i = 0; i < 60; i++) _task('T$i', log: worked)];
      final p = await _Harness(
        server(tasks: [...tasks, tasks.first], expenses: const []),
      ).service.projectPlanFor(write);
      expect(p!.taskIds, hasLength(60));
      expect(p.taskIds.toSet(), hasLength(60));
    });

    Future<(AssistantWriteOutcome, _Harness)> run(
      _Server s, {
      void Function(_Server s)? before,
      AssistantWriteGates? gates,
      AssistantCreateDefaults? create,
    }) async {
      final h = gates == null ? _Harness(s) : _Harness(s, gates: gates);
      final plan = await h.service.projectPlanFor(write);
      before?.call(s);
      final outcome = await h.service.run(
        write,
        card: AssistantCardData(
          project: plan,
          create: create,
          date: const Date(2026, 12, 3),
        ),
        expectedTotal: '190',
      );
      return (outcome, h);
    }

    test('saves what the card showed, and refreshes what it billed', () async {
      final s = server();
      s.answer = (_) => const AssistantWriteCallDone({
        'data': {'id': 'I9', 'number': '0044', 'amount': 190},
      });
      final (outcome, h) = await run(
        s,
        create: const AssistantCreateDefaults(taxTiers: [('VAT', '20')]),
      );
      expect(outcome.status, AssistantWriteStatus.done);
      expect(outcome.recordIds, ['I9']);
      expect(outcome.numbers, {'I9': '0044'});
      final call = s.writes.single;
      expect((call.tool, call.operation), ('invoices', 'store'));
      // With the taxes a new invoice gets.
      expect((call.data['tax_name1'], call.data['tax_rate1']), ('VAT', 20));
      // And the day its card showed.
      expect(call.data['date'], '2026-12-03');
      expect(checkMcpFloor(call, tool: 'invoice_project'), isNull);
      expect(checkMcpFloor(call, tool: 'create_invoice'), isNotNull);
      expect('${h.log.begun.single}', '(invoice_project, [P1])');
      expect(h.log.finished.single.$2, ['I9']);
      await pumpEventQueue();
      expect(h.fresh.single.$1, AssistantDoc.invoice);
      expect(h.fresh.single.$2.touched, {
        AssistantDoc.task: ['T1'],
        AssistantDoc.expense: ['E1'],
        AssistantDoc.project: ['P1'],
      });
    });

    test(
      'never bills twice: what changed since the card is not sent',
      () async {
        for (final change in <void Function(_Server)>[
          // Billed meanwhile, more worked, and one added.
          (s) => s.lists['tasks'] = [],
          (s) => s.lists['tasks'] = [_task('T1', log: worked, invoice: 'I1')],
          (s) => s.lists['tasks'] = [
            _task('T1', log: _log([(1, null)])),
          ],
          (s) => s.lists['tasks'] = [
            _task('T1', log: worked),
            _task('T2', log: worked),
          ],
        ]) {
          final s = server();
          final (outcome, _) = await run(s, before: change);
          expect(outcome.status, AssistantWriteStatus.notDone);
          expect(outcome.reasonKey, 'assistant_skip_changed');
          expect(s.writes, isEmpty);
        }
        final gone = server();
        final (outcome, _) = await run(
          gone,
          before: (s) => s.lists
            ..['tasks'] = []
            ..['expenses'] = [],
        );
        expect(outcome.reasonKey, 'assistant_project_nothing');
        expect(gone.writes, isEmpty);
      },
    );

    test(
      'a lost answer is the invoice its work now reads as billed on',
      () async {
        for (final billed in [true, false]) {
          final s = server();
          s.answer = (_) {
            if (billed) {
              s.records['tasks:T1'] = _task('T1', log: worked, invoice: 'I9');
            }
            return const AssistantWriteCallUnknown();
          };
          final (outcome, _) = await run(s);
          expect(
            outcome.status,
            billed ? AssistantWriteStatus.done : AssistantWriteStatus.unknown,
          );
          expect(outcome.recordIds, billed ? ['I9'] : isEmpty);
          expect(s.writes, hasLength(1));
        }
        // Or the one the server named, if its work says so too.
        for (final named in ['I9', 'I8']) {
          final s = server();
          s.answer = (_) {
            s.records['expenses:E1'] = const {'id': 'E1', 'invoice_id': 'I9'};
            return AssistantWriteCallUnknown(entityId: named);
          };
          final (outcome, _) = await run(s);
          expect(outcome.recordIds, ['I9']);
        }
      },
    );

    test('needs the permission, and both modules', () async {
      for (final (gates, key) in [
        (
          const AssistantWriteGates(
            cannotCreate: {
              AssistantDoc.invoice: 'assistant_no_create_permission',
            },
            canCreatePayment: true,
            maySendEmails: true,
          ),
          'assistant_no_create_permission',
        ),
        (
          const AssistantWriteGates(
            modulesOff: {AssistantDoc.project},
            canCreatePayment: true,
            maySendEmails: true,
          ),
          'assistant_module_off',
        ),
      ]) {
        final s = server();
        final (outcome, h) = await run(s, gates: gates);
        expect((h.service.blockedKey(write), outcome.reasonKey), (key, key));
        expect(s.writes, isEmpty);
      }
    });
  });

  group('archives', () {
    AssistantPendingWrite archive(
      AssistantDoc doc,
      List<String> ids, {
      bool restore = false,
    }) => _write(restore ? 'restore_records' : 'archive_records', {
      'record_type': doc.type,
      'record_ids': ids,
    });

    Map<String, Object?> record(
      String id, {
      int archivedAt = 0,
      bool deleted = false,
      String name = 'Acme',
      Map<String, Object?> more = const {},
    }) => {
      'id': id,
      'name': name,
      'archived_at': archivedAt,
      'is_deleted': deleted,
      ...more,
    };

    test('read each record as the type it was asked for: an id can be '
        'another type\'s too', () async {
      for (final doc in AssistantDoc.values.where((d) => d.isArchivable)) {
        for (final restore in [false, true]) {
          final s = _Server(
            records: {
              for (final other in AssistantDoc.values)
                '${other.path}:A': record(
                  'A',
                  name: 'The ${other.type}',
                  archivedAt: restore ? 5 : 0,
                  more: {'number': other.type},
                ),
            },
          );
          final h = _Harness(s);
          final plan = (await h.service.planFor(
            archive(doc, ['A'], restore: restore),
          ))!;
          expect(
            (plan.doc, plan.kind),
            (
              doc,
              restore ? AssistantBulkKind.restore : AssistantBulkKind.archive,
            ),
          );
          expect(plan.rows.single.record.number, doc.type);
          expect(
            {
              for (final r in s.reads)
                if (r.operation == 'show') r.tool,
            },
            {doc.path},
          );
          expect(h.checked, [doc]);
          // It goes ahead, whatever it is.
          expect(_reasons(plan), {'A': null}, reason: '$doc $restore');
        }
      }
    });

    test('a restore never charges a client\'s card: an invoice the server '
        'bills is left out', () async {
      final bills = <String, Map<String, Object?>>{
        'SENT': {'status_id': '2', 'balance': 10, 'auto_bill_enabled': true},
        'PART': {'status_id': '3', 'balance': '5', 'auto_bill_enabled': true},
        // On the days of its payment schedule.
        'PLAN': {
          'status_id': '1',
          'balance': 0,
          'schedule': [
            {'date': '1/1/2027', 'amount': '50 %', 'auto_bill': true},
          ],
        },
      };
      final others = <String, Map<String, Object?>>{
        'OFF': {'status_id': '2', 'balance': 10, 'auto_bill_enabled': false},
        'PAID': {'status_id': '4', 'balance': 0, 'auto_bill_enabled': true},
        'MAIL': {
          'status_id': '2',
          'balance': 10,
          'schedule': [
            {'date': '1/1/2027', 'amount': '50 %', 'auto_bill': false},
          ],
        },
      };
      final s = _Server(
        records: {
          for (final e in {...bills, ...others}.entries)
            'invoices:${e.key}': record(e.key, archivedAt: 5, more: e.value),
        },
      );
      final h = _Harness(s);
      final ids = [...bills.keys, ...others.keys];
      final write = archive(AssistantDoc.invoice, ids, restore: true);
      final plan = (await h.service.planFor(write))!;
      expect(_reasons(plan), {
        for (final id in bills.keys) id: 'assistant_restore_charges',
        for (final id in others.keys) id: null,
      });
      expect({for (final r in s.reads) r.query['show_schedule']}, {'true'});

      // Nor one set to since its card was drawn.
      s.records['invoices:OFF'] = record(
        'OFF',
        archivedAt: 5,
        more: {...others['OFF']!, 'auto_bill_enabled': true},
      );
      final outcome = await h.service.run(
        write,
        card: AssistantCardData(plan: plan),
      );
      expect(s.writes.single.data['ids'], ['PAID', 'MAIL']);
      expect(outcome.skipped['OFF'], 'assistant_restore_charges');
      expect(outcome.modelText, contains("charge its client's saved card"));

      // Its Undo leaves the same ones, and any it can't tell.
      s.unreadable = {'invoices:MAIL'};
      expect(await h.service.mayCharge(AssistantDoc.invoice, ids), {
        ...bills.keys,
        'OFF',
        'MAIL',
      });
      expect(await h.service.mayCharge(AssistantDoc.quote, ids), isEmpty);
    });

    test('nor a client, whose recurring or unpaid invoices it bills', () async {
      Future<(String?, _Harness)> restore({
        List<Map<String, Object?>> recurring = const [],
        List<Map<String, Object?>> invoices = const [],
        Set<String> unreadable = const {},
        Set<String> denied = const {},
        Set<EntityType> ownOnly = const {},
      }) async {
        final h = _Harness(
          _Server(
              records: {'clients:A': record('A', archivedAt: 5)},
              lists: {'recurring_invoices': recurring, 'invoices': invoices},
            )
            ..unreadable = unreadable
            ..denied = denied,
          gates: AssistantWriteGates(
            ownOnly: ownOnly,
            canCreatePayment: true,
            maySendEmails: true,
          ),
        );
        final plan = await h.service.planFor(
          archive(AssistantDoc.client, ['A'], restore: true),
        );
        return (plan!.rows.single.skipReasonKey, h);
      }

      Map<String, Object?> recurs(String how, {bool on = false}) => {
        'id': 'R1',
        'auto_bill': how,
        'auto_bill_enabled': on,
      };
      const unpaid = {'id': 'I1', 'status_id': '2', 'balance': 10};

      final (free, h) = await restore(
        recurring: [recurs('off'), recurs('off', on: true), recurs('optin')],
        invoices: const [unpaid],
      );
      expect(free, isNull);
      // Only those it would bill: active ones, of this client.
      final lists = {
        for (final c in h.server.reads)
          if (c.operation == 'index') c.tool: c.query,
      };
      expect(lists, {
        for (final (tool, status) in [
          ('recurring_invoices', 'active'),
          ('invoices', 'unpaid'),
        ])
          tool: {
            'client_id': 'A',
            'client_status': status,
            'status': 'active',
            'per_page': '25',
          },
      });

      for (final refused in [
        restore(recurring: [recurs('off'), recurs('always')]),
        restore(recurring: [recurs('optin', on: true)]),
        restore(recurring: [recurs('optout', on: true)]),
        restore(
          invoices: const [
            {...unpaid, 'auto_bill_enabled': true},
          ],
        ),
        // It can't be told.
        restore(unreadable: {'recurring_invoices'}),
        restore(unreadable: {'invoices'}),
        restore(denied: {'recurring_invoices'}),
        restore(ownOnly: {EntityType.recurringInvoice}),
        restore(ownOnly: {EntityType.invoice}),
        restore(
          recurring: [
            for (var i = 0; i < 130; i++) {...recurs('off'), 'id': 'R$i'},
          ],
        ),
      ]) {
        expect((await refused).$1, 'assistant_restore_charges');
      }
      // To archive one asks nothing of the sort.
      final plain = _Harness(_Server(records: {'clients:A': record('A')}));
      await plain.service.planFor(archive(AssistantDoc.client, ['A']));
      expect(plain.server.reads.where((c) => c.operation == 'index'), isEmpty);
    });

    test('leave alone what already is, or is deleted', () async {
      final records = {
        for (final r in [
          record('ON'),
          record('OFF', archivedAt: 5),
          record('DEL', archivedAt: 5, deleted: true),
          record('NO'),
          record('OFFNO', archivedAt: 5),
        ])
          'vendors:${r['id']}': r,
      };
      Future<Map<String, String?>> plan({required bool restore}) async =>
          _reasons(
            (await _Harness(
              _Server(records: records),
              mayEdit: (r) => !r.id.endsWith('NO'),
            ).service.planFor(
              archive(AssistantDoc.vendor, [
                'ON',
                'OFF',
                'DEL',
                'NO',
                'OFFNO',
              ], restore: restore),
            ))!,
          );
      expect(await plan(restore: false), {
        'ON': null,
        'OFF': 'assistant_skip_archived',
        'DEL': 'assistant_skip_deleted',
        'NO': 'assistant_skip_no_edit',
        'OFFNO': 'assistant_skip_archived',
      });
      // Never brings back what was deleted.
      expect(await plan(restore: true), {
        'ON': 'assistant_skip_not_archived',
        'OFF': null,
        'DEL': 'assistant_restore_deleted',
        'NO': 'assistant_skip_not_archived',
        'OFFNO': 'assistant_skip_no_edit',
      });
      // A timer would run on out of sight; nor is one with unsynced changes.
      final h = _Harness(
        _Server(
          records: {
            'tasks:RUN': _task('RUN', log: _log([(1, null)])),
            'tasks:SYNC': _task('SYNC'),
          },
        ),
        unsynced: {'SYNC'},
      );
      expect(
        _reasons(
          (await h.service.planFor(
            archive(AssistantDoc.task, ['RUN', 'SYNC']),
          ))!,
        ),
        {'RUN': 'assistant_task_stop_first', 'SYNC': 'assistant_unsynced'},
      );
    });

    test(
      'are logged by type, told by the read, and say what they did',
      () async {
        for (final restore in [false, true]) {
          for (final lost in [false, true]) {
            final at = restore ? 5 : 0;
            final s = _Server(
              records: {
                'clients:A': record('A', archivedAt: at),
                'clients:B': record('B', archivedAt: at, name: 'Zebra'),
              },
            );
            final h = _Harness(s);
            final write = archive(AssistantDoc.client, [
              'A',
              'B',
            ], restore: restore);
            final card = AssistantCardData(
              plan: await h.service.planFor(write),
            );
            s.answer = (call) {
              expect(call.tool, 'clients');
              expect(call.data, {
                'action': restore ? 'restore' : 'archive',
                'ids': ['A', 'B'],
              });
              s.records['clients:A'] = record('A', archivedAt: restore ? 0 : 5);
              return lost
                  ? const AssistantWriteCallUnknown()
                  : AssistantWriteCallDone({
                      'data': [s.records['clients:A'], s.records['clients:B']],
                    });
            };
            final outcome = await h.service.run(write, card: card);
            expect(outcome.recordIds, ['A']);
            expect(outcome.unknownIds, lost ? ['B'] : isEmpty);
            expect(
              outcome.modelText,
              contains('${restore ? 'Restored' : 'Archived'} client: Acme.'),
            );
            expect(h.log.begun.single.$2, ['client:A', 'client:B']);
            expect(h.log.finished.single.$2, ['client:A']);
            expect(h.log.finished.single.$3, lost ? isEmpty : ['client:B']);
            await pumpEventQueue();
            expect(h.fresh.single.$1, AssistantDoc.client);
          }
        }
      },
    );

    test('name one with no name of its own to the model by its number, else '
        'its id: never by its contact, as the screen does', () async {
      Map<String, Object?> nameless(String id, String number, {int at = 0}) =>
          record(
            id,
            name: '',
            archivedAt: at,
            more: {
              'number': number,
              'contacts': [
                {'first_name': 'Jane', 'email': 'jane@home.com'},
              ],
            },
          );
      for (final doc in [AssistantDoc.client, AssistantDoc.vendor]) {
        final s = _Server(
          records: {
            '${doc.path}:A': nameless('A', '0007'),
            '${doc.path}:B': nameless('B', ''),
            '${doc.path}:C': nameless('C', '0009', at: 5),
            '${doc.path}:D': record('D', name: 'Zebra'),
          },
        );
        final h = _Harness(s);
        final write = archive(doc, ['A', 'B', 'C', 'D']);
        final card = AssistantCardData(plan: await h.service.planFor(write));
        expect(
          [for (final r in card.plan!.rows) r.record.label(doc)],
          ['Jane', 'Jane', 'Jane', 'Zebra'],
        );
        s.answer = (_) => AssistantWriteCallDone({
          'data': [
            nameless('A', '0007', at: 5),
            nameless('B', '', at: 5),
            record('D', name: 'Zebra', archivedAt: 5),
          ],
        });
        final outcome = await h.service.run(write, card: card);
        expect(
          outcome.modelText,
          'Archived ${doc.type}: 0007, B, Zebra. '
          'Not done: 0009 (already archived).',
        );
        expect(outcome.numbers, {'A': 'Jane', 'B': 'Jane', 'D': 'Zebra'});
      }
    });

    test('a record deleted since its card is not restored', () async {
      final s = _Server(records: {'quotes:A': record('A', archivedAt: 5)});
      final h = _Harness(s);
      final write = archive(AssistantDoc.quote, ['A'], restore: true);
      final card = AssistantCardData(plan: await h.service.planFor(write));
      s.records['quotes:A'] = record('A', archivedAt: 5, deleted: true);
      final outcome = await h.service.run(write, card: card);
      expect(outcome.skipped, {'A': 'assistant_restore_deleted'});
      expect(s.writes, isEmpty);
    });

    test('flag the emails that stop or start with them', () async {
      Future<String?> flag(
        AssistantDoc doc,
        Map<String, Object?> more, {
        bool restore = false,
      }) async {
        final h = _Harness(
          _Server(
            records: {
              '${doc.path}:A': record(
                'A',
                archivedAt: restore ? 5 : 0,
                more: more,
              ),
            },
          ),
        );
        return assistantArchiveFlag(
          (await h.service.planFor(archive(doc, ['A'], restore: restore)))!,
        );
      }

      const sent = {'status_id': '2'};
      expect(
        await flag(AssistantDoc.client, const {}),
        'assistant_archive_client_cards',
      );
      expect(
        await flag(AssistantDoc.client, const {}, restore: true),
        'assistant_restore_client',
      );
      expect(
        await flag(AssistantDoc.invoice, sent),
        'assistant_archive_invoice',
      );
      expect(
        await flag(AssistantDoc.invoice, sent, restore: true),
        'assistant_restore_invoice',
      );
      // None goes out about these.
      for (final status in ['1', '4', '5']) {
        expect(await flag(AssistantDoc.invoice, {'status_id': status}), isNull);
      }
      expect(await flag(AssistantDoc.quote, sent), 'assistant_archive_quote');
      expect(await flag(AssistantDoc.quote, const {'status_id': '3'}), isNull);
      for (final doc in [
        AssistantDoc.product,
        AssistantDoc.payment,
        AssistantDoc.task,
        AssistantDoc.expense,
        AssistantDoc.project,
        AssistantDoc.vendor,
      ]) {
        expect(await flag(doc, sent), isNull);
      }
    });
  });

  test('a plan that bills too much names no lines', () {
    final p = planProjectInvoice(
      _project,
      lines: [
        for (var i = 0; i <= kAssistantMaxProjectLines; i++)
          {'task_id': 'T$i', 'cost': '1', 'quantity': '1'},
      ],
    );
    expect(p.problem?.key, 'assistant_project_too_much');
  });
}
