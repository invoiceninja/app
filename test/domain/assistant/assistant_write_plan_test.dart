import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

AssistantInvoiceFacts _inv(
  String id, {
  int status = 2,
  String amount = '100',
  bool deleted = false,
  bool locked = false,
  String? guid,
}) => AssistantInvoiceFacts.fromJson({
  'is_locked': locked,
  'id': id,
  'number': '00$id',
  'client_id': 'c1',
  'status_id': status,
  'amount': amount,
  'balance': amount,
  'is_deleted': deleted,
  'backup': {'guid': guid ?? ''},
  'user_id': 'u1',
  'assigned_user_id': '',
});

AssistantPlanChecks _checks({
  bool Function(AssistantInvoiceFacts)? mayEdit,
  bool einvoice = false,
  bool verifactu = false,
  Set<String> unsynced = const {},
  Set<String> open = const {},
}) => AssistantPlanChecks(
  mayEdit: mayEdit ?? (_) => true,
  filesEInvoices: einvoice,
  isVerifactu: verifactu,
  unsynced: unsynced,
  openInEditor: open,
);

Map<String, AssistantInvoiceFacts> _by(List<AssistantInvoiceFacts> l) => {
  for (final i in l) i.id: i,
};

Map<String, String?> _reasons(AssistantBulkPlan plan) => {
  for (final r in plan.rows) r.invoice.id: r.skipReasonKey,
};

