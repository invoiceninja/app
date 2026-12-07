import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

const _day = Date(2026, 12, 4);
const _euros = AssistantPaymentDefaults(currencyCode: 'EUR');
const _jane = {
  'id': 'k1',
  'first_name': 'Jane',
  'email': 'jane@acme.com',
  'is_primary': true,
  'send_email': true,
};

Map<String, Object?> _invoice(
  String id, {
  int status = 2,
  Object balance = 100,
  String client = 'c1',
  bool deleted = false,
  List<String> invited = const ['k1'],
}) => {
  'id': id,
  'number': 'N-$id',
  'client_id': client,
  'status_id': status,
  'amount': 100,
  'balance': balance,
  'is_deleted': deleted,
  'invitations': [
    for (final c in invited) {'client_contact_id': c},
  ],
};

Map<String, Object?> _payment(
  String id, {
  Object amount = 100,
  int status = 4,
  bool deleted = false,
  String date = '2026-12-04',
  String user = 'u1',
  String reference = '',
  String type = '',
  Map<String, Object?> paid = const {'A': 100},
}) => {
  'id': id,
  'number': 'P-$id',
  'client_id': 'c1',
  'user_id': user,
  'status_id': '$status',
  'amount': amount,
  'applied': amount,
  'refunded': 0,
  'date': date,
  'type_id': type,
  'transaction_reference': reference,
  'is_manual': true,
  'is_deleted': deleted,
  'paymentables': [
    for (final e in paid.entries) {'invoice_id': e.key, 'amount': e.value},
  ],
};

AssistantPendingWrite _enter([Map<String, Object?> input = const {}]) {
  final asked = {
    'client_id': 'c1',
    'amount': 100,
    'invoices': [
      {'invoice_id': 'A', 'amount': 100},
    ],
    ...input,
  };
  return AssistantPendingWrite(
    toolUseId: 'tu_1',
    name: 'enter_payment',
    call: mapAssistantToolCall(
      'enter_payment',
      asked,
      phase: AssistantPhase.pitchWrites,
      paymentTypes: AssistantPaymentTypes(const {
        '15': ['Check'],
      }),
    ),
    input: asked,
    tainted: const {},
  );
}

AssistantPendingWrite _receipts(List<String> ids) => AssistantPendingWrite(
  toolUseId: 'tu_1',
  name: 'email_payment_receipts',
  call: mapAssistantToolCall('email_payment_receipts', {
    'payment_ids': ids,
  }, phase: AssistantPhase.pitchWrites),
  tainted: const {},
);

/// A server: its records by `tool:id`, and the payments a list reads.
class _Server {
  _Server({
    Map<String, Map<String, Object?>> records = const {},
    List<Map<String, Object?>> payments = const [],
    this.answer,
  }) : records = {
         'clients:c1': {
           'id': 'c1',
           'contacts': [_jane],
         },
         'invoices:A': _invoice('A'),
         ...records,
       },
       payments = [...payments];

  final Map<String, Map<String, Object?>> records;
  final List<Map<String, Object?>> payments;
  AssistantWriteCallResult Function(McpCall call)? answer;

  /// `tool:id` the user may not see, or that can't be read just now.
  Set<String> denied = {};
  Set<String> unreadable = {};
  final reads = <McpCall>[];
  final writes = <McpCall>[];

  Future<AssistantToolOutcome> read(McpCall call) async {
    reads.add(call);
    final key = call.operation == 'index'
        ? call.tool
        : '${call.tool}:${call.parameters.values.single}';
    if (denied.contains(key)) {
      return const AssistantToolFailed('Not allowed.', denied: true);
    }
    if (unreadable.contains(key)) return const AssistantToolFailed('Offline.');
    if (call.operation == 'index') {
      return AssistantToolSucceeded({'data': payments});
    }
    final record = records[key];
    return record == null
        ? const AssistantToolFailed(kAssistantNoSuchRecord)
        : AssistantToolSucceeded({'data': record});
  }

  Future<AssistantWriteCallResult> write(McpCall call) async {
    writes.add(call);
    return answer?.call(call) ??
        AssistantWriteCallDone({
          'data': {'id': 'P1', 'number': '0012', 'amount': call.data['amount']},
        });
  }
}

