import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

Map<String, Object?> _invoice(String id, {int status = 2}) => {
  'id': id,
  'number': 'N-$id',
  'client_id': 'c1',
  'status_id': status,
  'amount': '100',
  'balance': '100',
  'is_deleted': false,
};

/// Answers `show` reads from [records], which a test can change between
/// reads (the server's state after a write).
class _Reads implements AssistantToolPort {
  _Reads(this.records, {this.unreadable = const {}});
  final Map<String, Map<String, Object?>> records;

  /// The client's draft invoice ids an index read lists, in turn (the last
  /// repeats).
  List<List<String>> drafts = const [[]];

  /// What a listed draft reads as, beyond the user's own of 10.
  Map<String, Map<String, Object?>> draftRows = const {};
  var _draftReads = 0;

  /// Ids whose read fails for a reason other than not existing.
  final Set<String> unreadable;

  /// Ids whose read throws through the port (an app too old, a session
  /// ended), as `McpToolPort` lets those through.
  Set<String> throwing = const {};

  /// Ids the user may not see.
  Set<String> denied = const {};
  final calls = <McpCall>[];

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    calls.add(call);
    if (call.operation == 'index') {
      final ids = drafts[_draftReads.clamp(0, drafts.length - 1)];
      _draftReads++;
      return AssistantToolSucceeded({
        'data': [
          for (final id in ids)
            {
              'id': id,
              'status_id': 1,
              'user_id': 'u1',
              'amount': 10,
              ...?draftRows[id],
            },
        ],
      });
    }
    final id = call.parameters.values.single;
    if (throwing.contains(id)) throw StateError('client too old');
    if (denied.contains(id)) {
      return const AssistantToolFailed('Not allowed.', denied: true);
    }
    if (unreadable.contains(id)) {
      return const AssistantToolFailed('The server could not be reached.');
    }
    final record = records[id];
    return record == null
        ? const AssistantToolFailed('No such record.')
        : AssistantToolSucceeded({'data': record});
  }
}

class _Writes implements AssistantWriteCallPort {
  _Writes(this.answer);
  final AssistantWriteCallResult Function(McpCall) answer;
  final calls = <McpCall>[];

  @override
  Future<AssistantWriteCallResult> run(McpCall call) async {
    calls.add(call);
    return answer(call);
  }
}

class _Log implements AssistantWriteLog {
  _Log({this.refuse});
  final String? refuse;
  final begun = <List<String>>[];
  final hashes = <String>[];
  final finished = <(String, List<String>, List<String>)>[];

  @override
  Future<String> begin({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  }) async {
    if (refuse != null) throw AssistantWriteLogRefused(refuse!);
    begun.add(ids);
    hashes.add(argsHash);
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

const _allowed = AssistantWriteGates(
  canCreatePayment: true,
  maySendEmails: true,
  userId: 'u1',
);

AssistantPendingWrite _markPaid(List<String> ids) => AssistantPendingWrite(
  toolUseId: 'tu_1',
  name: 'mark_invoices_paid',
  call: mapAssistantToolCall('mark_invoices_paid', {
    'invoice_ids': ids,
  }, phase: AssistantPhase.pitchWrites),
  tainted: const {},
);

AssistantPendingWrite _create() => AssistantPendingWrite(
  toolUseId: 'tu_1',
  name: 'create_invoice',
  call: mapAssistantToolCall('create_invoice', {
    'client_id': 'c1',
    'line_items': [
      {'notes': 'Work', 'cost': 10, 'quantity': 1},
    ],
  }, phase: AssistantPhase.pitchWrites),
  tainted: const {},
);

({
  AssistantWriteService service,
  _Writes writes,
  _Log log,
  List<Object> refreshed,
  List<AssistantDoc> docs,
})
_service({
  required _Reads reads,
  required AssistantWriteCallResult Function(McpCall) answer,
  _Log? log,
  AssistantWriteGates gates = _allowed,
  bool Function(AssistantDocFacts)? mayEdit,
  Future<void> Function(AssistantWriteOutcome)? refresh,
  Future<Set<String>> Function(Set<String>)? markPaidReceipts,
}) {
  final writes = _Writes(answer);
  final theLog = log ?? _Log();
  final refreshed = <Object>[];
  final docs = <AssistantDoc>[];
  return (
    service: AssistantWriteService(
      reads: reads,
      writes: writes,
      log: theLog,
      gates: () => gates,
      checks: (_, _) async => AssistantPlanChecks(
        mayEdit: mayEdit ?? (_) => true,
        filesEInvoices: false,
        isVerifactu: false,
      ),
      refresh: (doc, o) async {
        refreshed.add(o);
        docs.add(doc);
        await refresh?.call(o);
      },
      today: () => const Date(2026, 12, 4),
      markPaidReceipts: markPaidReceipts,
    ),
    writes: writes,
    log: theLog,
    refreshed: refreshed,
    docs: docs,
  );
}

/// The card the user approved: the plan read now, with only [ids] going
/// ahead.
Future<AssistantCardData> _approved(
  AssistantWriteService service,
  AssistantPendingWrite write,
  List<String> ids,
) async {
  final plan = (await service.planFor(write))!;
  return AssistantCardData(
    plan: AssistantBulkPlan(
      plan.kind,
      [
        for (final r in plan.rows)
          r.isSent && ids.contains(r.record.id)
              ? r
              : AssistantPlanRow(
                  r.record,
                  skipReasonKey:
                      r.skipReasonKey ?? 'assistant_skip_not_approved',
                ),
      ],
      missing: plan.missing,
      contacts: plan.contacts,
    ),
  );
}

void main() {
  group('mark paid', () {
    test('sends only what still passes, and reports a silent skip', () async {
      final reads = _Reads({
        'A': _invoice('A'),
        'B': _invoice('B'),
        'P': _invoice('P', status: 4),
      });
      final s = _service(
        reads: reads,
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('A', status: 4), _invoice('B')],
        }),
      );

      final out = await s.service.run(
        _markPaid(['A', 'B', 'P']),
        card: await _approved(s.service, _markPaid(['A', 'B', 'P']), [
          'A',
          'B',
        ]),
      );

      expect(s.log.begun.single, ['A', 'B']);
      expect(s.writes.calls.single.data['ids'], ['A', 'B']);
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['A']);
      expect(out.skipped, {
        'P': 'assistant_skip_paid',
        'B': 'assistant_skip_no_permission',
      });
      expect(out.modelText, contains('Marked paid: N-A.'));
      expect(s.log.finished.single.$1, 'done');
      expect(s.refreshed, hasLength(1));
    });

    test('nothing left to do sends and logs nothing', () async {
      final s = _service(
        reads: _Reads({'P': _invoice('P', status: 4)}),
        answer: (_) => throw StateError('must not run'),
      );

      final out = await s.service.run(
        _markPaid(['P']),
        card: await _approved(s.service, _markPaid(['P']), []),
      );

      expect(out.status, AssistantWriteStatus.notDone);
      expect(out.reasonKey, 'assistant_nothing_left');
      expect(s.log.begun, isEmpty);
      expect(s.writes.calls, isEmpty);
    });

    test('a write the server turned off is never sent', () async {
      final s = _service(
        reads: _Reads({'A': _invoice('A')}),
        answer: (_) => throw StateError('must not run'),
        log: _Log(refuse: 'write_disabled'),
      );

      final out = await s.service.run(
        _markPaid(['A']),
        card: await _approved(s.service, _markPaid(['A']), ['A']),
      );

      expect(out.reasonKey, 'assistant_action_off');
      expect(s.writes.calls, isEmpty);
    });

