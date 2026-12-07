import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/models/domain/recurring_invoice_status.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_status_pill.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

final _formatter = Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: 'X',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: {
    '1': Currency(
      id: '1',
      name: 'US Dollar',
      symbol: r'$',
      precision: 2,
      thousandSeparator: ',',
      decimalSeparator: '.',
      code: 'USD',
      swapCurrencySymbol: false,
      exchangeRate: Decimal.one,
    ),
  },
  countries: const {},
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'yyyy-MM-dd')},
);

const _clients = {'c1': AssistantClientInfo(name: 'Acme Corp')};
const _today = Date(2026, 12, 7);

AssistantWriteCard _card(
  String name,
  Map<String, Object?> input,
  AssistantCardData Function(AssistantPendingWrite write) data,
) {
  final write = AssistantPendingWrite(
    toolUseId: 'tu_1',
    name: name,
    input: input,
    call: mapAssistantToolCall(name, input, phase: AssistantPhase.pitchWrites),
    tainted: const {},
  );
  return AssistantWriteCard(write)..data = data(write);
}

AssistantWriteCard _create({
  Map<String, Object?> input = const {},
  AssistantCreateDefaults defaults = const AssistantCreateDefaults(
    clientName: 'Acme Corp',
  ),
  List<AssistantRecurringRef> existing = const [],
  List<AssistantContact>? contacts,
  String? blockedKey,
}) => _card(
  'create_recurring_invoice',
  {
    'client_id': 'c1',
    'line_items': [
      {'notes': 'Hosting :MONTH', 'cost': 80, 'quantity': 1},
      {'notes': 'Support', 'cost': 20.5, 'quantity': 2},
    ],
    'frequency': 'monthly',
    'first_send_date': '2027-01-31',
    ...input,
  },
  (write) => AssistantCardData(
    recurring: AssistantRecurringPlan(
      schedule: AssistantSchedule.of(write.call.data),
      existing: existing,
      contacts: contacts,
    ),
    create: defaults,
    clients: _clients,
    date: _today,
    blockedKey: blockedKey,
  ),
);

Map<String, Object?> _invoice({
  bool deleted = false,
  List<Map<String, Object?>> fees = const [],
}) => {
  'id': 'A',
  'number': '0042',
  'client_id': 'c1',
  'status_id': '4',
  'date': '2026-12-01',
  'amount': '121',
  'is_deleted': deleted,
  'line_items': [
    {
      'product_key': 'HOST',
      'notes': 'Hosting December',
      'cost': 80,
      'quantity': 1,
      'type_id': '1',
    },
    {'notes': 'Support', 'cost': 20.5, 'quantity': 2, 'type_id': '2'},
    ...fees,
  ],
};

AssistantWriteCard _make({
  Map<String, Object?> input = const {},
  Map<String, Object?>? invoice,
  bool missing = false,
  AssistantCreateDefaults defaults = const AssistantCreateDefaults(
    clientName: 'Acme Corp',
  ),
  List<AssistantRecurringRef> existing = const [],
}) => _card(
  'make_invoice_recurring',
  {'invoice_id': 'A', 'frequency': 'monthly', ...input},
  (write) {
    final schedule = AssistantSchedule.read(
      AssistantToolArgs(write.name, write.input),
      needsFirst: false,
    );
    return AssistantCardData(
      recurring: missing
          ? AssistantRecurringPlan.notFound('A', schedule)
          : planRecurring(
              invoice ?? _invoice(),
              schedule,
              today: _today,
              existing: existing,
            ),
      create: missing ? null : defaults,
      clients: _clients,
      date: _today,
    );
  },
);

class _Pumped {
  final calls = <String>[];
  Object? draft;
  String? total;
}

