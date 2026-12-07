import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

AssistantDocFacts _inv(
  String id, {
  int status = 2,
  String amount = '100',
  bool deleted = false,
  bool locked = false,
  String? guid,
}) => AssistantDocFacts.fromJson({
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
  bool Function(AssistantDocFacts)? mayEdit,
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

Map<String, AssistantDocFacts> _by(List<AssistantDocFacts> l) => {
  for (final i in l) i.id: i,
};

Map<String, String?> _reasons(AssistantBulkPlan plan) => {
  for (final r in plan.rows) r.record.id: r.skipReasonKey,
};

void main() {
  test('sending a draft that auto-bills is flagged: its client\'s card can be '
      'charged once it is due', () {
    Map<String, bool> flagged(AssistantBulkKind kind) {
      AssistantDocFacts inv(String id, {int status = 1, Object? on = true}) =>
          AssistantDocFacts.fromJson({
            'id': id,
            'status_id': status,
            'amount': id == 'Nothing' ? '0' : '100',
            // The server gives a draft none until it is sent.
            'balance': status == 1 ? '0' : '100',
            'auto_bill_enabled': on,
          });
      final records = [
        inv('Draft'),
        inv('Off', on: false),
        inv('Nothing'),
        inv('Sent', status: 2),
      ];
      final plan = planBulk(
        kind,
        [for (final r in records) r.id],
        _by(records),
        _checks(),
      );
      return {for (final r in plan.rows) r.record.id: r.chargesOnceDue};
    }

    const draft = {
      'Draft': true,
      'Off': false,
      'Nothing': false,
      'Sent': false,
    };
    expect(flagged(AssistantBulkKind.email), draft);
    expect(flagged(AssistantBulkKind.markSent), draft);
    // Paid, there is nothing left to charge.
    expect(flagged(AssistantBulkKind.markPaid).values, everyElement(isFalse));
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

  test('after a lost answer an email is unknown: one already sent reads the '
      'same either way, and a draft now sent was only marked so', () {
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
    expect(settled.executed, isEmpty);
    expect(settled.unknown, ['S', 'D']);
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
    AssistantDocFacts invited(String id, List<String> contactIds) =>
        AssistantDocFacts.fromJson({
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
      expect(assistantRecipients(plan.rows.single.record, contacts), isNull);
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
      expect(_reasons(plan), {'A': null, 'B': 'assistant_skip_no_contact'});
    });

    test('a client that was not read is not checked', () {
      expect(assistantRecipients(invited('A', ['k1']), const {}), isNull);
    });
  });

  group('reminders', () {
    const today = Date(2026, 12, 4);

    AssistantDocFacts sent(
      String id, {
      String due = '2026-11-01',
      int status = 2,
      String? r1,
      String? r2,
      String? r3,
      String partial = '0',
      String? partialDue,
    }) => AssistantDocFacts.fromJson({
      'id': id,
      'number': id,
      'client_id': 'c1',
      'status_id': status,
      'amount': '100',
      'balance': '100',
      'due_date': due,
      'partial': partial,
      'partial_due_date': partialDue ?? '',
      'reminder1_sent': r1 ?? '',
      'reminder2_sent': r2 ?? '',
      'reminder3_sent': r3 ?? '',
    });

    AssistantBulkPlan plan(
      List<AssistantDocFacts> invoices, {
      AssistantPlanChecks? checks,
      int? level,
    }) => planBulk(
      AssistantBulkKind.remind,
      [for (final i in invoices) i.id],
      _by(invoices),
      checks ?? _checks(),
      reminderLevel: level,
      today: today,
    );

    test('the next reminder is the first the schedule has not sent, never '
        'past the third', () {
      expect(sent('A').nextReminder, 1);
      expect(sent('A', r1: '2026-11-08').nextReminder, 2);
      expect(sent('A', r1: '2026-11-08', r2: '2026-11-15').nextReminder, 3);
      expect(
        sent(
          'A',
          r1: '2026-11-08',
          r2: '2026-11-15',
          r3: '2026-11-30',
        ).nextReminder,
        3,
      );
    });

    test('one level for the card: the one each invoice is due, or the lowest '
        'when they differ', () {
      expect(plan([sent('A', r1: '2026-11-08')]).reminderLevel, 2);
      expect(plan([sent('A', r1: '2026-11-08')]).emailType, 'reminder2');
      final mixed = plan([
        sent('A', r1: '2026-11-08', r2: '2026-11-15'),
        sent('B', r1: '2026-11-08'),
        sent('C', r1: '2026-11-08', r2: '2026-11-15', r3: '2026-11-30'),
      ]);
      expect(mixed.reminderLevel, 2);
    });

    test('an invoice left out does not lower the level', () {
      expect(
        plan([
          sent('Draft', status: 1),
          sent('A', r1: '2026-11-08'),
        ]).reminderLevel,
        2,
      );
      // Nothing going ahead: the first.
      expect(plan([sent('Draft', status: 1)]).reminderLevel, 1);
    });

    test('the level the user named is sent, whatever each invoice had', () {
      final p = plan([sent('A'), sent('B', r1: '2026-11-08')], level: 3);
      expect(p.emailType, 'reminder3');
      expect(p.sendIds, ['A', 'B']);
    });

    test('an invoice not yet due is flagged, not skipped (a partial falls due '
        'on its own date)', () {
      final p = plan([
        sent('Late'),
        sent('Today', due: '2026-12-04'),
        sent('Soon', due: '2026-12-20'),
        sent(
          'Partial',
          due: '2026-12-20',
          partial: '10',
          partialDue: '2026-11-01',
        ),
      ]);
      expect(
        {for (final r in p.rows) r.record.id: r.notDue},
        {'Late': false, 'Today': false, 'Soon': true, 'Partial': false},
      );
      expect(p.sendIds, ['Late', 'Today', 'Soon', 'Partial']);
    });

    test('mirrors the email rules, and never reminds about a draft', () {
      final p = plan(
        [
          sent('Draft', status: 1),
          sent('Paid', status: 4),
          sent('Cancelled', status: 5),
          sent('Reversed', status: 6),
          sent('Mine'),
          sent('Theirs'),
          sent('Unsynced'),
          sent('Open'),
          sent('Partial', status: 3),
        ],
        checks: _checks(
          mayEdit: (i) => i.id != 'Theirs',
          unsynced: {'Unsynced'},
          open: {'Open'},
        ),
      );
      expect(_reasons(p), {
        'Draft': 'assistant_skip_reminder_draft',
        'Paid': 'assistant_skip_paid',
        'Cancelled': 'assistant_skip_cancelled',
        'Reversed': 'assistant_skip_reversed',
        'Mine': null,
        'Theirs': 'assistant_skip_no_permission',
        'Unsynced': 'assistant_unsynced',
        'Open': 'assistant_open_editor',
        'Partial': null,
      });
      expect(_reasons(plan([sent('A')], checks: _checks(einvoice: true))), {
        'A': 'assistant_einvoice_skip',
      });
    });

    test('a reminder is confirmed by the answer alone: it leaves no mark', () {
      final p = plan([sent('A')]);
      final after = {'A': sent('A')};
      expect(settleBulk(p, ['A'], after, answered: true).executed, ['A']);
      expect(settleBulk(p, ['A'], after, answered: false).unknown, ['A']);
    });

    test('other kinds have no level', () {
      expect(
        planBulk(
          AssistantBulkKind.email,
          ['A'],
          {'A': sent('A')},
          _checks(),
        ).reminderLevel,
        isNull,
      );
    });
  });

  group('mark sent', () {
    AssistantBulkPlan plan(
      List<AssistantDocFacts> invoices, {
      AssistantPlanChecks? checks,
    }) => planBulk(
      AssistantBulkKind.markSent,
      [for (final i in invoices) i.id],
      _by(invoices),
      checks ?? _checks(),
    );

    test('only a draft goes ahead, as the invoice menu offers it', () {
      final p = plan(
        [
          _inv('Draft', status: 1),
          _inv('Sent', status: 2),
          _inv('Partial', status: 3),
          _inv('Paid', status: 4),
          _inv('Cancelled', status: 5),
          _inv('Reversed', status: 6),
          _inv('Deleted', status: 1, deleted: true),
          _inv('Theirs', status: 1),
          _inv('Unsynced', status: 1),
          _inv('Open', status: 1),
        ],
        checks: _checks(
          mayEdit: (i) => i.id != 'Theirs',
          unsynced: {'Unsynced'},
          open: {'Open'},
        ),
      );
      expect(_reasons(p), {
        'Draft': null,
        'Sent': 'assistant_skip_already_sent',
        'Partial': 'assistant_skip_already_sent',
        'Paid': 'assistant_skip_already_sent',
        'Cancelled': 'assistant_skip_cancelled',
        'Reversed': 'assistant_skip_reversed',
        'Deleted': 'assistant_skip_deleted',
        'Theirs': 'assistant_skip_no_permission',
        'Unsynced': 'assistant_unsynced',
        'Open': 'assistant_open_editor',
      });
      expect(p.sendIds, ['Draft']);
    });

    test('a locked draft still goes, as the invoice menu allows', () {
      expect(_reasons(plan([_inv('L', status: 1, locked: true)])), {'L': null});
    });

    test('on an e-invoicing company a draft is skipped: marking it sent '
        'files it', () {
      expect(
        _reasons(plan([_inv('D', status: 1)], checks: _checks(einvoice: true))),
        {'D': 'assistant_einvoice_skip'},
      );
    });

    test('sends no email', () {
      expect(AssistantBulkKind.markSent.sendsEmail, isFalse);
    });

    test('settles from the read: a draft no longer a draft was marked sent, '
        'even when the answer was lost', () {
      final p = plan([_inv('A', status: 1), _inv('B', status: 1)]);
      final after = {'A': _inv('A'), 'B': _inv('B', status: 1)};
      final answered = settleBulk(p, ['A', 'B'], after, answered: true);
      expect(answered.executed, ['A']);
      expect(answered.skipped, ['B']);
      expect(answered.unknown, isEmpty);
      // Unanswered, the one still a draft may yet change.
      final lost = settleBulk(p, ['A', 'B'], after, answered: false);
      expect(lost.executed, ['A']);
      expect(lost.skipped, isEmpty);
      expect(lost.unknown, ['B']);
    });
  });

  group('quotes', () {
    const today = Date(2026, 12, 6);
    AssistantDocFacts quote(
      String id,
      int status, {
      String until = '',
      String invoice = '',
      bool deleted = false,
      String client = 'c1',
      List<Map<String, Object?>> lines = const [],
    }) => AssistantDocFacts.fromJson({
      'id': id,
      'number': 'Q-$id',
      'client_id': client,
      'status_id': '$status',
      'amount': 100,
      'due_date': until,
      'invoice_id': invoice,
      'is_deleted': deleted,
      'line_items': lines,
      'invitations': [
        {'client_contact_id': 'k1'},
      ],
    });
    final all = [
      quote('draft', 1),
      quote('sent', 2),
      quote('approved', 3),
      quote('rejected', 5),
      quote('converted', 4, invoice: 'I1'),
      // Converted, whatever its status says.
      quote('billed', 3, invoice: 'I2'),
      quote('cancelled', 6),
      quote('expired', -1, until: '2026-12-01'),
      quote('deleted', 2, deleted: true),
      quote('oldDraft', 1, until: '2026-12-05'),
      quote('oldApproved', 3, until: '2026-12-05'),
      quote('oldRejected', 5, until: '2026-12-05'),
      // Good through today.
      quote('lastDay', 2, until: '2026-12-06'),
    ];
    const jane = {
      'c1': [AssistantContact(id: 'k1', name: 'Jane', email: 'j@acme.com')],
    };
    AssistantBulkPlan plan(
      AssistantBulkKind kind,
      List<AssistantDocFacts> quotes, {
      AssistantPlanChecks? checks,
      Map<String, List<AssistantContact>> contacts = jane,
      Set<String> deletedClients = const {},
    }) => planBulk(
      kind,
      [for (final q in quotes) q.id],
      _by(quotes),
      checks ?? _checks(),
      doc: AssistantDoc.quote,
      contacts: contacts,
      deletedClients: deletedClients,
      today: today,
    );
    Map<String, String> skipped(AssistantBulkPlan p) => {
      for (final r in p.rows) r.record.id: ?r.skipReasonKey,
    };
    const never = {
      'converted': 'assistant_quote_converted',
      'billed': 'assistant_quote_converted',
      'cancelled': 'assistant_skip_cancelled',
      'deleted': 'assistant_skip_deleted',
    };

    test('converting leaves out what the server refuses, which would refuse '
        'them all, and one already converted', () {
      final p = plan(AssistantBulkKind.convert, all);
      expect(p.doc, AssistantDoc.quote);
      expect(skipped(p), {
        ...never,
        'expired': 'assistant_quote_expired',
        // As the quote menu does.
        'oldDraft': 'assistant_quote_expired',
      });
    });

    test('marking sent takes only drafts that haven\'t expired', () {
      expect(plan(AssistantBulkKind.markSent, all).sendIds, ['draft']);
      expect(skipped(plan(AssistantBulkKind.markSent, all)), {
        ...never,
        for (final id in [
          'sent',
          'approved',
          'rejected',
          'expired',
          'oldApproved',
          'oldRejected',
          'lastDay',
        ])
          id: 'assistant_skip_already_sent',
        'oldDraft': 'assistant_quote_expired',
      });
    });

    test('emailing leaves out any past its date, whatever its status', () {
      expect(skipped(plan(AssistantBulkKind.email, all)), {
        ...never,
        for (final id in ['expired', 'oldDraft', 'oldApproved', 'oldRejected'])
          id: 'assistant_quote_expired',
      });
    });

    test('a quote is emailed to its contacts, and not with nobody to get it, '
        'nor to a deleted client', () {
      final sent = [quote('sent', 2)];
      final p = plan(AssistantBulkKind.email, sent);
      expect(
        assistantRecipients(p.rows.single.record, p.contacts)!.single.email,
        'j@acme.com',
      );
      expect(
        skipped(
          plan(
            AssistantBulkKind.email,
            sent,
            contacts: {
              'c1': const [
                AssistantContact(
                  id: 'k1',
                  name: 'Jane',
                  email: '',
                  canReceive: false,
                ),
              ],
            },
          ),
        ),
        {'sent': 'assistant_skip_no_contact'},
      );
      for (final kind in [AssistantBulkKind.email, AssistantBulkKind.convert]) {
        expect(skipped(plan(kind, sent, deletedClients: {'c1'})), {
          'sent': 'assistant_client_archived',
        });
      }
    });

    test('a quote the user may not edit, or is changing here, is left out; '
        'e-invoicing doesn\'t touch one', () {
      final draft = [quote('draft', 1)];
      for (final kind in [
        AssistantBulkKind.email,
        AssistantBulkKind.markSent,
        AssistantBulkKind.convert,
      ]) {
        expect(
          skipped(plan(kind, draft, checks: _checks(mayEdit: (_) => false))),
          {'draft': 'assistant_skip_no_edit'},
        );
        expect(
          skipped(plan(kind, draft, checks: _checks(unsynced: {'draft'}))),
          {'draft': 'assistant_unsynced'},
        );
        expect(skipped(plan(kind, draft, checks: _checks(open: {'draft'}))), {
          'draft': 'assistant_open_editor',
        });
        expect(
          skipped(
            plan(kind, draft, checks: _checks(einvoice: true, verifactu: true)),
          ),
          isEmpty,
        );
      }
    });

    test('a row says what its client made of it', () {
      // A warning is marked; a note is not.
      Map<String, String> remarks(AssistantBulkKind kind) => {
        for (final r in plan(kind, [
          quote('draft', 1),
          quote('sent', 2),
          quote('approved', 3),
          quote('rejected', 5),
          quote(
            'options',
            3,
            lines: [
              {'product_key': 'Extra', 'type_id': '1', 'is_optional': true},
            ],
          ),
        ]).rows)
          r.record.id: [for (final w in r.warnings) '!$w', ...r.notes].join(),
      };
      expect(remarks(AssistantBulkKind.convert), {
        'draft': 'assistant_quote_never_sent',
        'sent': 'assistant_quote_unapproved',
        'approved': '',
        'rejected': '!assistant_quote_rejected',
        'options': '!assistant_quote_options',
      });
      expect(remarks(AssistantBulkKind.email), {
        'draft': '',
        'sent': '',
        'approved': 'assistant_quote_approved',
        'rejected': '!assistant_quote_rejected',
        'options': 'assistant_quote_approved',
      });
    });

    test('a conversion is settled by the invoice each quote names, answered '
        'or not, and one that names none is never called converted', () {
      final quotes = [quote('A', 3), quote('B', 3), quote('C', 3)];
      final p = plan(AssistantBulkKind.convert, quotes);
      final after = _by([
        quote('A', 4, invoice: 'I1'),
        quote('B', 3),
        // C could not be read.
      ]);
      final answered = settleBulk(p, ['A', 'B', 'C'], after, answered: true);
      expect(answered.executed, ['A']);
      expect(answered.skipped, ['B']);
      expect(answered.unknown, ['C']);
      final lost = settleBulk(p, ['A', 'B', 'C'], after, answered: false);
      expect(lost.executed, ['A']);
      expect(lost.skipped, isEmpty);
      expect(lost.unknown, ['B', 'C']);
    });

    test('a quote\'s products are those its invoice would update: none once a '
        'line is a task\'s or an expense\'s', () {
      final design = {'product_key': 'Design', 'type_id': '1'};
      final time = {'product_key': 'Time', 'type_id': '2'};
      expect(quote('A', 3, lines: [design, time]).products, {'Design'});
      expect(
        quote(
          'A',
          3,
          lines: [
            design,
            {...time, 'task_id': 'T1'},
          ],
        ).products,
        isEmpty,
      );
    });
  });
}
