import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';

import '../../../_assistant_server.dart';

class _Model extends ScriptedAssistantModel {
  _Model(super.turns);
  final contexts = <String>[];

  /// What each turn's first tool result said.
  final results = <String>[];

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) {
    if (request.context.isNotEmpty) contexts.add(request.context);
    if (request.results.isNotEmpty) results.add(request.results.first.content);
    return super.send(request, toolsHash: toolsHash);
  }
}

/// A model the server is slow to take a message for.
class _SlowModel extends _Model {
  _SlowModel(super.turns, this.gate);
  final Completer<void> gate;

  @override
  Future<AssistantModelStream> send(
    AssistantRequest request, {
    required String toolsHash,
  }) async {
    final stream = await super.send(request, toolsHash: toolsHash);
    await gate.future;
    return stream;
  }
}

class _Tools implements AssistantToolPort {
  _Tools({this.total = 2});
  final int total;
  @override
  Future<AssistantToolOutcome> run(McpCall call) async =>
      AssistantToolSucceeded({
        'data': const [
          {'id': 'A', 'client_id': 'c1'},
          {'id': 'B', 'client_id': 'c1'},
        ],
        'meta': {
          'pagination': {'total': total},
        },
      });
}

/// One unpaid invoice, however it is asked for.
class _OneInvoice implements AssistantToolPort {
  @override
  Future<AssistantToolOutcome> run(McpCall call) async =>
      const AssistantToolSucceeded({
        'data': {
          'id': 'A',
          'number': '0042',
          'client_id': 'c1',
          'status_id': '2',
          'balance': 10,
        },
      });
}

/// Looks and never finds.
class _Slow implements AssistantDevicePort {
  _Slow(this.looking);
  final Completer<void> looking;
  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) {
    looking.complete();
    return Completer<AssistantDeviceOutcome>().future;
  }
}

class _Links implements AssistantDevicePort {
  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) async => AssistantDeviceAnswered(
    AssistantLinksAnswer([
      AssistantLink(title: '${call.input['query']}', route: '/settings'),
    ]),
  );
}

List<Map<String, Object?>> _turn({
  String? text,
  String? tool,
  Map<String, Object?>? input,
  bool thinkingOnly = false,
}) => [
  {'type': 'message_start', 'message': <String, Object?>{}},
  if (thinkingOnly) ...[
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {
        'type': 'thinking',
        'thinking': 'Nothing to add.',
        'signature': 's',
      },
    },
    {'type': 'content_block_stop', 'index': 0},
  ],
  if (text != null) ...[
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': text},
    },
    {'type': 'content_block_stop', 'index': 0},
  ],
  if (tool != null) ...[
    {
      'type': 'content_block_start',
      'index': 1,
      'content_block': {
        'type': 'tool_use',
        'id': 'tu_1',
        'name': tool,
        'input': <String, Object?>{},
      },
    },
    if (input != null)
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': jsonEncode(input),
        },
      },
    {'type': 'content_block_stop', 'index': 1},
  ],
  {
    'type': 'message_delta',
    'delta': {'stop_reason': tool == null ? 'end_turn' : 'tool_use'},
  },
  {'type': 'message_stop'},
];

AssistantViewModel _vm(
  _Model model, {
  int maxRounds = 12,
  AssistantPhase phase = AssistantPhase.readOnly,
  AssistantWriteRunner? runWrite,
  Future<Map<String, AssistantRecordInfo>> Function(
    Set<AssistantRecordRef> refs, {
    bool fetchMissing,
  })?
  loadRecords,
  AssistantCardLoader? loadCard,
}) => AssistantViewModel(
  runWrite: runWrite,
  loadRecords: loadRecords,
  // The card for invoice A, read: mark paid sends A.
  loadCard:
      loadCard ??
      (write) async => AssistantCardData(
        plan: planBulk(
          AssistantBulkKind.markPaid,
          ['A'],
          {
            'A': AssistantDocFacts.fromJson({
              'id': 'A',
              'number': '0001',
              'status_id': 2,
            }),
          },
          AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
          ),
        ),
      ),
  newLoop: () => AssistantLoop(
    model: model,
    tools: _Tools(),
    projector: AssistantResultProjector(clientLookup: (_) => null),
    toolsHash: 'h',
    phase: phase,
    maxRounds: maxRounds,
  ),
  contextBlock: (_) => '<context>date 2026-12-03 (Thu)</context>',
);

