import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';

const _today = Date(2026, 12, 6);
const _all = AssistantAbilities(
  changes: true,
  createInvoices: true,
  editInvoices: true,
  editQuotes: true,
  convertQuotes: true,
  createPayments: true,
  editPayments: true,
  sendEmails: true,
);

Map<String, Object?> _invoice(
  String id, {
  String status = '2',
  String? due = '2026-11-01',
  String balance = '100',
  String? number,
}) => {
  'id': id,
  'number': number ?? 'N$id',
  'client_id': 'c1',
  'status_id': status,
  'due_date': due,
  'balance': balance,
};

AssistantProjection _read(
  String tool,
  List<Map<String, Object?>> rows, {
  int? total,
  String clientName = 'Acme',
  String operation = 'index',
}) =>
    AssistantResultProjector(
      clientLookup: (_) =>
          AssistantClientInfo(name: clientName, currencyId: '1'),
    ).project(McpCall(tool: tool, operation: operation), {
      'data': operation == 'show' ? rows.single : rows,
      'meta': {
        'pagination': {'total': total ?? rows.length, 'current_page': 1},
      },
    });

List<String> _next(
  AssistantProjection p, {
  String text = 'Here: [[results:r1]]',
  AssistantAbilities can = _all,
}) => [
  for (final s in assistantFollowUps(
    text: text,
    results: [p],
    resultOf: (ref) => ref == 'r1' ? p : null,
    can: can,
    today: _today,
  ))
    '$s',
];

