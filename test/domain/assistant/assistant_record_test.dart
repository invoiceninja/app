import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

const _day = Date(2026, 12, 4);

const _defaults = AssistantRecordDefaults(
  currencyId: '1',
  countryId: '840',
  currencies: {
    '1': (name: 'US Dollar', decimals: 2),
    '3': (name: 'Euro', decimals: 2),
    '10': (name: 'Japanese Yen', decimals: 0),
  },
  countries: {'840': 'United States', '276': 'Germany'},
  categoryNames: {'K1': 'Travel'},
  paymentTypeNames: {'15': 'Check', '1': 'Bank Transfer'},
);

final _codes = AssistantCodes(
  currencies: const {'USD': '1', 'EUR': '3', 'JPY': '10'},
  countries: const {'US': '840', 'DE': '276'},
);

final _types = AssistantPaymentTypes(const {
  '15': ['Check'],
});

AssistantPendingWrite _add(String tool, Map<String, Object?> input) =>
    AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: tool,
      call: mapAssistantToolCall(
        tool,
        input,
        phase: AssistantPhase.pitchWrites,
        today: _day,
        codes: _codes,
        paymentTypes: _types,
      ),
      input: input,
      tainted: const {},
    );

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

  /// `tool:id` (or `tool`, a list) the user may not see, or that can't be read
  /// just now.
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
      return AssistantToolSucceeded({'data': lists[call.tool] ?? const []});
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
          'data': {'id': 'N1', 'number': '0012', ...call.data},
        });
  }
}

class _Reads implements AssistantToolPort {
  _Reads(this.server);
  final _Server server;
  @override
  Future<AssistantToolOutcome> run(McpCall call) {
    // As the port checks it.
    expect(checkMcpFloor(call), isNull, reason: '$call');
    return server.read(call);
  }
}

class _Writes implements AssistantWriteCallPort {
  _Writes(this.server);
  final _Server server;
  @override
  Future<AssistantWriteCallResult> run(McpCall call) {
    expect(checkMcpFloor(call), isNull, reason: '$call');
    return server.write(call);
  }
}

class _Log implements AssistantWriteLog {
  final begun = <(String, List<String>)>[];
  final finished = <(String, List<String>)>[];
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
  }) async => finished.add((outcome, executedIds));
}

({AssistantWriteService service, _Log log, List<AssistantDoc> fresh}) _service(
  _Server server, {
  AssistantRecordDefaults defaults = _defaults,
  AssistantWriteGates gates = const AssistantWriteGates(
    canCreatePayment: true,
    maySendEmails: true,
    userId: 'u1',
  ),
  Date Function()? today,
}) {
  final log = _Log();
  final fresh = <AssistantDoc>[];
  return (
    service: AssistantWriteService(
      reads: _Reads(server),
      writes: _Writes(server),
      log: log,
      gates: () => gates,
      checks: (doc, records) async => AssistantPlanChecks(
        mayEdit: (_) => true,
        filesEInvoices: false,
        isVerifactu: false,
      ),
      refresh: (doc, o) async => fresh.add(doc),
      recordDefaults: (doc) async => defaults,
      today: today ?? () => _day,
    ),
    log: log,
    fresh: fresh,
  );
}

Future<AssistantRecordPlan> _plan(
  String tool,
  Map<String, Object?> input, {
  _Server? server,
  AssistantRecordDefaults defaults = _defaults,
}) async => (await _service(
  server ?? _Server(),
  defaults: defaults,
).service.recordPlanFor(_add(tool, input)))!;

const _vendor = <String, Object?>{
  'id': 'V1',
  'name': 'Corner Shop',
  'currency_id': '1',
  'contacts': [
    {'email': 'till@corner.co', 'send_email': true},
  ],
};

