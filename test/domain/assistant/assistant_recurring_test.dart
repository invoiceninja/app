import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/recurring_frequency.dart';

const _today = Date(2026, 12, 7);

/// The invoice that is made recurring.
Map<String, Object?> _invoice({
  String date = '2026-12-01',
  List<Object?>? lines,
  Map<String, Object?> more = const {},
}) => {
  'id': 'I1',
  'number': '0042',
  'client_id': 'C1',
  'user_id': 'u2',
  'status_id': '4',
  'date': date,
  'due_date': '2026-12-15',
  'amount': 96,
  'balance': 0,
  'is_deleted': false,
  'auto_bill_enabled': true,
  'public_notes': 'Thanks',
  'private_notes': 'Owner only',
  'tax_name1': 'VAT',
  'tax_rate1': 20,
  'is_amount_discount': false,
  'line_items':
      lines ??
      [
        {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'type_id': '1'},
      ],
  'invitations': [
    {'id': 'V1', 'key': 'secret', 'client_contact_id': 'K1'},
  ],
  ...more,
};

/// Answers reads as the server would.
class _Reads implements AssistantToolPort {
  _Reads({this.invoice});
  Map<String, Object?>? invoice;

  /// The recurring invoices the client has that aren't over, and the drafts of
  /// them listed, in turn (the last repeats); null where they can't be read.
  List<Map<String, Object?>>? existing = const [];
  List<List<Map<String, Object?>>> drafts = const [[]];
  Map<String, Map<String, Object?>> shown = const {};
  var clientDeleted = false;
  var clientArchived = false;
  List<Map<String, Object?>> contacts = [
    {'id': 'K1', 'email': 'jane@acme.com', 'send_email': true},
  ];
  var _draftReads = 0;
  final calls = <McpCall>[];

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    calls.add(call);
    expect(checkMcpFloor(call), isNull, reason: '$call');
    switch ('${call.tool}.${call.operation}') {
      case 'recurring_invoices.index':
        if (call.query['client_status'] != 'draft') {
          return existing == null
              ? const AssistantToolFailed('The server could not be reached.')
              : AssistantToolSucceeded({'data': existing});
        }
        final rows = drafts[_draftReads.clamp(0, drafts.length - 1)];
        _draftReads++;
        return AssistantToolSucceeded({'data': rows});
      case 'clients.show':
        return AssistantToolSucceeded({
          'data': {
            'id': 'C1',
            'is_deleted': clientDeleted,
            'archived_at': clientArchived || clientDeleted ? 5 : 0,
            'contacts': contacts,
          },
        });
      case 'invoices.show':
        return invoice == null
            ? const AssistantToolFailed(kAssistantNoSuchRecord)
            : AssistantToolSucceeded({'data': invoice});
      case 'recurring_invoices.show':
        final row = shown[call.parameters.values.single];
        return row == null
            ? const AssistantToolFailed(kAssistantNoSuchRecord)
            : AssistantToolSucceeded({'data': row});
    }
    throw StateError('$call');
  }
}

class _Writes implements AssistantWriteCallPort {
  AssistantWriteCallResult answer = const AssistantWriteCallDone({
    'data': {'id': 'R1', 'number': 'R0001', 'amount': 96},
  });
  final calls = <McpCall>[];

  @override
  Future<AssistantWriteCallResult> run(McpCall call) async {
    calls.add(call);
    return answer;
  }
}

class _Log implements AssistantWriteLog {
  final begun = <String>[];
  final finished = <String>[];

  @override
  Future<String> begin({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  }) async {
    begun.add('$tool $ids');
    return 'w1';
  }

  @override
  Future<void> finish(
    String writeId, {
    required String outcome,
    List<String> executedIds = const [],
    List<String> skippedIds = const [],
  }) async => finished.add('$outcome $executedIds');
}

class _App {
  _App({Map<String, Object?>? invoice, this.cannotCreate = const {}})
    : reads = _Reads(invoice: invoice);