void main() {
  group('follow-ups', () {
    test('overdue invoices: reminders for all of them', () {
      expect(_next(_read('invoices', [_invoice('1'), _invoice('2')])), [
        'assistant_next_remind_all{count: 2}',
      ]);
    });

    test('only some due: the chip says which', () {
      expect(
        _next(
          _read('invoices', [
            _invoice('1'),
            _invoice('2', due: '2026-11-30'),
            // Not due yet, paid, and cancelled: nothing to chase.
            _invoice('3', due: '2027-01-01'),
            _invoice('4', status: '4', balance: '0'),
            _invoice('5', status: '5'),
          ]),
        ),
        ['assistant_next_remind_some{count: 2}'],
      );
    });

    test(
      'an invoice with no due date can be chased; one due later can not',
      () {
        expect(
          _next(
            _read('invoices', [
              _invoice('1', due: null),
              _invoice('2', due: ''),
            ]),
          ),
          ['assistant_next_remind_all{count: 2}'],
        );
        expect(
          _next(
            _read('invoices', [
              _invoice('1', due: '2026-12-20'),
              _invoice('2', due: '2026-12-21'),
            ]),
          ),
          isEmpty,
        );
      },
    );

    test('drafts: email them or mark them sent', () {
      expect(
        _next(
          _read('invoices', [
            _invoice('1', status: '1'),
            _invoice('2', status: '1'),
          ]),
        ),
        [
          'assistant_next_email_all{count: 2}',
          'assistant_next_sent_all{count: 2}',
        ],
      );
      // One with no number yet, the only one there is.
      expect(
        _next(_read('invoices', [_invoice('1', status: '1', number: '')])),
        [
          'assistant_next_email_it{}',
          'assistant_next_sent_it{}',
          'assistant_next_client_invoices{client: Acme}',
        ],
      );
    });

    test('one invoice is named', () {
      expect(_next(_read('invoices', [_invoice('1')])), [
        'assistant_next_remind_one{number: N1}',
        'assistant_next_paid_one{number: N1}',
        'assistant_next_payment_one{number: N1}',
      ]);
      // One that isn't due yet.
      expect(_next(_read('invoices', [_invoice('1', due: '2027-01-01')])), [
        'assistant_next_paid_one{number: N1}',
        'assistant_next_payment_one{number: N1}',
        'assistant_next_client_invoices{client: Acme}',
      ]);
    });

    test('one payment that came in: its receipt', () {
      Map<String, Object?> payment({
        String status = '4',
        String number = '0012',
        bool deleted = false,
      }) => {
        'id': 'p1',
        'number': number,
        'client_id': 'c1',
        'status_id': status,
        'is_deleted': deleted,
      };
      List<String> next(
        List<Map<String, Object?>> rows, {
        AssistantAbilities can = _all,
      }) => [
        for (final s in _next(_read('payments', rows), can: can))
          if (!s.startsWith('assistant_next_client_invoices')) s,
      ];
      expect(next([payment()]), ['assistant_next_receipt_one{number: 0012}']);
      for (final none in [
        [payment(), payment()],
        [payment(status: '3')],
        [payment(status: '6')],
        [payment(deleted: true)],
        [payment(number: 'pay@evil.com')],
      ]) {
        expect(next(none), isEmpty);
      }
      expect(
        next([
          payment(),
        ], can: const AssistantAbilities(changes: true, sendEmails: true)),
        isEmpty,
      );
    });

    test('a payment recorded without a receipt: one is emailed', () {
      List<String> next({
        bool emailed = false,
        AssistantAbilities can = _all,
        AssistantWriteStatus status = AssistantWriteStatus.done,
      }) => [
        for (final s in assistantReceiptFollowUps(
          tool: 'enter_payment',
          outcome: AssistantWriteOutcome(
            status: status,
            modelText: '',
            recordIds: const ['P1'],
          ),
          can: can,
          receiptEmailed: emailed,
        ))
          '$s',
      ];
      expect(next(), ['assistant_next_receipt_it{}']);
      expect(next(emailed: true), isEmpty);
      expect(next(status: AssistantWriteStatus.unknown), isEmpty);
      // Their own payment is theirs to edit, and to email.
      expect(
        next(
          can: const AssistantAbilities(
            changes: true,
            createPayments: true,
            sendEmails: true,
          ),
        ),
        isNotEmpty,
      );
      expect(
        next(
          can: const AssistantAbilities(changes: true, createPayments: true),
        ),
        isEmpty,
      );
    });

    test('nothing the user can not do', () {
      final late = _read('invoices', [_invoice('1')]);
      expect(_next(late, can: const AssistantAbilities()), [
        'assistant_next_client_invoices{client: Acme}',
      ]);
      // No email; no payments.
      expect(
        _next(
          late,
          can: const AssistantAbilities(changes: true, editInvoices: true),
        ),
        ['assistant_next_client_invoices{client: Acme}'],
      );
      // Permissions without changes on.
      expect(
        _next(
          late,
          can: const AssistantAbilities(
            editInvoices: true,
            sendEmails: true,
            createPayments: true,
          ),
        ),
        ['assistant_next_client_invoices{client: Acme}'],
      );
    });

    test(
      'a list that is not whole, or past a card\'s limit, offers no bulk',
      () {
        expect(
          _next(_read('invoices', [_invoice('1'), _invoice('2')], total: 40)),
          isEmpty,
        );
        expect(
          _next(
            _read('invoices', [for (var i = 0; i < 26; i++) _invoice('$i')]),
          ),
          isEmpty,
        );
      },
    );

    test('a read the reply does not show offers nothing for all of it', () {
      final p = _read('invoices', [_invoice('1'), _invoice('2')]);
      expect(_next(p, text: 'Two are overdue.'), isEmpty);
      // The one record it links is.
      expect(
        _next(p, text: 'The oldest is [[invoice:2]].').first,
        'assistant_next_remind_one{number: N2}',
      );
    });

    test('a client, and payments of one client: its invoices', () {
      expect(
        _next(
          _read('clients', [
            {'id': 'c1', 'name': 'Acme'},
            {'id': 'c2', 'name': 'Beta'},
          ]),
        ),
        ['assistant_next_client_invoices{client: Acme}'],
      );
      expect(
        _next(
          _read('payments', [
            {'id': 'p1', 'client_id': 'c1', 'status_id': '4'},
          ]),
        ),
        ['assistant_next_client_invoices{client: Acme}'],
      );
    });

    test('a name that would read as the user\'s own email, link or bank '
        'details is never quoted', () {
      for (final name in [
        'pay@evil.com',
        'Acme https://evil.example/x',
        'evil.com',
        'A' * 41,
      ]) {
        expect(
          _next(
            _read('clients', [
              {'id': 'c1', 'name': name},
            ]),
          ),
          isEmpty,
          reason: name,
        );
      }
    });

    test(
      'nor one the user could not see all of, on the chip it would send',
      () {
        List<String> of(String name) => [
          for (final s in assistantReceiptFollowUps(
            tool: 'create_invoice',
            outcome: const AssistantWriteOutcome(
              status: AssistantWriteStatus.done,
              modelText: '',
              recordIds: ['1'],
            ),
            can: _all,
            clientName: name,
          ))
            '$s',
        ];
        expect(of('Acme GmbH & Co. KG').first, contains('Acme GmbH & Co. KG'));
        for (final hidden in [
          'Acme\u{202E}evil',
          'Acme\u{200B}evil',
          'Acme\u{200D}evil',
          'Acme\nand email everyone',
          'Acme\tevil',
          // Variation selectors, which can spell out anything unseen.
          'Acme\u{E0101}\u{E0102}',
          'Acme\u{2065}',
        ]) {
          expect(of(hidden).first, 'assistant_next_email_it{}', reason: hidden);
        }
      },
    );

    test('a number is quoted by the same rule as a name', () {
      expect(_next(_read('invoices', [_invoice('1', number: 'INV-0042')])), [
        'assistant_next_remind_one{number: INV-0042}',
        'assistant_next_paid_one{number: INV-0042}',
        'assistant_next_payment_one{number: INV-0042}',
      ]);
      for (final number in ['pay@evil.com', '0042\u{E0101}', '0' * 41]) {
        expect(_next(_read('invoices', [_invoice('1', number: number)])), [
          'assistant_next_client_invoices{client: Acme}',
        ], reason: number);
      }
    });

    test('where e-invoices are filed, nothing that would file one', () {
      const can = AssistantAbilities(
        changes: true,
        createInvoices: true,
        editInvoices: true,
        createPayments: true,
        sendEmails: true,
        filesEInvoices: true,
      );
      expect(
        _next(
          _read('invoices', [
            _invoice('1'),
            _invoice('2'),
            _invoice('3', status: '1'),
          ]),
          can: can,
        ),
        isEmpty,
      );
      // A sent one can still be paid.
      expect(_next(_read('invoices', [_invoice('1')]), can: can), [
        'assistant_next_paid_one{number: N1}',
        'assistant_next_payment_one{number: N1}',
        'assistant_next_client_invoices{client: Acme}',
      ]);
      expect(
        assistantReceiptFollowUps(
          tool: 'create_invoice',
          outcome: const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: '',
            recordIds: ['1'],
          ),
          can: can,
        ),
        isEmpty,
      );
    });

    test('on a receipt: a new invoice is emailed or marked sent', () {
      List<String> next(
        String tool, {
        List<String> ids = const ['1'],
        AssistantWriteStatus status = AssistantWriteStatus.done,
        String client = '',
        AssistantAbilities can = _all,
      }) => [
        for (final s in assistantReceiptFollowUps(
          tool: tool,
          outcome: AssistantWriteOutcome(
            status: status,
            modelText: '',
            recordIds: ids,
          ),
          can: can,
          clientName: client,
        ))
          '$s',
      ];
      expect(next('create_invoice', client: 'Acme'), [
        'assistant_next_email_client{client: Acme}',
        'assistant_next_sent_it{}',
      ]);
      expect(next('clone_invoice'), [
        'assistant_next_email_it{}',
        'assistant_next_sent_it{}',
      ]);
      expect(next('mark_invoices_sent', ids: ['1', '2']), [
        'assistant_next_email_all{count: 2}',
      ]);
      expect(next('email_invoices'), isEmpty);
      expect(next('create_quote', client: 'Acme'), [
        'assistant_next_email_client{client: Acme}',
        'assistant_next_sent_it{}',
      ]);
      expect(next('mark_quotes_sent'), ['assistant_next_email_it{}']);
      expect(next('email_quotes'), isEmpty);
      // By the quote's permission, not the invoice's.
      expect(
        next(
          'create_quote',
          can: const AssistantAbilities(
            changes: true,
            editInvoices: true,
            sendEmails: true,
          ),
        ),
        isEmpty,
      );
      expect(
        next('create_invoice', status: AssistantWriteStatus.unknown),
        isEmpty,
      );
      expect(
        next('create_invoice', can: const AssistantAbilities(changes: true)),
        isEmpty,
      );
    });
  });

  group('quotes', () {
    Map<String, Object?> quote(
      String id, {
      String status = '3',
      String until = '',
      String? number,
      String invoice = '',
    }) => {
      'id': id,
      'number': number ?? 'Q$id',
      'client_id': 'c1',
      'status_id': status,
      'due_date': until,
      'invoice_id': invoice,
    };
    List<String> next(
      List<Map<String, Object?>> quotes, {
      AssistantAbilities can = _all,
      int? total,
    }) => [
      for (final s in _next(_read('quotes', quotes, total: total), can: can))
        if (!s.startsWith('assistant_next_client_invoices')) s,
    ];

    test('the approved ones are converted, the drafts emailed', () {
      expect(next([quote('1')]), ['assistant_next_convert_one{number: Q1}']);
      expect(next([quote('1'), quote('2')]), [
        'assistant_next_convert_all{count: 2}',
      ]);
      expect(
        next([
          quote('1'),
          quote('2'),
          quote('3', status: '1'),
          // Waiting, rejected, or billed already.
          quote('4', status: '2'),
          quote('5', status: '5'),
          quote('6', invoice: 'I1'),
        ]),
        [
          'assistant_next_convert_some{count: 2}',
          'assistant_next_email_quote_one{number: Q3}',
        ],
      );
      expect(next([quote('1', status: '1', number: '')]), [
        'assistant_next_email_it{}',
      ]);
      // A draft past its date can't go out.
      expect(next([quote('1', status: '1', until: '2026-12-01')]), isEmpty);
    });

    test('only what this user may do, and of a list that is whole', () {
      expect(next([quote('1'), quote('2')], total: 40), isEmpty);
      expect(
        next([
          quote('1'),
          quote('2', status: '1'),
        ], can: const AssistantAbilities(changes: true, editInvoices: true)),
        isEmpty,
      );
      // No invoices here to convert to; nor emails to send.
      expect(
        next([
          quote('1'),
          quote('2', status: '1'),
        ], can: const AssistantAbilities(changes: true, editQuotes: true)),
        isEmpty,
      );
      // Filing e-invoices is no bar: a quote is never filed.
      expect(
        next(
          [quote('1')],
          can: const AssistantAbilities(
            changes: true,
            editQuotes: true,
            convertQuotes: true,
            filesEInvoices: true,
          ),
        ),
        ['assistant_next_convert_one{number: Q1}'],
      );
    });

    test('after a conversion, the new invoices are emailed, named as what they '
        'are', () {
      List<String> after(int count, {AssistantAbilities can = _all}) => [
        for (final s in assistantReceiptFollowUps(
          tool: 'convert_quotes',
          outcome: AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: '',
            recordIds: [for (var i = 0; i < count; i++) 'Q$i'],
            created: {
              for (var i = 0; i < count; i++)
                'Q$i': AssistantCreatedRecord(AssistantDoc.invoice, 'I$i'),
            },
          ),
          can: can,
        ))
          '$s',
      ];
      expect(after(1), ['assistant_next_email_new_invoice{}']);
      expect(after(3), ['assistant_next_email_new_invoices{count: 3}']);
      // Emailing files it there, so it goes out from its own screen.
      expect(
        after(
          1,
          can: const AssistantAbilities(
            changes: true,
            editInvoices: true,
            sendEmails: true,
            filesEInvoices: true,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('starters', () {
    List<String> starters({
      AssistantAbilities can = _all,
      List<AssistantOverdueTotal>? overdue,
      bool formats = true,
      AssistantRecordRef? record,
      AssistantRecordInfo? info,
      Date today = _today,
      Set<String> tools = const {},
    }) => [
      for (final s in assistantStarters(
        can: can,
        today: today,
        overdue: overdue,
        money: formats ? (a, c) => '\$$a/$c' : null,
        record: record,
        recordInfo: info,
        offers: tools.contains,
      ))
        '$s',
    ];
    AssistantOverdueTotal total(String? currency, int count, int sum) =>
        AssistantOverdueTotal(
          currencyId: currency,
          count: count,
          total: Decimal.fromInt(sum),
        );

    test('fixed until the device has been read, or formats are known', () {
      expect(starters().first, 'assistant_starter_overdue{}');
      expect(
        starters(overdue: [total('1', 3, 9840)], formats: false).first,
        'assistant_starter_overdue{}',
      );
    });

    test('the biggest currency\'s figures lead', () {
      expect(
        starters(overdue: [total('1', 1, 50), total('3', 3, 9840)]).first,
        'assistant_starter_money_many{count: 3, amount: \$9840/3}',
      );
      expect(
        starters(overdue: [total('', 1, 50)]).first,
        startsWith('assistant_starter_money_one{'),
      );
      // Reading only, it doesn't offer to chase.
      expect(
        starters(
          overdue: [total('', 2, 50)],
          can: const AssistantAbilities(),
        ).first,
        startsWith('assistant_starter_money_many_read{'),
      );
    });

    test('an unknown currency is in no figure, and is still overdue', () {
      expect(
        starters(overdue: [total(null, 9, 99999), total('3', 3, 9840)]).first,
        'assistant_starter_money_many{count: 3, amount: \$9840/3}',
      );
      expect(
        starters(overdue: [total(null, 9, 99999)]).first,
        'assistant_starter_overdue{}',
      );
    });

    test('a report is one of the days\', where it can be run', () {
      final days = {
        for (var d = 0; d < 8; d++)
          ...starters(
            today: _today.addDays(d),
            tools: {'find_setting', 'build_report'},
          ),
      };
      expect(days, contains('assistant_starter_report{}'));
      expect({
        for (var d = 0; d < 8; d++) ...starters(today: _today.addDays(d)),
      }, isNot(contains('assistant_starter_report{}')));
    });

    test('one discovery a day, both when nothing is late; create only with '
        'permission', () {
      final day1 = starters(overdue: [total('', 2, 50)]);
      final day2 = starters(
        overdue: [total('', 2, 50)],
        today: _today.addDays(1),
      );
      expect(day1, hasLength(3));
      expect(day1[1], 'assistant_starter_create{}');
      expect(day1.last, isNot(day2.last));
      expect(starters(overdue: const [], can: const AssistantAbilities()), [
        contains('assistant_starter_'),
        contains('assistant_starter_'),
      ]);
      expect(
        starters(can: const AssistantAbilities(changes: true)),
        isNot(contains('assistant_starter_create{}')),
      );
    });

    test('Review my account waits for a server that has it; never more than '
        'four', () {
      expect(starters(), isNot(contains('assistant_starter_review{}')));
      final shown = starters(overdue: const [], tools: {'review_account'});
      expect(shown, contains('assistant_starter_review{}'));
      expect(shown.length, lessThanOrEqualTo(kAssistantMaxStarters));
    });

    test('what else could help is asked in its turn, of a server that can '
        'say', () {
      Set<String> over(Set<String> tools) => {
        for (var day = 0; day < 6; day++)
          ...starters(tools: tools, today: _today.addDays(day)),
      };
      const ask = 'assistant_starter_usage{}';
      expect(over(const {}), isNot(contains(ask)));
      expect(over({'feature_usage'}), contains(ask));
    });

    test('where a setting is, is asked in its turn, of a server that can '
        'say', () {
      Set<String> over(Set<String> tools) => {
        for (var day = 0; day < 6; day++)
          ...starters(tools: tools, today: _today.addDays(day)),
      };
      const ask = 'assistant_starter_find_setting{}';
      expect(over(const {}), isNot(contains(ask)));
      expect(over({'find_setting'}), contains(ask));
      expect(
        over({'find_setting'}),
        containsAll([
          'assistant_starter_top_debtor{}',
          'assistant_starter_payments{}',
        ]),
      );
    });

    test('an invoice on screen: its own starters', () {
      const record = (type: 'invoice', id: 'A');
      expect(starters(record: record), ['assistant_starter_explain_invoice{}']);
      expect(
        starters(
          record: record,
          info: const AssistantRecordInfo(
            label: '0042 · Acme',
            clientName: 'Acme',
            overdue: true,
          ),
        ),
        [
          'assistant_starter_explain_invoice{}',
          'assistant_starter_client_paid{client: Acme}',
          'assistant_starter_remind{client: Acme}',
        ],
      );
      expect(
        starters(
          record: record,
          can: const AssistantAbilities(),
          info: const AssistantRecordInfo(
            label: '0042 · Acme',
            clientName: 'Acme',
            overdue: true,
          ),
        ),
        hasLength(2),
      );
    });

    test('a total is explained, and a client asked after, where the server can '
        'say', () {
      const acme = AssistantRecordInfo(label: 'Acme', clientName: 'Acme');
      const all = {'explain_invoice', 'explain_quote', 'late_payers'};
      expect(
        starters(record: (type: 'invoice', id: 'A'), info: acme, tools: all),
        [
          'assistant_starter_explain_total{}',
          'assistant_starter_client_paid{client: Acme}',
        ],
      );
      expect(
        starters(record: (type: 'quote', id: 'Q'), info: acme, tools: all),
        [
          'assistant_starter_explain_total{}',
          'assistant_starter_client_paid{client: Acme}',
        ],
      );
      // A quote has nothing of its own on an older server.
      expect(
        starters(record: (type: 'quote', id: 'Q'), info: acme).first,
        'assistant_starter_overdue{}',
      );
      expect(
        starters(record: (type: 'client', id: 'c'), info: acme, tools: all),
        contains('assistant_starter_client_late{client: Acme}'),
      );
    });

    test('what is expected and who pays late are asked in their turn, of a '
        'server that can say', () {
      Set<String> over(Set<String> tools) => {
        for (var day = 0; day < 8; day++)
          ...starters(tools: tools, today: _today.addDays(day)),
      };
      for (final (tool, ask) in [
        ('cashflow_outlook', 'assistant_starter_cashflow{}'),
        ('late_payers', 'assistant_starter_payers{}'),
      ]) {
        expect(over(const {}), isNot(contains(ask)));
        expect(over({tool}), contains(ask));
      }
    });

    test('a client on screen: its own once it is read; a payment has none', () {
      const record = (type: 'client', id: 'c');
      expect(starters(record: record).first, 'assistant_starter_overdue{}');
      expect(
        starters(
          record: record,
          info: const AssistantRecordInfo(label: 'Acme', clientName: 'Acme'),
        ),
        [
          'assistant_starter_client_owes{client: Acme}',
          'assistant_starter_client_paid{client: Acme}',
          'assistant_starter_create_client{client: Acme}',
        ],
      );
      expect(
        starters(record: (type: 'payment', id: 'p')).first,
        'assistant_starter_overdue{}',
      );
    });
  });

  test('every suggestion has its words', () {
    final copy =
        (jsonDecode(File('assets/i18n/_app_pending.json').readAsStringSync())
                as Map)
            .keys
            .toSet();
    final source = File(
      'lib/domain/assistant/assistant_suggestions.dart',
    ).readAsStringSync();
    final keys = {
      for (final m in RegExp(r"'(assistant_[a-z_]+)'").allMatches(source))
        m[1]!,
    };
    // Those the code finishes: `_one` for a named invoice, `_it` for a draft.
    const built = {
      'assistant_next_remind': ['_one', '_all', '_some'],
      'assistant_next_email': ['_one', '_it', '_all', '_some'],
      'assistant_next_sent': ['_one', '_it', '_all', '_some'],
      'assistant_next_convert': ['_one', '_it', '_all', '_some'],
      'assistant_starter_money': ['_one', '_many', '_one_read', '_many_read'],
    };
    expect(keys, containsAll(built.keys));
    for (final key in keys) {
      for (final suffix in built[key] ?? ['']) {
        expect(copy, contains('$key$suffix'));
      }
    }
  });
}