void main() {
  group('a new client', () {
    test('shows what the server fills in', () async {
      final p = await _plan('create_client', {
        'name': 'Acme Corp',
        'contact_first_name': 'Jane',
        'contact_last_name': 'Doe',
        'contact_email': 'jane@acme.com',
        'address1': '1 Main St',
        'city': 'Springfield',
        'postal_code': '10115',
      });
      expect(p.isBlocked, isFalse);
      expect(p.name, 'Acme Corp');
      expect(p.draft.shown, {
        'name': 'Acme Corp',
        'contact': 'Jane Doe',
        'email': 'jane@acme.com',
        'phone': '',
        'address': '1 Main St, Springfield 10115',
        'country': 'United States',
        'vat_number': '',
        'currency': 'US Dollar',
        'payment_terms': '',
      });
      // And sends only what was asked.
      expect(p.draft.data.keys, isNot(contains('settings')));
      expect(checkMcpFloor(p.call, tool: 'create_client'), isNull);
    });

    test('its own currency, country and terms', () async {
      final p = await _plan('create_client', {
        'name': 'Acme',
        'currency': 'EUR',
        'country': 'DE',
        'payment_terms': 0,
      });
      expect(p.draft.shown, containsPair('currency', 'Euro'));
      expect(p.draft.shown, containsPair('country', 'Germany'));
      expect(p.draft.shown, containsPair('payment_terms', '0'));
      expect(p.draft.data['settings'], {
        'currency_id': '3',
        'payment_terms': '0',
      });
    });

    test('a person is named once', () async {
      final p = await _plan('create_client', {
        'name': 'Jane Doe',
        'contact_first_name': 'Jane',
        'contact_last_name': 'Doe',
      });
      expect(p.name, 'Jane Doe');
      expect(p.draft.shown, isNot(contains('contact')));
    });

    test('links one like it, by name or by a contact\'s email', () async {
      final server = _Server(
        lists: {
          'clients': [
            {'id': 'A', 'name': 'ACME Inc.', 'contacts': const []},
            {
              'id': 'B',
              'name': 'Someone Else',
              'contacts': [
                {'email': 'other@x.co'},
                {'email': 'JANE@acme.com'},
              ],
            },
            {'id': 'C', 'name': 'Acme Dental', 'is_deleted': true},
            {'id': 'D', 'name': 'Zebra'},
          ],
        },
      );
      final p = await _plan('create_client', {
        'name': 'Acme',
        'contact_email': 'jane@acme.com',
      }, server: server);
      expect([for (final s in p.similar) s.id], ['A', 'B']);
      expect(
        [for (final s in p.similar) s.label],
        ['ACME Inc.', 'Someone Else'],
      );
      // Flagged, never refused.
      expect(p.isBlocked, isFalse);
      expect(
        [for (final r in server.reads) r.query['filter']],
        ['acme', 'jane@acme.com'],
      );
    });

    test('and one made on this device that isn\'t sent yet', () async {
      final p = await _plan(
        'create_client',
        {'name': 'Acme'},
        defaults: const AssistantRecordDefaults(
          unsent: [
            {'id': 'tmp_1', 'name': 'Acme Ltd'},
          ],
        ),
      );
      expect([for (final s in p.similar) s.id], ['tmp_1']);
    });

    test(
      'that can\'t be checked is not shown; one who may list none has none',
      () {
        final offline = _Server()..unreadable = {'clients'};
        expect(
          _plan('create_client', {'name': 'Acme'}, server: offline),
          throwsA(isA<AssistantReadFailed>()),
        );
        final denied = _Server()..denied = {'clients'};
        expect(
          _plan('create_client', {'name': 'Acme'}, server: denied),
          completion(
            isA<AssistantRecordPlan>().having(
              (p) => p.similar,
              'similar',
              isEmpty,
            ),
          ),
        );
      },
    );
  });

  group('a new vendor', () {
    test('is sent the country its card shows, which the server would not give '
        'it', () async {
      final p = await _plan('create_vendor', {'name': 'Staples'});
      expect(p.draft.shown, containsPair('country', 'United States'));
      expect(p.draft.data, containsPair('country_id', '840'));
      expect(checkMcpFloor(p.call, tool: 'create_vendor'), isNull);

      final own = await _plan('create_vendor', {
        'name': 'Staples',
        'country': 'DE',
      });
      expect(own.draft.shown, containsPair('country', 'Germany'));
      expect(own.draft.data, containsPair('country_id', '276'));
    });

    test(
      'a company with none sends a blank, as the vendor form does',
      () async {
        final p = await _plan('create_vendor', {
          'name': 'Staples',
        }, defaults: const AssistantRecordDefaults(currencyId: '1'));
        expect(p.draft.shown, containsPair('country', ''));
        expect(p.draft.data, containsPair('country_id', ''));
        expect(checkMcpFloor(p.call, tool: 'create_vendor'), isNull);
      },
    );
  });

  test('names that may be one\'s', () {
    for (final (a, b, same) in [
      ('Acme', 'ACME, Inc.', true),
      ('Acme Supplies Ltd', 'Acme', true),
      ('Müller GmbH', 'müller', true),
      ('Jonathan Smith', 'Johnathan Smith', true),
      ("O'Neil B.V.", 'ONeil BV', true),
      ('株式会社山田', '株式会社山田', true),
      ('Acme', 'Acne', false), // too short to be told from a typo
      ('John Smith', 'John Doe', false),
      ('The Company', 'The Limited', false),
      ('AB', 'AB Consulting', false),
      ('', 'Acme', false),
    ]) {
      expect(assistantSimilarNames(a, b), same, reason: '$a / $b');
      expect(assistantSimilarNames(b, a), same, reason: '$b / $a');
    }
  });

  test('what can\'t be seen is never saved', () {
    final call = _add('create_client', {
      'name': 'Ac​me\u{E0041} ‍x',
      'contact_email': 'jane​@acme.com',
      'vat_number': 'DE‍1',
    }).call;
    expect(call.data['name'], 'Acme ‍x');
    expect(call.data['vat_number'], 'DE1');
    expect((call.data['contacts'] as List).single, {'email': 'jane@acme.com'});
  });

  group('a new product', () {
    test('links one with the same key, whatever its case', () async {
      final server = _Server(
        lists: {
          'products': [
            {'id': 'A', 'product_key': 'LOGO'},
            {'id': 'B', 'product_key': 'Logo design'},
          ],
        },
      );
      final p = await _plan('create_product', {
        'product_key': 'Logo',
        'price': 450,
      }, server: server);
      expect([for (final s in p.similar) s.id], ['A']);
      expect(server.reads.single.query['product_key'], 'Logo');
      // In the company's currency, and nothing but what was asked.
      expect(p.draft.currencyId, '1');
      expect(p.draft.data, {'product_key': 'Logo', 'price': 450});
    });
  });

  group('a new expense', () {
    const spent = {'amount': 42.5, 'vendor_id': 'V1'};
    _Server server() => _Server(records: {'vendors:V1': _vendor});

    test('takes the company\'s expense settings, as the app\'s form does, '
        'under what the user said', () async {
      const settings = AssistantRecordDefaults(
        currencyId: '1',
        inclusiveTaxes: true,
        billable: true,
        invoicesDocuments: true,
        marksPaid: true,
        paymentTypeId: '1',
        paymentTypeNames: {'1': 'Bank Transfer', '15': 'Check'},
      );
      final p = await _plan(
        'create_expense',
        {...spent, 'date': '2026-11-30'},
        server: server(),
        defaults: settings,
      );
      expect(p.draft.data, {
        'amount': 42.5,
        'vendor_id': 'V1',
        'date': '2026-11-30',
        'currency_id': '1',
        'should_be_invoiced': true,
        'invoice_documents': true,
        'uses_inclusive_taxes': true,
        'payment_date': '2026-11-30',
        'payment_type_id': '1',
      });
      expect(p.draft.shown['payment_type'], {
        'id': '1',
        'name': 'Bank Transfer',
      });
      expect(checkMcpFloor(p.call, tool: 'create_expense'), isNull);

      final said = await _plan(
        'create_expense',
        {
          ...spent,
          'billable': false,
          'tax_included': false,
          'paid_date': '2026-12-01',
          'payment_type': 'check',
        },
        server: server(),
        defaults: settings,
      );
      expect(said.draft.data, containsPair('should_be_invoiced', false));
      expect(said.draft.data, containsPair('uses_inclusive_taxes', false));
      expect(said.draft.data, containsPair('payment_date', '2026-12-01'));
      expect(said.draft.data, containsPair('payment_type_id', '15'));
    });

    test('with none of them, is today\'s, unpaid and not billable', () async {
      final p = await _plan('create_expense', {'amount': 10});
      expect(p.draft.data, {
        'amount': 10,
        'date': '2026-12-04',
        'currency_id': '1',
        'should_be_invoiced': false,
        'uses_inclusive_taxes': false,
      });
      expect(p.name, '');
    });

    test('is in its vendor\'s currency, unless the user names one', () async {
      _Server euros() => _Server(
        records: {
          'vendors:V1': {..._vendor, 'currency_id': '3'},
        },
      );
      final p = await _plan('create_expense', spent, server: euros());
      expect((p.draft.currencyId, p.draft.data['currency_id']), ('3', '3'));
      expect(
        [for (final n in p.draft.notes) n.key],
        ['assistant_expense_rate'],
      );
      final said = await _plan('create_expense', {
        ...spent,
        'currency': 'USD',
      }, server: euros());
      expect(said.draft.currencyId, '1');
      expect(said.draft.notes, isEmpty);
    });

    test('comes to its taxes too, unless they are in it', () async {
      const taxed = {'amount': 100, 'tax_name1': 'VAT', 'tax_rate1': 20};
      final p = await _plan('create_expense', taxed);
      expect(p.draft.shown['total'], '120');
      expect(p.draft.shown['tax1'], {'name': 'VAT', 'rate': 20});
      final inclusive = await _plan('create_expense', {
        ...taxed,
        'tax_included': true,
      });
      expect(inclusive.draft.shown, isNot(contains('total')));
      expect(
        [for (final n in inclusive.draft.notes) n.key],
        ['assistant_expense_inclusive'],
      );
    });

    test('a vendor that would be emailed leaves it unpaid, and the card says '
        'so', () async {
      const emails = AssistantRecordDefaults(
        currencyId: '1',
        emailsPaidVendors: true,
        marksPaid: true,
        paymentTypeId: '1',
      );
      const paid = {
        ...spent,
        'paid_date': '2026-12-01',
        'payment_type': 'check',
        'transaction_reference': '1042',
      };
      for (final input in [spent, paid]) {
        final p = await _plan(
          'create_expense',
          input,
          server: server(),
          defaults: emails,
        );
        // Nothing the app or the server would call paid.
        expect(
          p.draft.data.keys.where(
            (k) => k.startsWith('payment') || k == 'transaction_reference',
          ),
          isEmpty,
        );
        expect(p.draft.flags.single.key, 'assistant_expense_unpaid');
        expect(p.draft.flags.single.params, {'vendor': 'Corner Shop'});
        expect(p.isBlocked, isFalse);
      }
      // Nobody there to email, or no vendor at all.
      for (final contacts in [
        const <Object>[],
        const [
          {'email': '', 'send_email': true},
          {'email': 'a@b.co', 'send_email': false},
        ],
      ]) {
        final p = await _plan(
          'create_expense',
          paid,
          server: _Server(
            records: {
              'vendors:V1': {..._vendor, 'contacts': contacts},
            },
          ),
          defaults: emails,
        );
        expect(p.draft.data, containsPair('payment_date', '2026-12-01'));
        expect(p.draft.flags, isEmpty);
      }
      final alone = await _plan('create_expense', const {
        'amount': 1,
      }, defaults: emails);
      expect(alone.draft.data, containsPair('payment_date', '2026-12-04'));
    });

    test('a client billed in another currency is flagged', () async {
      Future<AssistantRecordPlan> billed(String currency, bool billable) =>
          _plan(
            'create_expense',
            {'amount': 10, 'client_id': 'C1', 'billable': billable},
            server: _Server(
              records: {
                'clients:C1': {
                  'id': 'C1',
                  'name': 'Acme',
                  'settings': {'currency_id': currency},
                },
              },
            ),
          );
      final p = await billed('3', true);
      expect(p.draft.flags.single.key, 'assistant_expense_currency');
      expect(p.draft.shown['client'], 'Acme');
      expect((await billed('3', false)).draft.flags, isEmpty);
      expect((await billed('1', true)).draft.flags, isEmpty);
      // Its group's, or the company's: not known from the client.
      expect((await billed('', true)).draft.flags, isEmpty);
    });

    test('a project brings its client, and no other', () async {
      final site = _Server(
        records: {
          'projects:P1': const {'id': 'P1', 'name': 'Site', 'client_id': 'C1'},
          'clients:C1': const {'id': 'C1', 'name': 'Acme'},
          'clients:C2': const {'id': 'C2', 'name': 'Zebra'},
        },
      );
      final p = await _plan('create_expense', const {
        'amount': 1,
        'project_id': 'P1',
      }, server: site);
      expect(p.isBlocked, isFalse);
      expect(p.draft.data, containsPair('client_id', 'C1'));
      expect(
        (p.draft.shown['project'], p.draft.shown['client']),
        ('Site', 'Acme'),
      );

      final other = await _plan('create_expense', const {
        'amount': 1,
        'project_id': 'P1',
        'client_id': 'C2',
      }, server: site);
      expect(other.problem?.key, 'assistant_expense_project');
    });

    test('a record that isn\'t there is never guessed at: the model hears '
        'which, and the card doesn\'t ask to retry', () async {
      for (final (key, label) in [
        ('vendor_id', 'vendor'),
        ('category_id', 'expense_category'),
        ('client_id', 'client'),
        ('project_id', 'project'),
      ]) {
        final p = await _plan('create_expense', {'amount': 1, key: 'X9'});
        expect(p.problem?.key, 'assistant_record_missing', reason: key);
        expect(p.problem?.labelKey, label);
        expect(p.problem?.text, contains('X9'));
      }
      // Deleted, or not the user's to see.
      final gone = _Server(
        records: {
          'vendors:V1': {..._vendor, 'is_deleted': true},
        },
      );
      expect(
        (await _plan('create_expense', spent, server: gone)).isBlocked,
        isTrue,
      );
      final hidden = server()..denied = {'vendors:V1'};
      expect(
        (await _plan('create_expense', spent, server: hidden)).isBlocked,
        isTrue,
      );
      // But a read that failed is one to try again.
      final offline = server()..unreadable = {'vendors:V1'};
      expect(
        _plan('create_expense', spent, server: offline),
        throwsA(isA<AssistantReadFailed>()),
      );
    });

    test('a category is named by this device, where the server shows it only '
        'to who made it', () async {
      final p = await _plan('create_expense', const {
        'amount': 1,
        'category_id': 'K1',
      }, server: _Server()..denied = {'expense_categories:K1'});
      expect(p.isBlocked, isFalse);
      expect(p.draft.shown['category'], 'Travel');
      expect(p.name, 'Travel');
    });

    test('an amount finer than its currency goes back', () async {
      for (final (amount, currency, blocked) in [
        (10.005, 'USD', true),
        (10.05, 'USD', false),
        (10.5, 'JPY', true),
        (10.0, 'JPY', false),
      ]) {
        final p = await _plan('create_expense', {
          'amount': amount,
          'currency': currency,
        });
        expect(p.isBlocked, blocked, reason: '$amount $currency');
        if (blocked) {
          expect(p.problem?.key, 'assistant_amount_decimals');
          expect(p.problem?.text, contains('exact amount'));
        }
      }
    });

    test('links the same one already there', () async {
      final rows = [
        {'id': 'A', 'number': '7', 'date': '2026-12-04', 'amount': 42.5},
        {
          'id': 'B',
          'number': '8',
          'date': '2026-12-04',
          'amount': '42.500000',
          'vendor_id': 'V1',
        },
        {'id': 'C', 'date': '2026-12-04', 'amount': 43, 'vendor_id': 'V1'},
      ];
      final s = _Server(
        records: {'vendors:V1': _vendor},
        lists: {'expenses': rows},
      );
      final p = await _plan('create_expense', spent, server: s);
      expect(p.similar, [(id: 'B', label: '8')]);
      expect(s.reads.last.query, {
        'vendor_id': 'V1',
        'amount': '42.5',
        'date_range': 'date,2026-12-04,2026-12-04 23:59:59',
        'status': 'active,archived',
        'per_page': '25',
      });
    });

    test('is not paid tomorrow', () {
      expect(
        () => _add('create_expense', {'amount': 1, 'paid_date': '2026-12-06'}),
        throwsA(isA<AssistantToolRefusal>()),
      );
    });
  });

  group('adding one', () {
    final write = _add('create_vendor', {
      'name': 'Staples',
      'contact_email': 'sales@staples.com',
    });

    test('sends what the card showed, and names what it made', () async {
      final server = _Server();
      final s = _service(server);
      final plan = (await s.service.recordPlanFor(write))!;
      final outcome = await s.service.run(
        write,
        card: AssistantCardData(record: plan),
      );
      expect(outcome.status, AssistantWriteStatus.done);
      expect(outcome.recordIds, ['N1']);
      expect(outcome.numbers, {'N1': 'Staples'});
      expect(outcome.modelText, contains('vendor id N1'));
      expect(server.writes.single.data, plan.draft.data);
      expect(s.log.begun, [('create_vendor', const <String>[])]);
      expect(s.log.finished.single.$1, 'done');
      expect(s.log.finished.single.$2, ['N1']);
      await pumpEventQueue();
      expect(s.fresh, [AssistantDoc.vendor]);
    });

    test('an expense is told by its number', () async {
      final expense = _add('create_expense', {'amount': 1});
      final s = _service(_Server());
      final outcome = await s.service.run(
        expense,
        card: AssistantCardData(record: await s.service.recordPlanFor(expense)),
      );
      expect(outcome.numbers, {'N1': '0012'});
    });

    test('and to the model too: never by its vendor, who may have only a '
        'contact\'s name', () async {
      final expense = _add('create_expense', {'amount': 1, 'vendor_id': 'V1'});
      final s = _service(
        _Server(
          records: {
            'vendors:V1': {
              'id': 'V1',
              'name': '',
              'contacts': [
                {'first_name': 'Jane', 'email': 'jane@home.com'},
              ],
            },
          },
        ),
      );
      final plan = (await s.service.recordPlanFor(expense))!;
      expect(plan.name, 'Jane');
      final outcome = await s.service.run(
        expense,
        card: AssistantCardData(record: plan),
      );
      expect(
        outcome.modelText,
        'Added the expense (number 0012, expense id N1).',
      );
    });

    test(
      'never without its card, or past one that can\'t be approved',
      () async {
        final server = _Server();
        final s = _service(server);
        expect(
          (await s.service.run(write)).status,
          AssistantWriteStatus.notDone,
        );
        final expense = _add('create_expense', {'amount': 1, 'vendor_id': 'X'});
        final blocked = await s.service.recordPlanFor(expense);
        final outcome = await s.service.run(
          expense,
          card: AssistantCardData(record: blocked),
        );
        expect(outcome.status, AssistantWriteStatus.notDone);
        expect(server.writes, isEmpty);
        expect(s.log.begun, isEmpty);
      },
    );

    test('nor without the permission, or with its module off', () async {
      for (final key in [
        'assistant_no_create_vendors',
        'assistant_module_off',
      ]) {
        final server = _Server();
        final s = _service(
          server,
          gates: AssistantWriteGates(
            cannotCreate: {AssistantDoc.vendor: key},
            canCreatePayment: true,
            maySendEmails: true,
          ),
        );
        expect(s.service.blockedKey(write), key);
        final outcome = await s.service.run(
          write,
          card: AssistantCardData(record: await s.service.recordPlanFor(write)),
        );
        expect(outcome.reasonKey, key);
        expect(server.writes, isEmpty);
      }
    });

    test('nothing is saved once one like it was added', () async {
      final server = _Server();
      final s = _service(server);
      final plan = await s.service.recordPlanFor(write);
      server.lists['vendors'] = [
        {'id': 'V9', 'name': 'Staples Inc'},
      ];
      final outcome = await s.service.run(
        write,
        card: AssistantCardData(record: plan),
      );
      expect(outcome.reasonKey, 'assistant_record_since');
      expect(server.writes, isEmpty);

      // One the card showed is the user's to judge.
      final shown = await s.service.recordPlanFor(write);
      expect(
        (await s.service.run(
          write,
          card: AssistantCardData(record: shown),
        )).status,
        AssistantWriteStatus.done,
      );
    });

    test('nothing is saved once what it names changed', () async {
      final expense = _add('create_expense', {'amount': 1, 'vendor_id': 'V1'});
      final server = _Server(records: {'vendors:V1': _vendor});
      final s = _service(server);
      final plan = await s.service.recordPlanFor(expense);
      for (final vendor in [
        {..._vendor, 'currency_id': '3'},
        {..._vendor, 'is_deleted': true},
      ]) {
        server.records['vendors:V1'] = vendor;
        final outcome = await s.service.run(
          expense,
          card: AssistantCardData(record: plan),
        );
        expect(outcome.reasonKey, 'assistant_skip_changed');
      }
      expect(server.writes, isEmpty);
    });

    test('an expense keeps the day its card showed, past midnight', () async {
      var day = _day;
      final expense = _add('create_expense', {'amount': 1});
      final server = _Server();
      final s = _service(server, today: () => day);
      final plan = await s.service.recordPlanFor(expense);
      day = day.addDays(1);
      final outcome = await s.service.run(
        expense,
        card: AssistantCardData(record: plan),
      );
      expect(outcome.status, AssistantWriteStatus.done);
      expect(server.writes.single.data['date'], '2026-12-04');
    });

    group('whose answer was lost', () {
      Map<String, Object?> row(
        String id, {
        String name = 'Staples',
        String user = 'u1',
        String email = 'sales@staples.com',
      }) => {
        'id': id,
        'name': name,
        'user_id': user,
        'contacts': [
          {'email': email, 'first_name': '', 'last_name': '', 'phone': ''},
        ],
      };

      Future<(AssistantWriteOutcome, _Log)> lost(
        List<Map<String, Object?>> after, {
        List<Map<String, Object?>> before = const [],
        String? entityId,
        Map<String, Map<String, Object?>> records = const {},
      }) async {
        final server = _Server(lists: {'vendors': before}, records: records);
        server.answer = (_) {
          server.lists['vendors'] = after;
          return AssistantWriteCallUnknown(entityId: entityId);
        };
        final s = _service(server);
        final outcome = await s.service.run(
          write,
          card: AssistantCardData(record: await s.service.recordPlanFor(write)),
        );
        expect(server.writes, hasLength(1));
        return (outcome, s.log);
      }

      test('is the one new one like it', () async {
        final (outcome, log) = await lost([row('V2')]);
        expect(outcome.status, AssistantWriteStatus.done);
        expect(outcome.recordIds, ['V2']);
        expect(outcome.numbers, {'V2': 'Staples'});
        expect(log.finished.single.$1, 'done');
        expect(log.finished.single.$2, ['V2']);
      });

      test('or the one the server named, if it is this one', () async {
        final (outcome, _) = await lost(
          const [],
          entityId: 'V3',
          records: {'vendors:V3': row('V3')},
        );
        expect(outcome.recordIds, ['V3']);
        final (wrong, _) = await lost(
          const [],
          entityId: 'V3',
          records: {'vendors:V3': row('V3', user: 'u2')},
        );
        expect(wrong.status, AssistantWriteStatus.unknown);
      });

      test('and no other', () async {
        for (final after in [
          // None; one that was there; another's; another; two.
          <Map<String, Object?>>[],
          [row('V1')],
          [row('V2', user: 'u2')],
          [row('V2', name: 'Staples Inc')],
          [row('V2', email: 'x@staples.com')],
          [row('V2'), row('V3')],
        ]) {
          final (outcome, log) = await lost(after, before: [row('V1')]);
          expect(outcome.status, AssistantWriteStatus.unknown);
          expect(outcome.modelText, contains('check their vendors'));
          expect(log.finished.single.$1, 'unknown');
        }
      });
    });
  });
}
