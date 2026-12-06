import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';

Map<String, dynamic> _line(
  num cost, {
  num quantity = 1,
  num discount = 0,
  String tax = '',
  num rate = 0,
  String type = '1',
  String key = 'Work',
  bool optional = false,
}) => {
  'product_key': key,
  'notes': 'Typed by hand, mail jane@acme.com',
  'cost': cost,
  'quantity': quantity,
  'discount': discount,
  'tax_name1': tax,
  'tax_rate1': rate,
  'type_id': type,
  if (optional) 'is_optional': true,
};

/// An invoice as MCP reads it back.
Map<String, dynamic> _invoice(
  List<Map<String, dynamic>> lines, {
  required num amount,
  num? balance,
  num paid = 0,
  String status = '2',
  Map<String, dynamic> more = const {},
}) => {
  'id': 'Wpmbk5ezJn',
  'number': '0042',
  'client_id': 'c1',
  'status_id': status,
  'amount': amount,
  'balance': balance ?? amount - paid,
  'paid_to_date': paid,
  'line_items': lines,
  // An empty object comes back through MCP as a list.
  'e_invoice': <Object>[],
  'backup': <Object>[],
  'created_at': '1700000000',
  ...more,
};

void main() {
  Decimal d(String s) => Decimal.parse(s);

  AssistantBreakdownAnswer read(
    Map<String, dynamic> json, {
    AssistantDoc doc = AssistantDoc.invoice,
    int precision = 2,
    List<String> surcharges = const [],
  }) => AssistantBreakdownAnswer.read(
    doc,
    json,
    precision: precision,
    surcharges: surcharges,
    currencyId: '1',
    clientName: 'Acme',
    clientLabel: 'Acme',
  );
  List<(String, String)> steps(
    Map<String, dynamic> json, {
    AssistantDoc doc = AssistantDoc.invoice,
    int precision = 2,
  }) => [
    for (final s in read(json, doc: doc, precision: precision).steps)
      (s.kind.name, '${s.amount}'),
  ];

  group('an invoice comes to its total by', () {
    test('its items, and nothing else', () {
      expect(
        steps(_invoice([_line(50, quantity: 2), _line(10)], amount: 110)),
        [('items', '110'), ('total', '110')],
      );
    });

    test('discounts, taxes added and surcharges, in that order', () {
      final json = _invoice(
        [
          _line(100, quantity: 2, discount: 10, tax: 'VAT', rate: 20),
          _line(20),
        ],
        amount: 234.6,
        paid: 34.6,
        more: {'discount': 10, 'custom_surcharge2': 24},
      );
      expect(steps(json), [
        ('items', '220'),
        ('itemDiscounts', '-20'),
        ('discount', '-20'),
        ('tax', '32.4'),
        ('surcharge', '24'),
        // 200 - 20 + 32.4 + 24 is 236.4: the server says 234.6.
        ('adjustment', '-1.8'),
        ('total', '234.6'),
        ('paid', '-34.6'),
        ('balance', '200'),
      ]);
      final answer = read(json, surcharges: ['', 'Shipping', '', '']);
      final named = {for (final s in answer.steps) s.kind: s};
      expect(named[AssistantStepKind.surcharge]!.label, 'Shipping');
      expect(named[AssistantStepKind.tax]!.label, 'VAT');
      expect(named[AssistantStepKind.tax]!.rate, d('20'));
      expect(named[AssistantStepKind.discount]!.rate, d('10'));
    });

    test('a tax already in the prices, which is shown and not added', () {
      expect(
        steps(
          _invoice(
            [_line(110, tax: 'GST', rate: 10)],
            amount: 110,
            more: {'uses_inclusive_taxes': true},
          ),
        ),
        [('items', '110'), ('includedTax', '10'), ('total', '110')],
      );
    });

    test('a step a tax; no rate for a name that stands for two', () {
      final answer = read(
        _invoice([
          _line(100, tax: 'VAT', rate: 20),
          _line(100, tax: 'VAT', rate: 5),
          _line(100, tax: 'City', rate: 1),
        ], amount: 326),
      );
      expect(
        [
          for (final s in answer.steps)
            if (s.kind == AssistantStepKind.tax)
              (s.label, '${s.amount}', s.rate?.toString()),
        ],
        [('VAT', '25', null), ('City', '1', '1')],
      );
    });

    test('a gateway\'s fee and a late fee, which are lines nobody wrote', () {
      expect(
        steps(
          _invoice([
            _line(100),
            _line(3, type: '3'),
            _line(2, type: '4'),
            _line(7, type: '5'),
          ], amount: 112),
        ),
        [
          ('items', '100'),
          ('gatewayFee', '5'),
          ('lateFee', '7'),
          ('total', '112'),
        ],
      );
    });
  });

  group('the server\'s tax is the tax', () {
    Map<String, dynamic> json(
      num amount, {
      num? taxes,
      bool inclusive = false,
    }) => _invoice(
      [_line(100, tax: 'VAT', rate: 20), _line(100, tax: 'City', rate: 1)],
      amount: amount,
      more: {
        'total_taxes': ?taxes,
        'uses_inclusive_taxes': inclusive,
        'custom_surcharge1': 50,
        'custom_surcharge_tax1': true,
      },
    );

    test('where it taxed a surcharge too: one step, by no name', () {
      final answer = read(json(281, taxes: 31));
      expect(
        [for (final s in answer.steps) (s.kind.name, '${s.amount}', s.label)],
        [
          ('items', '200', ''),
          ('tax', '31', ''),
          ('surcharge', '50', ''),
          ('total', '281', ''),
        ],
      );
      expect(
        [
          for (final s in read(json(250, taxes: 26, inclusive: true)).steps)
            if (s.kind == AssistantStepKind.includedTax)
              ('${s.amount}', s.label),
        ],
        [('26', '')],
      );
      // All of it, where the client pays none.
      expect(steps(json(250, taxes: 0)), [
        ('items', '200'),
        ('surcharge', '50'),
        ('total', '250'),
      ]);
    });

    test('each keeps its name where they come to the same, to the cent, or to '
        'the total', () {
      for (final taxes in [21, 21.04, null, 0]) {
        expect(
          [
            for (final s in read(json(271, taxes: taxes)).steps)
              if (s.kind == AssistantStepKind.tax) s.label,
          ],
          ['VAT', 'City'],
          reason: '$taxes',
        );
      }
    });
  });

  group('the server\'s total is the total', () {
    test('a little out is rounding: to the nearest 0.05 in Switzerland', () {
      expect(steps(_invoice([_line(99.98)], amount: 100)), [
        ('items', '99.98'),
        ('rounding', '0.02'),
        ('total', '100'),
      ]);
    });

    test('more is an adjustment, in plain sight', () {
      expect(steps(_invoice([_line(100)], amount: 108.25)), [
        ('items', '100'),
        ('adjustment', '8.25'),
        ('total', '108.25'),
      ]);
    });

    test('in yen no step has a part of one, and they add up as they read', () {
      final json = _invoice(
        [_line(1215)],
        amount: 1337,
        more: {'tax_name1': 'CT', 'tax_rate1': 10},
      );
      expect(steps(json, precision: 0), [
        ('items', '1215'),
        ('tax', '122'),
        ('total', '1337'),
      ]);
    });

    test('in dinars they have three decimals', () {
      expect(steps(_invoice([_line(10.125)], amount: 10.13), precision: 3), [
        ('items', '10.13'),
        ('total', '10.13'),
      ]);
    });

    test('a credit of a kind goes below nothing', () {
      expect(steps(_invoice([_line(-50)], amount: -50)), [
        ('items', '-50'),
        ('total', '-50'),
      ]);
    });
  });

  group('what is owed', () {
    AssistantBreakdownAnswer of(
      String status, {
      num balance = 0,
      num paid = 0,
      Map<String, dynamic> more = const {},
    }) => read(
      _invoice(
        [_line(100)],
        amount: 100,
        status: status,
        balance: balance,
        paid: paid,
        more: more,
      ),
    );
    List<String> kinds(AssistantBreakdownAnswer a) => [
      for (final s in a.steps) s.kind.name,
    ];

    test('is said of one that was sent; nothing is of one that wasn\'t, or is '
        'over', () {
      expect(kinds(of('3', balance: 60, paid: 40)), [
        'items',
        'total',
        'paid',
        'balance',
      ]);
      expect(kinds(of('4', paid: 100)).last, 'balance');
      for (final (status, note) in [
        ('1', AssistantBreakdownNote.draft),
        ('5', AssistantBreakdownNote.cancelled),
        ('6', AssistantBreakdownNote.reversed),
      ]) {
        final a = of(status, paid: 40);
        expect(kinds(a), ['items', 'total'], reason: note.name);
        expect(a.note, note);
      }
      expect(
        of('2', balance: 100, more: {'is_deleted': true}).note,
        AssistantBreakdownNote.deleted,
      );
    });

    test('what is between the paid and the owed is shown too', () {
      expect(
        [
          for (final s in of('3', balance: 50, paid: 40).steps)
            (s.kind.name, '${s.amount}'),
        ].skip(2),
        [('paid', '-40'), ('settled', '-10'), ('balance', '50')],
      );
    });

    test('a deposit comes first, while there is something owed', () {
      final a = of(
        '2',
        balance: 100,
        more: {'partial': 30, 'partial_due_date': '2026-12-20'},
      );
      expect(a.deposit, d('30'));
      expect(a.depositDue!.toIso(), '2026-12-20');
      expect(of('4', paid: 100, more: {'partial': 30}).deposit, isNull);
      expect(of('1', more: {'partial': 30}).deposit, isNull);
    });

    test('nothing is of a quote; its optional items don\'t count', () {
      final json = _invoice(
        [_line(100), _line(40, optional: true)],
        amount: 100,
        balance: 0,
      );
      final quote = read(json, doc: AssistantDoc.quote);
      expect(kinds(quote), ['items', 'total']);
      expect(quote.note, isNull);
      expect(quote.lines, hasLength(2));
    });
  });

  group('the model', () {
    AssistantProjection project(
      Map<String, dynamic> json, {
      String tool = 'explain_invoice',
      AssistantClientInfo? client = const AssistantClientInfo(
        name: '',
        displayName: 'Jane Doe',
        currencyId: '5',
      ),
      List<String?>? asked,
    }) =>
        AssistantResultProjector(
          clientLookup: (_) => client,
          companyCurrencyId: '1',
          surchargeLabels: () => ['My IBAN', '', '', ''],
          precisionOf: (id) {
            asked?.add(id);
            return 2;
          },
        ).project(
          mapAssistantToolCall(tool, {
            'id': 'Wpmbk5ezJn',
          }, phase: AssistantPhase.readOnly),
          {'data': json},
          tool: tool,
        );

    test(
      'reads the steps and the items; never what was typed, nor a person',
      () {
        final asked = <String?>[];
        final p = project(
          _invoice(
            [_line(100, key: 'Design', discount: 10)],
            amount: 102,
            more: {'custom_surcharge1': 12},
          ),
          asked: asked,
        );
        final json = jsonDecode(p.modelJson) as Map<String, dynamic>;
        expect(json['rows'], [
          {'step': 'items', 'amount': '100'},
          {'step': 'discounts on the items', 'amount': '-10'},
          {'step': 'surcharge', 'amount': '12'},
          {'step': 'total', 'amount': '102'},
          {
            'step': 'item',
            'name': 'Design',
            'quantity': '1',
            'price': '100',
            'discount': '10%',
            'amount': '90',
          },
        ]);
        expect((json['meta'] as Map)['currency_id'], '5');
        expect(asked, ['5']);
        for (final leak in ['Jane', 'jane', 'Typed', 'IBAN']) {
          expect(p.modelJson, isNot(contains(leak)));
        }
        // The user's own screen does.
        expect((p.answer! as AssistantBreakdownAnswer).clientLabel, 'Jane Doe');
      },
    );

    test('reads no currency where the device can\'t tell', () {
      for (final client in [
        null,
        const AssistantClientInfo(name: 'Acme', currencyUnknown: true),
      ]) {
        final p = project(_invoice([_line(1)], amount: 1), client: client);
        expect(p.modelJson, isNot(contains('currency_id')));
        expect((p.answer! as AssistantBreakdownAnswer).currencyKnown, isFalse);
      }
      final own = project(
        _invoice([_line(1)], amount: 1),
        client: const AssistantClientInfo(name: 'Acme'),
      );
      expect((own.answer! as AssistantBreakdownAnswer).currencyId, '1');
    });

    test('is told what decides what is owed, and what can\'t be explained', () {
      String note(Map<String, dynamic> json) =>
          '${((jsonDecode(project(json).modelJson) as Map)['meta'] as Map)['note']}';
      expect(
        note(_invoice([_line(1)], amount: 1, status: '1')),
        contains('a draft'),
      );
      expect(
        note(_invoice([_line(1)], amount: 9)),
        contains('can not tell why'),
      );
    });

    test('always gets the steps, however many items there are', () {
      final p = project(
        _invoice([
          for (var i = 0; i < 400; i++) _line(1, key: 'Item $i ${'x' * 90}'),
        ], amount: 400),
      );
      expect(p.modelJson, contains('"step":"total"'));
      expect(p.modelJson, contains('first 15 of its 400'));
      expect(utf8.encode(p.modelJson).length, lessThan(8 * 1024 + 1));
      expect((p.answer! as AssistantBreakdownAnswer).lines, hasLength(400));
    });

    test('a read of the same invoice is still rows', () {
      final p = project(_invoice([_line(1)], amount: 1), tool: 'get_invoice');
      expect(p.answer, isNull);
      expect(p.entity, 'invoices');
    });

    test('a quote is explained by its own read', () {
      final p = project(_invoice([_line(1)], amount: 1), tool: 'explain_quote');
      expect((p.answer! as AssistantBreakdownAnswer).doc, AssistantDoc.quote);
    });
  });
}