  final _Reads reads;
  final writes = _Writes();
  final log = _Log();
  final refreshed = <AssistantDoc>[];
  var today = _today;
  Map<AssistantDoc, String> cannotCreate;

  late final service = AssistantWriteService(
    reads: reads,
    writes: writes,
    log: log,
    gates: () => AssistantWriteGates(
      cannotCreate: cannotCreate,
      canCreatePayment: true,
      maySendEmails: true,
      userId: 'u1',
    ),
    checks: (_, _) async => AssistantPlanChecks(
      mayEdit: (_) => true,
      filesEInvoices: false,
      isVerifactu: false,
    ),
    refresh: (doc, _) async => refreshed.add(doc),
    today: () => today,
  );

  Future<AssistantCardData> card(AssistantPendingWrite write) async =>
      AssistantCardData(
        recurring: await service.recurringPlanFor(write),
        date: today,
        create: const AssistantCreateDefaults(taxTiers: [('VAT', '20')]),
      );

  /// The card is drawn, [meanwhile], and it is approved.
  Future<AssistantWriteOutcome> approve(
    AssistantPendingWrite write, {
    void Function()? meanwhile,
    String? total = '96',
  }) async {
    final drawn = await card(write);
    meanwhile?.call();
    return service.run(write, card: drawn, expectedTotal: total);
  }
}

AssistantPendingWrite _write(String name, Map<String, Object?> input) =>
    AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: name,
      input: input,
      call: mapAssistantToolCall(
        name,
        input,
        phase: AssistantPhase.pitchWrites,
        today: _today,
      ),
      tainted: const {},
    );

AssistantPendingWrite _create([Map<String, Object?> more = const {}]) =>
    _write('create_recurring_invoice', {
      'client_id': 'C1',
      'line_items': [
        {'notes': 'Hosting', 'cost': 80, 'quantity': 1},
      ],
      'frequency': 'monthly',
      'first_send_date': '2027-01-01',
      ...more,
    });

AssistantPendingWrite _make([Map<String, Object?> more = const {}]) => _write(
  'make_invoice_recurring',
  {'invoice_id': 'I1', 'frequency': 'monthly', ...more},
);

/// All a run could use to start one, send one, or charge for one.
void _expectHarmless(McpCall call) {
  expect((call.tool, call.operation), ('recurring_invoices', 'store'));
  expect(call.query, isEmpty);
  expect(call.parameters, isEmpty);
  expect(call.data['auto_bill'], 'off');
  expect(call.data['remaining_cycles'], isNot(anyOf(0, isNull)));
  for (final key in const [
    'start',
    'send_now',
    'status_id',
    'auto_bill_enabled',
    'action',
  ]) {
    expect(call.data, isNot(contains(key)));
  }
}

