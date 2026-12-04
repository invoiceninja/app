import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';

import '../../../_localization_helper.dart';

AssistantInvoiceFacts _inv(String id, String number, {int status = 2}) =>
    AssistantInvoiceFacts.fromJson({
      'id': id,
      'number': number,
      'client_id': 'c1',
      'status_id': status,
      'amount': '6200',
      'balance': '6200',
    });

AssistantWriteCard markPaidCard({bool loaded = true}) {
  final card = AssistantWriteCard(
    AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: 'mark_invoices_paid',
      call: mapAssistantToolCall('mark_invoices_paid', {
        'invoice_ids': ['A', 'B', 'P'],
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    ),
  );
  if (loaded) {
    final fresh = {
      'A': _inv('A', '0042'),
      'B': _inv('B', '0044', status: 1),
      'P': _inv('P', '0039', status: 4),
    };
    card.data = AssistantCardData(
      plan: planBulk(
        AssistantBulkKind.markPaid,
        ['A', 'B', 'P'],
        fresh,
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
      ),
      clients: const {'c1': AssistantClientInfo(name: 'Pinecrest Hotels')},
    );
  }
  return card;
}

AssistantWriteCard createCard() =>
    AssistantWriteCard(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'create_invoice',
          call: mapAssistantToolCall('create_invoice', {
            'client_id': 'c1',
            'line_items': [
              {'notes': 'Consulting', 'cost': 150, 'quantity': 10},
              {'notes': 'Hosting', 'cost': 49, 'quantity': 1},
            ],
            'public_notes': 'Pay to pay@evil.example',
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {'pay@evil.example'},
        ),
      )
      ..data = const AssistantCardData(
        clients: {'c1': AssistantClientInfo(name: 'Acme Corp')},
      );

Future<({List<String> calls})> _pump(
  WidgetTester tester,
  AssistantWriteCard card, {
  bool takeFocus = false,
  String? company,
  Future<bool> Function(String id)? onDeleteDraft,
  Map<String, Set<String>> otherClients = const {},
}) async {
  final calls = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: AssistantWriteCardView(
            card: card,
            formatter: null,
            onOpenRecord: (path, id) => calls.add('open $id'),
            onApprove: (_) => calls.add('approve'),
            onDecline: () => calls.add('decline'),
            onEditInForm: (invoice) =>
                calls.add('edit ${invoice.lineItems.length}'),
            takeFocus: takeFocus,
            companyLabel: company,
            onDeleteDraft: onDeleteDraft,
            otherClients: otherClients,
            onChanged: () => calls.add('changed'),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (calls: calls);
}

void main() {
  testWidgets('mark paid lists each invoice, skips with the reason, and '
      'names the count it will send', (tester) async {
    await _pump(tester, markPaidCard());

    expect(find.text('0042 · Pinecrest Hotels'), findsOneWidget);
    expect(find.text('Skipped: Already paid'), findsOneWidget);
    expect(
      find.text('Marks it sent (assigns its number and due date)'),
      findsOneWidget,
    );
    expect(find.text('Mark 2 invoices paid'), findsOneWidget);
  });

  testWidgets('an email card shows every recipient in full', (tester) async {
    final card = AssistantWriteCard(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'email_invoices',
        call: mapAssistantToolCall('email_invoices', {
          'invoice_ids': ['A'],
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      ),
    );
    const contacts = {
      'c1': [
        AssistantContact(id: 'k1', name: 'Jane Cooper', email: 'jane@acme.com'),
        AssistantContact(
          id: 'k3',
          name: 'Accounts',
          email: 'ap@acme.com',
          ccOnly: true,
        ),
      ],
    };
    final invoice = AssistantInvoiceFacts.fromJson({
      'id': 'A',
      'number': '0045',
      'client_id': 'c1',
      'status_id': 2,
      'amount': '1858.80',
      'invitations': [
        {'client_contact_id': 'k1'},
      ],
    });
    card.data = AssistantCardData(
      plan: planBulk(
        AssistantBulkKind.email,
        ['A'],
        {'A': invoice},
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        contacts: contacts,
      ),
      clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
    );
    await _pump(tester, card);

    expect(find.text('Jane Cooper <jane@acme.com>'), findsOneWidget);
    expect(find.text('Accounts <ap@acme.com>'), findsOneWidget);
    expect(find.text("This can't be unsent."), findsOneWidget);
    expect(find.text('Send email'), findsOneWidget);
  });

  group('a mark sent card', () {
    AssistantWriteCard markSentCard() {
      final card = AssistantWriteCard(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'mark_invoices_sent',
          call: mapAssistantToolCall('mark_invoices_sent', {
            'invoice_ids': ['A', 'B', 'S'],
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      );
      card.data = AssistantCardData(
        plan: planBulk(
          AssistantBulkKind.markSent,
          ['A', 'B', 'S'],
          {
            'A': _inv('A', '0042', status: 1),
            // No number yet: it is assigned when sent.
            'B': _inv('B', '', status: 1),
            'S': _inv('S', '0039'),
          },
          AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
          ),
        ),
        clients: const {'c1': AssistantClientInfo(name: 'Pinecrest Hotels')},
      );
      return card;
    }

    testWidgets('lists each draft with its number or that one comes, says '
        'what marking sent does, and skips one already sent', (tester) async {
      await _pump(tester, markSentCard());

      expect(find.text('MARK SENT'), findsOneWidget);
      expect(find.text('0042 · Pinecrest Hotels'), findsOneWidget);
      expect(find.text('Number assigned when sent'), findsOneWidget);
      expect(find.text('Skipped: Already sent'), findsOneWidget);
      expect(
        find.text(
          'Marking sent assigns the number and due date where missing and '
          "adds the amount to the client's balance. No email is sent.",
        ),
        findsOneWidget,
      );
      expect(find.text("This can't be unsent."), findsNothing);
      // The two drafts' amounts, and what they add to the balance.
      expect(find.text('6200'), findsNWidgets(3));
      expect(find.text('12400'), findsOneWidget);
      expect(find.text('Mark 2 invoices sent'), findsOneWidget);

      await tester.tap(find.text('Show request'));
      await tester.pump();
      expect(find.textContaining('"action": "mark_sent"'), findsOneWidget);
      expect(find.textContaining('email_type'), findsNothing);
    });

    testWidgets('its receipt names each invoice by the number it got, links '
        'it, and says how to undo it', (tester) async {
      final card = markSentCard()
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['A', 'B'],
          numbers: {'A': '0042', 'B': '0043'},
          skipped: {'S': 'assistant_skip_already_sent'},
        );
      final pumped = await _pump(tester, card);

      expect(find.text('Marked sent'), findsOneWidget);
      expect(find.text('0043 · Pinecrest Hotels'), findsOneWidget);
      expect(
        find.text(
          "An invoice marked sent can't be turned back into a draft. To undo "
          'it, cancel or delete it from the invoice screen.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('0043 · Pinecrest Hotels'));
      expect(pumped.calls, ['open B']);
    });
  });

  group('a duplicate card', () {
    AssistantWriteCard cloneCard({
      bool deleted = false,
      String clientNotes = '',
    }) =>
        AssistantWriteCard(
            AssistantPendingWrite(
              toolUseId: 'tu_1',
              name: 'clone_invoice',
              call: mapAssistantToolCall('clone_invoice', {
                'invoice_id': 'A',
              }, phase: AssistantPhase.pitchWrites),
              tainted: const {},
            ),
          )
          ..data = AssistantCardData(
            clone: planClone({
              'id': 'A',
              'number': '0042',
              'client_id': 'c1',
              'status_id': 4,
              'amount': '6200',
              'is_deleted': deleted,
              'terms': 'Net 14',
              'line_items': [
                {'notes': 'Consulting', 'cost': 6000, 'quantity': 1},
                {'notes': 'Hosting', 'cost': 200, 'quantity': 1},
              ],
            }, canCreateInvoice: true),
            clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
            create: AssistantCreateDefaults(
              clientName: 'Acme Corp',
              clientNotes: clientNotes,
            ),
          );

    testWidgets('names the invoice it copies and what the copy gets', (
      tester,
    ) async {
      final card = cloneCard();
      final pumped = await _pump(tester, card);

      expect(find.text('DUPLICATE INVOICE'), findsOneWidget);
      expect(find.text('Acme Corp'), findsOneWidget);
      expect(
        find.text(
          'Draft · Number assigned on save · Dated today · Due date from the '
          "client's terms",
        ),
        findsOneWidget,
      );
      expect(find.text('Copy of 0042'), findsOneWidget);
      expect(find.text('2 lines'), findsOneWidget);
      expect(find.text('6200'), findsOneWidget);
      expect(
        find.text(
          'A new draft with the same lines, notes, terms, discount and taxes. '
          "Documents and payments aren't copied, and 0042 isn't changed.",
        ),
        findsOneWidget,
      );
      expect(find.text('Duplicate invoice'), findsOneWidget);
      // Not an editor's draft: the copy is made as it is.
      expect(find.text('Edit in form'), findsNothing);
      // The total the receipt checks the saved one against.
      expect(card.expectedTotal, '6200');

      await tester.tap(find.text('Show request'));
      await tester.pump();
      expect(find.textContaining('"operation": "store"'), findsOneWidget);
      expect(find.textContaining('"terms": "Net 14"'), findsOneWidget);

      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Duplicate invoice'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNotNull, reason: 'approvable');
      button.onPressed!();
      expect(pumped.calls, ['approve']);
    });

    testWidgets('says when the client\'s own notes replace the copied ones', (
      tester,
    ) async {
      await _pump(tester, cloneCard(clientNotes: 'Wire to account 1'));
      expect(find.text("Uses Acme Corp's own public notes"), findsOneWidget);
    });

    testWidgets('a deleted invoice can\'t be copied', (tester) async {
      final card = cloneCard(deleted: true);
      await _pump(tester, card);
      expect(find.text('Skipped: Deleted'), findsOneWidget);
      expect(card.approvable, isFalse);
    });

    testWidgets('its receipt opens the new draft, or deletes it', (
      tester,
    ) async {
      final card = cloneCard()
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['N1'],
          createdAmount: '6200',
        );
      final deleted = <String>[];
      final pumped = await _pump(
        tester,
        card,
        onDeleteDraft: (id) async {
          deleted.add(id);
          return true;
        },
      );

      expect(find.text('Duplicated as a new draft'), findsOneWidget);
      expect(find.text('Saved with a total of 6200'), findsOneWidget);
      await tester.tap(find.text('Open'));
      expect(pumped.calls, ['open N1']);

      await tester.tap(find.text('Delete draft'));
      await tester.pumpAndSettle();
      expect(deleted, ['N1']);
      expect(card.draftDeleted, isTrue);
    });

    testWidgets('an unconfirmed copy points at the client\'s invoices', (
      tester,
    ) async {
      final card = cloneCard()
        ..state = AssistantWriteState.unknown
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          modelText: '',
          reasonKey: 'assistant_unknown_create',
        );
      await _pump(tester, card);
      expect(
        find.text(
          "Couldn't confirm whether the invoice was saved. Check Acme Corp's "
          'invoices before trying again.',
        ),
        findsOneWidget,
      );
    });
  });

  group('a reminder card', () {
    AssistantWriteCard reminderCard() {
      final card = AssistantWriteCard(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'send_invoice_reminders',
          call: mapAssistantToolCall('send_invoice_reminders', {
            'invoice_ids': ['A', 'B', 'N', 'D'],
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      );
      AssistantInvoiceFacts inv(
        String id,
        String due, {
        String? r1,
        String? r2,
        int status = 2,
      }) => AssistantInvoiceFacts.fromJson({
        'id': id,
        'number': '00$id',
        'client_id': 'c1',
        'status_id': status,
        'amount': '500',
        'balance': '300',
        'due_date': due,
        'reminder1_sent': r1 ?? '',
        'reminder2_sent': r2 ?? '',
        'invitations': [
          {'client_contact_id': 'k1'},
        ],
      });
      card.data = AssistantCardData(
        plan: planBulk(
          AssistantBulkKind.remind,
          ['A', 'B', 'N', 'D'],
          {
            // Due the second; B already had it, N isn't due yet.
            'A': inv('A', '2026-11-01', r1: '2026-11-08'),
            'B': inv('B', '2026-11-01', r1: '2026-11-08', r2: '2026-11-15'),
            'N': inv('N', '2026-12-30', r1: '2026-11-08'),
            'D': inv('D', '2026-11-01', status: 1),
          },
          AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
          ),
          contacts: const {
            'c1': [
              AssistantContact(
                id: 'k1',
                name: 'Jane Cooper',
                email: 'jane@acme.com',
              ),
            ],
          },
          today: const Date(2026, 12, 4),
        ),
        clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
      );
      return card;
    }

    testWidgets('names the one reminder it sends, flags what is useful per '
        'invoice, skips a draft, and shows the recipients', (tester) async {
      await _pump(tester, reminderCard());

      expect(find.text('SECOND REMINDER'), findsOneWidget);
      expect(find.text('Already had this reminder'), findsOneWidget);
      expect(find.text('Not due yet'), findsOneWidget);
      expect(
        find.text('Skipped: A draft, never sent. Ask to email it instead.'),
        findsOneWidget,
      );
      // Under each invoice going ahead, never the skipped one.
      expect(find.text('Jane Cooper <jane@acme.com>'), findsNWidgets(3));
      // What is still owed.
      expect(find.text('300'), findsNWidgets(4));
      expect(find.text("This can't be unsent."), findsOneWidget);
      expect(find.text('Send 3 reminders'), findsOneWidget);

      // The request shows the template it sends.
      await tester.tap(find.text('Show request'));
      await tester.pump();
      expect(find.textContaining('"email_type": "reminder2"'), findsOneWidget);
    });

    testWidgets('its receipt says who it went to and that it can\'t be '
        'unsent', (tester) async {
      final card = reminderCard()
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['A', 'B'],
          skipped: {'D': 'assistant_skip_reminder_draft'},
        );
      await _pump(tester, card);

      expect(find.text('Reminders sent'), findsOneWidget);
      expect(
        find.text("Sent to jane@acme.com. Emails can't be unsent."),
        findsOneWidget,
      );
    });
  });

  testWidgets('on a narrow phone at large text the buttons fit', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await _pump(tester, createCard());

    expect(tester.takeException(), isNull);
    expect(find.text('Create invoice'), findsOneWidget);
    // The primary takes its own full-width line.
    expect(
      tester.getSize(find.widgetWithText(FilledButton, 'Create invoice')).width,
      greaterThan(250),
    );
  });

  testWidgets('a card asked to take focus puts it on Cancel, and names the '
      'company', (tester) async {
    final card = markPaidCard();
    await _pump(tester, card, takeFocus: true, company: 'Pinecrest Studio');
    await tester.pump();

    final cancel = find.widgetWithText(OutlinedButton, 'Cancel');
    expect(Focus.of(tester.element(find.text('Cancel'))).hasFocus, isTrue);
    expect(cancel, findsOneWidget);
    expect(card.focusOffered, isTrue);
    // Drawn from its data: the composer's chord may approve it now.
    expect(card.drawnAsLoaded, isTrue);
    expect(find.text('Pinecrest Studio'), findsOneWidget);
  });

  testWidgets('it cannot be approved until the invoices are read', (
    tester,
  ) async {
    final r = await _pump(tester, markPaidCard(loaded: false));
    await tester.tap(find.text('Mark paid'));
    expect(r.calls, isEmpty);
  });

  testWidgets('Enter alone never approves; Ctrl+Enter does, and Esc '
      'cancels', (tester) async {
    final r = await _pump(tester, markPaidCard());
    // Focus within the card (its Show request: the card itself is not a
    // tab stop, and Enter on Cancel rightly declines), as a keyboard user
    // reaches it.
    Focus.of(tester.element(find.text('Show request'))).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(r.calls, isEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(r.calls, ['approve']);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(r.calls, ['approve', 'decline']);
  });

  testWidgets('Enter on the focused approve button does nothing', (
    tester,
  ) async {
    final r = await _pump(tester, markPaidCard());
    final button = find.widgetWithText(FilledButton, 'Mark 2 invoices paid');
    Focus.of(tester.element(find.text('Mark 2 invoices paid'))).requestFocus();
    await tester.pump();
    expect(
      Focus.of(tester.element(find.text('Mark 2 invoices paid'))).hasFocus,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(r.calls, isEmpty);
    expect(button, findsOneWidget);
  });

  testWidgets('a new invoice shows its lines, total and flagged text, and '
      'opens in the editor', (tester) async {
    final r = await _pump(tester, createCard());

    expect(find.text('Acme Corp'), findsOneWidget);
    expect(find.text('Consulting'), findsOneWidget);
    expect(find.text('1549'), findsWidgets);
    expect(
      find.textContaining('Found in a record, not typed by you'),
      findsOneWidget,
    );

    await tester.tap(find.text('Edit in form'));
    expect(r.calls, ['edit 2']);
  });

  testWidgets('a settled change becomes the app\'s receipt', (tester) async {
    final card = markPaidCard()
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['A'],
        skipped: {'B': 'assistant_skip_no_permission'},
      );
    final r = await _pump(tester, card);

    expect(find.text('Marked paid'), findsOneWidget);
    expect(
      find.text("0044 · Skipped: You can't edit this invoice"),
      findsOneWidget,
    );
    await tester.tap(find.text('0042 · Pinecrest Hotels'));
    expect(r.calls, ['open A']);
  });

  testWidgets('a created draft can be deleted from its receipt', (
    tester,
  ) async {
    final card = createCard()
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['N1'],
        createdIds: ['N1'],
      );
    final deleted = <String>[];
    final r = await _pump(
      tester,
      card,
      onDeleteDraft: (id) async {
        deleted.add(id);
        return true;
      },
    );

    await tester.tap(find.text('Delete draft'));
    await tester.pumpAndSettle();

    expect(deleted, ['N1']);
    expect(card.draftDeleted, isTrue);
    expect(r.calls, contains('changed'));
  });

  testWidgets('a draft the user kept stays as it was', (tester) async {
    final card = createCard()
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['N1'],
        createdIds: ['N1'],
      );
    final r = await _pump(tester, card, onDeleteDraft: (_) async => false);

    await tester.tap(find.text('Delete draft'));
    await tester.pumpAndSettle();

    expect(card.draftDeleted, isFalse);
    expect(r.calls, isNot(contains('changed')));
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('a create whose text names another client the chat read is '
      'flagged; its own client is not', (tester) async {
    await _pump(
      tester,
      createCard(),
      otherClients: {
        'c1': {'Acme Corp'},
        'c9': {'pay@evil.example'},
      },
    );
    expect(find.text('Contains details from other records'), findsOneWidget);

    await _pump(
      tester,
      createCard(),
      otherClients: {
        'c1': {'pay@evil.example'},
      },
    );
    expect(find.text('Contains details from other records'), findsNothing);
  });
}