void main() {
  group('the device computes the lock (the show never carries is_locked)', () {
    AssistantInvoiceFacts facts(
      String id, {
      int status = 2,
      String date = '2026-05-10',
      String client = 'c1',
    }) => AssistantInvoiceFacts.fromJson({
      'id': id,
      'client_id': client,
      'status_id': status,
      'date': date,
      'amount': '100',
      'balance': '100',
    });

    test('mark paid skips an invoice the device finds locked', () {
      final plan = planBulk(
        AssistantBulkKind.markPaid,
        ['L', 'O'],
        _by([facts('L'), facts('O')]),
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
          locked: const {'L'},
        ),
      );
      expect(_reasons(plan), {'L': 'assistant_skip_locked', 'O': null});
    });

    test('the date is read from the show', () {
      expect(facts('A').date, const Date(2026, 5, 10));
    });

    test('by each client\'s resolved lock_invoices, VeriFactu locking sent '
        'invoices when it is off', () async {
      final asked = <String?>[];
      Future<Set<String>> lockedWith(
        Map<String?, Map<String, dynamic>> settings,
        List<AssistantInvoiceFacts> invoices,
      ) => assistantLockedAmong(invoices, (client) async {
        asked.add(client);
        return settings[client] ?? const {};
      }, today: const Date(2026, 5, 18));

      final invoices = [
        facts('draft', status: 1),
        facts('sent'),
        facts('partial', status: 3),
        facts('old', status: 1, date: '2026-04-30'),
      ];
      expect(
        await lockedWith({
          'c1': {'lock_invoices': 'when_sent'},
        }, invoices),
        {'sent', 'partial'},
      );
      // One settings read per client.
      expect(asked, ['c1']);
      expect(
        await lockedWith({
          'c1': {'lock_invoices': 'when_paid'},
        }, invoices),
        {'partial'},
      );
      expect(
        await lockedWith({
          'c1': {'lock_invoices': 'end_of_month'},
        }, invoices),
        {'old'},
      );
      expect(
        await lockedWith({
          'c1': {'lock_invoices': 'off', 'e_invoice_type': 'VERIFACTU'},
        }, invoices),
        {'sent', 'partial'},
      );
      expect(
        await lockedWith({
          'c1': {'lock_invoices': 'off'},
        }, invoices),
        isEmpty,
      );
      // The server's own flag, when present, still counts.
      expect(
        await lockedWith(const {}, [
          AssistantInvoiceFacts.fromJson({
            'id': 'S',
            'client_id': 'c2',
            'status_id': 2,
            'is_locked': true,
          }),
        ]),
        {'S'},
      );
    });
  });

  test('mark paid skips a locked invoice, as the invoice menu does; an email '
      'still goes', () {
    final invoices = _by([_inv('L', locked: true)]);
    expect(
      _reasons(
        planBulk(AssistantBulkKind.markPaid, ['L'], invoices, _checks()),
      ),
      {'L': 'assistant_skip_locked'},
    );
    expect(
      planBulk(
        AssistantBulkKind.email,
        ['L'],
        invoices,
        _checks(),
      ).rows.single.skipReasonKey,
      isNot('assistant_skip_locked'),
    );
  });

  test('mark paid skips exactly what the server would refuse', () {
    final plan = planBulk(
      AssistantBulkKind.markPaid,
      ['S', 'D', 'P', 'X', 'C', 'R', 'gone'],
      _by([
        _inv('S'),
        _inv('D', status: 1),
        _inv('P', status: 4),
        _inv('X', deleted: true),
        _inv('C', status: 5),
        _inv('R', status: 6),
      ]),
      _checks(),
    );
    expect(_reasons(plan), {
      'S': null,
      'D': null,
      'P': 'assistant_skip_paid',
      'X': 'assistant_skip_deleted',
      'C': 'assistant_skip_cancelled',
      'R': 'assistant_skip_reversed',
    });
    expect(plan.sendIds, ['S', 'D']);
    expect(plan.missing, ['gone']);
  });

  test('on an e-invoicing company, a draft is not marked paid and an unfiled '
      'invoice is not emailed', () {
    final fresh = _by([
      _inv('D', status: 1),
      _inv('U'),
      _inv('F', guid: 'g-1'),
    ]);
    final paid = planBulk(
      AssistantBulkKind.markPaid,
      ['D', 'U'],
      fresh,
      _checks(einvoice: true),
    );
    expect(_reasons(paid), {'D': 'assistant_einvoice_skip', 'U': null});

    final email = planBulk(
      AssistantBulkKind.email,
      ['U', 'F'],
      fresh,
      _checks(einvoice: true),
    );
    expect(_reasons(email), {'U': 'assistant_einvoice_skip', 'F': null});
  });

  test('VeriFactu refuses to mark a negative invoice paid', () {
    final plan = planBulk(
      AssistantBulkKind.markPaid,
      ['N'],
      _by([_inv('N', amount: '-20')]),
      _checks(verifactu: true),
    );
    expect(plan.isEmpty, isTrue);
  });

  test('permission, unsynced changes and open editors each skip', () {
    final plan = planBulk(
      AssistantBulkKind.markPaid,
      ['A', 'U', 'E'],
      _by([_inv('A'), _inv('U'), _inv('E')]),
      _checks(mayEdit: (i) => i.id != 'A', unsynced: {'U'}, open: {'E'}),
    );
    expect(_reasons(plan), {
      'A': 'assistant_skip_no_permission',
      'U': 'assistant_unsynced',
      'E': 'assistant_open_editor',
    });
  });

  test('a 200 that silently skipped an invoice is reported as skipped', () {
    final plan = planBulk(
      AssistantBulkKind.markPaid,
      ['A', 'B'],
      _by([_inv('A'), _inv('B')]),
      _checks(),
    );
    final settled = settleBulk(
      plan,
      ['A', 'B'],
      _by([_inv('A', status: 4), _inv('B')]),
      answered: true,
    );
    expect(settled.executed, ['A']);
    expect(settled.skipped, ['B']);
    expect(settled.unknown, isEmpty);
  });

  test('an invoice the server did not return is unknown, never skipped', () {
    final plan = planBulk(
      AssistantBulkKind.markPaid,
      ['A', 'B'],
      _by([_inv('A'), _inv('B')]),
      _checks(),
    );
    final settled = settleBulk(
      plan,
      ['A', 'B'],
      _by([_inv('A', status: 4)]),
      answered: true,
    );
    expect(settled.unknown, ['B']);
  });

  test('an emailed draft counts once the server marked it sent', () {
    final plan = planBulk(
      AssistantBulkKind.email,
      ['D', 'E'],
      _by([_inv('D', status: 1), _inv('E', status: 1)]),
      _checks(),
    );
    final settled = settleBulk(
      plan,
      ['D', 'E'],
      _by([_inv('D', status: 2), _inv('E', status: 1)]),
      answered: true,
    );
    expect(settled.executed, ['D']);
    expect(settled.skipped, ['E']);
  });

  test('after a lost answer, an email to an invoice already sent is '
      'unknown: it reads the same either way', () {
    final plan = planBulk(
      AssistantBulkKind.email,
      ['S', 'D'],
      _by([_inv('S'), _inv('D', status: 1)]),
      _checks(),
    );
    final settled = settleBulk(
      plan,
      ['S', 'D'],
      _by([_inv('S'), _inv('D', status: 2)]),
      answered: false,
    );
    expect(settled.executed, ['D']);
    expect(settled.unknown, ['S']);
    expect(settled.skipped, isEmpty);
  });

  group('email recipients', () {
    const contacts = {
      'c1': [
        AssistantContact(id: 'k1', name: 'Jane Cooper', email: 'jane@acme.com'),
        AssistantContact(
          id: 'k2',
          name: 'Old',
          email: 'old@acme.com',
          canReceive: false,
        ),
        AssistantContact(
          id: 'k3',
          name: 'Accounts',
          email: 'ap@acme.com',
          ccOnly: true,
        ),
      ],
    };
    AssistantInvoiceFacts invited(String id, List<String> contactIds) =>
        AssistantInvoiceFacts.fromJson({
          'id': id,
          'number': id,
          'client_id': 'c1',
          'status_id': 2,
          'invitations': [
            for (final c in contactIds) {'client_contact_id': c},
          ],
        });

    test('an email goes to the invited contacts the server sends to, and '
        'copies the cc-only ones', () {
      final i = invited('A', ['k1', 'k2']);
      expect(assistantRecipients(i, contacts)!.map((c) => c.label), [
        'Jane Cooper <jane@acme.com>',
      ]);
      expect(assistantCc(i, contacts).single.email, 'ap@acme.com');
    });

    test('Cc rides on the first invitation, so none when that one is not '
        'sent, and at most 4', () {
      expect(assistantCc(invited('A', ['k2', 'k1']), contacts), isEmpty);
      final many = {
        'c1': [
          const AssistantContact(id: 'k1', name: '', email: 'a@x.com'),
          for (var n = 0; n < 6; n++)
            AssistantContact(
              id: 'cc$n',
              name: '',
              email: 'cc$n@x.com',
              ccOnly: true,
            ),
        ],
      };
      expect(assistantCc(invited('A', ['k1']), many), hasLength(4));
    });

    test('an invited contact the read did not return makes the recipients '
        'unknown, never a skip', () {
      final plan = planBulk(
        AssistantBulkKind.email,
        ['A'],
        {
          'A': invited('A', ['k1', 'new']),
        },
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        contacts: contacts,
      );
      expect(assistantRecipients(plan.rows.single.invoice, contacts), isNull);
      expect(_reasons(plan), {'A': null});
    });

    test(
      'contacts read from the server: no email or locked can\'t receive',
      () {
        final c = AssistantContact.fromJson({
          'id': 'k9',
          'first_name': 'Ann',
          'last_name': 'Lee',
          'email': ' ',
          'is_locked': false,
        });
        expect(c.canReceive, isFalse);
        expect(
          AssistantContact.fromJson({
            'id': 'k8',
            'email': 'b@x.com',
            'is_locked': true,
          }).canReceive,
          isFalse,
        );
      },
    );

    test('an invoice with nobody to send to is skipped', () {
      final plan = planBulk(
        AssistantBulkKind.email,
        ['A', 'B'],
        {
          'A': invited('A', ['k1']),
          'B': invited('B', ['k2']),
        },
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        contacts: contacts,
      );
      expect(_reasons(plan), {'A': null, 'B': 'assistant_skip_no_recipient'});
    });

    test('a client that was not read is not checked', () {
      expect(assistantRecipients(invited('A', ['k1']), const {}), isNull);
    });
  });
}