class _Reads implements AssistantToolPort {
  _Reads(this.server);
  final _Server server;
  @override
  Future<AssistantToolOutcome> run(McpCall call) {
    // As the port checks it.
    expect(checkMcpFloor(call), isNull);
    return server.read(call);
  }
}

class _Writes implements AssistantWriteCallPort {
  _Writes(this.server);
  final _Server server;
  @override
  Future<AssistantWriteCallResult> run(McpCall call) {
    expect(checkMcpFloor(call), isNull);
    return server.write(call);
  }
}

class _Log implements AssistantWriteLog {
  final finished = <(String, List<String>)>[];
  @override
  Future<String> begin({
    required String tool,
    required List<String> ids,
    required String toolUseId,
    required String argsHash,
  }) async => 'w1';

  @override
  Future<void> finish(
    String writeId, {
    required String outcome,
    List<String> executedIds = const [],
    List<String> skippedIds = const [],
  }) async => finished.add((outcome, executedIds));
}

({AssistantWriteService service, _Log log, List<AssistantWriteOutcome> fresh})
_service(
  _Server server, {
  AssistantPaymentDefaults defaults = _euros,
  AssistantWriteGates gates = const AssistantWriteGates(
    canCreatePayment: true,
    maySendEmails: true,
    userId: 'u1',
  ),
  AssistantPlanChecks? checks,
  Set<String> receiptsToAll = const {},
}) {
  final log = _Log();
  final fresh = <AssistantWriteOutcome>[];
  return (
    service: AssistantWriteService(
      reads: _Reads(server),
      writes: _Writes(server),
      log: log,
      gates: () => gates,
      checks: (doc, records) async =>
          checks ??
          AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
          ),
      refresh: (doc, o) async {
        expect(doc, AssistantDoc.payment);
        fresh.add(o);
      },
      paymentDefaults: (_, _) async => defaults,
      receiptsToAll: (ids) async => ids.intersection(receiptsToAll),
      today: () => _day,
    ),
    log: log,
    fresh: fresh,
  );
}

Decimal _d(String v) => Decimal.parse(v);

