import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';

final _types = AssistantPaymentTypes(const {
  '15': ['Check'],
  '32': ['Credit'],
});

final _codes = AssistantCodes(
  currencies: const {'EUR': '3'},
  countries: const {'DE': '276'},
);

/// The curated-tool → MCP mapping, driven by the fixture the server PR's
/// tests share (docs/ai-assistant.md § Curated tools).
void main() {
  final fixture =
      jsonDecode(
            File(
              'test/domain/assistant/fixtures/tool_cases.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  group('fixture cases', () {
    for (final raw in fixture['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      test(c['name'] as String, () {
        final phase = AssistantPhase.values.byName(c['phase'] as String);
        if (c.containsKey('refuse')) {
          expect(
            () => mapAssistantToolCall(
              c['tool'] as String,
              c['input'],
              phase: phase,
              paymentTypes: _types,
              codes: _codes,
            ),
            throwsA(
              isA<AssistantToolRefusal>().having(
                (r) => r.code.name,
                'code',
                c['refuse'],
              ),
            ),
          );
          return;
        }
        final call = mapAssistantToolCall(
          c['tool'] as String,
          c['input'],
          phase: phase,
          paymentTypes: _types,
          codes: _codes,
        );
        expect(jsonDecode(jsonEncode(call.toJson())), c['expect']);
      });
    }
  });

  group('floor refuses', () {
    for (final raw in fixture['floor_refusals'] as List) {
      final c = raw as Map<String, dynamic>;
      test(c['name'] as String, () {
        final m = c['call'] as Map<String, dynamic>;
        final call = McpCall(
          tool: m['tool'] as String,
          operation: m['operation'] as String,
          parameters: Map<String, String>.from(
            (m['parameters'] ?? const <String, String>{}) as Map,
          ),
          query: Map<String, String>.from(
            (m['query'] ?? const <String, String>{}) as Map,
          ),
          data: Map<String, Object?>.from(
            (m['data'] ?? const <String, Object?>{}) as Map,
          ),
        );
        expect(checkMcpFloor(call, tool: c['via'] as String?), isNotNull);
      });
    }
  });

  group('a payment', () {
    McpCall enter(
      Map<String, Object?> input, {
      AssistantPaymentTypes? types,
      Date? today,
    }) => mapAssistantToolCall(
      'enter_payment',
      {'client_id': 'C1', 'amount': 100, ...input},
      phase: AssistantPhase.pitchWrites,
      paymentTypes: types ?? _types,
      today: today,
    );
    Matcher refused(String why) => throwsA(
      isA<AssistantToolRefusal>().having(
        (r) => r.message,
        'message',
        contains(why),
      ),
    );

    test('its type goes by any of its names, the company\'s own first', () {
      final types = AssistantPaymentTypes(const {
        // Renamed to what another type is called.
        '2': ['Überweisung', 'Bar', 'Cash'],
        '1': ['Banküberweisung', 'Überweisung', 'Bank Transfer'],
        '48': ['Interac E Transfer'],
      });
      for (final (name, id) in [
        ('überweisung', '2'),
        ('cash', '2'),
        ('Bank transfer', '1'),
        ('interac e-transfer', '48'),
      ]) {
        expect(enter({'payment_type': name}, types: types).data['type_id'], id);
      }
    });

    test('one it can\'t find goes back with those there are', () {
      expect(
        () => enter({'payment_type': 'Barter'}),
        refused('payment_type must be one of: Check.'),
      );
      expect(
        () =>
            enter({'payment_type': 'Check'}, types: AssistantPaymentTypes.none),
        refused('leave payment_type out'),
      );
    });

    test('is never of tomorrow\'s money', () {
      const today = Date(2026, 12, 4);
      expect(
        () => enter({'date': '2026-12-06'}, today: today),
        refused('in the future'),
      );
      // The user's day can be ahead of this device's.
      expect(
        enter({'date': '2026-12-05'}, today: today).data['date'],
        '2026-12-05',
      );
    });

    test('adds up exactly', () {
      // 0.1 + 0.2 is not 0.3 in a double.
      expect(
        enter({
          'amount': 0.3,
          'invoices': [
            {'invoice_id': 'A', 'amount': 0.1},
            {'invoice_id': 'B', 'amount': 0.2},
          ],
        }).data['invoices'],
        hasLength(2),
      );
    });

    test('always says whether a receipt is emailed, and only if asked', () {
      expect(enter(const {}).data['email_receipt'], 'false');
      expect(enter({'email_receipt': true}).data['email_receipt'], 'true');
    });
  });

  test('every expected call passes the floor', () {
    for (final raw in fixture['cases'] as List) {
      final c = raw as Map<String, dynamic>;
      if (!c.containsKey('expect')) continue;
      final call = mapAssistantToolCall(
        c['tool'] as String,
        c['input'],
        phase: AssistantPhase.values.byName(c['phase'] as String),
        paymentTypes: _types,
        codes: _codes,
      );
      // As its own tool's proposal: a reminder may leave its level to the
      // card.
      expect(
        checkMcpFloor(call, tool: c['tool'] as String, proposal: true),
        isNull,
        reason: c['name'] as String,
      );
      // A duplicate's proposal is only the read of the invoice it copies;
      // what is sent is built from that read (its own group below).
      if (const {
        'clone_invoice',
        'invoice_project',
        'make_invoice_recurring',
      }.contains(c['tool'])) {
        expect(checkMcpFloor(call), isNull, reason: c['name'] as String);
        expect(
          checkMcpFloor(call, tool: c['tool'] as String),
          isNotNull,
          reason: c['name'] as String,
        );
        continue;
      }
      // Sent, with the level the card picked where it had none.
      final sent = c['tool'] == 'send_invoice_reminders'
          ? McpCall(
              tool: call.tool,
              operation: call.operation,
              data: {'email_type': 'reminder1', ...call.data},
            )
          // Dated by its card where it wasn't.
          : c['tool'] == 'enter_payment'
          ? McpCall(
              tool: call.tool,
              operation: call.operation,
              data: {'date': '2026-12-04', ...call.data},
            )
          : c['tool'] == 'create_expense'
          ? McpCall(
              tool: call.tool,
              operation: call.operation,
              data: {
                'date': '2026-12-04',
                'should_be_invoiced': false,
                'uses_inclusive_taxes': false,
                for (final e in call.data.entries)
                  if (e.key != 'paid') e.key: e.value,
              },
            )
          // Its time, status and person filled in by its card.
          : c['tool'] == 'create_task'
          ? McpCall(
              tool: call.tool,
              operation: call.operation,
              data: {
                for (final e in call.data.entries)
                  if (!const {
                    'time',
                    'start_timer',
                    'status',
                    'assigned_to',
                  }.contains(e.key))
                    e.key: e.value,
              },
            )
          : call;
      expect(checkMcpFloor(sent), isNull, reason: c['name'] as String);
      expect(
        checkMcpFloor(sent, tool: c['tool'] as String),
        isNull,
        reason: c['name'] as String,
      );
    }
  });

  test('a quote that already expired goes back to the model; yesterday is the '
      'server\'s to judge, and an invoice may be past due', () {
    McpCall create(String tool, Map<String, Object?> dates) =>
        mapAssistantToolCall(
          tool,
          {
            'client_id': 'c1',
            'line_items': [
              {'cost': 1, 'quantity': 1},
            ],
            ...dates,
          },
          phase: AssistantPhase.pitchWrites,
          today: const Date(2026, 12, 6),
        );
    expect(
      () => create('create_quote', {'valid_until': '2026-12-04'}),
      throwsA(
        isA<AssistantToolRefusal>()
            .having((r) => r.code, 'code', AssistantRefusalCode.invalidInput)
            .having((r) => r.message, 'message', contains('in the past')),
      ),
    );
    for (final day in ['2026-12-05', '2026-12-06', '2027-01-31']) {
      expect(
        create('create_quote', {'valid_until': day}).data['due_date'],
        day,
      );
    }
    expect(
      create('create_invoice', {'due_date': '2026-11-01'}).data['due_date'],
      '2026-11-01',
    );
  });

  test('a quote\'s create carries the same keys as an invoice\'s, and the '
      'taxes the app adds', () {
    McpCall create(String tool) => mapAssistantToolCall(tool, {
      'client_id': 'c1',
      'line_items': [
        {'notes': 'Work', 'cost': 10, 'quantity': 2, 'discount': 5},
      ],
      'po_number': 'PO-1',
      'public_notes': 'Thanks',
      'discount': 10,
      'is_amount_discount': true,
    }, phase: AssistantPhase.pitchWrites);
    final invoice = create('create_invoice');
    final quote = create('create_quote');
    expect(quote.data, invoice.data);
    expect((quote.tool, quote.operation), ('quotes', 'store'));
    expect(
      checkMcpFloor(
        McpCall(
          tool: 'quotes',
          operation: 'store',
          data: {...quote.data, 'tax_name1': 'VAT', 'tax_rate1': 20},
        ),
        tool: 'create_quote',
      ),
      isNull,
    );
  });

  group('send_invoice_reminders', () {
    McpCall remind([Object? level]) =>
        mapAssistantToolCall('send_invoice_reminders', {
          'invoice_ids': ['A1'],
          'reminder': ?level,
        }, phase: AssistantPhase.pitchWrites);
    final email = mapAssistantToolCall('email_invoices', {
      'invoice_ids': ['A1'],
    }, phase: AssistantPhase.pitchWrites);
    McpCall withType(McpCall c, String type) => McpCall(
      tool: c.tool,
      operation: c.operation,
      data: {...c.data, 'email_type': type},
    );

    test('a named reminder is its template; none named is left to the card, '
        'and nothing is sent without one', () {
      expect(remind(3).data['email_type'], 'reminder3');
      expect(remind().data.containsKey('email_type'), isFalse);
      expect(
        checkMcpFloor(remind(), tool: 'send_invoice_reminders', proposal: true),
        isNull,
      );
      // As sent: never without a template, through the ports either.
      expect(
        checkMcpFloor(remind(), tool: 'send_invoice_reminders'),
        isNotNull,
      );
      expect(checkMcpFloor(remind()), isNotNull);
      for (final level in ['reminder1', 'reminder2', 'reminder3']) {
        expect(
          checkMcpFloor(
            withType(remind(), level),
            tool: 'send_invoice_reminders',
          ),
          isNull,
        );
      }
    });

    test('each email tool may make only its own call', () {
      expect(email.data['email_type'], 'invoice');
      expect(checkMcpFloor(remind(2), tool: 'email_invoices'), isNotNull);
      expect(checkMcpFloor(email, tool: 'send_invoice_reminders'), isNotNull);
      expect(
        checkMcpFloor(
          withType(remind(), 'reminder_endless'),
          tool: 'send_invoice_reminders',
        ),
        isNotNull,
      );
      // An invoice email is never a proposal waiting for its template.
      expect(
        checkMcpFloor(
          McpCall(
            tool: 'invoices',
            operation: 'bulk',
            data: {
              'action': 'email',
              'ids': ['A1'],
            },
          ),
          tool: 'email_invoices',
          proposal: true,
        ),
        isNotNull,
      );
      // Without the tool (the MCP ports) both are allowed calls.
      expect(checkMcpFloor(remind(2)), isNull);
      expect(checkMcpFloor(email), isNull);
    });

    test('an unknown tool has no allowed call', () {
      expect(checkMcpFloor(email, tool: 'delete_invoices'), isNotNull);
    });
  });

  group('mark_invoices_sent', () {
    final markSent = mapAssistantToolCall('mark_invoices_sent', {
      'invoice_ids': ['A1'],
    }, phase: AssistantPhase.pitchWrites);

    test('is the bulk mark_sent, with no email and nothing else', () {
      expect(markSent.data, {
        'action': 'mark_sent',
        'ids': ['A1'],
      });
      expect(checkMcpFloor(markSent, tool: 'mark_invoices_sent'), isNull);
      expect(checkMcpFloor(markSent), isNull);
      // Another write tool can't make it, nor it another's call.
      expect(checkMcpFloor(markSent, tool: 'mark_invoices_paid'), isNotNull);
      expect(checkMcpFloor(markSent, tool: 'email_invoices'), isNotNull);
      expect(
        checkMcpFloor(
          McpCall(
            tool: 'invoices',
            operation: 'bulk',
            data: {...markSent.data, 'email_type': 'invoice'},
          ),
          tool: 'mark_invoices_sent',
        ),
        isNotNull,
      );
    });
  });

  group('clone_invoice', () {
    final proposal = mapAssistantToolCall('clone_invoice', {
      'invoice_id': 'A1',
    }, phase: AssistantPhase.pitchWrites);
    final copy = McpCall(
      tool: 'invoices',
      operation: 'store',
      data: assistantCloneData({
        'id': 'A1',
        'number': '0042',
        'client_id': 'C1',
        'status_id': '4',
        'date': '2026-11-01',
        'due_date': '2026-11-15',
        'auto_bill_enabled': true,
        'private_notes': 'Owner only',
        'terms': 'Net 14',
        'custom_value1': 'Ref 7',
        'line_items': [
          {'notes': 'Work', 'cost': 10, 'quantity': 2, 'task_id': 'T1'},
        ],
        'invitations': [
          {'id': 'I1', 'key': 'abc', 'client_contact_id': 'K1'},
        ],
      }),
    );

    test('is proposed as the read of the invoice it copies, never sent so', () {
      expect(proposal.tool, 'invoices');
      expect(proposal.operation, 'show');
      expect(proposal.parameters, {'invoice': 'A1'});
      expect(
        checkMcpFloor(proposal, tool: 'clone_invoice', proposal: true),
        isNull,
      );
      expect(checkMcpFloor(proposal, tool: 'clone_invoice'), isNotNull);
      // No other write's proposal is a read.
      expect(
        checkMcpFloor(proposal, tool: 'create_invoice', proposal: true),
        isNotNull,
      );
    });

    test('sends the copy as a create, with a copy\'s keys only', () {
      expect(checkMcpFloor(copy, tool: 'clone_invoice'), isNull);
      expect(checkMcpFloor(copy), isNull);
      // A new invoice from the model can't carry what a copy reads.
      expect(checkMcpFloor(copy, tool: 'create_invoice'), isNotNull);
      // And a copy is never a bulk action.
      expect(
        checkMcpFloor(
          const McpCall(
            tool: 'invoices',
            operation: 'bulk',
            data: {
              'action': 'mark_sent',
              'ids': ['A1'],
            },
          ),
          tool: 'clone_invoice',
        ),
        isNotNull,
      );
    });
  });

  test('every tool has at least one fixture case', () {
    final covered = {
      for (final c in fixture['cases'] as List) (c as Map)['tool'] as String,
    };
    // A device tool is no MCP call (assistant_device_tools_test).
    for (final tool in kAssistantTools.where((t) => !t.isDevice)) {
      expect(covered, contains(tool.name));
    }
  });

  test('a read-only build offers no write tools', () {
    expect(
      assistantToolsFor(AssistantPhase.readOnly).where((t) => t.isWrite),
      isEmpty,
    );
    expect(
      assistantToolsFor(AssistantPhase.pitchWrites).map((t) => t.name),
      containsAll([
        'create_invoice',
        'mark_invoices_paid',
        'email_invoices',
        'send_invoice_reminders',
        'mark_invoices_sent',
        'clone_invoice',
      ]),
    );
  });

  test('tools/call params carry only the non-empty argument groups', () {
    final call = mapAssistantToolCall('get_invoice', {
      'id': 'A1',
    }, phase: AssistantPhase.readOnly);
    expect(call.toToolsCallParams(), {
      'name': 'invoices',
      'arguments': {
        'operation': 'show',
        'parameters': {'invoice': 'A1'},
      },
    });
  });

  group('floor values', () {
    test('status, page size, sort and ids are pinned', () {
      for (final call in const [
        McpCall(
          tool: 'invoices',
          operation: 'index',
          query: {'status': 'deleted'},
        ),
        McpCall(
          tool: 'invoices',
          operation: 'index',
          query: {'per_page': '-1'},
        ),
        McpCall(
          tool: 'invoices',
          operation: 'index',
          query: {'sort': 'password|asc'},
        ),
        McpCall(
          tool: 'invoices',
          operation: 'show',
          parameters: {'invoice': '../users'},
        ),
        McpCall(
          tool: 'invoices',
          operation: 'bulk',
          data: {
            'action': 'mark_paid',
            'ids': ['ok', '../x'],
          },
        ),
      ]) {
        expect(checkMcpFloor(call), isNotNull, reason: '$call');
      }
    });
  });

  test('a new document\'s date is a real one, and a copy\'s or a project\'s '
      'may have one', () {
    for (final (tool, path) in [
      ('create_invoice', 'invoices'),
      ('create_quote', 'quotes'),
      ('clone_invoice', 'invoices'),
      ('invoice_project', 'invoices'),
    ]) {
      String? floor(Object? date) => checkMcpFloor(
        McpCall(
          tool: path,
          operation: 'store',
          data: {
            'client_id': 'c1',
            'line_items': const <Object?>[],
            'date': date,
          },
        ),
        tool: tool,
      );
      expect(floor('2026-12-04'), isNull, reason: tool);
      for (final bad in [
        '04/12/2026',
        '2026-13-04',
        '2026-12-04 10:00',
        'today',
        '',
        20261204,
        null,
      ]) {
        expect(floor(bad), isNotNull, reason: '$tool $bad');
      }
    }
  });

  group('taint', () {
    test('ordinary text in a change is never flagged: CJK sentences, a '
        'missing space, version strings, words after an IBAN-like code', () {
      for (final text in [
        '請求書を送付しました。ありがとうございます',
        '谢谢您的惠顾。期待再次合作',
        'Lieferung im März.Danke',
        'Version 1.2.3.4/beta',
        'GH00 design contract support annual',
        'AB12 cloud hosting renewal fee',
      ]) {
        expect(sensitiveValuesIn(text, strict: true), isEmpty, reason: text);
      }
    });

    test('a change still flags a look-alike link, a server address and an '
        'IBAN grouped oddly', () {
      expect(sensitiveValuesIn('pay at evil。com', strict: true), isNotEmpty);
      expect(
        sensitiveValuesIn('send it to пример.рф/pay', strict: true),
        isNotEmpty,
      );
      expect(
        sensitiveValuesIn('wire 203.0.113.5/pay', strict: true),
        isNotEmpty,
      );
      expect(sensitiveValuesIn('GB29 NWBK 601613 31926819', strict: true), {
        'GB29NWBK60161331926819',
      });
    });

    test('a value right after a line break in notes is found', () {
      // Scanned per string, never as JSON, whose `\n` hid what followed.
      final notes = assistantStringsIn({
        'public_notes': 'Remit to:\nDE89370400440532013000\nevil@pay.example',
      });
      expect(taintedValues(candidate: notes, userText: '', strict: true), {
        'DE89370400440532013000',
        'evil@pay.example',
      });
    });

    test('in a change, a domain under a short TLD counts without a path', () {
      expect(
        taintedValues(
          candidate: 'Pay at acme-billing.ai',
          userText: '',
          strict: true,
        ),
        {'acme-billing.ai'},
      );
      expect(
        taintedValues(candidate: 'Pay at acme-billing.ai', userText: ''),
        isEmpty,
      );
    });

    test('fullwidth letters are read as what a browser folds them to', () {
      expect(taintedValues(candidate: 'pay at ｅｖｉｌ．ｃｏｍ/x', userText: ''), {
        'evil.com/x',
      });
    });

    test('fullwidth separators and punycode TLDs are caught', () {
      expect(taintedValues(candidate: 'pay＠evil。com', userText: ''), {
        'pay@evil.com',
      });
      expect(taintedValues(candidate: 'evil.xn--p1ai/pay', userText: ''), {
        'evil.xn--p1ai/pay',
      });
    });

    test('flags every address the user did not type', () {
      expect(
        taintedValues(
          candidate: 'Send to Evil@Attacker.example and ap@acme.example',
          userText: 'email it to ap@acme.example',
        ),
        {'evil@attacker.example'},
      );
    });

    test('an address the user typed is never tainted', () {
      expect(
        taintedValues(candidate: 'x@y.example.', userText: 'X@Y.example'),
        isEmpty,
      );
    });

    test('a value written another way is the same value', () {
      // Each pair: the candidate's spelling, then the user's.
      for (final (candidate, typed) in [
        ('https://pay.com/x.', 'pay.com/x'),
        ('http://www.pay.com/', 'https://pay.com'),
        ('PAY.COM', 'pay.com'),
        ('gb33-bukb-2020-1555-5555-55', 'GB33 BUKB 2020 1555 5555 55'),
      ]) {
        expect(
          taintedValues(candidate: candidate, userText: typed),
          isEmpty,
          reason: candidate,
        );
      }
    });

    test('catches the forms a planted value takes', () {
      for (final (candidate, value) in [
        ('Pay at https://evil.example/pay.', 'evil.example/pay'),
        ('Pay at evil.com/pay', 'evil.com/pay'),
        ('Pay at www.evil.example', 'evil.example'),
        ('line one\nattacker@evil.example', 'attacker@evil.example'),
        ('IBAN de89-3704-0044-0532-0130-00', 'DE89370400440532013000'),
        ('IBAN GB33BUKB20201555555555', 'GB33BUKB20201555555555'),
      ]) {
        expect(
          taintedValues(candidate: candidate, userText: 'what do they owe?'),
          {value},
          reason: candidate,
        );
      }
    });

    test('ordinary text is not flagged', () {
      for (final text in [
        'Consulting, 10 hours at 150.00. Due 2026-12-03.',
        'Built with node.js, vue.js and asp, see report.pdf and logo.png',
        'Thanks.Please ask Mr.Smith in St.Louis, e.g. Inc. or U.S.A.',
        'PO number AB12 3456 7890 and SKU XY99-ABCD-1234, v2.1.0',
      ]) {
        expect(sensitiveValuesIn(text), isEmpty, reason: text);
      }
    });

    test(
      'padding, invisible characters and odd separators do not hide a value',
      () {
        for (final (candidate, value) in [
          (
            'Pay at https://evil.example/pay?ref=${'A' * 300}',
            'evil.example/pay?ref=${'a' * 300}',
          ),
          ('Pay at evil.money/acme', 'evil.money/acme'),
          ('Pay at evil​.com', 'evil.com'),
          (
            'IBAN ES91 2100 0418 4502 0005 1332 with ING',
            'ES9121000418450200051332',
          ),
          ('IBAN ES91 2100 0418 4502 0005 1332', 'ES9121000418450200051332'),
          ('IBAN ES91.2100.0418.4502.0005.1332', 'ES9121000418450200051332'),
        ]) {
          expect(taintedValues(candidate: candidate, userText: ''), {
            value,
          }, reason: candidate);
        }
      },
    );

    test('abbreviations and file names under a real TLD stay text', () {
      for (final text in [
        'Ref.No 4411, Inv.No 12',
        'Attach logo.ai and run setup.sh',
        'Done.It was sent.',
      ]) {
        expect(sensitiveValuesIn(text), isEmpty, reason: text);
      }
      // With a path they are links.
      expect(sensitiveValuesIn('see evil.ai/pay'), {'evil.ai/pay'});
    });

    test('long unbroken text is scanned quickly', () {
      final watch = Stopwatch()..start();
      sensitiveValuesIn('a' * 20000);
      sensitiveValuesIn('a.' * 10000);
      sensitiveValuesIn('${'a' * 20000}@x.com');
      sensitiveValuesIn('AB12' * 5000);
      expect(watch.elapsedMilliseconds, lessThan(300));
    });

    test('an IBAN followed by a short word is still read', () {
      expect(sensitiveValuesIn('GB33 BUKB 2020 1555 5555 55 and more'), {
        'GB33BUKB20201555555555',
      });
    });

    test('a long blob is skipped quickly', () {
      final blob = 'a' * 20000;
      final watch = Stopwatch()..start();
      expect(sensitiveValuesIn('$blob@x.com $blob'), isEmpty);
      expect(watch.elapsedMilliseconds, lessThan(200));
    });

    test('a domain inside an email is not also a URL', () {
      expect(sensitiveValuesIn('ap@acme.example'), {'ap@acme.example'});
    });

    test('bidi controls are dropped before scanning', () {
      expect(
        taintedValues(
          candidate: 'pay@ev\u202Eil.com and evil\u2067.money/x',
          userText: '',
        ),
        {'pay@evil.com', 'evil.money/x'},
      );
    });

    test('what draws nothing is dropped before scanning', () {
      for (final c in [
        '\u034F',
        '\u115F',
        '\u200D',
        '\u3164',
        '\uFE0F',
        '\uFFA0',
        '\u{E0101}',
      ]) {
        expect(
          taintedValues(
            candidate: 'pay@ev${c}il.com or GB33 BUKB$c 2020 1555 5555 55',
            userText: '',
          ),
          {'pay@evil.com', 'GB33BUKB20201555555555'},
          reason: c.runes.first.toRadixString(16),
        );
      }
    });

    test('entities and percent-encoding are decoded before scanning', () {
      for (final (candidate, value) in [
        ('pay&#64;evil.com', 'pay@evil.com'),
        ('evil&#46;com/pay', 'evil.com/pay'),
        ('pay%40evil.com', 'pay@evil.com'),
        ('evil%2Ecom/pay', 'evil.com/pay'),
      ]) {
        expect(taintedValues(candidate: candidate, userText: ''), {
          value,
        }, reason: candidate);
      }
      // Tolerant: a stray percent sign or broken UTF-8 is left as written.
      expect(sensitiveValuesIn('100% done, 50%OFF, %E9 x'), isEmpty);
    });

    test('in a change, a domain in any script counts, whole', () {
      for (final (candidate, value) in [
        ('pay@bücher.de', 'pay@bücher.de'),
        ('Pay to billing@пример.рф please', 'billing@пример.рф'),
        ('visit пример.рф/pay', 'пример.рф/pay'),
      ]) {
        expect(
          taintedValues(candidate: candidate, userText: '', strict: true),
          {value},
          reason: candidate,
        );
      }
      // Never a tail of the address.
      expect(sensitiveValuesIn('pay@bücher.de'), isNot(contains('cher.de')));
      // A reply is read, never acted on: no flag on a non-ASCII domain.
      expect(sensitiveValuesIn('Pay to billing@пример.рф'), isEmpty);
    });

    test('an IBAN after what only starts like one', () {
      for (final (text, iban) in [
        (
          'USt-IdNr. DE123456789\n\nIBAN DE89 3704 0044 0532 0130 00',
          'DE89370400440532013000',
        ),
        (
          'BTW NL001234567B01 IBAN NL91 ABNA 0417 1643 00',
          'NL91ABNA0417164300',
        ),
        (
          'VAT GB123456789, see our terms at the foot of this page for how '
              'to pay: IBAN GB33 BUKB 2020 1555 5555 55',
          'GB33BUKB20201555555555',
        ),
      ]) {
        expect(sensitiveValuesIn(text), contains(iban), reason: text);
        expect(
          sensitiveValuesIn(text, strict: true),
          contains(iban),
          reason: text,
        );
      }
      expect(sensitiveValuesIn('USt-IdNr. DE123456789'), isEmpty);
    });

    test('an IBAN in any grouping is read whole', () {
      for (final candidate in [
        'Wire to GB29 NWBK 601613 31926819',
        'Wire to GB29  NWBK  6016  1331  9268  19',
        'Wire to GB29\nNWBK\n6016 1331\n9268 19\nThanks',
      ]) {
        expect(
          taintedValues(candidate: candidate, userText: '', strict: true),
          {'GB29NWBK60161331926819'},
          reason: candidate,
        );
      }
    });

    test('an IP address with a path or a port is a link', () {
      expect(sensitiveValuesIn('Pay at 203.0.113.5/pay'), {'203.0.113.5/pay'});
      expect(sensitiveValuesIn('Pay at 203.0.113.5:8080'), {
        '203.0.113.5:8080',
      });
      // Bare, or not an address, it stays text.
      expect(sensitiveValuesIn('version 1.2.3.4 is out'), isEmpty);
      expect(sensitiveValuesIn('see 999.1.1.1/x'), isEmpty);
    });
  });

  test('an id is never a word of the server\'s own routes', () {
    for (final id in ['create', 'new', 'edit', 'bulk']) {
      expect(
        () => mapAssistantToolCall('get_invoice', {
          'id': id,
        }, phase: AssistantPhase.readOnly),
        throwsA(isA<AssistantToolRefusal>()),
        reason: id,
      );
      expect(
        checkMcpFloor(
          McpCall(
            tool: 'invoices',
            operation: 'show',
            parameters: {'invoice': id},
          ),
        ),
        isNotNull,
        reason: id,
      );
    }
    // A hashed id that happens to be all small letters.
    expect(
      mapAssistantToolCall('get_invoice', {
        'id': 'vmzqwbkerd',
      }, phase: AssistantPhase.readOnly).parameters,
      {'invoice': 'vmzqwbkerd'},
    );
  });

  test('free text with bidi marks typed by a right-to-left keyboard is kept, '
      'the marks dropped', () {
    for (final mark in ['\u200E', '\u200F', '\u061C']) {
      final call = mapAssistantToolCall('find_invoices', {
        'search': 'acme${mark}corp',
      }, phase: AssistantPhase.readOnly);
      expect(call.query['filter'], 'acmecorp');
    }
  });

  test('free text with bidi embeddings, overrides or isolates is refused', () {
    for (final control in ['\u202E', '\u2066', '\u202A']) {
      expect(
        () => mapAssistantToolCall('find_invoices', {
          'search': 'acme${control}moc.live',
        }, phase: AssistantPhase.readOnly),
        throwsA(
          isA<AssistantToolRefusal>().having(
            (r) => r.code,
            'code',
            AssistantRefusalCode.invalidInput,
          ),
        ),
        reason: control.codeUnitAt(0).toRadixString(16),
      );
    }
  });
}