const _markPaid = {
  'invoice_ids': ['A'],
};

void main() {
  // A confirmed change buzzes (InHaptics), which needs the binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a proposed change', () {
    test('waits as a card, runs only when approved, and the model then '
        'answers in a new reply', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(text: 'Done.'),
      ]);
      final ran = <AssistantPendingWrite>[];
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (w, {card, expectedTotal}) async {
          ran.add(w);
          return const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: 'Marked 1 invoice paid.',
            recordIds: ['A'],
          );
        },
      );

      await vm.send('mark A paid');
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      // Its invoices are read before it can be approved.
      await Future<void>.delayed(Duration.zero);
      expect(card.state, AssistantWriteState.waiting);
      expect(vm.hasWaitingChange, isTrue);
      expect(ran, isEmpty);

      await vm.approve(card);

      expect(ran.single.call.data['action'], 'mark_paid');
      expect(card.state, AssistantWriteState.done);
      expect(vm.hasWaitingChange, isFalse);
      expect((vm.items.last as AssistantReplyItem).text.toString(), 'Done.');
      expect(model.turns, isEmpty);
    });

    test('a change being made blocks a second approval and New chat, and '
        'Stop is not offered for it', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(text: 'Done.'),
      ]);
      final release = Completer<void>();
      var runs = 0;
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (_, {card, expectedTotal}) async {
          runs++;
          await release.future;
          return const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: 'ok',
          );
        },
      );
      await vm.send('mark A paid');
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      await Future<void>.delayed(Duration.zero);

      final first = vm.approve(card);
      expect(vm.isWriting, isTrue);
      expect(vm.isStreaming, isFalse);
      unawaited(vm.approve(card));
      vm.newChat();
      expect(vm.items, isNotEmpty);

      release.complete();
      await first;
      expect(runs, 1);
      expect(card.state, AssistantWriteState.done);
    });

    test('the newest waiting change is the one the chord approves, and the '
        'draft lives with the conversation', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
      ]);
      final vm = _vm(model, phase: AssistantPhase.pitchWrites);
      vm.draft = 'half a thought';

      await vm.send('mark A paid');

      expect(
        vm.latestWaitingCard,
        same((vm.items.last as AssistantReplyItem).writes.single),
      );
      expect(vm.draft, 'half a thought');
      expect(vm.sends, 1);
    });

    test('declined, it runs nothing and calls no model', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(text: 'OK.'),
      ]);
      var ran = false;
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (_, {card, expectedTotal}) async {
          ran = true;
          return const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: 'x',
          );
        },
      );

      await vm.send('mark A paid');
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      // Its invoices are read before it can be approved.
      await Future<void>.delayed(Duration.zero);
      await vm.decline(card);

      expect(card.state, AssistantWriteState.declined);
      expect(ran, isFalse);
      expect(model.turns, hasLength(1));
    });

    test('a new message declines a card still waiting', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(text: 'OK.'),
      ]);
      final vm = _vm(model, phase: AssistantPhase.pitchWrites);

      await vm.send('mark A paid');
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      // Its invoices are read before it can be approved.
      await Future<void>.delayed(Duration.zero);
      await vm.send('no, wait');

      expect(card.state, AssistantWriteState.declined);
      await expectLater(vm.approve(card), completes);
      expect(card.state, AssistantWriteState.declined);
    });

    test('a change that was made needs no words after it: its receipt stands, '
        'and the next message carries its outcome', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(thinkingOnly: true),
        _turn(text: 'You are welcome.'),
      ]);
      var runs = 0;
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (_, {card, expectedTotal}) async {
          runs++;
          return const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: 'Marked 1 invoice paid.',
            recordIds: ['A'],
          );
        },
      );
      await vm.send('mark A paid');
      final reply = vm.items.last as AssistantReplyItem;
      final card = reply.writes.single;
      await Future<void>.delayed(Duration.zero);
      await vm.approve(card);

      expect(card.state, AssistantWriteState.done);
      expect(vm.items.last, same(reply));
      expect(reply.notice, isNull);
      expect(vm.canRetry, isFalse);

      await vm.send('thanks');

      expect(
        (vm.items.last as AssistantReplyItem).text.toString(),
        'You are welcome.',
      );
      expect(model.results, everyElement('Marked 1 invoice paid.'));
      expect(runs, 1);
    });

    test('a runner that throws is settled as unknown, never retried', () async {
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(text: 'Could not confirm.'),
      ]);
      var runs = 0;
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (_, {card, expectedTotal}) async {
          runs++;
          throw StateError('lost');
        },
      );

      await vm.send('mark A paid');
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      // Its invoices are read before it can be approved.
      await Future<void>.delayed(Duration.zero);
      await vm.approve(card);
      await vm.approve(card);

      expect(card.state, AssistantWriteState.unknown);
      expect(runs, 1);
    });
  });

  test('a question streams into one reply with its tool rows', () async {
    final model = _Model([
      _turn(text: 'Looking. ', tool: 'find_invoices'),
      _turn(text: 'Two: [[results:r1]]'),
    ]);
    final vm = _vm(model);
    var notified = 0;
    vm.addListener(() => notified++);

    await vm.send('  What is overdue?  ');

    expect(vm.items, hasLength(2));
    expect((vm.items.first as AssistantUserItem).text, 'What is overdue?');
    final reply = vm.items.last as AssistantReplyItem;
    // "Looking." only announced the lookup, which the tool row says.
    expect(reply.text.toString(), 'Two: [[results:r1]]');
    expect(reply.streaming, isFalse);
    expect(reply.notice, isNull);
    expect(reply.tools.single.state, AssistantToolState.done);
    expect(reply.tools.single.count, 2);
    expect(vm.result('r1')!.rows, hasLength(2));
    expect(model.contexts.single, startsWith('<context>'));
    expect(notified, greaterThan(3));
  });

  test(
    'words before a lookup are never seen, unless they are an answer',
    () async {
      final answer =
          'You have two overdue invoices, both from Pinecrest Hotels, '
          'and the oldest is a month late.';
      final vm = _vm(
        _Model([
          _turn(text: 'Checking.', tool: 'find_invoices'),
          _turn(text: answer, tool: 'find_invoices'),
          _turn(text: ' Both are sent.'),
        ]),
      );
      final seen = <String>{};
      vm.addListener(() {
        final last = vm.items.lastOrNull;
        if (last is AssistantReplyItem) seen.add(last.text.toString());
      });
      await vm.send('q');

      expect(seen.where((t) => t.contains('Checking')), isEmpty);
      expect(
        (vm.items.last as AssistantReplyItem).text.toString(),
        '$answer\n\nBoth are sent.',
      );
    },
  );

  test('before a change only an announcement is dropped, even with a lookup in '
      'the same turn', () async {
    for (final (said, shown) in [
      ('Let me check.', ''),
      ("I left out Acme's.", "I left out Acme's."),
    ]) {
      final script = _turn(
        text: said,
        tool: 'mark_invoices_paid',
        input: _markPaid,
      );
      // The lookup runs before the change is proposed.
      script.insertAll(script.length - 2, [
        {
          'type': 'content_block_start',
          'index': 2,
          'content_block': {
            'type': 'tool_use',
            'id': 'tu_2',
            'name': 'find_invoices',
            'input': <String, Object?>{},
          },
        },
        {'type': 'content_block_stop', 'index': 2},
      ]);
      final vm = _vm(_Model([script]), phase: AssistantPhase.pitchWrites);
      await vm.send('mark them paid');
      final reply = vm.items.last as AssistantReplyItem;
      expect(reply.text.toString(), shown);
      expect(reply.writes, hasLength(1));
      expect(reply.tools, hasLength(1));
    }
  });

  test('a short answer is kept: one with a figure, or said after a '
      'lookup', () async {
    final vm = _vm(
      _Model([
        _turn(text: 'You have 3.', tool: 'find_invoices'),
        _turn(text: "Acme hasn't paid.", tool: 'find_invoices'),
        _turn(text: 'Checking.', tool: 'find_invoices'),
        _turn(text: 'That is all.'),
      ]),
    );
    await vm.send('q');
    expect(
      (vm.items.last as AssistantReplyItem).text.toString(),
      "You have 3.\n\nAcme hasn't paid.\n\nThat is all.",
    );
  });

  test('a short reply cut off still shows what arrived', () async {
    final script = _turn(text: 'Two are ');
    final vm = _vm(
      _Model([
        [
          ...script.take(3),
          {'type': '__hang'},
        ],
      ]),
    );
    final run = vm.send('q');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.stop();
    await run;
    expect((vm.items.last as AssistantReplyItem).text.toString(), 'Two are ');
  });

  test('a link is named by the rows read, else the device, else the server; '
      'never its id', () async {
    final asked = <String>[];
    final held = Completer<void>();
    final vm = _vm(
      _Model([
        _turn(text: 'See [[client:c9]], [[client:c8]] and [[client:c7]].'),
      ]),
      loadRecords: (refs, {fetchMissing = false}) async {
        asked.add('${[for (final r in refs) r.id]} $fetchMissing');
        if (!fetchMissing) {
          return const {'client:c9': AssistantRecordInfo(label: 'Nine')};
        }
        await held.future;
        return const {'client:c8': AssistantRecordInfo(label: 'Eight')};
      },
    );
    await vm.send('q');
    await Future<void>.delayed(Duration.zero);

    expect(vm.recordLabel('client', 'c9'), 'Nine');
    // Still being fetched.
    expect(vm.recordLabel('client', 'c8'), '…');
    held.complete();
    await Future<void>.delayed(Duration.zero);
    expect(vm.recordLabel('client', 'c8'), 'Eight');
    expect(vm.recordLabel('client', 'c7'), isNull);
    expect(asked, ['[c9, c8, c7] false', '[c8, c7] true']);
  });

  test('a quote taken into its editor is the quote editor\'s, to the model', () {
    final card = AssistantWriteCard(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'create_quote',
        call: mapAssistantToolCall('create_quote', {
          'client_id': 'c1',
          'line_items': [
            {'cost': 1, 'quantity': 1},
          ],
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      ),
    );
    expect(card.doc, AssistantDoc.quote);
    expect(
      assistantOpenedInEditor(card.doc),
      'The user opened this in the quote editor to finish it; it is not saved '
      'yet.',
    );
  });

  test('a payment that can\'t be recorded can\'t be approved, and the model '
      'hears why', () async {
    Future<(AssistantViewModel, List<String>)> blocked() async {
      final model = _Model([
        _turn(
          tool: 'enter_payment',
          input: {
            'client_id': 'c1',
            'amount': 100,
            'invoices': [
              {'invoice_id': 'A', 'amount': 100},
            ],
          },
        ),
        _turn(text: 'Only 40 is owed. Record 40?'),
      ]);
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (_, {card, expectedTotal}) => throw StateError('never run'),
        loadCard: (write) async => AssistantCardData(
          payment: planPayment(
            write.call.data,
            date: Date.today(),
            invoices: {
              'A': AssistantDocFacts.fromJson(const {
                'id': 'A',
                'number': '0042',
                'client_id': 'c1',
                'status_id': 3,
                'amount': 100,
                'balance': 40,
              }),
            },
            checks: AssistantPlanChecks(
              mayEdit: (_) => true,
              filesEInvoices: false,
              isVerifactu: false,
            ),
            defaults: const AssistantPaymentDefaults(currencyCode: 'USD'),
          ),
        ),
      );
      await vm.send('Acme paid 100');
      await Future<void>.delayed(Duration.zero);
      return (vm, model.results);
    }

    const why =
        'The user declined. Nothing changed. It could not be approved: '
        'invoice 0042 (owes only 40).';
    final (vm, results) = await blocked();
    final card = (vm.items.last as AssistantReplyItem).writes.single;
    expect(card.approvable, isFalse);
    await vm.approve(card);
    expect(card.state, AssistantWriteState.waiting);
    await vm.decline(card);
    await vm.send('so?');
    expect(results, [why]);

    // Or the user just answers.
    final (other, heard) = await blocked();
    await other.send('so?');
    expect(heard, [why]);
  });

  test('a lookup that fails leaves the link unnamed', () async {
    final vm = _vm(
      _Model([_turn(text: 'See [[client:c9]].')]),
      loadRecords: (refs, {fetchMissing = false}) async =>
          throw StateError('db'),
    );
    await vm.send('q');
    await Future<void>.delayed(Duration.zero);
    expect(vm.recordLabel('client', 'c9'), isNull);
  });

  test(
    'an answer the app draws: under the reply once it is whole, the last '
    'search\'s, and no step to take from what was read is lost to it',
    () async {
      final vm = AssistantViewModel(
        contextBlock: (_) => '',
        newLoop: () => AssistantLoop(
          model: _Model([
            _turn(tool: 'get_invoice', input: {'id': 'A'}),
            _turn(tool: 'find_setting', input: {'query': 'first'}),
            _turn(tool: 'find_setting', input: {'query': 'second'}),
            _turn(text: 'That one.'),
          ]),
          tools: _OneInvoice(),
          device: _Links(),
          projector: AssistantResultProjector(
            clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
          ),
          toolsHash: 'h',
          phase: AssistantPhase.readOnly,
        ),
      );
      var whileStreaming = 0;
      vm.addListener(() {
        final reply = vm.items.last;
        if (reply is AssistantReplyItem && reply.streaming) {
          whileStreaming += reply.unplacedAnswers.length;
        }
      });
      await vm.send('q');

      final reply = vm.items.last as AssistantReplyItem;
      expect(whileStreaming, 0);
      expect(reply.results, hasLength(3));
      final shown =
          reply.unplacedAnswers.single.answer! as AssistantLinksAnswer;
      expect(shown.links.single.title, 'second');
      expect(
        [
          for (final s in vm.followUpsFor(reply, const AssistantAbilities()))
            '$s',
        ],
        ['assistant_next_client_invoices{client: Acme}'],
      );
      vm.dispose();
    },
  );

  test('next steps: under the newest reply, and on the receipt of the newest '
      'change, never while one waits', () async {
    const can = AssistantAbilities(
      changes: true,
      editInvoices: true,
      sendEmails: true,
    );
    final vm = _vm(
      _Model([
        _turn(tool: 'mark_invoices_sent', input: _markPaid),
        _turn(text: 'Done.'),
        _turn(text: 'Anything else?'),
      ]),
      phase: AssistantPhase.pitchWrites,
      runWrite: (_, {card, expectedTotal}) async => const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: 'ok',
        recordIds: ['A'],
      ),
    );
    await vm.send('mark A sent');
    await Future<void>.delayed(Duration.zero);
    final proposed = vm.items.last as AssistantReplyItem;
    final card = proposed.writes.single;
    expect(vm.followUpsFor(proposed, can), isEmpty);
    expect(vm.receiptFollowUps(card, can), isEmpty);

    await vm.approve(card);
    expect(vm.receiptFollowUps(card, can).map((s) => s.labelKey), [
      'assistant_next_email_it',
    ]);

    // The conversation moved on.
    await vm.send('thanks');
    expect(vm.receiptFollowUps(card, can), isEmpty);
  });

  test('reminders for all a long list showed lead to its next page', () async {
    Future<List<String>> after(List<String> sent, Set<String> skipped) async {
      final vm = AssistantViewModel(
        contextBlock: (_) => '',
        loadCard: (_) async => const AssistantCardData(),
        runWrite: (_, {card, expectedTotal}) async => AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: 'ok',
          recordIds: sent,
          skipped: {for (final id in skipped) id: 'x'},
        ),
        newLoop: () => AssistantLoop(
          model: _Model([
            _turn(tool: 'find_invoices', input: {'status': 'overdue'}),
            _turn(text: 'Two of 42: [[results:r1]]'),
            _turn(
              tool: 'send_invoice_reminders',
              input: {
                'invoice_ids': ['A', 'B'],
              },
            ),
            _turn(text: 'Sent.'),
          ]),
          tools: _Tools(total: 27),
          projector: AssistantResultProjector(clientLookup: (_) => null),
          toolsHash: 'h',
          phase: AssistantPhase.pitchWrites,
        ),
      );
      await vm.send('what is overdue?');
      await vm.send('remind them');
      await Future<void>.delayed(Duration.zero);
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      await vm.approve(card);
      final next = [
        for (final s in vm.receiptFollowUps(card, const AssistantAbilities()))
          '$s',
      ];
      vm.dispose();
      return next;
    }

    expect(await after(['A'], {'B'}), ['assistant_next_more{count: 25}']);
    // Only some of them: the rest of this page is still to do.
    expect(await after(['A'], {}), isEmpty);
  });

  test('the record on screen rides in the context', () async {
    final model = _Model([_turn(text: 'ok')]);
    final vm = AssistantViewModel(
      newLoop: () => AssistantLoop(
        model: model,
        tools: _Tools(),
        projector: AssistantResultProjector(clientLookup: (_) => null),
        toolsHash: 'h',
        phase: AssistantPhase.readOnly,
      ),
      contextBlock: (screen) => '<context>viewing $screen</context>',
    );
    await vm.send('what is this?', screen: 'invoice A1');
    expect(model.contexts.single, '<context>viewing invoice A1</context>');
  });

  test('a reply the server was too busy for can be tried again', () async {
    final model = _Model([
      const AssistantModelRefused('upstream_busy'),
      _turn(text: 'Two are overdue.'),
    ]);
    final vm = _vm(model);

    await vm.send('What is overdue?');
    expect((vm.items.last as AssistantReplyItem).notice, AssistantNotice.busy);
    expect(vm.canRetry, isTrue);

    await vm.retry();

    final reply = vm.items.last as AssistantReplyItem;
    expect(reply.text.toString(), 'Two are overdue.');
    expect(vm.canRetry, isFalse);
    // The question is asked once, not twice.
    expect(vm.items.whereType<AssistantUserItem>(), hasLength(1));
  });

  test('a chat the server refuses for good is not tried again', () async {
    final vm = _vm(_Model([const AssistantModelRefused('invalid_request')]));
    await vm.send('q');
    expect(vm.canRetry, isFalse);
  });

  test('blank text and a second send while working are ignored', () async {
    final model = _Model([_turn(text: 'hi')]);
    final vm = _vm(model);
    await vm.send('   ');
    expect(vm.items, isEmpty);
    final first = vm.send('one');
    await vm.send('two');
    await first;
    expect(vm.items.whereType<AssistantUserItem>().map((i) => i.text), ['one']);
  });

  test('a server refusal ends the reply with its notice', () async {
    for (final (code, notice) in [
      ('budget_exhausted', AssistantNotice.limit),
      ('upstream_busy', AssistantNotice.busy),
      ('paused', AssistantNotice.paused),
      ('consent_required', AssistantNotice.consentRequired),
      ('offline', AssistantNotice.offline),
      ('invalid_request', AssistantNotice.chatEnded),
      ('something_new', AssistantNotice.error),
    ]) {
      final vm = _vm(_Model([AssistantModelRefused(code)]));
      await vm.send('q');
      expect(
        (vm.items.last as AssistantReplyItem).notice,
        notice,
        reason: code,
      );
    }
  });

  for (final code in ['budget_exhausted', 'paused']) {
    test('$code: never over before the server says', () async {
      const wait = Duration(hours: 5);
      final answered = DateTime.now();
      final vm = _vm(_Model([AssistantModelRefused(code, retryAfter: wait)]));
      await vm.send('q');
      final resets = (vm.items.last as AssistantReplyItem).resetsAt!;
      // The answer took a moment to arrive.
      expect(
        resets.isBefore(answered.add(wait + const Duration(seconds: 20))),
        isFalse,
      );
      expect(
        resets.difference(answered),
        lessThan(wait + const Duration(minutes: 1)),
      );
    });
  }

  test('the round cap offers Continue, which resumes', () async {
    final again = _turn(tool: 'list_tax_rates');
    final vm = _vm(_Model([again, again, _turn(text: 'done')]), maxRounds: 2);
    await vm.send('q');
    expect(vm.canContinue, isTrue);
    await vm.continueRun();
    expect(vm.canContinue, isFalse);
    expect((vm.items.last as AssistantReplyItem).text.toString(), 'done');
  });

  test('stop ends the reply as stopped', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
    ]);
    final vm = _vm(model);
    final run = vm.send('q');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.stop();
    await run;
    expect(
      (vm.items.last as AssistantReplyItem).notice,
      AssistantNotice.stopped,
    );
    expect(vm.isWorking, isFalse);
  });

  test(
    'a reply being written when the app goes to the background carries on',
    () async {
      final model = _Model([
        [
          {'type': 'message_start', 'message': <String, Object?>{}},
          {'type': '__hang'},
        ],
      ]);
      final vm = _vm(model);
      final run = vm.send('q');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      vm.interrupt();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(vm.isStreaming, isTrue);
      expect(model.current!.cancelled, isFalse);
      vm.stop();
      await run;
      // Their own stop is a stop.
      expect(
        (vm.items.last as AssistantReplyItem).notice,
        AssistantNotice.stopped,
      );
    },
  );

  group('a message sent while a reply is written', () {
    const hanging = <Map<String, Object?>>[
      {'type': 'message_start', 'message': <String, Object?>{}},
      {'type': '__hang'},
    ];

    test('stops it, then goes', () async {
      final model = _Model([hanging, _turn(text: 'Two.')]);
      final vm = _vm(model);
      unawaited(vm.send('one'));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final next = vm.send('two', interrupts: true);
      expect(vm.isInterrupting, isTrue);
      // Once.
      unawaited(vm.send('three', interrupts: true));
      await next;

      expect(vm.isInterrupting, isFalse);
      expect(model.requests.map((r) => r.text), ['one', 'two']);
      expect(vm.items.whereType<AssistantUserItem>().map((i) => i.text), [
        'one',
        'two',
      ]);
      final [first, last] = vm.items.whereType<AssistantReplyItem>().toList();
      expect(first.notice, AssistantNotice.stopped);
      expect('${last.text}', 'Two.');
    });

    test('is not held up by one still being sent', () async {
      final gate = Completer<void>();
      final model = _SlowModel([_turn(text: 'x'), _turn(text: 'Two.')], gate);
      final vm = _vm(model);
      unawaited(vm.send('one'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final next = vm.send('two', interrupts: true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      // Said, though it goes only once the first was taken.
      expect(vm.items.whereType<AssistantUserItem>().last.text, 'two');
      expect(vm.isInterrupting, isFalse);
      expect(model.requests, hasLength(1));
      gate.complete();
      await next;
      expect(model.requests.map((r) => r.text), ['one', 'two']);
      expect('${(vm.items.last as AssistantReplyItem).text}', 'Two.');
    });

    test('is ignored while a change is being made', () async {
      final release = Completer<void>();
      final model = _Model([
        _turn(tool: 'mark_invoices_paid', input: _markPaid),
        _turn(text: 'Done.'),
      ]);
      final vm = _vm(
        model,
        phase: AssistantPhase.pitchWrites,
        runWrite: (_, {card, expectedTotal}) async {
          await release.future;
          return const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: 'ok',
          );
        },
      );
      await vm.send('mark A paid');
      await Future<void>.delayed(Duration.zero);
      final card = (vm.items.last as AssistantReplyItem).writes.single;
      final approving = vm.approve(card);
      await vm.send('wait', interrupts: true);
      expect(model.requests, hasLength(1));
      expect(card.state, AssistantWriteState.running);
      release.complete();
      await approving;
      expect(model.results, ['ok']);
    });
  });

  test(
    'a reply in progress elsewhere can be stopped, and the message sent',
    () async {
      final model = _Model([
        const AssistantModelRefused('message_in_progress', messageId: 'm9'),
        _turn(text: 'Hi'),
      ]);
      final vm = _vm(model);
      await vm.send('q');
      expect(
        (vm.items.last as AssistantReplyItem).notice,
        AssistantNotice.otherReply,
      );
      expect(vm.canRetry, isFalse);
      expect(vm.canStopOther, isTrue);
      await vm.stopOtherAndSend();
      expect(model.stopped, ['m9']);
      expect('${(vm.items.last as AssistantReplyItem).text}', 'Hi');
      expect(vm.canStopOther, isFalse);
    },
  );

  test('a chat that takes no more gives back what was said', () async {
    for (final code in [
      'conversation_not_found',
      'invalid_request',
      'tools_changed',
      'too_long',
    ]) {
      final model = _Model([
        _turn(text: 'Hi'),
        AssistantModelRefused(code),
        AssistantModelRefused(code),
      ]);
      final vm = _vm(model);
      final filled = <String>[];
      vm.fillComposer = filled.add;
      await vm.send('hello');
      await vm.send('a long question');
      expect((vm.items.last as AssistantReplyItem).notice, isNotNull);
      expect(filled, ['a long question'], reason: code);
      // For New chat.
      vm.newChat();
      expect(vm.draft, 'a long question');
      expect(vm.items, isEmpty);
    }
  });

  test('sending where a chat takes no more starts another', () async {
    for (final code in [
      'conversation_not_found',
      'invalid_request',
      'tools_changed',
      'too_long',
    ]) {
      final model = _Model([
        _turn(text: 'Hi'),
        AssistantModelRefused(code),
        _turn(text: 'Three.'),
        _turn(text: 'And more.'),
      ]);
      final vm = _vm(model);
      await vm.send('hello');
      await vm.send('how many?');
      vm.draft = '';
      await vm.send('how many?');
      // Only what is in this one: the model has read no more.
      expect(vm.items, hasLength(2), reason: code);
      expect((vm.items.first as AssistantUserItem).text, 'how many?');
      expect('${(vm.items.last as AssistantReplyItem).text}', 'Three.');
      expect(model.requests.last.text, 'how many?');
      // The old one is gone, and this one goes on.
      expect(vm.canUndoNewChat, isFalse);
      await vm.send('and?');
      expect(vm.items, hasLength(4));
    }
  });

  test('what comes back goes ahead of what was typed since', () async {
    final vm = _vm(
      _Model([const AssistantModelRefused('conversation_not_found')]),
    );
    final run = vm.send('one');
    vm.draft = 'two';
    await run;
    expect(vm.draft, 'one\n\ntwo');
  });

  test('New chat deletes the last one only once something is said', () async {
    final models = <_Model>[];
    final vm = AssistantViewModel(
      newLoop: () {
        final model = _Model([_turn(text: 'a'), _turn(text: 'b')]);
        models.add(model);
        return AssistantLoop(
          model: model,
          tools: _Tools(),
          projector: AssistantResultProjector(clientLookup: (_) => null),
          toolsHash: 'h',
          phase: AssistantPhase.readOnly,
        );
      },
      contextBlock: (_) => '',
    );
    await vm.send('one');
    vm.newChat();
    expect(models.first.forgotten, isFalse);
    vm.undoNewChat();
    await vm.send('two');
    expect(models.first.forgotten, isFalse);
    vm.newChat();
    await vm.send('three');
    expect(models.first.forgotten, isTrue);
    expect(models.last.forgotten, isFalse);
  });

  test('interrupted in the middle of a lookup, Retry says so: nobody told the '
      'model to stop', () async {
    final model = _Model([
      _turn(tool: 'find_setting', input: {'query': 'logo'}),
      _turn(text: 'In Company Details.'),
    ]);
    final looking = Completer<void>();
    final vm = AssistantViewModel(
      contextBlock: (_) => '',
      newLoop: () => AssistantLoop(
        model: model,
        tools: _Tools(),
        device: _Slow(looking),
        projector: AssistantResultProjector(clientLookup: (_) => null),
        toolsHash: 'h',
        phase: AssistantPhase.readOnly,
      ),
    );
    final run = vm.send('q');
    await looking.future;
    vm.interrupt();
    await run;
    expect(
      (vm.items.last as AssistantReplyItem).notice,
      AssistantNotice.interrupted,
    );
    await vm.retry();
    expect(model.sent.last, contains('Interrupted before it finished'));
    expect(model.sent.last, isNot(contains('user stopped')));
    vm.dispose();
  });

  test('a new chat forgets the conversation', () async {
    final vm = _vm(_Model([_turn(text: 'a'), _turn(text: 'b')]));
    await vm.send('first');
    vm.newChat();
    expect(vm.items, isEmpty);
    await vm.send('second');
    expect(vm.items, hasLength(2));
  });

  test('a reply New chat replaced changes nothing in the new chat', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
      _turn(text: 'fresh'),
    ]);
    final vm = _vm(model);
    final old = vm.send('old question');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.newChat();
    await old;
    await vm.send('new question');
    final reply = vm.items.last as AssistantReplyItem;
    expect(reply.text.toString(), 'fresh');
    expect(reply.notice, isNull);
    expect(vm.items, hasLength(2));
  });

  test('a refusal is reported with its code', () async {
    final codes = <String>[];
    final vm = AssistantViewModel(
      newLoop: () => AssistantLoop(
        model: _Model([const AssistantModelRefused('consent_required')]),
        tools: _Tools(),
        projector: AssistantResultProjector(clientLookup: (_) => null),
        toolsHash: 'h',
        phase: AssistantPhase.readOnly,
      ),
      contextBlock: (_) => '',
      onRefused: codes.add,
    );
    await vm.send('q');
    expect(codes, ['consent_required']);
  });

  test('no notification after dispose', () async {
    final model = _Model([
      [
        {'type': 'message_start', 'message': <String, Object?>{}},
        {'type': '__hang'},
      ],
    ]);
    final vm = _vm(model);
    final run = vm.send('q');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    vm.dispose();
    await run;
  });

  test('a retired conversation finishes its change but asks the model '
      'nothing more', () async {
    final model = _Model([
      _turn(tool: 'mark_invoices_paid', input: _markPaid),
      _turn(text: 'must not be asked'),
    ]);
    final release = Completer<void>();
    final vm = _vm(
      model,
      phase: AssistantPhase.pitchWrites,
      runWrite: (_, {card, expectedTotal}) async {
        await release.future;
        return const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: 'ok',
        );
      },
    );
    await vm.send('mark A paid');
    final card = (vm.items.last as AssistantReplyItem).writes.single;
    await Future<void>.delayed(Duration.zero);

    final approving = vm.approve(card);
    vm.retire();
    release.complete();
    await approving;

    expect(card.state, AssistantWriteState.done);
    expect(model.turns, hasLength(1));
  });
}