Future<_Pumped> _pump(
  WidgetTester tester,
  AssistantWriteCard card, {
  Future<bool> Function(String id)? onDeleteDraft,
}) async {
  tester.view
    ..physicalSize = const Size(420, 2000)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final pumped = _Pumped();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: AssistantWriteCardView(
            card: card,
            formatter: _formatter,
            onOpenRecord: (path, id) => pumped.calls.add('open $path/$id'),
            onApprove: (total) {
              pumped
                ..calls.add('approve')
                ..total = total;
            },
            onDecline: () => pumped.calls.add('decline'),
            onEditInForm: (draft) => pumped.draft = draft,
            onDeleteDraft: onDeleteDraft,
            onChanged: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return pumped;
}

/// A row's value, by its label.
String _row(WidgetTester tester, String label) {
  final row = find
      .ancestor(of: find.text(label), matching: find.byType(Row))
      .first;
  return tester
      .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
      .last
      .data!
      .replaceAll(' ', ' ');
}

Finder _note(String text) => find.byWidgetPredicate(
  (w) => w is Text && w.data?.replaceAll(' ', ' ') == text,
);

void main() {
  group('a new recurring invoice\'s card', () {
    testWidgets('says what is saved, when it goes out, and what happens once '
        'it is started', (tester) async {
      final pumped = await _pump(tester, _create());

      expect(find.text('Recurring invoice'), findsOneWidget);
      expect(find.text('Acme Corp'), findsOneWidget);
      expect(
        find.text('Saves a draft. Nothing is sent until you press Start.'),
        findsOneWidget,
      );
      expect(_row(tester, 'Frequency'), 'Every month, until you stop it');
      expect(_row(tester, 'First invoice'), '2027-01-31');
      // The 31st drifts: shown, not found out.
      expect(_row(tester, 'Then'), '2027-02-28 · 2027-03-28');
      // Nothing of what is as it always is.
      for (final usual in [
        'Number assigned on save',
        'Due Date',
        'Auto Bill',
      ]) {
        expect(find.text(usual), findsNothing);
      }
      expect(find.text('Hosting :MONTH'), findsOneWidget);
      expect(_row(tester, 'Total'), r'$121.00');
      expect(
        _note(
          'Once started, each invoice is emailed to Acme Corp. Start it by '
          '2027-01-31. If you start later, the invoices it missed are made '
          'too.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Only changes your account. You can undo it.'),
        findsOneWidget,
      );
      expect(find.byType(AssistantCardFlag), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Save draft'));
      expect(pumped.calls, ['approve']);
      expect(Decimal.parse(pumped.total!), Decimal.fromInt(121));
    });

    testWidgets('that ends, on a day of the month, left as drafts', (
      tester,
    ) async {
      await _pump(
        tester,
        _create(
          input: {'count': 2, 'due_day': 15, 'first_send_date': '2027-01-01'},
          defaults: const AssistantCreateDefaults(
            clientName: 'Acme Corp',
            emailsRecurring: false,
            // Its own is assigned on save all the same, and no stock moves.
            numberWhenSent: true,
            tracksStock: true,
          ),
        ),
      );
      expect(_row(tester, 'Then'), '2027-02-01');
      expect(_row(tester, 'Frequency'), 'Every month · 2 invoices');
      expect(_row(tester, 'Due Date'), 'Day 15 of the month');
      expect(
        find.textContaining(
          'Once started, each invoice is saved as a draft for you to send.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Number assigned'), findsNothing);
      expect(find.textContaining('out of stock'), findsNothing);
    });

    testWidgets('only once, on the last day', (tester) async {
      await _pump(
        tester,
        _create(
          input: {'count': 1, 'due_day': 31},
          defaults: const AssistantCreateDefaults(waitsUntilPaid: true),
        ),
      );
      expect(find.text('Then'), findsNothing);
      expect(_row(tester, 'Frequency'), '1 invoice');
      // It has nothing to miss, and nothing to wait for.
      expect(find.textContaining('Start it by'), findsNothing);
      expect(find.textContaining('unpaid'), findsNothing);
      expect(_row(tester, 'Due Date'), 'Last Day of the Month');
    });

    testWidgets('flags the ones the client has, linked, and the auto-bill '
        'default it doesn\'t use', (tester) async {
      final pumped = await _pump(
        tester,
        _create(
          existing: [
            (id: 'R1', number: 'R0001', frequencyId: '5'),
            (id: 'R2', number: '', frequencyId: '2'),
            (id: 'R3', number: 'R0003', frequencyId: '99'),
            (id: 'R4', number: 'R0004', frequencyId: '5'),
          ],
          defaults: const AssistantCreateDefaults(
            clientName: 'Acme Corp',
            autoBill: 'always',
          ),
        ),
      );
      expect(
        find.text('Acme Corp already has a recurring invoice:'),
        findsOneWidget,
      );
      expect(find.text('R0001 · Monthly'), findsOneWidget);
      expect(find.text('Recurring Invoice · Weekly'), findsOneWidget);
      expect(find.text('R0003'), findsOneWidget);
      expect(find.textContaining('R0004'), findsNothing);
      await tester.tap(find.text('R0001 · Monthly'));
      expect(pumped.calls, ['open recurring_invoices/R1']);
      expect(
        find.text("The auto-bill default isn't used. No card is charged."),
        findsOneWidget,
      );
      for (final off in ['off', '']) {
        await _pump(
          tester,
          _create(defaults: AssistantCreateDefaults(autoBill: off)),
        );
        expect(find.textContaining('auto-bill'), findsNothing);
      }
    });

    testWidgets('that waits for the last to be paid names no dates after the '
        'first, and says so', (tester) async {
      await _pump(
        tester,
        _create(
          defaults: const AssistantCreateDefaults(
            clientName: 'Acme Corp',
            waitsUntilPaid: true,
          ),
        ),
      );
      expect(_row(tester, 'First invoice'), '2027-01-31');
      expect(find.text('Then'), findsNothing);
      expect(find.textContaining('it missed'), findsNothing);
      expect(
        find.textContaining('Each invoice waits while the last one is unpaid.'),
        findsOneWidget,
      );
    });

    testWidgets('never says an email goes that may not', (tester) async {
      const nobody = AssistantContact(
        id: 'K1',
        name: 'Jane',
        email: '',
        canReceive: false,
      );
      await _pump(tester, _create(contacts: [nobody]));
      expect(find.textContaining('is emailed'), findsNothing);
      expect(
        find.textContaining(
          'Once started, each invoice is marked sent. Acme Corp has no contact '
          'to email.',
        ),
        findsOneWidget,
      );

      await _pump(
        tester,
        _create(defaults: const AssistantCreateDefaults(emailSkipped: true)),
      );
      expect(find.textContaining('email'), findsNothing);
      expect(
        find.textContaining('Once started, each invoice is marked sent.'),
        findsOneWidget,
      );
      // Left as drafts, nobody is emailed anyway.
      await _pump(
        tester,
        _create(
          contacts: [nobody],
          defaults: const AssistantCreateDefaults(emailsRecurring: false),
        ),
      );
      expect(find.textContaining('saved as a draft for you'), findsOneWidget);
      expect(find.textContaining('marked sent'), findsNothing);
    });

    testWidgets('says the day the first is really dated', (tester) async {
      Future<void> pump(int shift, {String first = '2027-01-01'}) => _pump(
        tester,
        _create(
          input: {'first_send_date': first},
          defaults: AssistantCreateDefaults(sendShift: shift),
        ),
      );
      Finder flag(String date) => _note(
        'The send time moves each invoice by a day: the first is dated $date.',
      );
      await pump(-1);
      // As it is saved, and as its own screen shows it.
      expect(_row(tester, 'First invoice'), '2027-01-01');
      expect(flag('2026-12-31'), findsOneWidget);
      await pump(1);
      expect(flag('2027-01-02'), findsOneWidget);
      await pump(0);
      expect(find.textContaining('send time'), findsNothing);
      // Today's is made as soon as it is started, so dated today.
      await pump(-1, first: '2026-12-07');
      expect(find.textContaining('send time'), findsNothing);
    });

    testWidgets('says what else the server does when it saves', (tester) async {
      await _pump(
        tester,
        _create(
          input: {
            'line_items': [
              {
                'product_key': 'HOST',
                'notes': 'Hosting',
                'cost': 80,
                'quantity': 1,
              },
            ],
          },
          defaults: const AssistantCreateDefaults(
            clientName: 'Acme Corp',
            clientNotes: 'Wire to account 1',
            updatesProducts: true,
            autoTaxes: true,
          ),
        ),
      );
      expect(find.text("Uses Acme Corp's own public notes"), findsOneWidget);
      expect(
        find.text(
          'Saving also updates the price and description of HOST in your '
          'products',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Taxes are calculated when it is saved'),
        findsOneWidget,
      );
    });

    testWidgets('can\'t be approved without the right to create one, or before '
        'it is read', (tester) async {
      final card = _create(blockedKey: 'assistant_no_create_recurring');
      await _pump(tester, card);
      expect(
        find.text("You aren't allowed to create recurring invoices"),
        findsOneWidget,
      );
      expect(card.approvable, isFalse);
      expect(find.text('Edit in form'), findsNothing);

      card.data = const AssistantCardData();
      expect(card.approvable, isFalse);
      expect(
        (_create(
          defaults: const AssistantCreateDefaults(clientDeleted: true),
        )).approvable,
        isFalse,
      );
      expect(_create().approvable, isTrue);
    });

    testWidgets('its technical details are what is sent', (tester) async {
      await _pump(tester, _create());
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      for (final line in [
        '"tool": "recurring_invoices"',
        '"auto_bill": "off"',
        '"remaining_cycles": -1',
        '"next_send_date": "2027-01-31"',
        '"date": "2026-12-07"',
      ]) {
        expect(find.textContaining(line), findsOneWidget, reason: line);
      }
    });

    testWidgets('opens in its form as it would be saved', (tester) async {
      final pumped = await _pump(
        tester,
        _create(
          input: {
            'count': 12,
            'due_day': 5,
            'po_number': 'PO-7',
            'discount': 10,
          },
        ),
      );
      await tester.tap(find.text('Edit in form'));
      final draft = pumped.draft! as RecurringInvoice;
      expect((draft.clientId, draft.poNumber), ('c1', 'PO-7'));
      expect(draft.lineItems.map((l) => l.notes), [
        'Hosting :MONTH',
        'Support',
      ]);
      expect(
        (draft.discount, draft.isAmountDiscount),
        (Decimal.fromInt(10), false),
      );
      expect(
        (
          draft.frequencyId,
          draft.nextSendDate,
          draft.remainingCycles,
          draft.dueDateDays,
        ),
        ('5', const Date(2027, 1, 31), 12, '5'),
      );
      expect((draft.autoBill, draft.autoBillEnabled), ('off', false));
      expect(draft.statusId, RecurringInvoiceStatus.draft);
      expect(draft.id, '');
    });
  });

  group('an invoice made recurring\'s card', () {
    testWidgets('names the invoice, and when it is made again', (tester) async {
      final pumped = await _pump(tester, _make());

      expect(find.text('From invoice 0042'), findsOneWidget);
      expect(find.text('0042 · Acme Corp'), findsOneWidget);
      expect(find.text('2 lines'), findsOneWidget);
      expect(find.text(r'$121.00'), findsOneWidget);
      expect(_row(tester, 'First invoice'), '2027-01-01');
      expect(_row(tester, 'Then'), '2027-02-01 · 2027-03-01');
      expect(
        find.text('A month named in the lines stays the same each time.'),
        findsOneWidget,
      );
      // Made as it is.
      expect(find.text('Edit in form'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Save draft'));
      expect(pumped.calls, ['approve']);
      expect(Decimal.parse(pumped.total!), Decimal.fromInt(121));
    });

    testWidgets('says a month in its lines stays, where there is one', (
      tester,
    ) async {
      Future<void> pump(String notes) => _pump(
        tester,
        _make(
          invoice: {
            ..._invoice(),
            'line_items': [
              {'notes': notes, 'cost': 121, 'quantity': 1, 'type_id': '1'},
            ],
          },
        ),
      );
      final said = find.textContaining('A month named in the lines');
      for (final dated in [
        'Rent, Oct',
        'Hosting (December)',
        'Support 2026',
        'rent for november',
        'RENT, NOV',
        'MAY RENT',
      ]) {
        await pump(dated);
        expect(said, findsOneWidget, reason: dated);
      }
      for (final not in [
        'Hosting',
        'Maybe a marching band, 120268 miles',
        'You may march',
        'a mar on the dec',
      ]) {
        await pump(not);
        expect(said, findsNothing, reason: not);
      }
    });

    test('every frequency has its words', () {
      final copy =
          jsonDecode(File('assets/i18n/_app_pending.json').readAsStringSync())
              as Map;
      for (final name in kAssistantFrequencies.keys) {
        expect(copy['assistant_every_$name'], startsWith('Every '));
      }
    });

    testWidgets('shows and expects the total without its fees', (tester) async {
      final pumped = await _pump(
        tester,
        _make(
          invoice: {
            ..._invoice(
              fees: [
                {'notes': 'Fee', 'cost': 4, 'quantity': 1, 'type_id': '4'},
              ],
            ),
            'amount': '125',
          },
        ),
      );
      expect(find.text('2 lines'), findsOneWidget);
      expect(find.text(r'$121.00'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save draft'));
      expect(Decimal.parse(pumped.total!), Decimal.fromInt(121));
    });

    testWidgets('nor with a late fee on it', (tester) async {
      await _pump(
        tester,
        _make(
          invoice: {
            ..._invoice(
              fees: [
                {'notes': 'Late', 'cost': 15, 'quantity': 1, 'type_id': '5'},
              ],
            ),
            'amount': '136',
          },
        ),
      );
      expect(find.text('2 lines'), findsOneWidget);
      expect(find.text(r'$121.00'), findsOneWidget);
    });

    testWidgets('flags the ones the client has and the products it updates', (
      tester,
    ) async {
      await _pump(
        tester,
        _make(
          existing: [(id: 'R1', number: 'R0001', frequencyId: '5')],
          defaults: const AssistantCreateDefaults(
            clientName: 'Acme Corp',
            updatesProducts: true,
            // Its prices are those its client was billed.
            unconvertedPrices: true,
          ),
        ),
      );
      expect(
        find.text('Acme Corp already has a recurring invoice:'),
        findsOneWidget,
      );
      expect(find.textContaining('description of HOST'), findsOneWidget);
      expect(find.textContaining("aren't converted"), findsNothing);
    });

    testWidgets('of a deleted or missing invoice can\'t be approved', (
      tester,
    ) async {
      for (final (card, reason) in [
        (_make(invoice: _invoice(deleted: true)), 'Skipped: Deleted'),
        (_make(missing: true), 'Skipped: Not found'),
      ]) {
        await _pump(tester, card);
        expect(find.text(reason), findsOneWidget);
        expect(card.approvable, isFalse);
        expect(find.text('First invoice'), findsNothing);
        expect(find.byType(AssistantCardFlag), findsNothing);
      }
    });

    testWidgets('its technical details are the draft it saves', (tester) async {
      await _pump(tester, _make(input: {'count': 3}));
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      for (final line in [
        '"tool": "recurring_invoices"',
        '"operation": "store"',
        '"remaining_cycles": 3',
        '"auto_bill": "off"',
      ]) {
        expect(find.textContaining(line), findsOneWidget, reason: line);
      }
    });
  });

  group('its receipt', () {
    for (final (what, make) in [('a new one\'s', _create), ('a made', _make)]) {
      testWidgets('$what links it, says to start it, and deletes it', (
        tester,
      ) async {
        final card = make()
          ..state = AssistantWriteState.done
          ..outcome = const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: '',
            recordIds: ['R1'],
            numbers: {'R1': 'R0001'},
            createdAmount: '121',
          );
        final pumped = await _pump(
          tester,
          card,
          onDeleteDraft: (id) async => id == 'R1',
        );
        expect(find.text('Recurring invoice saved as a draft'), findsOneWidget);
        expect(
          find.text("Open it and press Start when you're ready."),
          findsOneWidget,
        );
        expect(find.text(r'Saved with a total of $121.00'), findsOneWidget);
        await tester.tap(find.text('Recurring Invoice R0001 · Acme Corp'));
        expect(pumped.calls, ['open recurring_invoices/R1']);

        await tester.tap(find.text('Delete draft'));
        await tester.pump();
        await _pump(tester, card);
        expect(find.textContaining('press Start'), findsNothing);
      });
    }

    testWidgets('says it wasn\'t saved, or that it couldn\'t be told', (
      tester,
    ) async {
      await _pump(
        tester,
        _create()
          ..state = AssistantWriteState.notDone
          ..outcome = const AssistantWriteOutcome(
            status: AssistantWriteStatus.notDone,
            modelText: '',
            reasonKey: 'assistant_recurring_past',
          ),
      );
      expect(
        find.textContaining(
          'The first date has passed. Ask again with a new one.',
        ),
        findsOneWidget,
      );

      await _pump(
        tester,
        _make()
          ..state = AssistantWriteState.unknown
          ..outcome = const AssistantWriteOutcome(
            status: AssistantWriteStatus.unknown,
            modelText: '',
            unknownIds: ['R7'],
          ),
      );
      expect(
        find.text(
          "Couldn't confirm it was saved. Check Acme Corp's recurring invoices "
          'before trying again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Acme Corp'), findsOneWidget);
    });
  });

  testWidgets('a list of them shows how often, when and their status', (
    tester,
  ) async {
    final projection =
        AssistantResultProjector(
          clientLookup: (_) => const AssistantClientInfo(name: 'Acme Corp'),
          companyCurrencyId: '1',
        ).project(
          mapAssistantToolCall(
            'find_recurring_invoices',
            const <String, Object?>{},
            phase: AssistantPhase.readOnly,
          ),
          {
            'data': [
              {
                'id': 'R1',
                'number': 'R0001',
                'client_id': 'c1',
                'status_id': '2',
                'frequency_id': '5',
                'amount': 80,
                'remaining_cycles': -1,
                'next_send_date': '2027-01-01 00:00:00',
                'last_sent_date': '2026-12-01 06:00:00',
                'auto_bill': 'off',
              },
              {
                'id': 'R2',
                'number': 'R0002',
                'client_id': 'c1',
                'status_id': '2',
                'frequency_id': '2',
                'amount': 20,
                'remaining_cycles': -1,
                'next_send_date': '2027-01-02',
                'auto_bill': 'off',
              },
            ],
          },
        );
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: AssistantResultRows(
            projection: projection,
            formatter: _formatter,
            onOpenRecord: (path, id) => opened.add('$path/$id'),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Monthly · 2027-01-01'), findsOneWidget);
    expect(find.textContaining(r'$80.00'), findsOneWidget);
    expect(
      tester
          .widgetList<RecurringInvoiceStatusPill>(
            find.byType(RecurringInvoiceStatusPill),
          )
          .map((p) => p.statusId),
      [RecurringInvoiceStatus.active.wireId, '-1'],
    );
    // Periods differ: never added up.
    expect(find.textContaining('100.00'), findsNothing);
    await tester.tap(find.textContaining('R0001'));
    expect(opened, ['recurring_invoices/R1']);
  });
}