void main() {
  group('the card', () {
    Future<AssistantPaymentPlan> plan(
      Map<String, Object?> input, {
      _Server? server,
      AssistantPaymentDefaults defaults = _euros,
      AssistantPlanChecks? checks,
    }) async => (await _service(
      server ?? _Server(),
      defaults: defaults,
      checks: checks,
    ).service.paymentPlanFor(_enter(input)))!;

    test('says what each invoice gets and what is left of it', () async {
      final p = await plan(
        {
          'amount': 150,
          'invoices': [
            {'invoice_id': 'A', 'amount': 100},
            {'invoice_id': 'B', 'amount': 30},
          ],
        },
        server: _Server(
          records: {'invoices:B': _invoice('B', status: 3, balance: 80)},
        ),
      );
      expect(p.isBlocked, isFalse);
      expect([for (final l in p.lines) l.left], [_d('0'), _d('50')]);
      expect(p.applied, _d('130'));
      expect(p.unapplied, _d('20'));
    });

    test('fills in the day, and the client\'s usual type', () async {
      final p = await plan(
        const {},
        defaults: const AssistantPaymentDefaults(
          currencyCode: 'EUR',
          typeId: '1',
          typeNames: {'1': 'Überweisung'},
        ),
      );
      expect(p.date, _day);
      expect((p.typeId, p.typeName), ('1', 'Überweisung'));
      // And both are sent, so what is saved is what it showed.
      expect(p.data, {
        'client_id': 'c1',
        'amount': 100,
        'invoices': [
          {'invoice_id': 'A', 'amount': 100},
        ],
        'email_receipt': 'false',
        'date': '2026-12-04',
        'type_id': '1',
      });
      expect(checkMcpFloor(p.call, tool: 'enter_payment'), isNull);

      // Unless the user said.
      final said = await plan(
        {'payment_type': 'check', 'date': '2026-11-30'},
        defaults: const AssistantPaymentDefaults(
          currencyCode: 'EUR',
          typeId: '1',
        ),
      );
      expect((said.typeId, said.date), ('15', const Date(2026, 11, 30)));
    });

    test('whom its receipt goes to is not known where the client\'s group '
        'isn\'t here to say', () async {
      for (final (toAll, known) in [(null, false), (false, true)]) {
        final p = await plan(
          {'email_receipt': true},
          defaults: AssistantPaymentDefaults(
            currencyCode: 'EUR',
            receiptToAll: toAll,
          ),
        );
        expect(p.emailsReceipt, isTrue);
        expect(p.recipients != null, known);
        // It still goes out, to whom the server says.
        expect(p.problemKey, known ? p.problemKey : isNull);
      }
    });

    test('an invoice that can\'t take its part stops it all', () async {
      for (final (invoice, key) in [
        (_invoice('A', client: 'c2'), 'assistant_payment_other_client'),
        (_invoice('A', deleted: true), 'assistant_skip_deleted'),
        (_invoice('A', status: 1), 'assistant_payment_draft'),
        (_invoice('A', status: 4, balance: 0), 'assistant_skip_paid'),
        (_invoice('A', status: 5), 'assistant_skip_cancelled'),
        (_invoice('A', status: 6), 'assistant_skip_reversed'),
        (_invoice('A', balance: 0), 'assistant_skip_paid'),
        (_invoice('A', balance: -20), 'assistant_skip_paid'),
        (_invoice('A', balance: 99.99), 'assistant_payment_over_balance'),
      ]) {
        final p = await plan(
          const {},
          server: _Server(records: {'invoices:A': invoice}),
        );
        expect(p.lines.single.problemKey, key);
        expect(p.problemKey, 'assistant_payment_invoices');
      }
      // Gone, or not the user's to see.
      final server = _Server()..denied = {'invoices:A'};
      expect(
        (await plan(const {}, server: server)).lines.single.problemKey,
        'assistant_skip_no_view',
      );
      server
        ..denied = {}
        ..records.remove('invoices:A');
      final gone = await plan(const {}, server: server);
      expect(gone.lines.single.problemKey, 'assistant_skip_not_found');
      // Being changed on this device.
      for (final (unsynced, open, key) in [
        ({'A'}, <String>{}, 'assistant_unsynced'),
        (<String>{}, {'A'}, 'assistant_open_editor'),
      ]) {
        final p = await plan(
          const {},
          checks: AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
            unsynced: unsynced,
            openInEditor: open,
          ),
        );
        expect(p.lines.single.problemKey, key);
      }
      // What the model hears, so it can ask for something that can be done.
      final over = await plan(
        const {},
        server: _Server(records: {'invoices:A': _invoice('A', balance: 40)}),
      );
      expect(over.problemText, 'invoice N-A (owes only 40)');
    });

    test('money in another currency, or no one knows which, is '
        'refused', () async {
      expect((await plan({'currency': 'eur'})).problemKey, isNull);
      expect(
        (await plan({'currency': 'USD'})).problemKey,
        'assistant_payment_currency',
      );
      expect(
        (await plan(
          const {},
          defaults: const AssistantPaymentDefaults(),
        )).problemKey,
        'assistant_payment_currency_unknown',
      );
    });

    test('money left over is refused where the settings allow none', () async {
      const strict = AssistantPaymentDefaults(
        currencyCode: 'EUR',
        allowsUnapplied: false,
      );
      expect((await plan(const {}, defaults: strict)).problemKey, isNull);
      expect(
        (await plan({'amount': 120}, defaults: strict)).problemKey,
        'assistant_payment_unapplied_off',
      );
      expect((await plan({'amount': 120})).problemKey, isNull);
    });

    test('a deleted client\'s, or one the user may not see, is '
        'refused', () async {
      final server = _Server(
        records: {
          'clients:c1': {'id': 'c1', 'is_deleted': true},
        },
      );
      expect(
        (await plan(const {}, server: server)).problemKey,
        'assistant_client_archived',
      );
      server.denied = {'clients:c1'};
      expect(
        (await plan(const {}, server: server)).problemKey,
        'assistant_skip_client_hidden',
      );
    });

    test('flags a payment of the same client, amount and day', () async {
      Future<Set<String>> twins(
        List<Map<String, Object?>> payments, {
        List<Decimal> queued = const [],
      }) async => (await plan(
        const {},
        server: _Server(payments: payments),
        defaults: AssistantPaymentDefaults(
          currencyCode: 'EUR',
          queuedAmounts: queued,
        ),
      )).duplicates;

      expect(await twins([_payment('P1', amount: '100.00')]), {'P1'});
      expect(
        await twins([
          _payment('P1', amount: 99),
          _payment('P2', date: '2026-12-03'),
          _payment('P3', status: 3),
          _payment('P4', deleted: true),
          {..._payment('P5'), 'client_id': 'c2'},
        ]),
        isEmpty,
      );
      // One entered on this device that never left it.
      expect(await twins([], queued: [_d('100')]), {kQueuedPayment});

      // Asked of the server by client and day.
      final server = _Server();
      await plan({'date': '2026-11-30'}, server: server);
      expect(
        server.reads.singleWhere((c) => c.tool == 'payments').query,
        containsPair('date_range', 'date,2026-11-30,2026-11-30 23:59:59'),
      );
    });

    test('is never drawn from what couldn\'t be read', () async {
      for (final key in ['clients:c1', 'invoices:A', 'payments']) {
        final server = _Server()..unreadable = {key};
        await expectLater(
          plan(const {}, server: server),
          throwsA(isA<AssistantReadFailed>()),
        );
      }
    });

    test('a receipt names who gets it, and nobody to get one is '
        'refused', () async {
      final quiet = await plan(const {});
      expect(quiet.emailsReceipt, isFalse);
      expect(AssistantCardData(payment: quiet).receiptClients, isEmpty);

      final p = await plan({'email_receipt': true});
      expect(p.recipients!.map((c) => c.email), ['jane@acme.com']);
      expect(AssistantCardData(payment: p).receiptClients, {'c1'});

      final nobody = await plan(
        {'email_receipt': true},
        server: _Server(
          records: {
            'clients:c1': {'id': 'c1', 'contacts': <Object?>[]},
          },
        ),
      );
      expect(nobody.problemKey, 'assistant_receipt_no_recipient');
      expect(AssistantCardData(payment: nobody).receiptClients, isEmpty);
    });

    test('a receipt goes to a main contact who unsubscribed, as the server '
        'sends it', () async {
      final p = await plan(
        {'email_receipt': true},
        server: _Server(
          records: {
            'clients:c1': {
              'id': 'c1',
              'contacts': [
                {..._jane, 'is_locked': true},
                {'id': 'k3', 'email': 'cc@acme.com', 'cc_only': true},
              ],
            },
          },
        ),
      );
      expect(p.problemKey, isNull);
      expect(p.recipients!.single.email, 'jane@acme.com');
      expect(p.recipients!.single.isLocked, isTrue);
      expect(p.cc.single.email, 'cc@acme.com');
    });

    test('an amount finer than its currency goes back, unless it is what an '
        'invoice owes', () async {
      const cents = AssistantPaymentDefaults(currencyCode: 'EUR', decimals: 2);
      Future<AssistantPaymentPlan> pay(
        num amount, [
        Map<String, num> parts = const {},
      ]) => plan(
        {
          'amount': amount,
          'invoices': [
            for (final e in parts.entries)
              {'invoice_id': e.key, 'amount': e.value},
          ],
        },
        server: _Server(
          records: {'invoices:B': _invoice('B', balance: 10.005)},
        ),
        defaults: cents,
      );
      for (final p in [
        await pay(10.005),
        await pay(20, {'A': 10.005}),
        // Part of what it owes, and more than all of it.
        await pay(10, {'B': 9.005}),
        await pay(12.555, {'B': 10.005}),
      ]) {
        expect(p.problemKey, 'assistant_amount_decimals');
        expect(p.problemText, contains('exact amount'));
      }
      for (final p in [
        await pay(10.05),
        await pay(10.005, {'B': 10.005}),
        await pay(20, {'B': 10.005}),
        await pay(20.005, {'A': 10, 'B': 10.005}),
      ]) {
        expect(p.problemKey, isNull);
      }
      // None of a currency with none.
      expect(
        (await plan(
          const {'amount': 100.5, 'invoices': <Object>[]},
          defaults: const AssistantPaymentDefaults(
            currencyCode: 'JPY',
            decimals: 0,
          ),
        )).problemKey,
        'assistant_amount_decimals',
      );
    });

    test(
      'a client there isn\'t is refused, never read again and again',
      () async {
        final p = await plan(
          const {'client_id': 'c9', 'invoices': <Object>[]},
          // As the app's own, which has no such client either.
          server: _Server(),
        );
        expect(p.problemKey, 'assistant_client_missing');
        expect(p.problemText, contains('find_clients'));
      },
    );

    test('a receipt where emails are off, or a user who may not, can\'t be '
        'approved', () {
      String? blocked(AssistantWriteGates gates, [bool receipt = true]) =>
          _service(
            _Server(),
            gates: gates,
          ).service.blockedKey(_enter({'email_receipt': receipt}));
      const noEmails = AssistantWriteGates(
        canCreatePayment: true,
        maySendEmails: false,
      );
      expect(blocked(noEmails), 'assistant_emails_disabled');
      expect(blocked(noEmails, false), isNull);
      expect(
        blocked(
          const AssistantWriteGates(
            canCreatePayment: false,
            maySendEmails: true,
            cannotCreate: {
              AssistantDoc.payment: 'assistant_no_create_payments',
            },
          ),
        ),
        'assistant_no_create_payments',
      );
    });
  });

  group('recording it', () {
    Future<AssistantWriteOutcome> approve(
      _Server server, {
      Map<String, Object?> input = const {},
      void Function(_Server server)? meanwhile,
      AssistantWriteService? service,
      AssistantPaymentPlan? card,
    }) async {
      final s = service ?? _service(server).service;
      final write = _enter(input);
      final plan = card ?? await s.paymentPlanFor(write);
      meanwhile?.call(server);
      return s.run(write, card: AssistantCardData(payment: plan));
    }

    test('sends what the card showed, once', () async {
      final server = _Server();
      final s = _service(server);
      final out = await approve(server, service: s.service);
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['P1']);
      expect(out.numbers, {'P1': '0012'});
      expect(out.invoiceIds, ['A']);
      expect(out.modelText, contains('no receipt was emailed'));
      expect(server.writes.single.data, {
        'client_id': 'c1',
        'amount': 100,
        'invoices': [
          {'invoice_id': 'A', 'amount': 100},
        ],
        'email_receipt': 'false',
        'date': '2026-12-04',
      });
      expect(s.log.finished.single.$1, 'done');
      expect(s.log.finished.single.$2, ['P1']);
      expect(s.fresh, hasLength(1));
    });

    test('not while a balance changed, and says what it is now', () async {
      for (final now in [
        _invoice('A', status: 3, balance: 40),
        // More is owed: what the card showed left of it is wrong.
        _invoice('A', balance: 140),
        _invoice('A', status: 4, balance: 0),
      ]) {
        final server = _Server();
        final out = await approve(
          server,
          meanwhile: (s) => s.records['invoices:A'] = now,
        );
        expect(out.status, AssistantWriteStatus.notDone);
        expect(out.reasonKey, 'assistant_payment_changed');
        expect(out.balances, {'A': '${now['balance']}'});
        expect(out.modelText, contains('N-A owes ${now['balance']}'));
        expect(server.writes, isEmpty);
      }
    });

    test('not where one like it was recorded meanwhile', () async {
      final server = _Server(payments: [_payment('P7')]);
      // The one there already was on the card.
      expect((await approve(server)).status, AssistantWriteStatus.done);
      final out = await approve(
        server,
        meanwhile: (s) => s.payments.add(_payment('P8')),
      );
      expect(out.reasonKey, 'assistant_payment_recorded_since');
      expect(server.writes, hasLength(1));
    });

    test('not to other people than the card showed', () async {
      final server = _Server();
      final out = await approve(
        server,
        input: {'email_receipt': true},
        meanwhile: (s) => s.records['clients:c1'] = {
          'id': 'c1',
          'contacts': [
            {..._jane, 'email': 'other@acme.com'},
          ],
        },
      );
      expect(out.reasonKey, 'assistant_skip_changed');
      expect(server.writes, isEmpty);
    });

    test('not one that can\'t be recorded, or was never read', () async {
      final server = _Server(records: {'invoices:A': _invoice('A', status: 1)});
      expect((await approve(server)).status, AssistantWriteStatus.notDone);
      final s = _service(server).service;
      expect((await s.run(_enter())).status, AssistantWriteStatus.notDone);
      expect(server.writes, isEmpty);
    });

    test('a server that refuses it saved nothing', () async {
      final server = _Server(
        answer: (_) =>
            const AssistantWriteCallFailed('Amounts do not balance.'),
      );
      final out = await approve(server);
      expect(out.status, AssistantWriteStatus.notDone);
      expect(out.serverMessage, 'Amounts do not balance.');
    });

    test('saved for another amount, the receipt says so', () async {
      final server = _Server(
        answer: (_) => const AssistantWriteCallDone({
          'data': {'id': 'P1', 'amount': 90},
        }),
      );
      expect((await approve(server)).expectedAmount, '100');
    });

    group('after a lost answer', () {
      _Server lost(
        List<Map<String, Object?>> appear, {
        List<Map<String, Object?>> before = const [],
        String? entityId,
      }) {
        late final _Server server;
        return server = _Server(
          payments: before,
          answer: (_) {
            server.payments.addAll(appear);
            return AssistantWriteCallUnknown(entityId: entityId);
          },
        );
      }

      test('the one new payment like it is it', () async {
        final server = lost([_payment('P1')]);
        final out = await approve(server);
        expect(out.status, AssistantWriteStatus.done);
        expect(out.recordIds, ['P1']);
        expect(out.invoiceIds, ['A']);
        // Never sent again.
        expect(server.writes, hasLength(1));
      });

      test('one of the same amount that isn\'t it settles nothing', () async {
        for (final other in [
          // Entered by a colleague; for other invoices, or none of them;
          // by check; with a reference; online; another day's.
          _payment('P1', user: 'u2'),
          _payment('P1', paid: const {'B': 100}),
          _payment('P1', paid: const {}),
          _payment('P1', paid: const {'A': 60, 'B': 40}),
          _payment('P1', type: '15'),
          _payment('P1', reference: '1042'),
          {..._payment('P1'), 'is_manual': false},
          _payment('P1', date: '2026-12-03'),
          _payment('P1', amount: 90),
          {..._payment('P1'), 'client_id': 'c2'},
        ]) {
          final server = lost([other]);
          final out = await approve(server);
          expect(out.status, AssistantWriteStatus.unknown);
          expect(out.recordIds, isEmpty);
          expect(out.modelText, contains('Do not retry'));
          expect(server.writes, hasLength(1));
        }
      });

      test(
        'one already there is not it, and two new ones are either',
        () async {
          final there = await approve(lost([], before: [_payment('P0')]));
          expect(there.status, AssistantWriteStatus.unknown);
          final two = await approve(lost([_payment('P1'), _payment('P2')]));
          expect(two.status, AssistantWriteStatus.unknown);
          expect(two.unknownIds, ['P1', 'P2']);
        },
      );

      test('a day with more payments than a page settles nothing', () async {
        final out = await approve(
          lost(
            [_payment('P1')],
            before: [for (var i = 0; i < 25; i++) _payment('X$i', amount: 1)],
          ),
        );
        expect(out.status, AssistantWriteStatus.unknown);
      });

      test('the one the server named is it, when it reads as it', () async {
        final server = lost([], entityId: 'P9')
          ..records['payments:P9'] = _payment('P9');
        expect((await approve(server)).recordIds, ['P9']);
        final other = lost([], entityId: 'P9')
          ..records['payments:P9'] = _payment('P9', user: 'u2');
        expect((await approve(other)).status, AssistantWriteStatus.unknown);
      });
    });
  });

  group('whom a receipt goes to', () {
    AssistantContact contact(
      String id, {
      bool primary = false,
      bool sends = true,
      String? email,
    }) => AssistantContact(
      id: id,
      name: id,
      email: email ?? '$id@acme.com',
      isPrimary: primary,
      sendEmail: sends,
    );

    test('the client\'s one main contact', () {
      final contacts = [
        contact('a'),
        contact('b', primary: true, sends: false),
        contact('c'),
      ];
      expect(assistantReceiptContacts(contacts, toAll: false), ['b']);
      // To all, but it paid no invoice.
      expect(assistantReceiptContacts(contacts, toAll: true), ['b']);
      expect(assistantReceiptContacts(const [], toAll: false), isEmpty);
      // No main one: the server's own order decides, which it doesn't say.
      expect(
        assistantReceiptContacts([contact('a'), contact('c')], toAll: false),
        isNull,
      );
      expect(
        assistantReceiptContacts([
          contact('a', sends: false),
          contact('c'),
        ], toAll: false),
        ['c'],
      );
    });

    test('or, to all, those its invoice was sent to', () {
      final contacts = [
        contact('a', primary: true),
        contact('b'),
        contact('c', sends: false),
        contact('d', email: ''),
      ];
      List<String>? all(List<List<String>?> invited) =>
          assistantReceiptContacts(contacts, toAll: true, invited: invited);
      expect(
        all([
          ['b', 'a', 'c', 'd'],
        ]),
        ['b', 'a'],
      );
      expect(
        all([
          ['c'],
        ]),
        isEmpty,
      );
      expect(
        all([
          ['a', 'b'],
          ['a', 'b', 'c'],
        ]),
        ['a', 'b'],
      );
      // Which of two invoices' it takes can't be told, nor who a contact that
      // isn't the client's is.
      expect(
        all([
          ['a'],
          ['a', 'b'],
        ]),
        isNull,
      );
      expect(
        all([
          ['a', 'gone'],
        ]),
        isNull,
      );
      expect(all([null]), isNull);
    });
  });

  group('emailing receipts', () {
    _Server server() => _Server(
      records: {
        for (final p in [
          _payment('P1'),
          _payment('P2', status: 5),
          _payment('P3', status: 6),
          _payment('P4', status: 3),
          _payment('P5', status: 1),
          _payment('P6', status: 2),
          _payment('P7', deleted: true),
        ])
          'payments:${p['id']}': p,
      },
    );
    const ids = ['P1', 'P2', 'P3', 'P4', 'P5', 'P6', 'P7'];

    test('only of money that came in and stayed', () async {
      final plan = (await _service(server()).service.planFor(_receipts(ids)))!;
      expect(plan.doc, AssistantDoc.payment);
      expect(plan.sendIds, ['P1', 'P2']);
      expect(plan.rows[1].warnings, ['assistant_payment_part_refunded']);
      expect(
        {for (final r in plan.rows) r.record.id: r.skipReasonKey},
        {
          'P1': null,
          'P2': null,
          'P3': 'assistant_payment_refunded',
          'P4': 'assistant_payment_failed',
          'P5': 'assistant_payment_pending',
          'P6': 'assistant_skip_cancelled',
          'P7': 'assistant_skip_deleted',
        },
      );
      expect(
        assistantRecipients(
          plan.rows.first.record,
          plan.contacts,
        )!.map((c) => c.email),
        ['jane@acme.com'],
      );
    });

    test('to those its invoice went to, where the settings say all', () async {
      final s = server()
        ..records['clients:c1'] = {
          'id': 'c1',
          'contacts': [
            _jane,
            {'id': 'k2', 'email': 'bob@acme.com'},
            {'id': 'k3', 'email': 'cc@acme.com', 'cc_only': true},
          ],
        }
        ..records['invoices:A'] = _invoice('A', invited: ['k2', 'k1']);
      final plan = (await _service(
        s,
        receiptsToAll: {'c1'},
      ).service.planFor(_receipts(['P1'])))!;
      final payment = plan.rows.single.record;
      expect(assistantRecipients(payment, plan.contacts)!.map((c) => c.email), [
        'bob@acme.com',
        'jane@acme.com',
      ]);
      expect(assistantCc(payment, plan.contacts).map((c) => c.email), [
        'cc@acme.com',
      ]);

      // Which can't be told without it.
      s.unreadable = {'invoices:A'};
      final unknown = (await _service(
        s,
        receiptsToAll: {'c1'},
      ).service.planFor(_receipts(['P1'])))!;
      expect(
        assistantRecipients(unknown.rows.single.record, unknown.contacts),
        isNull,
      );
      expect(unknown.sendIds, ['P1']);
    });

    test('and to one of those who unsubscribed, as the server sends '
        'it', () async {
      final s = server()
        ..records['clients:c1'] = {
          'id': 'c1',
          'contacts': [
            {..._jane, 'is_locked': true},
            {'id': 'k2', 'email': 'bob@acme.com'},
          ],
        }
        ..records['invoices:A'] = _invoice('A', invited: ['k1', 'k2']);
      for (final all in [
        <String>{},
        {'c1'},
      ]) {
        final plan = (await _service(
          s,
          receiptsToAll: all,
        ).service.planFor(_receipts(['P1'])))!;
        final row = plan.rows.single;
        expect(row.skipReasonKey, isNull);
        expect(
          assistantRecipients(
            row.record,
            plan.contacts,
          )!.map((c) => (c.email, c.isLocked)),
          [
            ('jane@acme.com', true),
            if (all.isNotEmpty) ('bob@acme.com', false),
          ],
        );
      }
    });

    test('of a client there isn\'t is left out', () async {
      final s = server()..records.remove('clients:c1');
      final plan = (await _service(s).service.planFor(_receipts(['P1'])))!;
      expect(plan.rows.single.isSent, isFalse);
    });

    test('nobody to get it, or no right to send it, leaves it out', () async {
      final s = server()
        ..records['clients:c1'] = {
          'id': 'c1',
          'contacts': [
            {..._jane, 'email': ''},
          ],
        };
      expect(
        (await _service(
          s,
        ).service.planFor(_receipts(['P1'])))!.rows.single.skipReasonKey,
        'assistant_receipt_no_recipient',
      );
      expect(
        (await _service(
          server(),
          checks: AssistantPlanChecks(
            mayEdit: (_) => false,
            filesEInvoices: false,
            isVerifactu: false,
          ),
        ).service.planFor(_receipts(['P1'])))!.rows.single.skipReasonKey,
        'assistant_skip_no_edit',
      );
    });

    test('sends the bulk email, of those still as the card showed', () async {
      final s = server()
        ..answer = (call) => AssistantWriteCallDone({
          'data': [_payment('P1')],
        });
      final service = _service(s).service;
      final write = _receipts(['P1', 'P2', 'P3']);
      final card = AssistantCardData(plan: await service.planFor(write));
      // Refunded since.
      s.records['payments:P2'] = _payment('P2', status: 6);

      final out = await service.run(write, card: card);
      expect(s.writes.single.toJson(), {
        'tool': 'payments',
        'operation': 'bulk',
        'parameters': <String, String>{},
        'query': <String, String>{},
        'data': {
          'action': 'email',
          'ids': ['P1'],
        },
      });
      expect(out.status, AssistantWriteStatus.done);
      expect(out.recordIds, ['P1']);
      expect(out.skipped, {
        'P2': 'assistant_payment_refunded',
        'P3': 'assistant_payment_refunded',
      });
      expect(out.modelText, contains('Emailed the receipt for payment: P-P1'));
    });

    test('a lost answer stays unknown: an email leaves no mark', () async {
      final s = server()..answer = (_) => const AssistantWriteCallUnknown();
      final service = _service(s).service;
      final write = _receipts(['P1']);
      final out = await service.run(
        write,
        card: AssistantCardData(plan: await service.planFor(write)),
      );
      expect(out.status, AssistantWriteStatus.unknown);
      expect(out.unknownIds, ['P1']);
      expect(s.writes, hasLength(1));
    });

    test('never where emails or the module are off', () async {
      final s = server();
      final write = _receipts(['P1']);
      final card = AssistantCardData(
        plan: await _service(s).service.planFor(write),
      );
      for (final gates in const [
        AssistantWriteGates(canCreatePayment: true, maySendEmails: false),
        AssistantWriteGates(
          canCreatePayment: true,
          maySendEmails: true,
          modulesOff: {AssistantDoc.payment},
        ),
      ]) {
        final out = await _service(
          s,
          gates: gates,
        ).service.run(write, card: card);
        expect(out.status, AssistantWriteStatus.notDone);
      }
      expect(s.writes, isEmpty);
    });
  });
}