    test('without create_payment nothing is read or sent', () async {
      final reads = _Reads({'A': _invoice('A')});
      final s = _service(
        reads: reads,
        answer: (_) => throw StateError('must not run'),
        gates: const AssistantWriteGates(
          canCreatePayment: false,
          maySendEmails: true,
        ),
      );

      final card = await _approved(s.service, _markPaid(['A']), ['A']);
      reads.calls.clear();

      final out = await s.service.run(_markPaid(['A']), card: card);

      expect(out.reasonKey, 'assistant_skip_no_permission');
      expect(reads.calls, isEmpty);
    });

    test('a lost answer is settled by reading again', () async {
      final records = {'A': _invoice('A')};
      final s = _service(
        reads: _Reads(records),
        answer: (_) {
          records['A'] = _invoice('A', status: 4);
          return const AssistantWriteCallUnknown();
        },
      );

      final out = await s.service.run(
        _markPaid(['A']),
        card: await _approved(s.service, _markPaid(['A']), ['A']),
      );

      expect(out.status, AssistantWriteStatus.done);
      expect(s.writes.calls, hasLength(1));
    });

    test('a lost answer the re-read cannot confirm stays unknown and is '
        'never retried', () async {
      final s = _service(
        reads: _Reads({'A': _invoice('A')}),
        answer: (_) => const AssistantWriteCallUnknown(),
      );

      final out = await s.service.run(
        _markPaid(['A']),
        card: await _approved(s.service, _markPaid(['A']), ['A']),
      );

      expect(out.status, AssistantWriteStatus.unknown);
      expect(s.writes.calls, hasLength(1));
      expect(s.log.finished.single.$1, 'unknown');
    });