void main() {
  group('a schedule', () {
    test('is the app\'s own frequencies, by name', () {
      expect(kAssistantFrequencies, {
        'daily': '1',
        'weekly': '2',
        'two_weeks': '3',
        'four_weeks': '4',
        'monthly': '5',
        'two_months': '6',
        'three_months': '7',
        'four_months': '8',
        'six_months': '9',
        'annually': '10',
        'two_years': '11',
        'three_years': '12',
      });
      expect(assistantFrequency('10'), 'annually');
      expect(assistantFrequency('13'), isNull);
    });

    test('every frequency is saved, and says what comes next', () {
      final next = {
        for (final name in kAssistantFrequencies.keys)
          name: () {
            final data = _create({'frequency': name}).call.data;
            expect(checkAssistantSchedule(data), isNull, reason: name);
            return AssistantSchedule.of(data).then(2).join(' ');
          }(),
      };
      expect(next, {
        'daily': '2027-01-02 2027-01-03',
        'weekly': '2027-01-08 2027-01-15',
        'two_weeks': '2027-01-15 2027-01-29',
        'four_weeks': '2027-01-29 2027-02-26',
        'monthly': '2027-02-01 2027-03-01',
        'two_months': '2027-03-01 2027-05-01',
        'three_months': '2027-04-01 2027-07-01',
        'four_months': '2027-05-01 2027-09-01',
        'six_months': '2027-07-01 2028-01-01',
        'annually': '2028-01-01 2029-01-01',
        'two_years': '2029-01-01 2031-01-01',
        'three_years': '2030-01-01 2033-01-01',
      });
    });

    test('is read back from what is sent', () {
      final data = _create({'count': 12, 'due_day': 31}).call.data;
      final s = AssistantSchedule.of(data);
      expect(
        (s.frequencyId, s.first, s.count, s.dueDay),
        (kRecurringFrequencyMonthly, const Date(2027, 1, 1), 12, 31),
      );
      expect(s.data, {
        'frequency_id': '5',
        'next_send_date': '2027-01-01',
        'remaining_cycles': 12,
        'due_date_days': '31',
        'auto_bill': 'off',
      });
      final endless = AssistantSchedule.of(_create().call.data);
      expect((endless.count, endless.dueDay), (null, null));
      expect(endless.data['remaining_cycles'], -1);
      expect(endless.data['due_date_days'], 'terms');
    });

    test(
      'what comes next stops where it ends, and shows the 31st drifting',
      () {
        List<String> then(String first, {int? count}) => [
          for (final d in AssistantSchedule(
            frequencyId: kRecurringFrequencyMonthly,
            first: Date.tryParse(first),
            count: count,
          ).then(2))
            d.toIso(),
        ];
        expect(then('2027-01-31'), ['2027-02-28', '2027-03-28']);
        expect(then('2027-01-01', count: 1), isEmpty);
        expect(then('2027-01-01', count: 2), ['2027-02-01']);
        expect(then('2027-01-01', count: 3), hasLength(2));
      },
    );

    test('a first day in the past goes back; today is fine', () {
      expect(
        () => _create({'first_send_date': '2026-12-06'}),
        throwsA(
          isA<AssistantToolRefusal>().having(
            (r) => r.message,
            'message',
            contains('in the past'),
          ),
        ),
      );
      expect(
        _create({'first_send_date': '2026-12-07'}).call.data['next_send_date'],
        '2026-12-07',
      );
      expect(
        () => _make({'first_send_date': '2026-12-06'}),
        throwsA(isA<AssistantToolRefusal>()),
      );
    });

    test('with no first day, one is a period after the invoice, or as many as '
        'it takes to be today or later', () {
      String first(String date, String frequency) => assistantFirstAfter(
        Date.tryParse(date)!,
        kAssistantFrequencies[frequency]!,
        _today,
      ).toIso();
      expect(first('2026-12-01', 'monthly'), '2027-01-01');
      expect(first('2026-11-07', 'monthly'), '2026-12-07');
      expect(first('2026-11-06', 'monthly'), '2027-01-06');
      expect(first('2026-12-01', 'weekly'), '2026-12-08');
      expect(first('2020-02-29', 'annually'), '2027-02-28');
      expect(first('2026-08-15', 'three_months'), '2027-02-15');
      // Told from the invoice's own day: no February in between moves it.
      expect(first('2026-01-31', 'monthly'), '2026-12-31');
      // One dated ahead.
      expect(first('2027-03-01', 'two_weeks'), '2027-03-15');
    });
  });

  group('a new recurring invoice', () {
    test('saves the draft its card showed, and nothing that could start it, '
        'send it or charge a card', () async {
      final app = _App();
      final out = await app.approve(_create({'count': 6, 'po_number': 'PO1'}));

      final call = app.writes.calls.single;
      _expectHarmless(call);
      expect(call.data, {
        'client_id': 'C1',
        'is_amount_discount': false,
        'line_items': [
          {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'type_id': '1'},
        ],
        'po_number': 'PO1',
        'date': '2026-12-07',
        // The client's default taxes, as the card showed them.
        'tax_name1': 'VAT',
        'tax_rate1': 20,
        'frequency_id': '5',
        'next_send_date': '2027-01-01',
        'remaining_cycles': 6,
        'due_date_days': 'terms',
        'auto_bill': 'off',
      });
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['R1']);
      expect(out.numbers, {'R1': 'R0001'});
      expect(out.modelText, contains('draft recurring invoice R1'));
      expect(out.modelText, contains('until the user presses Start'));
      expect(app.log.begun.single, 'create_recurring_invoice [C1]');
      expect(app.log.finished.single, 'done [R1]');
      await pumpEventQueue();
      expect(app.refreshed, [AssistantDoc.recurringInvoice]);
    });

    test('saved with another total, says so', () async {
      final out = await _App().approve(_create(), total: '80');
      expect((out.createdAmount, out.expectedAmount), ('96', '80'));
    });

    test(
      'whose first day passed while its card waited saves nothing',
      () async {
        final app = _App();
        final out = await app.approve(
          _create({'first_send_date': '2026-12-07'}),
          meanwhile: () => app.today = const Date(2026, 12, 8),
        );
        expect(out.reasonKey, 'assistant_recurring_past');
        expect(app.writes.calls, isEmpty);
        expect(app.log.begun, isEmpty);
      },
    );

    test('is refused where the user may not create them, or for a deleted '
        'client', () async {
      final app = _App(
        cannotCreate: {
          AssistantDoc.recurringInvoice: 'assistant_no_create_recurring',
        },
      );
      expect(
        app.service.blockedKey(_create()),
        'assistant_no_create_recurring',
      );
      var out = await app.approve(_create());
      expect(out.reasonKey, 'assistant_no_create_recurring');
      expect(out.modelText, contains('not allowed to create recurring'));

      app
        ..cannotCreate = const {}
        ..reads.clientDeleted = true;
      out = await app.approve(_create());
      expect(out.reasonKey, 'assistant_client_archived');
      expect(app.writes.calls, isEmpty);
    });

    test('knows the ones its client has already, and is not drawn where they '
        'can\'t be read', () async {
      final app = _App()
        ..reads.existing = [
          {'id': 'R9', 'number': 'R0009', 'frequency_id': '2'},
        ];
      final plan = (await app.service.recurringPlanFor(_create()))!;
      expect(plan.existing.single, (
        id: 'R9',
        number: 'R0009',
        frequencyId: '2',
      ));
      expect(
        app.reads.calls
            .singleWhere((c) => c.operation == 'index')
            .query['client_status'],
        'draft,active,paused',
      );

      app.reads.existing = null;
      expect(
        app.service.recurringPlanFor(_create()),
        throwsA(isA<AssistantReadFailed>()),
      );
    });
  });

  group('a lost answer', () {
    Map<String, Object?> draft(
      String id, {
      String user = 'u1',
      Object amount = 96,
      String client = 'C1',
    }) => {
      'id': id,
      'user_id': user,
      'client_id': client,
      'status_id': '1',
      'amount': amount,
    };

    for (final (what, write) in [('a new one', _create), ('one made', _make)]) {
      test('$what is settled by the one new draft of the user\'s and the '
          'card\'s total, and never sent again', () async {
        final app = _App(invoice: _invoice())
          ..writes.answer = const AssistantWriteCallUnknown()
          ..reads.drafts = [
            [draft('R0')],
            [draft('R0'), draft('R1'), draft('R2', user: 'u2')],
          ];
        final out = await app.approve(write());
        expect(out.status, AssistantWriteStatus.done);
        expect(out.recordIds, ['R1']);
        expect(out.modelText, contains('draft recurring invoice'));
        expect(app.writes.calls, hasLength(1));
      });

      test('$what that a colleague\'s, another total or nothing follows stays '
          'unknown', () async {
        for (final after in [
          <Map<String, Object?>>[],
          [draft('R1', user: 'u2')],
          [draft('R1', amount: 80)],
          [draft('R1'), draft('R2')],
        ]) {
          final app = _App(invoice: _invoice())
            ..writes.answer = const AssistantWriteCallUnknown()
            ..reads.drafts = [[], after];
          final out = await app.approve(write());
          expect(out.status, AssistantWriteStatus.unknown);
          expect(out.modelText, contains('recurring invoices'));
          expect(app.writes.calls, hasLength(1));
        }
      });

      test('$what the server named is it, if it is the client\'s', () async {
        for (final (client, status) in [
          ('C1', AssistantWriteStatus.done),
          ('C2', AssistantWriteStatus.unknown),
        ]) {
          final app = _App(invoice: _invoice())
            ..writes.answer = const AssistantWriteCallUnknown(entityId: 'R1')
            ..reads.shown = {'R1': draft('R1', client: client)};
          expect((await app.approve(write())).status, status);
          expect(app.writes.calls, hasLength(1));
        }
      });
    }
  });

  group('an invoice made recurring', () {
    test(
      'saves what its card showed: the invoice\'s own, on the schedule asked '
      'for',
      () async {
        final app = _App(invoice: _invoice());
        final out = await app.approve(
          _make({'frequency': 'annually', 'count': 3, 'due_day': 15}),
        );

        final call = app.writes.calls.single;
        _expectHarmless(call);
        expect(call.data, {
          'client_id': 'C1',
          'line_items': [
            {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'type_id': '1'},
          ],
          'public_notes': 'Thanks',
          'private_notes': 'Owner only',
          'is_amount_discount': false,
          'tax_name1': 'VAT',
          'tax_rate1': 20,
          'invitations': [
            {'client_contact_id': 'K1'},
          ],
          'date': '2026-12-07',
          'frequency_id': '10',
          // A year after the invoice's date.
          'next_send_date': '2027-12-01',
          'remaining_cycles': 3,
          'due_date_days': '15',
          'auto_bill': 'off',
        });
        expect(out.status, AssistantWriteStatus.done);
        // Logged for the invoice, which is only read.
        expect(app.log.begun.single, 'make_invoice_recurring [I1]');
        await pumpEventQueue();
        expect(app.refreshed, [AssistantDoc.recurringInvoice]);
      },
    );

    test('on a first day it was told, and the day the card showed whatever the '
        'day it is approved', () async {
      var app = _App(invoice: _invoice());
      await app.approve(_make({'first_send_date': '2027-03-31'}));
      expect(app.writes.calls.single.data['next_send_date'], '2027-03-31');

      // Read again two days on, the first day worked out then is another.
      app = _App(invoice: _invoice(date: '2026-11-09'));
      final out = await app.approve(
        _make(),
        meanwhile: () => app.today = const Date(2026, 12, 9),
      );
      expect(out.status, AssistantWriteStatus.done);
      expect(app.writes.calls.single.data['next_send_date'], '2026-12-09');

      app = _App(invoice: _invoice(date: '2026-11-09'));
      final late = await app.approve(
        _make(),
        meanwhile: () => app.today = const Date(2026, 12, 10),
      );
      expect(late.reasonKey, 'assistant_recurring_past');
      expect(app.writes.calls, isEmpty);
    });

    test('that changed, was deleted or is gone since is not saved', () async {
      for (final (now, reason) in [
        (
          _invoice(
            lines: [
              {'notes': 'Hosting', 'cost': 90, 'quantity': 1, 'type_id': '1'},
            ],
          ),
          'assistant_skip_changed',
        ),
        (_invoice(more: {'is_deleted': true}), 'assistant_skip_deleted'),
        (null, 'assistant_skip_not_found'),
      ]) {
        final app = _App(invoice: _invoice());
        final out = await app.approve(
          _make(),
          meanwhile: () => app.reads.invoice = now,
        );
        expect(out.reasonKey, reason);
        expect(app.writes.calls, isEmpty);
      }
    });

    test('is not saved from a card that couldn\'t say what', () async {
      final app = _App();
      final plan = (await app.service.recurringPlanFor(_make()))!;
      expect(plan.skipReasonKey, 'assistant_skip_not_found');
      expect((await app.approve(_make())).status, AssistantWriteStatus.notDone);

      app.reads.invoice = _invoice();
      final out = await app.service.run(_make(), card: null);
      expect(out.status, AssistantWriteStatus.notDone);
      expect(app.writes.calls, isEmpty);
    });

    test('needs the right to create one, checked again at the tap', () async {
      final app = _App(invoice: _invoice());
      final out = await app.approve(
        _make(),
        meanwhile: () => app.cannotCreate = {
          AssistantDoc.recurringInvoice: 'assistant_module_off',
        },
      );
      expect(app.service.blockedKey(_make()), 'assistant_module_off');
      expect(out.reasonKey, 'assistant_module_off');
      expect(app.writes.calls, isEmpty);
    });

    test('leaves out a late fee, which was that invoice\'s alone', () {
      final plan = planRecurring(
        _invoice(
          lines: [
            {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'type_id': '1'},
            {'notes': 'Late fee', 'cost': 15, 'quantity': 1, 'type_id': '5'},
          ],
        ),
        const AssistantSchedule(frequencyId: '5'),
        today: _today,
      );
      expect(plan.lineCount, 1);
      expect(plan.withoutFees, isNotNull, reason: 'its total is another');
    });

    test('leaves out an optional line, which the invoice doesn\'t bill', () {
      final plan = planRecurring(
        _invoice(
          lines: [
            {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'type_id': '1'},
            {
              'notes': 'Extra',
              'cost': 500,
              'quantity': 1,
              'type_id': '1',
              'is_optional': true,
            },
          ],
        ),
        const AssistantSchedule(frequencyId: '5'),
        today: _today,
      );
      expect(plan.lineCount, 1);
      // Not in the invoice's own total either.
      expect(plan.withoutFees, isNull);
    });

    test('leaves gateway fees out, as the server does, and says it has', () {
      final plan = planRecurring(
        _invoice(
          lines: [
            {'notes': 'Hosting', 'cost': 80, 'quantity': 1, 'type_id': '1'},
            {'notes': 'Fee due', 'cost': 2, 'quantity': 1, 'type_id': '3'},
            {'notes': 'Fee paid', 'cost': 3, 'quantity': 1, 'type_id': '4'},
          ],
        ),
        const AssistantSchedule(frequencyId: '5'),
        today: _today,
      );
      expect(plan.lineCount, 1);
      expect((plan.withoutFees!['line_items']! as List).single, {
        'notes': 'Hosting',
        'cost': 80,
        'quantity': 1,
        'type_id': '1',
      });
      expect(
        planRecurring(
          _invoice(),
          const AssistantSchedule(frequencyId: '5'),
          today: _today,
        ).withoutFees,
        isNull,
      );
    });

    test('sends only a copy\'s keys, whatever the invoice holds', () {
      final plan = planRecurring(
        _invoice(
          more: {
            'number': '0042',
            'partial': 10,
            'subscription_id': 'S1',
            'project_id': 'P1',
            'recurring_id': 'R9',
            'auto_bill': 'always',
            'frequency_id': '2',
            'remaining_cycles': 0,
            'start': 'true',
            'e_invoice': {'x': 1},
          },
          lines: [
            {
              'notes': 'Work',
              'cost': 80,
              'quantity': 1,
              'type_id': '2',
              'task_id': 'T1',
            },
          ],
        ),
        const AssistantSchedule(frequencyId: '5'),
        today: _today,
      );
      final call = plan.callOn(_today);
      _expectHarmless(call);
      expect(call.data['frequency_id'], '5');
      expect(
        call.data.keys.toSet().difference({
          ...kAssistantCloneKeys,
          ...kAssistantScheduleKeys,
          'date',
        }),
        isEmpty,
      );
      expect(
        (call.data['line_items']! as List).single,
        isNot(contains('task_id')),
      );
      expect(checkMcpFloor(call, tool: 'make_invoice_recurring'), isNull);
      // What it reads is never a new one's to send, nor the other way round.
      expect(checkMcpFloor(call, tool: 'create_recurring_invoice'), isNotNull);
      expect(checkMcpFloor(call, tool: 'clone_invoice'), isNotNull);
    });
  });

  group('an archived client', () {
    for (final (what, write) in [('a new one', _create), ('one made', _make)]) {
      test('$what is blocked: nothing is ever made for one', () async {
        final app = _App(invoice: _invoice())..reads.clientArchived = true;
        final plan = (await app.service.recurringPlanFor(write()))!;
        expect(plan.clientArchived, isTrue);
        expect(plan.blockedKey, 'assistant_recurring_client_archived');

        // And at the tap, archived since.
        app.reads.clientArchived = false;
        final out = await app.approve(
          write(),
          meanwhile: () => app.reads.clientArchived = true,
        );
        expect(out.reasonKey, 'assistant_recurring_client_archived');
        expect(out.modelText, contains('restore_records'));
        expect(app.writes.calls, isEmpty);
      });
    }

    test('a deleted one is said to be deleted', () async {
      final app = _App()..reads.clientDeleted = true;
      final plan = (await app.service.recurringPlanFor(_create()))!;
      expect(plan.clientArchived, isFalse);
      expect(plan.blockedKey, isNull);
    });
  });

  group('who is emailed', () {
    Map<String, Object?> contact(
      String id, {
      String email = 'a@acme.com',
      bool send = true,
      bool cc = false,
      bool locked = false,
    }) => {
      'id': id,
      'email': email,
      'send_email': send,
      'cc_only': cc,
      'is_locked': locked,
    };

    test('a new one\'s contacts who get emails and have one', () async {
      for (final (contacts, emails) in [
        ([contact('K1')], true),
        ([contact('K1', email: '')], false),
        ([contact('K1', locked: true)], false),
        (<Map<String, Object?>>[], false),
        // The one invited has none; the other isn't invited.
        ([contact('K1', email: ''), contact('K2', send: false)], false),
        ([contact('K1', email: ''), contact('K2', cc: true)], false),
        ([contact('K1', email: ''), contact('K2')], true),
      ]) {
        final app = _App()..reads.contacts = contacts;
        final plan = (await app.service.recurringPlanFor(_create()))!;
        expect(plan.emailsSomeone, emails, reason: '$contacts');
      }
    });

    test('one made\'s are the invoice\'s own', () async {
      // It was for K1.
      for (final (contacts, emails) in [
        ([contact('K1'), contact('K2', email: '')], true),
        ([contact('K1', send: false)], true),
        ([contact('K1', email: ''), contact('K2')], false),
      ]) {
        final app = _App(invoice: _invoice())..reads.contacts = contacts;
        final plan = (await app.service.recurringPlanFor(_make()))!;
        expect(plan.emailsSomeone, emails, reason: '$contacts');
      }
    });
  });

  test('the time of day invoices are sent can date them another day', () {
    const west = Duration(hours: -5);
    const east = Duration(hours: 9);
    for (final (sendTime, offset, shift) in <(Object?, Duration?, int)>[
      // Just before midnight: the hourly run makes it just after.
      (24, west, 1),
      ('24', east, 1),
      (24, null, 1),
      // Midnight in London: still the evening before to the west.
      (0, west, -1),
      ('', west, -1),
      (0, east, 0),
      (0, Duration.zero, 0),
      (0, null, 0),
      // The server's own default is the morning.
      (6, west, 0),
      (null, west, 0),
    ]) {
      expect(
        assistantSendShift(sendTime, offset),
        shift,
        reason: '$sendTime $offset',
      );
    }
  });

  test('is no archive\'s: one that ran would bill again once restored', () {
    expect(AssistantDoc.recurringInvoice.isArchivable, isFalse);
    expect(
      [
        for (final doc in AssistantDoc.values)
          if (!doc.isArchivable) doc,
      ],
      [AssistantDoc.recurringInvoice],
    );
  });
}