    test('an error after the call is unknown, before it is not done', () async {
      final after = _service(
        reads: _Reads({'A': _invoice('A')}),
        answer: (_) => throw StateError('socket'),
      );
      expect(
        (await after.service.run(
          _markPaid(['A']),
          card: await _approved(after.service, _markPaid(['A']), ['A']),
        )).status,
        AssistantWriteStatus.unknown,
      );

      // The card was read; the checks fail at tap time.
      final card = await _approved(after.service, _markPaid(['A']), ['A']);
      final before = _service(
        reads: _Reads({'A': _invoice('A')}),
        answer: (_) => const AssistantWriteCallDone(null),
        mayEdit: (_) => throw StateError('checks'),
      );
      final out = await before.service.run(_markPaid(['A']), card: card);
      expect(out.status, AssistantWriteStatus.notDone);
      expect(before.writes.calls, isEmpty);
    });
  });

  group('only what the card showed', () {
    test('an invoice the approved card skipped is not sent, even when it '
        'passes now', () async {
      final s = _service(
        reads: _Reads({'A': _invoice('A'), 'B': _invoice('B')}),
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('A', status: 4), _invoice('B')],
        }),
      );

      final out = await s.service.run(
        _markPaid(['A', 'B']),
        card: await _approved(s.service, _markPaid(['A', 'B']), ['A']),
      );

      expect(s.writes.calls.single.data['ids'], ['A']);
      expect(out.skipped, {'B': 'assistant_skip_not_approved'});
    });

    test('a card whose invoices were never read sends nothing', () async {
      final s = _service(
        reads: _Reads({'A': _invoice('A')}),
        answer: (_) => throw StateError('must not run'),
      );

      final out = await s.service.run(_markPaid(['A']));

      expect(out.reasonKey, 'assistant_read_failed');
      expect(s.writes.calls, isEmpty);
    });

    test(
      'a failed read stops the change; it is never taken as deleted',
      () async {
        // The card was read while both invoices could be.
        final readable = _service(
          reads: _Reads({'A': _invoice('A'), 'B': _invoice('B')}),
          answer: (_) => throw StateError('must not run'),
        );
        final card = await _approved(readable.service, _markPaid(['A', 'B']), [
          'A',
          'B',
        ]);
        final s = _service(
          reads: _Reads({'A': _invoice('A')}, unreadable: {'B'}),
          answer: (_) => throw StateError('must not run'),
        );

        final out = await s.service.run(_markPaid(['A', 'B']), card: card);

        expect(out.reasonKey, 'assistant_read_failed');
        expect(s.log.begun, isEmpty);
      },
    );

    test('an invoice past the answer\'s first page is read again, not '
        'called skipped', () async {
      final records = {'A': _invoice('A'), 'B': _invoice('B')};
      final s = _service(
        reads: _Reads(records),
        answer: (_) {
          records['B'] = _invoice('B', status: 4);
          return AssistantWriteCallDone({
            'data': [_invoice('A', status: 4)],
          });
        },
      );

      final out = await s.service.run(
        _markPaid(['A', 'B']),
        card: await _approved(s.service, _markPaid(['A', 'B']), ['A', 'B']),
      );

      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['A', 'B']);
      expect(out.skipped, isEmpty);
    });

    test('a refusal carries the server\'s own words', () async {
      final s = _service(
        reads: _Reads({'A': _invoice('A')}),
        answer: (_) => const AssistantWriteCallFailed(
          'This invoice cannot be marked as paid',
          status: 422,
        ),
      );

      final out = await s.service.run(
        _markPaid(['A']),
        card: await _approved(s.service, _markPaid(['A']), ['A']),
      );

      expect(out.status, AssistantWriteStatus.notDone);
      expect(out.serverMessage, 'This invoice cannot be marked as paid');
      expect(s.log.finished.single.$1, 'failed');
    });
  });

  test('an email reads the clients\' contacts fresh, and skips an invoice '
      'with nobody to send to', () async {
    Map<String, Object?> invited(String id, String contact) => {
      ..._invoice(id),
      'invitations': [
        {'client_contact_id': contact},
      ],
    };
    final reads = _Reads({
      'A': invited('A', 'k1'),
      'B': invited('B', 'k2'),
      'c1': {
        'id': 'c1',
        'contacts': [
          {'id': 'k1', 'email': 'jane@acme.com', 'is_locked': false},
          {'id': 'k2', 'email': '', 'is_locked': false},
        ],
      },
    });
    final s = _service(
      reads: reads,
      answer: (_) => AssistantWriteCallDone({
        'data': [_invoice('A')],
      }),
    );
    final write = AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: 'email_invoices',
      call: mapAssistantToolCall('email_invoices', {
        'invoice_ids': ['A', 'B'],
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    );

    final plan = await s.service.planFor(write);
    expect(plan!.sendIds, ['A']);
    expect(plan.rows.last.skipReasonKey, 'assistant_skip_no_contact');
    expect(
      reads.calls.where((c) => c.tool == 'clients').map((c) => c.operation),
      ['show'],
    );
  });

  test('a lost answer never says a draft was emailed: that it reads sent '
      'shows only that it was marked so', () async {
    Map<String, Object?> draft(int status) => {
      ..._invoice('A', status: status),
      'invitations': [
        {'client_contact_id': 'k1'},
      ],
    };
    final records = {
      'A': draft(1),
      'c1': <String, Object?>{
        'id': 'c1',
        'contacts': [
          {'id': 'k1', 'email': 'jane@acme.com'},
        ],
      },
    };
    final s = _service(
      reads: _Reads(records),
      answer: (_) {
        records['A'] = draft(2);
        return const AssistantWriteCallUnknown();
      },
    );
    final write = AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: 'email_invoices',
      call: mapAssistantToolCall('email_invoices', {
        'invoice_ids': ['A'],
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    );

    final out = await s.service.run(
      write,
      card: AssistantCardData(plan: await s.service.planFor(write)),
    );

    expect(out.status, AssistantWriteStatus.unknown);
    expect((out.recordIds, out.unknownIds).toString(), '([], [A])');
    expect(out.modelText, contains('do not retry'));
    expect(
      out.modelText,
      contains('A sent status does not show that the email went.'),
    );
  });

  group('mark paid, and the receipt it emails', () {
    test('a client whose receipts were turned on since the card was drawn is '
        'left out', () async {
      final receipts = <String>{};
      Map<String, Object?> of(String id, String client, {int status = 2}) => {
        ..._invoice(id, status: status),
        'client_id': client,
      };
      final s = _service(
        reads: _Reads({
          'A': of('A', 'c1'),
          'B': of('B', 'c2'),
          'C': of('C', 'c3'),
        }),
        answer: (_) => AssistantWriteCallDone({
          'data': [of('A', 'c1', status: 4), of('C', 'c3', status: 4)],
        }),
        markPaidReceipts: (ids) async => ids.intersection(receipts),
      );
      final write = _markPaid(['A', 'B', 'C']);
      final card = AssistantCardData(
        plan: await s.service.planFor(write),
        // What the card said: the first client is emailed, and the third
        // may be.
        receiptClientIds: const {'c1', 'c3'},
      );
      receipts.addAll({'c1', 'c2'});

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls.single.data['ids'], ['A', 'C']);
      expect(out.skipped, {'B': 'assistant_skip_changed'});
    });
  });

  group('mark sent', () {
    AssistantPendingWrite markSent(List<String> ids) => AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: 'mark_invoices_sent',
      call: mapAssistantToolCall('mark_invoices_sent', {
        'invoice_ids': ids,
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    );
    Map<String, Object?> draft(String id) => {
      ..._invoice(id, status: 1),
      'number': '',
      'balance': '0',
    };

    test('sends only the drafts, as mark_sent, and names each by the number '
        'it got', () async {
      final data = <String, Map<String, Object?>>{
        'D': draft('D'),
        'S': _invoice('S'),
      };
      final s = _service(
        reads: _Reads(data),
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('D')],
        }),
        // No payments, no email: neither gate is asked.
        gates: const AssistantWriteGates(
          cannotCreate: {
            AssistantDoc.invoice: 'assistant_no_create_permission',
          },
          canCreatePayment: false,
          maySendEmails: false,
        ),
      );
      final write = markSent(['D', 'S']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      expect(card.plan!.sendIds, ['D']);

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls.single.data, {
        'action': 'mark_sent',
        'ids': ['D'],
      });
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['D']);
      expect(out.numbers, {'D': 'N-D'});
      expect(out.skipped, {'S': 'assistant_skip_already_sent'});
      expect(
        out.modelText,
        'Marked sent (no email): N-D. Not done: N-S (already sent; only a '
        'draft is marked sent).',
      );
    });

    test('a lost answer is settled by reading the invoices back', () async {
      final data = <String, Map<String, Object?>>{'D': draft('D')};
      final s = _service(
        reads: _Reads(data),
        answer: (_) {
          // The server made the change; its answer never came.
          data['D'] = _invoice('D');
          return const AssistantWriteCallUnknown();
        },
      );
      final write = markSent(['D']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      final out = await s.service.run(write, card: card);
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['D']);
      expect(s.writes.calls, hasLength(1));
    });

    test('a lost answer that left a draft unchanged stays unknown, named by '
        'its id while it has no number', () async {
      final s = _service(
        reads: _Reads({'D': draft('D')}),
        answer: (_) => const AssistantWriteCallUnknown(),
      );
      final write = markSent(['D']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      final out = await s.service.run(write, card: card);
      expect(out.status, AssistantWriteStatus.unknown);
      expect(out.unknownIds, ['D']);
      expect(out.numbers, isEmpty);
      expect(out.modelText, contains('check): D.'));
    });

    test('an invoice sent since the card was approved is left out', () async {
      final data = <String, Map<String, Object?>>{'D': draft('D')};
      final s = _service(
        reads: _Reads(data),
        answer: (_) => const AssistantWriteCallDone({}),
      );
      final write = markSent(['D']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      data['D'] = _invoice('D');

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls, isEmpty);
      expect(out.status, AssistantWriteStatus.notDone);
      expect(out.skipped, {'D': 'assistant_skip_already_sent'});
    });

    test('a mark sent under another tool\'s name is never sent', () async {
      final s = _service(
        reads: _Reads({'D': draft('D')}),
        answer: (_) => const AssistantWriteCallDone({}),
      );
      final wrong = AssistantPendingWrite(
        toolUseId: 'tu_2',
        name: 'mark_invoices_sent',
        call: _markPaid(['D']).call,
        tainted: const {},
      );
      final card = AssistantCardData(plan: await s.service.planFor(wrong));
      final out = await s.service.run(wrong, card: card);
      expect(out.status, AssistantWriteStatus.notDone);
      expect(s.writes.calls, isEmpty);
      expect(s.log.begun, isEmpty);
    });
  });

  group('send reminders', () {
    Map<String, Object?> sent(String id, {String? r1, String? r2}) => {
      ..._invoice(id),
      'due_date': '2026-11-01',
      'reminder1_sent': r1 ?? '',
      'reminder2_sent': r2 ?? '',
      'invitations': [
        {'client_contact_id': 'k1'},
      ],
    };
    Map<String, Map<String, Object?>> records() => {
      'A': sent('A', r1: '2026-11-08'),
      'B': sent('B', r1: '2026-11-08', r2: '2026-11-15'),
      'c1': {
        'id': 'c1',
        'contacts': [
          {'id': 'k1', 'email': 'jane@acme.com', 'is_locked': false},
        ],
      },
    };
    AssistantPendingWrite remind(List<String> ids, {int? level}) =>
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'send_invoice_reminders',
          call: mapAssistantToolCall('send_invoice_reminders', {
            'invoice_ids': ids,
            'reminder': ?level,
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        );

    test('sends the level the card picked, the lowest its invoices are due, '
        'to every invoice', () async {
      final s = _service(
        reads: _Reads(records()),
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('A'), _invoice('B')],
        }),
      );
      final write = remind(['A', 'B']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      expect(card.plan!.reminderLevel, 2);

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls.single.data, {
        'action': 'email',
        'ids': ['A', 'B'],
        'email_type': 'reminder2',
      });
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['A', 'B']);
      expect(out.modelText, 'Sent the second reminder for: N-A, N-B.');
    });

    test('a level the user named is sent as named', () async {
      final s = _service(
        reads: _Reads(records()),
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('A')],
        }),
      );
      final write = remind(['A'], level: 1);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      await s.service.run(write, card: card);
      expect(s.writes.calls.single.data['email_type'], 'reminder1');
    });

    test('the approved card\'s level is sent even when the read at the tap '
        'would pick another', () async {
      final data = records();
      final s = _service(
        reads: _Reads(data),
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('B')],
        }),
      );
      final write = remind(['A', 'B']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      // The schedule's own run sent A its second reminder since.
      data['A'] = sent('A', r1: '2026-11-08', r2: '2026-12-04');

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls.single.data['ids'], ['B']);
      expect(s.writes.calls.single.data['email_type'], 'reminder2');
      expect(out.skipped, {'A': 'assistant_skip_changed'});
    });

    test('is refused where emails are off', () async {
      final s = _service(
        reads: _Reads(records()),
        gates: const AssistantWriteGates(
          canCreatePayment: true,
          maySendEmails: false,
        ),
        answer: (_) => const AssistantWriteCallDone({}),
      );
      final write = remind(['A']);
      final card = AssistantCardData(plan: await s.service.planFor(write));
      final out = await s.service.run(write, card: card);
      expect(out.reasonKey, 'assistant_emails_disabled');
      expect(s.writes.calls, isEmpty);
    });

    test('a call that is not the tool\'s own is never sent', () async {
      final s = _service(
        reads: _Reads(records()),
        answer: (_) => const AssistantWriteCallDone({}),
      );
      // A reminder's call under the invoice-email tool's name.
      final wrong = AssistantPendingWrite(
        toolUseId: 'tu_2',
        name: 'email_invoices',
        call: remind(['A'], level: 2).call,
        tainted: const {},
      );
      final card = AssistantCardData(plan: await s.service.planFor(wrong));
      final out = await s.service.run(wrong, card: card);
      expect(out.status, AssistantWriteStatus.notDone);
      expect(s.writes.calls, isEmpty);
      expect(s.log.begun, isEmpty);
    });
  });

  test(
    'an invoice that changed after the card was approved is not sent',
    () async {
      final records = {'A': _invoice('A'), 'B': _invoice('B')};
      final s = _service(
        reads: _Reads(records),
        answer: (_) => AssistantWriteCallDone({
          'data': [_invoice('A', status: 4)],
        }),
      );
      final write = _markPaid(['A', 'B']);
      final card = await _approved(s.service, write, ['A', 'B']);
      // B's balance changes between the card and the tap.
      records['B'] = {..._invoice('B'), 'balance': '40'};

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls.single.data['ids'], ['A']);
      expect(out.skipped, {'B': 'assistant_skip_changed'});
    },
  );

  test(
    'a draft set to auto-bill after the card was approved is not sent',
    () async {
      final records = {'A': _invoice('A', status: 1)};
      final s = _service(
        reads: _Reads(records),
        answer: (_) => const AssistantWriteCallDone({}),
      );
      final write = AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'mark_invoices_sent',
        call: mapAssistantToolCall('mark_invoices_sent', {
          'invoice_ids': ['A'],
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      );
      final card = AssistantCardData(plan: await s.service.planFor(write));
      records['A'] = {..._invoice('A', status: 1), 'auto_bill_enabled': true};

      final out = await s.service.run(write, card: card);

      expect(s.writes.calls, isEmpty);
      expect(out.skipped, {'A': 'assistant_skip_changed'});
    },
  );

  group('create invoice', () {
    test(
      'an archived client can be invoiced; a deleted one is refused',
      () async {
        final archived = _service(
          reads: _Reads({
            'c1': {'id': 'c1', 'archived_at': 1700000000, 'is_deleted': false},
          }),
          answer: (_) => const AssistantWriteCallDone({
            'data': {'id': 'NEW', 'amount': 10},
          }),
        );
        expect(
          (await archived.service.run(_create())).status,
          AssistantWriteStatus.done,
        );

        final deleted = _service(
          reads: _Reads({
            'c1': {'id': 'c1', 'is_deleted': true},
          }),
          answer: (_) => throw StateError('must not run'),
        );
        final out = await deleted.service.run(_create());
        expect(out.reasonKey, 'assistant_client_archived');
        expect(deleted.log.begun, isEmpty);
      },
    );

    test('a client that could not be read is not called archived', () async {
      final s = _service(
        reads: _Reads(const {}, unreadable: {'c1'}),
        answer: (_) => throw StateError('must not run'),
      );
      final out = await s.service.run(_create());
      expect(out.reasonKey, 'assistant_client_unread');
    });

    test('a create sends the default taxes the card showed, and reports a '
        'saved total that differs', () async {
      final s = _service(
        reads: _Reads({
          'c1': {'id': 'c1', 'is_deleted': false},
        }),
        answer: (_) => const AssistantWriteCallDone({
          'data': {'id': 'NEW', 'amount': 12},
        }),
      );

      final out = await s.service.run(
        _create(),
        card: const AssistantCardData(
          create: AssistantCreateDefaults(taxTiers: [('VAT', '20')]),
        ),
        expectedTotal: '10',
      );

      expect(s.writes.calls.single.data['tax_name1'], 'VAT');
      expect(s.writes.calls.single.data['tax_rate1'], 20);
      expect(out.createdAmount, '12');
      expect(out.expectedAmount, '10');
    });

    test('a create sends the day its card showed, unless the user gave one, '
        'and hashes it', () async {
      Future<(McpCall, String)> sent(
        AssistantPendingWrite write, {
        Date? date = const Date(2026, 12, 3),
      }) async {
        final log = _Log();
        final s = _service(
          reads: _Reads({
            'c1': {'id': 'c1', 'is_deleted': false},
          }),
          answer: (_) => const AssistantWriteCallDone({
            'data': {'id': 'NEW'},
          }),
          log: log,
        );
        final out = await s.service.run(
          write,
          card: AssistantCardData(date: date),
        );
        expect(out.status, AssistantWriteStatus.done);
        return (s.writes.calls.single, log.hashes.single);
      }

      // The runner's own day is the 4th.
      final (first, hash) = await sent(_create());
      expect(first.data['date'], '2026-12-03');
      final (_, other) = await sent(_create(), date: const Date(2026, 12, 2));
      expect(hash, isNot(other));

      final (own, _) = await sent(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'create_invoice',
          call: mapAssistantToolCall('create_invoice', {
            'client_id': 'c1',
            'date': '2026-11-20',
            'line_items': [
              {'notes': 'Work', 'cost': 10, 'quantity': 1},
            ],
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      );
      expect(own.data['date'], '2026-11-20');
    });

    test('creates the draft and names it', () async {
      final s = _service(
        reads: _Reads({
          'c1': {'id': 'c1', 'archived_at': 0, 'is_deleted': false},
        }),
        answer: (_) => const AssistantWriteCallDone({
          'data': {'id': 'NEW', 'number': ''},
        }),
      );

      final out = await s.service.run(_create());

      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['NEW']);
      expect(s.log.finished.single.$2, ['NEW']);
      expect(s.refreshed, hasLength(1));
      expect(s.docs, [AssistantDoc.invoice]);
    });

    test(
      'a lost answer is settled by the one new draft the client has',
      () async {
        final reads =
            _Reads({
                'c1': {'id': 'c1', 'is_deleted': false},
              })
              ..drafts = [
                ['OLD'],
                ['NEW', 'OLD'],
              ];
        final s = _service(
          reads: reads,
          answer: (_) => const AssistantWriteCallUnknown(),
        );

        final out = await s.service.run(_create(), expectedTotal: '10');

        expect(out.status, AssistantWriteStatus.done);
        expect(out.recordIds, ['NEW']);
        expect(s.log.finished.single.$2, ['NEW']);
        // Only the client's drafts, through the same checked port.
        final index = reads.calls.where((c) => c.operation == 'index').first;
        expect(index.query['client_id'], 'c1');
        expect(index.query['client_status'], 'draft');
      },
    );

    test('a lost answer with no new draft, or two, stays unknown', () async {
      for (final after in [
        ['OLD'],
        ['A', 'B', 'OLD'],
      ]) {
        final reads =
            _Reads({
                'c1': {'id': 'c1', 'is_deleted': false},
              })
              ..drafts = [
                ['OLD'],
                after,
              ];
        final s = _service(
          reads: reads,
          answer: (_) => const AssistantWriteCallUnknown(),
        );
        final out = await s.service.run(_create(), expectedTotal: '10');
        expect(out.status, AssistantWriteStatus.unknown);
        expect(out.reasonKey, 'assistant_unknown_create');
        expect(out.recordIds, isEmpty);
      }
    });

    test('a lost answer is never settled by a draft that is not the user\'s '
        'own, or not of the card\'s total', () async {
      for (final (row, total) in [
        // A colleague's, for the same client, meanwhile.
        ({'user_id': 'u2'}, '10'),
        ({'amount': 12}, '10'),
        // A total the card couldn't tell (taxes the server works out).
        (const <String, Object?>{}, null),
      ]) {
        final s = _service(
          reads:
              _Reads({
                  'c1': {'id': 'c1', 'is_deleted': false},
                })
                ..drafts = [
                  ['OLD'],
                  ['NEW', 'OLD'],
                ]
                ..draftRows = {'NEW': row},
          answer: (_) => const AssistantWriteCallUnknown(),
        );
        final out = await s.service.run(_create(), expectedTotal: total);
        expect(out.status, AssistantWriteStatus.unknown, reason: '$row $total');
        expect(out.recordIds, isEmpty);
        expect(s.log.finished.single.$1, 'unknown');
      }
    });

    test('a lost answer is settled by the user\'s own, whatever a colleague '
        'made meanwhile', () async {
      final s = _service(
        reads:
            _Reads({
                'c1': {'id': 'c1', 'is_deleted': false},
              })
              ..drafts = [
                ['OLD'],
                ['THEIRS', 'NEW', 'OLD'],
              ]
              ..draftRows = {
                'THEIRS': {'user_id': 'u2'},
                'NEW': {'amount': '10.000000'},
              },
        answer: (_) => const AssistantWriteCallUnknown(),
      );
      final out = await s.service.run(_create(), expectedTotal: '10');
      expect(out.recordIds, ['NEW']);
    });

    test(
      'a lost answer stays unknown when the drafts before filled a page',
      () async {
        // 25 drafts before: an older draft past the page reads as new after.
        final before = [for (var i = 0; i < 25; i++) 'D$i'];
        final reads =
            _Reads({
                'c1': {'id': 'c1', 'is_deleted': false},
              })
              ..drafts = [
                before,
                ['D24X', ...before.take(24)],
              ];
        final s = _service(
          reads: reads,
          answer: (_) => const AssistantWriteCallUnknown(),
        );

        final out = await s.service.run(_create());

        expect(out.status, AssistantWriteStatus.unknown);
        expect(out.recordIds, isEmpty);
        expect(s.log.finished.single.$1, 'unknown');
      },
    );

    test(
      'a lost answer naming the new invoice is settled by reading it',
      () async {
        final reads =
            _Reads({
                'c1': {'id': 'c1', 'is_deleted': false},
                'NEW': {..._invoice('NEW', status: 1), 'client_id': 'c1'},
                'OTHER': {..._invoice('OTHER', status: 1), 'client_id': 'c2'},
              })
              ..drafts = [
                // A full page: the drafts can't settle it, the id can.
                [for (var i = 0; i < 25; i++) 'D$i'],
              ];
        final s = _service(
          reads: reads,
          answer: (_) => const AssistantWriteCallUnknown(entityId: 'NEW'),
        );

        final out = await s.service.run(_create());

        expect(out.status, AssistantWriteStatus.done);
        expect(out.recordIds, ['NEW']);
        expect(s.log.finished.single.$2, ['NEW']);

        // An id that reads as another client's settles nothing.
        final other = _service(
          reads: reads,
          answer: (_) => const AssistantWriteCallUnknown(entityId: 'OTHER'),
        );
        final unsure = await other.service.run(_create());
        expect(unsure.status, AssistantWriteStatus.unknown);
        expect(unsure.recordIds, isEmpty);
      },
    );
  });

  group('create quote', () {
    AssistantPendingWrite quote() => AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: 'create_quote',
      call: mapAssistantToolCall('create_quote', {
        'client_id': 'c1',
        'line_items': [
          {'notes': 'Work', 'cost': 10, 'quantity': 1},
        ],
        'valid_until': '2027-01-31',
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    );
    _Reads reads([Map<String, Map<String, Object?>> more = const {}]) =>
        _Reads({
          'c1': {'id': 'c1', 'is_deleted': false},
          ...more,
        });

    test('saves a draft quote with the card\'s taxes, names it to the model, '
        'and refreshes the quotes', () async {
      final s = _service(
        reads: reads(),
        answer: (_) => const AssistantWriteCallDone({
          'data': {'id': 'NEW', 'number': 'Q-7', 'amount': 12},
        }),
      );

      final out = await s.service.run(
        quote(),
        card: const AssistantCardData(
          create: AssistantCreateDefaults(taxTiers: [('VAT', '20')]),
        ),
        expectedTotal: '12',
      );

      final sent = s.writes.calls.single;
      expect((sent.tool, sent.operation), ('quotes', 'store'));
      expect(sent.data['due_date'], '2027-01-31');
      expect(sent.data['tax_name1'], 'VAT');
      expect(s.log.begun.single, ['c1']);
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['NEW']);
      expect(out.expectedAmount, isNull);
      expect(out.modelText, 'Created draft quote NEW (number Q-7, total 12).');
      expect(s.docs, [AssistantDoc.quote]);
    });

    test('without the permission, or with the module off, it is refused before '
        'anything is read or sent, and the card says why', () async {
      for (final key in [
        'assistant_no_create_quotes',
        'assistant_module_off',
      ]) {
        final r = reads();
        final s = _service(
          reads: r,
          gates: AssistantWriteGates(
            cannotCreate: {AssistantDoc.quote: key},
            canCreatePayment: true,
            maySendEmails: true,
          ),
          answer: (_) => throw StateError('must not run'),
        );
        expect(s.service.blockedKey(quote()), key);
        // A quote's gate, not an invoice's.
        expect(s.service.blockedKey(_create()), isNull);

        final out = await s.service.run(quote());
        expect(out.status, AssistantWriteStatus.notDone);
        expect(out.reasonKey, key);
        expect(out.modelText, isNot(contains('skipped')));
        expect(r.calls, isEmpty);
        expect(s.log.begun, isEmpty);
      }
    });

    test(
      'a lost answer is settled by the client\'s one new draft quote',
      () async {
        final r = reads()
          ..drafts = [
            ['OLD'],
            ['NEW', 'OLD'],
          ];
        final s = _service(
          reads: r,
          answer: (_) => const AssistantWriteCallUnknown(),
        );

        final out = await s.service.run(quote(), expectedTotal: '10');

        expect(out.status, AssistantWriteStatus.done);
        expect(out.recordIds, ['NEW']);
        final lists = r.calls.where((c) => c.operation == 'index');
        expect({for (final c in lists) c.tool}, {'quotes'});
        expect(lists.first.query['client_status'], 'draft');
        // Each read passes the floor the port checks it against.
        expect([for (final c in r.calls) ?checkMcpFloor(c)], isEmpty);
      },
    );

    test(
      'a lost answer that named the quote is settled by reading it as one',
      () async {
        final r =
            reads({
                'NEW': {'id': 'NEW', 'client_id': 'c1', 'status_id': '1'},
              })
              ..drafts = [
                [for (var i = 0; i < 25; i++) 'D$i'],
              ];
        final s = _service(
          reads: r,
          answer: (_) => const AssistantWriteCallUnknown(entityId: 'NEW'),
        );

        final out = await s.service.run(quote());

        expect(out.recordIds, ['NEW']);
        expect(out.modelText, contains('quote'));
        expect(out.modelText, isNot(contains('invoice')));
        final read = r.calls.last;
        expect(read.tool, 'quotes');
        expect(read.parameters, {'quote': 'NEW'});
      },
    );

    test('a lost answer nothing settles stays unknown', () async {
      final s = _service(
        reads: reads(),
        answer: (_) => const AssistantWriteCallUnknown(),
      );
      final out = await s.service.run(quote());
      expect(out.status, AssistantWriteStatus.unknown);
      expect(out.modelText, contains('check the client\'s quotes'));
    });

    test('a call that is not the tool\'s own is never sent', () async {
      final s = _service(
        reads: reads(),
        answer: (_) => throw StateError('must not run'),
      );
      final out = await s.service.run(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'create_quote',
          call: _create().call,
          tainted: const {},
        ),
      );
      expect(out.status, AssistantWriteStatus.notDone);
      expect(s.log.begun, isEmpty);
    });
  });

  group('duplicate an invoice', () {
    Map<String, Object?> source({
      String terms = 'Net 14',
      bool deleted = false,
    }) => {
      ..._invoice('A1', status: 4),
      'client_id': 'c1',
      'is_deleted': deleted,
      'terms': terms,
      'line_items': [
        {'notes': 'Work', 'cost': 50, 'quantity': 2, 'task_id': 'T1'},
      ],
    };
    AssistantPendingWrite clone() => AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: 'clone_invoice',
      call: mapAssistantToolCall('clone_invoice', {
        'invoice_id': 'A1',
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    );
    _Reads reads({Map<String, Object?>? invoice}) =>
        _Reads({
            'A1': invoice ?? source(),
            'c1': {'id': 'c1', 'is_deleted': false},
          })
          ..drafts = [
            ['OLD'],
            ['NEW', 'OLD'],
          ];

    test('sends the copy the card showed, as a create, and names the new '
        'draft', () async {
      final r = reads();
      final s = _service(
        reads: r,
        answer: (_) => const AssistantWriteCallDone({
          'data': {'id': 'NEW', 'number': '', 'amount': 100},
        }),
      );
      final write = clone();
      final plan = (await s.service.clonePlanFor(write))!;
      expect(plan.source.number, 'N-A1');
      expect(plan.lineCount, 1);

      final out = await s.service.run(
        write,
        card: AssistantCardData(clone: plan),
        expectedTotal: '100',
      );

      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['NEW']);
      expect(out.createdAmount, '100');
      expect(out.expectedAmount, isNull);
      final sent = s.writes.calls.single;
      expect(sent.operation, 'store');
      expect(sent.data, plan.data);
      // Its task stays on the original.
      expect(
        (sent.data['line_items'] as List).single,
        isNot(contains('task_id')),
      );
      // Logged against the invoice it copies.
      expect(s.log.begun.single, ['A1']);
      expect(out.modelText, contains('Duplicated invoice N-A1'));
      expect(out.modelText, contains('NEW'));
    });

    test(
      'a copy is dated the day its card showed, not the one it copies',
      () async {
        final s = _service(
          reads: reads(invoice: {...source(), 'date': '2020-01-01'}),
          answer: (_) => const AssistantWriteCallDone({
            'data': {'id': 'NEW', 'amount': 100},
          }),
        );
        final write = clone();
        final out = await s.service.run(
          write,
          card: AssistantCardData(
            clone: await s.service.clonePlanFor(write),
            date: const Date(2026, 12, 3),
          ),
        );
        expect(out.status, AssistantWriteStatus.done);
        expect(s.writes.calls.single.data['date'], '2026-12-03');
      },
    );

    test(
      'an invoice changed since the card was approved is not copied',
      () async {
        final r = reads();
        final s = _service(
          reads: r,
          answer: (_) => throw StateError('must not run'),
        );
        final write = clone();
        final plan = (await s.service.clonePlanFor(write))!;
        r.records['A1'] = source(terms: 'Net 30');

        final out = await s.service.run(
          write,
          card: AssistantCardData(clone: plan),
        );

        expect(out.status, AssistantWriteStatus.notDone);
        expect(out.reasonKey, 'assistant_skip_changed');
        expect(s.log.begun, isEmpty);
      },
    );

    test('a deleted invoice, or one that is gone, is not copied', () async {
      final r = reads(invoice: source(deleted: true));
      final s = _service(
        reads: r,
        answer: (_) => throw StateError('must not run'),
      );
      final write = clone();
      final deleted = (await s.service.clonePlanFor(write))!;
      expect(deleted.skipReasonKey, 'assistant_skip_deleted');

      r.records.remove('A1');
      final gone = (await s.service.clonePlanFor(write))!;
      expect(gone.skipReasonKey, 'assistant_skip_not_found');

      // Approved while it read fine, deleted by the tap.
      r.records['A1'] = source();
      final plan = (await s.service.clonePlanFor(write))!;
      r.records['A1'] = source(deleted: true);
      final out = await s.service.run(
        write,
        card: AssistantCardData(clone: plan),
      );
      expect(out.reasonKey, 'assistant_skip_deleted');
      expect(s.log.begun, isEmpty);
    });

    test(
      'a card that was never read, or a failed read, sends nothing',
      () async {
        final s = _service(
          reads: _Reads(const {}, unreadable: {'A1'}),
          answer: (_) => throw StateError('must not run'),
        );
        expect(
          () => s.service.clonePlanFor(clone()),
          throwsA(isA<AssistantReadFailed>()),
        );
        final out = await s.service.run(clone());
        expect(out.reasonKey, 'assistant_read_failed');
        expect(s.writes.calls, isEmpty);
      },
    );

    test(
      'without create_invoice it is refused before anything is sent',
      () async {
        final s = _service(
          reads: reads(),
          gates: const AssistantWriteGates(
            cannotCreate: {
              AssistantDoc.invoice: 'assistant_no_create_permission',
            },
            canCreatePayment: true,
            maySendEmails: true,
          ),
          answer: (_) => throw StateError('must not run'),
        );
        final plan = (await s.service.clonePlanFor(clone()))!;
        expect(plan.skipReasonKey, 'assistant_no_create_permission');
        final out = await s.service.run(
          clone(),
          card: AssistantCardData(clone: plan),
        );
        expect(out.status, AssistantWriteStatus.notDone);
        expect(s.log.begun, isEmpty);
      },
    );

    test('a deleted client is refused', () async {
      final r = reads()..records['c1'] = {'id': 'c1', 'is_deleted': true};
      final s = _service(
        reads: r,
        answer: (_) => throw StateError('must not run'),
      );
      final plan = (await s.service.clonePlanFor(clone()))!;
      final out = await s.service.run(
        clone(),
        card: AssistantCardData(clone: plan),
      );
      expect(out.reasonKey, 'assistant_client_archived');
    });

    test(
      'a lost answer is settled by the one new draft the client has',
      () async {
        final s = _service(
          reads: reads(),
          answer: (_) => const AssistantWriteCallUnknown(),
        );
        final plan = (await s.service.clonePlanFor(clone()))!;
        final out = await s.service.run(
          clone(),
          card: AssistantCardData(clone: plan),
          expectedTotal: '10',
        );
        expect(out.status, AssistantWriteStatus.done);
        expect(out.recordIds, ['NEW']);
        expect(s.log.finished.single.$2, ['NEW']);
      },
    );
  });

  test('a confirmed bulk change stays confirmed when the follow-up read '
      'throws; only the unread invoices are unknown', () async {
    final reads = _Reads({'A': _invoice('A'), 'B': _invoice('B')});
    final s = _service(
      reads: reads,
      answer: (_) {
        // The answer lists only A; reading B again throws.
        reads.throwing = {'B'};
        return AssistantWriteCallDone({
          'data': [_invoice('A', status: 4)],
        });
      },
    );

    final out = await s.service.run(
      _markPaid(['A', 'B']),
      card: await _approved(s.service, _markPaid(['A', 'B']), ['A', 'B']),
    );

    expect(out.recordIds, ['A']);
    expect(out.unknownIds, ['B']);
    expect(out.status, AssistantWriteStatus.unknown);
    expect(s.log.finished.single.$2, ['A']);
  });

  test('the outcome is returned before the lists refresh', () async {
    final hold = Completer<void>();
    final s = _service(
      reads: _Reads({'A': _invoice('A')}),
      answer: (_) => AssistantWriteCallDone({
        'data': [_invoice('A', status: 4)],
      }),
      refresh: (_) => hold.future,
    );

    final out = await s.service
        .run(
          _markPaid(['A']),
          card: await _approved(s.service, _markPaid(['A']), ['A']),
        )
        .timeout(const Duration(seconds: 5));

    expect(out.status, AssistantWriteStatus.done);
    // The refresh started, and is still running.
    expect(s.refreshed, hasLength(1));
    expect(hold.isCompleted, isFalse);
    hold.complete();
  });

  test('a refresh that fails does not change the outcome', () async {
    final s = _service(
      reads: _Reads({'A': _invoice('A')}),
      answer: (_) => AssistantWriteCallDone({
        'data': [_invoice('A', status: 4)],
      }),
      refresh: (_) async => throw StateError('offline'),
    );
    final out = await s.service.run(
      _markPaid(['A']),
      card: await _approved(s.service, _markPaid(['A']), ['A']),
    );
    expect(out.status, AssistantWriteStatus.done);
    await pumpEventQueue();
  });

  group('quotes', () {
    AssistantPendingWrite write(String tool, List<String> ids) =>
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: tool,
          call: mapAssistantToolCall(tool, {
            'quote_ids': ids,
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        );
    Map<String, Object?> quote(
      String id, {
      int status = 3,
      String invoice = '',
      String until = '',
    }) => {
      'id': id,
      'number': 'Q-$id',
      'client_id': 'c1',
      'status_id': '$status',
      'amount': 100,
      'balance': 100,
      'due_date': until,
      'invoice_id': invoice,
      'invitations': [
        {'client_contact_id': 'k1'},
      ],
    };
    Map<String, Object?> client({bool deleted = false}) => {
      'id': 'c1',
      'is_deleted': deleted,
      'contacts': [
        {'id': 'k1', 'email': 'jane@acme.com', 'is_locked': false},
      ],
    };
    Map<String, Object?> invoice(String id, {Object amount = 100.0}) => {
      'id': id,
      'number': '00$id',
      'client_id': 'c1',
      'status_id': '1',
      'amount': amount,
    };

    test('converts the quotes the card showed, reads the invoices back, and '
        'names them to the model with their ids', () async {
      final records = {
        'A': quote('A'),
        'B': quote('B', status: 2),
        'X': quote('X', status: 6),
        'c1': client(),
      };
      final reads = _Reads(records);
      final s = _service(
        reads: reads,
        answer: (_) {
          records['1'] = invoice('1');
          records['2'] = invoice('2', amount: 120);
          return AssistantWriteCallDone({
            'data': [
              quote('A', status: 4, invoice: '1'),
              quote('B', status: 4, invoice: '2'),
            ],
          });
        },
      );
      final w = write('convert_quotes', ['A', 'B', 'X']);
      final card = AssistantCardData(plan: await s.service.planFor(w));
      expect(card.plan!.sendIds, ['A', 'B']);

      final out = await s.service.run(w, card: card);

      expect(s.writes.calls.single.toJson(), {
        'tool': 'quotes',
        'operation': 'bulk',
        'parameters': <String, String>{},
        'query': <String, String>{},
        'data': {
          'action': 'convert_to_invoice',
          'ids': ['A', 'B'],
        },
      });
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['A', 'B']);
      expect(
        {
          for (final e in out.created.entries)
            e.key: (e.value.doc, e.value.id, e.value.number),
        },
        {
          'A': (AssistantDoc.invoice, '1', '001'),
          'B': (AssistantDoc.invoice, '2', '002'),
        },
      );
      // The server's total against the quote's.
      expect(out.created['A']!.expectedAmount, isNull);
      expect(out.created['B']!.expectedAmount, '100');
      expect(
        out.modelText,
        'Converted: quote Q-A is now draft invoice 001 (invoice id 1), quote '
        'Q-B is now draft invoice 002 (invoice id 2). Not done: Q-X '
        '(cancelled).',
      );
      // Logged and reported as the quotes it was for.
      expect(s.log.begun.single, ['A', 'B']);
      final (outcome, executed, skipped) = s.log.finished.single;
      expect(outcome, 'done');
      expect(executed, ['A', 'B']);
      expect(skipped, ['X']);
      await pumpEventQueue();
      expect(s.docs, [AssistantDoc.quote]);
    });

    test('a lost answer is settled by the invoice each quote names, and '
        'nothing is sent again', () async {
      final records = {'A': quote('A'), 'B': quote('B'), 'c1': client()};
      final s = _service(
        reads: _Reads(records),
        answer: (_) {
          // The first was converted before the connection went.
          records['A'] = quote('A', status: 4, invoice: '1');
          records['1'] = invoice('1');
          return const AssistantWriteCallUnknown();
        },
      );
      final w = write('convert_quotes', ['A', 'B']);
      final card = AssistantCardData(plan: await s.service.planFor(w));
      final out = await s.service.run(w, card: card);

      expect(s.writes.calls, hasLength(1));
      expect(out.status, AssistantWriteStatus.unknown);
      expect(out.recordIds, ['A']);
      expect(out.created['A']!.id, '1');
      expect(out.unknownIds, ['B']);
      expect(out.modelText, contains('do not retry'));

      // Approved once more, it converts only what still isn't.
      final again = await s.service.run(w, card: card);
      expect(s.writes.calls.last.data['ids'], ['B']);
      expect(again.skipped, {'A': 'assistant_quote_converted'});
    });

    test('a quote converted since the card was approved is not converted '
        'again', () async {
      final records = {'A': quote('A'), 'c1': client()};
      final s = _service(
        reads: _Reads(records),
        answer: (_) => throw StateError('must not run'),
      );
      final w = write('convert_quotes', ['A']);
      final card = AssistantCardData(plan: await s.service.planFor(w));
      records['A'] = quote('A', status: 4, invoice: '1');

      final out = await s.service.run(w, card: card);

      expect(out.status, AssistantWriteStatus.notDone);
      expect(out.skipped, {'A': 'assistant_quote_converted'});
      expect(s.writes.calls, isEmpty);
    });

    test('an invoice that could not be read back is still linked', () async {
      final s = _service(
        reads: _Reads({'A': quote('A'), 'c1': client()}, unreadable: {'1'}),
        answer: (_) => AssistantWriteCallDone({
          'data': [quote('A', status: 4, invoice: '1')],
        }),
      );
      final w = write('convert_quotes', ['A']);
      final card = AssistantCardData(plan: await s.service.planFor(w));
      final out = await s.service.run(w, card: card);
      expect(out.status, AssistantWriteStatus.done);
      expect(out.created['A']!.id, '1');
      expect(out.created['A']!.number, isEmpty);
      expect(
        out.modelText,
        contains('now draft invoice with no number yet (invoice id 1)'),
      );
    });

    test('the server\'s refusal of a conversion is said in the user\'s words; '
        'a spent email quota refuses any change to a quote', () async {
      for (final (status, message, key) in [
        (
          422,
          'The quote has expired, please contact the merchant.',
          'assistant_convert_refused',
        ),
        (400, 'Account email quota exceeded.', 'assistant_email_quota'),
      ]) {
        final s = _service(
          reads: _Reads({'A': quote('A'), 'c1': client()}),
          answer: (_) => AssistantWriteCallFailed(message, status: status),
        );
        final w = write('convert_quotes', ['A']);
        final card = AssistantCardData(plan: await s.service.planFor(w));
        final out = await s.service.run(w, card: card);
        expect(out.status, AssistantWriteStatus.notDone);
        expect(out.reasonKey, key);
      }
    });

    test('a deleted client\'s quote is not converted', () async {
      final s = _service(
        reads: _Reads({'A': quote('A'), 'c1': client(deleted: true)}),
        answer: (_) => throw StateError('must not run'),
      );
      final plan = await s.service.planFor(write('convert_quotes', ['A']));
      expect(plan!.rows.single.skipReasonKey, 'assistant_client_archived');
    });

    test('with a module off it is blocked: quotes\' for any change, invoices\' '
        'for a conversion only', () async {
      AssistantWriteGates gates(AssistantDoc off) => AssistantWriteGates(
        modulesOff: {off},
        canCreatePayment: true,
        maySendEmails: true,
      );
      for (final (off, blocked) in [
        (
          AssistantDoc.quote,
          {'email_quotes', 'mark_quotes_sent', 'convert_quotes'},
        ),
        (AssistantDoc.invoice, {'convert_quotes'}),
      ]) {
        for (final tool in [
          'email_quotes',
          'mark_quotes_sent',
          'convert_quotes',
        ]) {
          final s = _service(
            reads: _Reads({'A': quote('A', status: 1), 'c1': client()}),
            answer: (_) => const AssistantWriteCallUnknown(),
            gates: gates(off),
          );
          final w = write(tool, ['A']);
          final key = blocked.contains(tool) ? 'assistant_module_off' : null;
          expect(s.service.blockedKey(w), key, reason: '$tool, $off off');
          if (key == null) continue;
          final card = AssistantCardData(plan: await s.service.planFor(w));
          final out = await s.service.run(w, card: card);
          expect(out.reasonKey, key);
          expect(s.writes.calls, isEmpty);
        }
      }
    });

    test('emails a quote with the quote template, to whom the card showed, '
        'and says who was left out', () async {
      final records = {
        'A': quote('A', status: 1),
        'E': quote('E', status: 2, until: '2026-12-03'),
        'c1': client(),
      };
      final s = _service(
        reads: _Reads(records),
        answer: (_) => AssistantWriteCallDone({
          'data': [quote('A', status: 2)],
        }),
      );
      final w = write('email_quotes', ['A', 'E']);
      final card = AssistantCardData(plan: await s.service.planFor(w));
      final out = await s.service.run(w, card: card);
      expect(s.writes.calls.single.data, {
        'action': 'email',
        'ids': ['A'],
        'email_type': 'quote',
      });
      expect(
        out.modelText,
        'Emailed: Q-A. Not done: Q-E (past its valid-until date).',
      );

      // Another address since: not what was approved.
      (records['c1']!['contacts'] as List).single['email'] = 'x@evil.example';
      records['A'] = quote('A', status: 1);
      final changed = await s.service.run(w, card: card);
      expect(changed.skipped['A'], 'assistant_skip_changed');
      expect(s.writes.calls, hasLength(1));
    });

    test(
      'emailing is refused where emails are off; marking sent is not',
      () async {
        for (final (tool, sent) in [
          ('email_quotes', false),
          ('mark_quotes_sent', true),
        ]) {
          final s = _service(
            reads: _Reads({'A': quote('A', status: 1), 'c1': client()}),
            answer: (_) => AssistantWriteCallDone({
              'data': [quote('A', status: 2)],
            }),
            gates: const AssistantWriteGates(
              canCreatePayment: false,
              maySendEmails: false,
            ),
          );
          final w = write(tool, ['A']);
          final card = AssistantCardData(plan: await s.service.planFor(w));
          final out = await s.service.run(w, card: card);
          expect(s.writes.calls, hasLength(sent ? 1 : 0), reason: tool);
          if (!sent) expect(out.reasonKey, 'assistant_emails_disabled');
        }
      },
    );

    test('marks drafts sent, and a lost answer is settled by reading them '
        'back', () async {
      final records = {'A': quote('A', status: 1)};
      final s = _service(
        reads: _Reads(records),
        answer: (_) {
          records['A'] = quote('A', status: 2);
          return const AssistantWriteCallUnknown();
        },
      );
      final w = write('mark_quotes_sent', ['A']);
      final card = AssistantCardData(plan: await s.service.planFor(w));
      final out = await s.service.run(w, card: card);
      expect(s.writes.calls.single.data, {
        'action': 'mark_sent',
        'ids': ['A'],
      });
      expect(out.status, AssistantWriteStatus.done);
      expect(out.modelText, 'Marked sent (no email): Q-A.');
    });

    test('one the server finds expired, on its client\'s day, is said so, '
        'whatever its own words', () async {
      for (final (tool, key) in [
        ('email_quotes', 'assistant_quote_refused'),
        ('mark_quotes_sent', 'assistant_quote_refused'),
        ('convert_quotes', 'assistant_convert_refused'),
      ]) {
        for (final status in [422, 400]) {
          final s = _service(
            reads: _Reads({
              // The last day, here.
              'A': quote('A', status: 1, until: '2026-12-04'),
              'c1': client(),
            }),
            answer: (_) =>
                AssistantWriteCallFailed('Quotes expired.', status: status),
          );
          final w = write(tool, ['A']);
          final card = AssistantCardData(plan: await s.service.planFor(w));
          final out = await s.service.run(w, card: card);
          expect(out.status, AssistantWriteStatus.notDone);
          expect(out.reasonKey, status == 422 ? key : null);
        }
      }
    });

    test('whose client the user may not see are left out, not read '
        'again', () async {
      final reads = _Reads({'A': quote('A', status: 2), 'c1': client()})
        ..denied = {'c1'};
      final s = _service(
        reads: reads,
        answer: (_) => throw StateError('must not run'),
      );
      for (final tool in ['email_quotes', 'convert_quotes']) {
        final plan = (await s.service.planFor(write(tool, ['A'])))!;
        expect(plan.rows.single.skipReasonKey, 'assistant_skip_client_hidden');
        expect(plan.isEmpty, isTrue);
      }
      // Marking sent doesn't read the client.
      reads.records['A'] = quote('A', status: 1);
      final plan = (await s.service.planFor(write('mark_quotes_sent', ['A'])))!;
      expect(plan.sendIds, ['A']);
    });

    test('quotes that can\'t be read are said to be quotes, and one the server '
        'silently skipped can\'t be edited', () async {
      final unread = _service(
        reads: _Reads({'c1': client()}, unreadable: {'A'}),
        answer: (_) => throw StateError('must not run'),
      );
      final w = write('mark_quotes_sent', ['A']);
      final out = await unread.service.run(w);
      expect(out.reasonKey, 'assistant_read_failed_any');
      expect(out.modelText, contains('the quotes could not be read'));

      final s = _service(
        reads: _Reads({'A': quote('A', status: 1)}),
        answer: (_) => AssistantWriteCallDone({
          'data': [quote('A', status: 1)],
        }),
      );
      final card = AssistantCardData(plan: await s.service.planFor(w));
      expect((await s.service.run(w, card: card)).skipped, {
        'A': 'assistant_skip_no_edit',
      });
    });
  });
}
