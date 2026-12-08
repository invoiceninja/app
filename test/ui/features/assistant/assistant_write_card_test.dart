import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_figures.dart';

import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

final _iso = Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: 'X',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'yyyy-MM-dd')},
);

AssistantDocFacts _inv(String id, String number, {int status = 2}) =>
    AssistantDocFacts.fromJson({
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

AssistantWriteCard quoteCard({
  String? date,
  String? until = '2027-01-31',
  num? discount,
}) =>
    AssistantWriteCard(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'create_quote',
          call: mapAssistantToolCall('create_quote', {
            'client_id': 'c1',
            'line_items': [
              {'notes': 'Consulting', 'cost': 150, 'quantity': 10},
              {'notes': 'Hosting', 'cost': 49, 'quantity': 1},
            ],
            'public_notes': 'As discussed',
            'po_number': 'PO-7',
            'date': ?date,
            'valid_until': ?until,
            'discount': ?discount,
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      )
      ..data = const AssistantCardData(
        clients: {'c1': AssistantClientInfo(name: 'Acme Corp')},
      );

Future<({List<String> calls, List<String> paths})> _pump(
  WidgetTester tester,
  AssistantWriteCard card, {
  bool takeFocus = false,
  String? company,
  Future<bool> Function(String id)? onDeleteDraft,
  Map<String, Set<String>> otherClients = const {},
  TextDirection direction = TextDirection.ltr,
  bool chordTarget = false,
  VoidCallback? onRetry,
  Widget Function(BuildContext, AssistantWriteCard)? followUps,
  void Function(Object draft)? onEditInForm,
  Formatter? formatter,
}) async {
  final calls = <String>[];
  final paths = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      builder: (_, child) =>
          Directionality(textDirection: direction, child: child!),
      home: Scaffold(
        body: SingleChildScrollView(
          child: AssistantWriteCardView(
            chordTarget: chordTarget,
            onRetry: onRetry,
            followUps: followUps,
            card: card,
            formatter: formatter,
            onOpenRecord: (path, id) {
              calls.add('open $id');
              paths.add(path);
            },
            onApprove: (_) => calls.add('approve'),
            onDecline: () => calls.add('decline'),
            onEditInForm:
                onEditInForm ??
                (draft) => calls.add(
                  'edit ${(draft as BillingDocFields).lineItems.length}',
                ),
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
  return (calls: calls, paths: paths);
}

/// Opens the card's ⋮ and its Technical details.
Future<void> _technicalDetails(WidgetTester tester) async {
  await tester.ensureVisible(find.byIcon(Icons.more_vert));
  await tester.tap(find.byIcon(Icons.more_vert));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Technical details'));
  await tester.pumpAndSettle();
}

Finder _primary(String label) => find.widgetWithText(FilledButton, label);

void main() {
  _cardTests();
  _quoteTests();
  _paymentTests();
  _specTests();
  _savedTests();
}

/// Payments, and their receipts.
void _paymentTests() {
  const jane = AssistantContact(
    id: 'k1',
    name: 'Jane',
    email: 'jane@acme.com',
    isPrimary: true,
  );
  final checks = AssistantPlanChecks(
    mayEdit: (_) => true,
    filesEInvoices: false,
    isVerifactu: false,
  );

  AssistantWriteCard paymentCard({
    AssistantContact contact = jane,
    Map<String, Object?> input = const {},
    String balance = '6200',
    List<Map<Object?, Object?>> sameDay = const [],
    Map<String, AssistantClientInfo> clients = const {
      'c1': AssistantClientInfo(name: 'Acme Corp'),
    },
    bool archives = false,
  }) {
    final asked = {
      'client_id': 'c1',
      'amount': 6200,
      'date': '2026-11-30',
      'payment_type': 'Check',
      'transaction_reference': '1042',
      'invoices': [
        {'invoice_id': 'A', 'amount': 6200},
      ],
      ...input,
    };
    final write = AssistantPendingWrite(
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
    return AssistantWriteCard(write)
      ..data = AssistantCardData(
        payment: planPayment(
          write.call.data,
          date: const Date(2026, 11, 30),
          invoices: {
            'A': AssistantDocFacts.fromJson({
              'id': 'A',
              'number': '0042',
              'client_id': 'c1',
              'status_id': 2,
              'amount': '6200',
              'balance': balance,
            }),
            'B': AssistantDocFacts.fromJson(const {
              'id': 'B',
              'number': '0043',
              'client_id': 'c1',
              'status_id': 3,
              'amount': '500',
              'balance': '400',
            }),
          },
          checks: checks,
          defaults: AssistantPaymentDefaults(
            currencyCode: 'USD',
            typeNames: const {'15': 'Scheck'},
            archivesInvoices: archives,
          ),
          contacts: [contact],
          sameDay: sameDay,
          currency: asked['currency'] as String?,
        ),
        clients: clients,
      );
  }

  bool enabled(WidgetTester tester, String label) =>
      tester.widget<FilledButton>(_primary(label)).onPressed != null;

  testWidgets('a payment card says who, how much, when, how, and what it '
      'pays', (tester) async {
    final r = await _pump(tester, paymentCard(), formatter: _iso);
    expect(find.text('Acme Corp'), findsOneWidget);
    expect(
      find.text('Records money you received. Nothing is charged.'),
      findsOneWidget,
    );
    expect(find.text('2026-11-30'), findsOneWidget);
    expect(find.text('Scheck'), findsOneWidget);
    expect(find.text('1042'), findsOneWidget);
    expect(find.text('Invoice 0042'), findsOneWidget);
    expect(find.text('Paid in full'), findsOneWidget);
    expect(find.text('Unapplied'), findsNothing);
    // Not private: the client's portal lists it.
    expect(
      find.text(
        'No receipt is emailed. The client can see the payment in the portal.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Changes balances. To undo: delete the payment, and its invoices are '
        'owed again.',
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.send_outlined), findsNothing);
    await tester.tap(_primary('Enter Payment'));
    expect(r.calls, ['approve']);
  });

  testWidgets('a payment says the invoice it pays in full is archived', (
    tester,
  ) async {
    const archived = 'Each invoice is archived once it is paid';
    await _pump(tester, paymentCard(archives: true), formatter: _iso);
    expect(find.text('Paid in full'), findsOneWidget);
    expect(find.text(archived), findsOneWidget);
    // One still owed stays.
    await _pump(
      tester,
      paymentCard(archives: true, balance: '99999'),
      formatter: _iso,
    );
    expect(find.text(archived), findsNothing);
    await _pump(tester, paymentCard(), formatter: _iso);
    expect(find.text(archived), findsNothing);
  });

  testWidgets('it shows what is left of each invoice, and what pays '
      'none', (tester) async {
    await _pump(
      tester,
      paymentCard(
        input: {
          'amount': 6500,
          'invoices': [
            {'invoice_id': 'A', 'amount': 6000},
            {'invoice_id': 'B', 'amount': 400},
          ],
        },
      ),
      formatter: _iso,
    );
    expect(find.textContaining('Part payment, '), findsOneWidget);
    expect(find.text('Paid in full'), findsOneWidget);
    expect(find.text('Unapplied'), findsOneWidget);
    expect(
      find.text(
        "What's unapplied stays on the payment until you apply it to an "
        'invoice.',
      ),
      findsOneWidget,
    );
    expect(enabled(tester, 'Enter Payment'), isTrue);
  });

  testWidgets('a payment like it already there is flagged, not '
      'refused', (tester) async {
    await _pump(
      tester,
      paymentCard(
        sameDay: const [
          {
            'id': 'P1',
            'client_id': 'c1',
            'date': '2026-11-30',
            'amount': 6200,
            'status_id': '4',
          },
        ],
      ),
      formatter: _iso,
    );
    expect(find.textContaining('is already recorded'), findsOneWidget);
    expect(enabled(tester, 'Enter Payment'), isTrue);
  });

  testWidgets('one that emails a receipt is outward, and says to '
      'whom', (tester) async {
    final card = paymentCard(input: {'email_receipt': true});
    await _pump(tester, card, formatter: _iso, chordTarget: true);
    expect(find.text('Jane <jane@acme.com>'), findsOneWidget);
    expect(
      find.text('Also emails a payment receipt to Acme Corp'),
      findsOneWidget,
    );
    expect(find.textContaining("which can't be unsent"), findsOneWidget);
    expect(find.byIcon(Icons.send_outlined), findsOneWidget);
    expect(find.textContaining('No receipt is emailed'), findsNothing);
    expect(
      find.text(
        'The invoices it paid may be attached, by your email settings.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('unsubscribed'), findsNothing);
    expect(assistantComposerApproves('enter_payment', card.data), isFalse);
    expect(
      assistantComposerApproves('enter_payment', paymentCard().data),
      isTrue,
    );
  });

  testWidgets('a receipt to someone who unsubscribed says so, and can still '
      'be sent', (tester) async {
    await _pump(
      tester,
      paymentCard(
        input: {'email_receipt': true},
        contact: const AssistantContact(
          id: 'k1',
          name: 'Jane',
          email: 'jane@acme.com',
          isPrimary: true,
          isLocked: true,
          canReceive: false,
        ),
      ),
      formatter: _iso,
    );
    expect(find.text('Jane <jane@acme.com>'), findsOneWidget);
    expect(
      find.text(
        'Jane unsubscribed from your emails, but is still sent payment '
        'receipts',
      ),
      findsOneWidget,
    );
    expect(enabled(tester, 'Enter Payment'), isTrue);
  });

  testWidgets('an invoice\'s price finer than its currency shows as it is '
      'sent', (tester) async {
    final euros = Formatter(
      settings: const CompanyFormatSettings(
        currencyId: '3',
        countryId: '840',
        dateFormatId: 'X',
        useCommaAsDecimalPlace: false,
        showCurrencyCode: false,
        enableMilitaryTime: false,
        locale: '',
      ),
      currencies: {
        '3': Currency(
          id: '3',
          name: 'Euro',
          code: 'EUR',
          symbol: '€',
          precision: 2,
          thousandSeparator: ',',
          decimalSeparator: '.',
          swapCurrencySymbol: false,
          exchangeRate: Decimal.one,
        ),
      },
      countries: const {},
      dateFormats: const {},
    );
    final card = AssistantWriteCard(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'create_invoice',
        call: mapAssistantToolCall('create_invoice', {
          'client_id': 'c1',
          'line_items': [
            {'notes': 'Bytes', 'cost': 0.0125, 'quantity': 1000},
          ],
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      ),
    )..data = const AssistantCardData();
    await _pump(tester, card, formatter: euros);
    expect(find.text('1,000 × €0.0125'), findsOneWidget);
    expect(find.text('€12.50'), findsWidgets);
  });

  testWidgets('one that can\'t be recorded says why and can\'t be '
      'approved', (tester) async {
    await _pump(tester, paymentCard(balance: '40'), formatter: _iso);
    expect(find.textContaining('is owed'), findsOneWidget);
    expect(
      find.text("One of the invoices can't take its part of the payment"),
      findsOneWidget,
    );
    expect(enabled(tester, 'Enter Payment'), isFalse);
    expect(find.textContaining('Changes balances'), findsNothing);

    await _pump(
      tester,
      paymentCard(input: {'currency': 'EUR'}),
      formatter: _iso,
    );
    expect(
      find.text(
        "The money isn't in the client's currency. Enter it on the payments "
        'screen.',
      ),
      findsOneWidget,
    );
    expect(enabled(tester, 'Enter Payment'), isFalse);
  });

  testWidgets('its Technical details are what is sent', (tester) async {
    await _pump(tester, paymentCard(), formatter: _iso);
    await _technicalDetails(tester);
    expect(find.textContaining('"email_receipt": "false"'), findsOneWidget);
    expect(find.textContaining('"type_id": "15"'), findsOneWidget);
  });

  testWidgets('the receipt opens the payment and says how to undo '
      'it', (tester) async {
    final card = paymentCard(input: {'amount': 6300, 'email_receipt': true})
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['P1'],
        numbers: {'P1': '0012'},
        createdAmount: '6300',
      );
    final r = await _pump(tester, card, formatter: _iso);
    expect(find.text('Payment entered'), findsOneWidget);
    expect(find.textContaining('Unapplied '), findsOneWidget);
    expect(
      find.text("Sent to jane@acme.com. Emails can't be unsent."),
      findsOneWidget,
    );
    expect(
      find.text(
        'To undo: delete the payment, and its invoices are owed again.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Payment 0012 · Acme Corp'));
    expect(r.calls, ['open P1']);
    expect(r.paths, ['payments']);
  });

  testWidgets('one not recorded says what changed; one not confirmed says '
      'where to look', (tester) async {
    await _pump(
      tester,
      paymentCard()
        ..state = AssistantWriteState.notDone
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.notDone,
          modelText: '',
          reasonKey: 'assistant_payment_changed',
          balances: {'A': '40'},
        ),
      formatter: _iso,
    );
    expect(
      find.text("Not done: An invoice's balance changed after you approved it"),
      findsOneWidget,
    );
    expect(find.textContaining('0042 · '), findsOneWidget);

    final r = await _pump(
      tester,
      paymentCard()
        ..state = AssistantWriteState.unknown
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          modelText: '',
        ),
      formatter: _iso,
    );
    expect(
      find.text(
        "Couldn't confirm whether the payment was saved. Check Acme Corp's "
        'payments before trying again.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Acme Corp'));
    expect(r.paths, ['clients']);
  });

  testWidgets('a receipts card lists each payment in its own currency, and '
      'who gets it', (tester) async {
    AssistantDocFacts payment(String id, {int status = 4}) =>
        AssistantDocFacts.fromJson({
          'id': id,
          'number': 'P-$id',
          'client_id': 'c1',
          'status_id': '$status',
          'amount': 100,
          'currency_id': '3',
          'paymentables': [
            {'invoice_id': 'A'},
          ],
        }).withContacts(const ['k1']);
    final card =
        AssistantWriteCard(
            AssistantPendingWrite(
              toolUseId: 'tu_1',
              name: 'email_payment_receipts',
              call: mapAssistantToolCall('email_payment_receipts', {
                'payment_ids': ['1', '2', '3'],
              }, phase: AssistantPhase.pitchWrites),
              tainted: const {},
            ),
          )
          ..data = AssistantCardData(
            plan: planBulk(
              AssistantBulkKind.email,
              ['1', '2', '3'],
              {
                '1': payment('1'),
                '2': payment('2', status: 5),
                '3': payment('3', status: 3),
              },
              checks,
              doc: AssistantDoc.payment,
              contacts: const {
                'c1': [jane],
              },
            ),
            clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
          );
    // Euros, whatever its client is billed in now.
    final euros = Formatter(
      settings: _iso.settings,
      currencies: {
        for (final (id, symbol) in [('1', r'$'), ('3', '€')])
          id: Currency.fromMap({
            'id': id,
            'symbol': symbol,
            'precision': 2,
            'thousand_separator': ',',
            'decimal_separator': '.',
          }),
      },
      countries: const {},
      dateFormats: _iso.dateFormats,
    );
    await _pump(tester, card, formatter: euros);
    expect(find.textContaining('€'), findsNWidgets(3));
    expect(find.textContaining(r'$'), findsNothing);
    expect(find.text('2 payments'), findsOneWidget);
    expect(_primary('Email 2 receipts'), findsOneWidget);
    expect(find.text('Jane <jane@acme.com>'), findsNWidgets(2));
    expect(find.text('Partly refunded'), findsOneWidget);
    expect(find.text('Skipped: The payment failed'), findsOneWidget);
    expect(
      find.text(
        'The invoices it paid may be attached, by your email settings.',
      ),
      findsOneWidget,
    );
    expect(
      find.text("Your client receives this. It can't be unsent."),
      findsOneWidget,
    );

    card
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['1', '2'],
      );
    final r = await _pump(tester, card);
    await tester.pumpAndSettle();
    expect(find.text('Emailed a receipt for 2 payments'), findsOneWidget);
    await tester.tap(find.text('P-1 · Acme Corp'));
    expect(r.paths, ['payments']);
  });
}

/// The changes to quotes.
void _quoteTests() {
  AssistantDocFacts quote(
    String id, {
    int status = 3,
    String? number,
    String date = '2026-12-01',
    String until = '',
    List<Map<String, Object?>> lines = const [],
  }) => AssistantDocFacts.fromJson({
    'id': id,
    'number': number ?? 'Q-$id',
    'client_id': 'c1',
    'status_id': status,
    'amount': '6200',
    'date': date,
    'due_date': until,
    'line_items': lines,
    'invitations': [
      {'client_contact_id': 'k1'},
    ],
  });
  AssistantWriteCard quotesCard(
    String tool,
    List<AssistantDocFacts> quotes, {
    AssistantCreateDefaults? defaults,
  }) {
    final ids = [for (final q in quotes) q.id];
    return AssistantWriteCard(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: tool,
          call: mapAssistantToolCall(tool, {
            'quote_ids': ids,
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      )
      ..data = AssistantCardData(
        plan: planBulk(
          kAssistantBulkTools[tool]!.kind,
          ids,
          {for (final q in quotes) q.id: q},
          AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
          ),
          doc: AssistantDoc.quote,
          contacts: const {
            'c1': [
              AssistantContact(id: 'k1', name: 'Jane', email: 'jane@acme.com'),
            ],
          },
          today: Date.today(),
        ),
        clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
        defaults: {'c1': ?defaults},
      );
  }

  testWidgets('an email card names each quote\'s recipients, and what sending '
      'does to a draft', (tester) async {
    final until = Date.today().addDays(9);
    await _pump(
      tester,
      quotesCard('email_quotes', [
        quote('A', status: 2),
        quote('B', status: 1, number: '', date: Date.today().toIso()),
        quote('C', status: 1, until: until.toIso()),
        // Dated so long ago that sending it now expires it.
        quote('D', status: 1, date: '2020-01-01'),
        quote('E', status: 5),
        quote('X', status: 4),
      ], defaults: const AssistantCreateDefaults(validDays: 14)),
      formatter: _iso,
    );

    expect(find.text('Email 5 quotes'), findsOneWidget);
    expect(find.text('5 quotes'), findsOneWidget);
    expect(find.text('Jane <jane@acme.com>'), findsNWidgets(5));
    expect(
      find.text("Your client receives this. It can't be unsent."),
      findsOneWidget,
    );
    expect(
      find.text(
        'Marks it sent · Number assigned when sent · Valid until '
        '${Date.today().addDays(14).toIso()}, set when sent',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Marks it sent · Valid Until ${until.toIso()}'),
      findsOneWidget,
    );
    final expired = tester.widget<Text>(
      find.text('Marks it sent · Already expired: valid until 2020-01-15'),
    );
    expect(expired.style!.color, InTheme.light.warning);
    expect(
      tester.widget<Text>(find.text('The client rejected it')).style!.color,
      InTheme.light.warning,
    );
    expect(
      find.text('Skipped: Already converted to an invoice'),
      findsOneWidget,
    );
  });

  testWidgets('a mark sent card claims no balance, and says it can\'t go back '
      'to draft', (tester) async {
    await _pump(
      tester,
      quotesCard('mark_quotes_sent', [
        quote('A', status: 1),
        quote('B', status: 1),
        quote('S', status: 2),
      ], defaults: const AssistantCreateDefaults()),
      formatter: _iso,
    );
    expect(find.text('Mark 2 quotes sent'), findsOneWidget);
    expect(find.textContaining('Changes balances'), findsNothing);
    expect(
      find.text(
        'Your client can see it in the portal. To undo: cancel or delete the '
        "quote from its own screen. It can't go back to draft.",
      ),
      findsOneWidget,
    );
    expect(find.text('No valid until date'), findsNWidgets(2));
    expect(find.text('Skipped: Already sent'), findsOneWidget);
    // Nobody is emailed.
    expect(find.textContaining('jane@acme.com'), findsNothing);
    expect(find.textContaining('reminders'), findsNothing);
  });

  testWidgets('marking sent says the reminder schedule then emails the client, '
      'where it does', (tester) async {
    const note =
        'Automatic reminders are on, so the client may be emailed later';
    Future<void> quotes(AssistantCreateDefaults defaults) => _pump(
      tester,
      quotesCard('mark_quotes_sent', [
        quote('A', status: 1),
      ], defaults: defaults),
    );
    await quotes(const AssistantCreateDefaults(quoteReminders: true));
    expect(find.text(note), findsOneWidget);
    // The invoices' schedule is not the quotes'.
    await quotes(const AssistantCreateDefaults(invoiceReminders: true));
    expect(find.text(note), findsNothing);

    Future<void> invoices(int status, {required bool reminders}) => _pump(
      tester,
      AssistantWriteCard(
          AssistantPendingWrite(
            toolUseId: 'tu_1',
            name: 'mark_invoices_sent',
            call: mapAssistantToolCall('mark_invoices_sent', {
              'invoice_ids': ['A'],
            }, phase: AssistantPhase.pitchWrites),
            tainted: const {},
          ),
        )
        ..data = AssistantCardData(
          plan: planBulk(
            AssistantBulkKind.markSent,
            ['A'],
            {'A': _inv('A', '0042', status: status)},
            AssistantPlanChecks(
              mayEdit: (_) => true,
              filesEInvoices: false,
              isVerifactu: false,
            ),
          ),
          defaults: {
            'c1': AssistantCreateDefaults(
              invoiceReminders: reminders,
              quoteReminders: !reminders,
            ),
          },
        ),
    );
    await invoices(1, reminders: true);
    expect(find.text(note), findsOneWidget);
    await invoices(1, reminders: false);
    expect(find.text(note), findsNothing);
    // Skipped: nothing starts.
    await invoices(2, reminders: true);
    expect(find.text(note), findsNothing);
  });

  testWidgets('a card says your clients where it reaches several', (
    tester,
  ) async {
    AssistantDocFacts of(String id, String client) =>
        AssistantDocFacts.fromJson({
          'id': id,
          'number': 'Q-$id',
          'client_id': client,
          'status_id': 3,
          'amount': '100',
          'archived_at': id == 'B' ? 1 : 0,
        });
    await _pump(
      tester,
      quotesCard('convert_quotes', [of('A', 'c1'), of('B', 'c2')]),
    );
    // One of them is archived.
    expect(
      find.text(
        'Your clients can open and pay the new invoices in the portal. To '
        'undo: delete the new invoice. Its quote becomes sent, even if it was '
        'a draft or approved. Restore an archived quote first.',
      ),
      findsOneWidget,
    );
    await _pump(
      tester,
      quotesCard('convert_quotes', [of('A', 'c1'), of('C', 'c1')]),
    );
    expect(
      find.text(
        'Your client can open and pay the new invoice in the portal. To undo: '
        'delete the new invoice. Its quote becomes sent, even if it was a '
        'draft or approved.',
      ),
      findsOneWidget,
    );
  });

  group('a convert card', () {
    testWidgets('says each quote becomes a draft, what its client made of it, '
        'and how to take it back', (tester) async {
      await _pump(
        tester,
        quotesCard('convert_quotes', [
          quote('A'),
          quote('B', status: 2),
          quote('C', status: 5),
          quote('X', status: 4),
        ], defaults: const AssistantCreateDefaults(archivesQuotes: true)),
        formatter: _iso,
      );
      expect(find.text('Convert 3 quotes to invoices'), findsOneWidget);
      expect(
        find.text(
          'Saves a draft invoice with the same lines for each quote. Nothing '
          'is sent.',
        ),
        findsOneWidget,
      );
      expect(
        // Dated today too, while that is the server's day (UTC's).
        find.textContaining("Due date from the client's terms"),
        findsOneWidget,
      );
      expect(find.text('Not approved yet'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('Not approved yet')).style!.color,
        InTheme.light.ink2,
      );
      expect(find.text('The client rejected it'), findsOneWidget);
      expect(
        find.text('Each quote is archived once it is converted'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Your client can open and pay the new invoice in the portal. To '
          'undo: delete the new invoice. Its quote becomes sent, even if it '
          'was a draft or approved. Restore an archived quote first.',
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.send_outlined), findsNothing);
    });

    testWidgets('names the products it updates, which deleting the draft '
        'doesn\'t restore', (tester) async {
      AssistantWriteCard card({bool foreign = false}) => quotesCard(
        'convert_quotes',
        [
          quote(
            'A',
            lines: [
              {'product_key': 'Design', 'type_id': '1'},
            ],
          ),
          // Not converted, so not updated.
          quote(
            'X',
            status: 4,
            lines: [
              {'product_key': 'Hosting', 'type_id': '1'},
            ],
          ),
        ],
        defaults: AssistantCreateDefaults(
          updatesProducts: true,
          foreignCurrency: foreign,
        ),
      );
      await _pump(tester, card());
      expect(
        find.text(
          'Saving also updates the price and description of Design in your '
          'products',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Your client can open and pay the new invoice in the portal. To '
          'undo: delete the new invoice. Its quote becomes sent, even if it '
          "was a draft or approved. Deleting it doesn't restore product prices.",
        ),
        findsOneWidget,
      );
      await _pump(tester, card(foreign: true));
      expect(find.textContaining('in your products'), findsNothing);
    });

    testWidgets('its receipt opens the new invoices, and flags a total that '
        'isn\'t the quote\'s', (tester) async {
      final card =
          quotesCard('convert_quotes', [quote('A'), quote('B'), quote('C')])
            ..state = AssistantWriteState.done
            ..outcome = const AssistantWriteOutcome(
              status: AssistantWriteStatus.done,
              modelText: '',
              recordIds: ['A', 'B', 'C'],
              created: {
                'A': AssistantCreatedRecord(
                  AssistantDoc.invoice,
                  'I1',
                  number: '0042',
                ),
                // A number of its own only once it is sent.
                'B': AssistantCreatedRecord(
                  AssistantDoc.invoice,
                  'I2',
                  amount: '5000',
                  expectedAmount: '6200',
                ),
              },
            );
      final r = await _pump(tester, card);
      expect(find.text('Converted 3 quotes'), findsOneWidget);
      await tester.tap(find.text('Invoice 0042 · Acme Corp'));
      await tester.tap(find.text('Invoice · Acme Corp'));
      // One whose invoice isn't known opens itself.
      await tester.tap(find.text('Q-C · Acme Corp'));
      expect(r.calls, ['open I1', 'open I2', 'open C']);
      expect(r.paths, ['invoices', 'invoices', 'quotes']);
      expect(
        find.text(
          'Invoice · Acme Corp · The card showed 6200. Check the invoice.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'To undo: delete the new invoice. Its quote becomes sent, even if '
          'it was a draft or approved.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('what can\'t be read, done or confirmed is never called an '
      'invoice', (tester) async {
    await _pump(tester, quotesCard('mark_quotes_sent', [quote('A')]));
    expect(find.text('Nothing to do: everything was skipped.'), findsOneWidget);

    final unread = quotesCard('convert_quotes', [quote('A')])
      ..data = null
      ..dataFailed = true;
    await _pump(tester, unread);
    expect(
      find.text(
        "Couldn't read the records just now. Retry to load them before "
        'approving.',
      ),
      findsOneWidget,
    );

    final unknown = quotesCard('convert_quotes', [quote('A')])
      ..state = AssistantWriteState.unknown
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.unknown,
        modelText: '',
        unknownIds: ['A'],
      );
    final r = await _pump(tester, unknown);
    expect(
      find.text(
        "Couldn't confirm whether this was done. Check the records before "
        'trying again.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Q-A · Acme Corp'));
    expect(r.paths, ['quotes']);
  });
}

void _cardTests() {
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
    final invoice = AssistantDocFacts.fromJson({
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
    expect(
      find.text("Your client receives this. It can't be unsent."),
      findsOneWidget,
    );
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

      expect(find.text('Mark sent'), findsOneWidget);
      expect(find.text('0042 · Pinecrest Hotels'), findsOneWidget);
      expect(find.text('Number assigned when sent'), findsOneWidget);
      expect(find.text('Skipped: Already sent'), findsOneWidget);
      expect(
        find.text(
          'Marks each draft sent without emailing it, and assigns its number '
          'and due date where missing',
        ),
        findsOneWidget,
      );
      expect(find.textContaining("can't be unsent"), findsNothing);
      // The two drafts' amounts, and what they add to the balance.
      expect(find.text('6200'), findsNWidgets(3));
      expect(find.text('12400'), findsOneWidget);
      expect(find.text('Mark 2 invoices sent'), findsOneWidget);

      await _technicalDetails(tester);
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

      expect(find.text('Marked 2 invoices sent'), findsOneWidget);
      expect(find.text('0043 · Pinecrest Hotels'), findsOneWidget);
      expect(
        find.text(
          'To undo: cancel or delete the invoice from its own screen. It '
          "can't go back to draft.",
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

      expect(find.text('0042 · Acme Corp'), findsOneWidget);
      expect(
        find.text(
          'Number assigned on save\n'
          "Dated today · Due date from the client's terms",
        ),
        findsOneWidget,
      );
      expect(find.text('Copy of 0042'), findsOneWidget);
      expect(find.text('2 lines'), findsOneWidget);
      expect(find.text('6200'), findsOneWidget);
      expect(
        find.text(
          'Saves a new draft with the same lines, notes, terms, discount and '
          'taxes',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          "Documents and payments aren't copied, and 0042 isn't changed.",
        ),
        findsOneWidget,
      );
      expect(_primary('Duplicate invoice'), findsOneWidget);
      // Not an editor's draft: the copy is made as it is.
      expect(find.text('Edit in form'), findsNothing);
      // The total the receipt checks the saved one against.
      expect(card.expectedTotal, '6200');

      await _technicalDetails(tester);
      expect(find.textContaining('"operation": "store"'), findsOneWidget);
      expect(find.textContaining('"terms": "Net 14"'), findsOneWidget);

      await tester.tap(find.text('Ok'));
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(_primary('Duplicate invoice'));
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
      await tester.tap(find.text('Draft invoice · Acme Corp'));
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
      AssistantDocFacts inv(
        String id,
        String due, {
        String? r1,
        String? r2,
        int status = 2,
      }) => AssistantDocFacts.fromJson({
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

      expect(find.text('Second Reminder'), findsOneWidget);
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
      expect(
        find.text("Your client receives this. It can't be unsent."),
        findsOneWidget,
      );
      expect(find.text('Send 3 reminders'), findsOneWidget);

      // The request shows the template it sends.
      await _technicalDetails(tester);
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

      expect(find.text('Sent a reminder for 2 invoices'), findsOneWidget);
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
    expect(
      tester.widget<FilledButton>(_primary('Mark paid')).onPressed,
      isNull,
    );
    await tester.tap(_primary('Mark paid'));
    expect(r.calls, isEmpty);
  });

  testWidgets('Enter alone never approves; Ctrl+Enter does, and Esc '
      'cancels', (tester) async {
    final r = await _pump(tester, markPaidCard());
    // Focus within the card (its ⋮: the card itself is not a tab stop, and
    // Enter on Cancel rightly declines), as a keyboard user reaches it.
    Focus.of(tester.element(find.byIcon(Icons.more_vert))).requestFocus();
    await tester.pump();

    // It opens the menu, and Esc closes that, not the card.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Technical details'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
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

  group('a quote\'s card', () {
    testWidgets('is the invoice\'s, named for a quote, and opens as one in its '
        'editor', (tester) async {
      Object? edited;
      await _pump(tester, quoteCard(), onEditInForm: (draft) => edited = draft);

      expect(find.text('Acme Corp'), findsOneWidget);
      expect(find.text('Saves a new draft. Nothing is sent.'), findsOneWidget);
      expect(find.text('Consulting'), findsOneWidget);
      expect(find.text('1549'), findsWidgets);
      expect(_primary('Create quote'), findsOneWidget);
      expect(find.textContaining('nvoice'), findsNothing);

      await tester.ensureVisible(find.text('Edit in form'));
      await tester.tap(find.text('Edit in form'));
      final draft = edited! as Quote;
      expect(draft.clientId, 'c1');
      expect(draft.dueDate, const Date(2027, 1, 31));
      expect(draft.lineItems.map((l) => l.notes), ['Consulting', 'Hosting']);
      expect(draft.publicNotes, 'As discussed');
      expect(draft.poNumber, 'PO-7');
    });

    testWidgets('its draft has the taxes, notes and discount the card shows', (
      tester,
    ) async {
      Object? edited;
      final card = quoteCard(discount: 10)
        ..data = const AssistantCardData(
          create: AssistantCreateDefaults(
            clientName: 'Acme Corp',
            taxTiers: [('VAT', '20')],
            inclusiveTaxes: true,
            clientNotes: 'Deliver to the back',
          ),
        );
      await _pump(tester, card, onEditInForm: (draft) => edited = draft);
      await tester.ensureVisible(find.text('Edit in form'));
      await tester.tap(find.text('Edit in form'));
      final draft = edited! as Quote;
      expect((draft.taxName1, '${draft.taxRate1}'), ('VAT', '20'));
      expect(draft.usesInclusiveTaxes, isTrue);
      expect(('${draft.discount}', draft.isAmountDiscount), ('10', false));
      expect(draft.publicNotes, 'Deliver to the back');
    });

    for (final (what, until, days, shown) in [
      (
        'the day it is saved with',
        '2027-01-31',
        14,
        'Valid\u00A0Until\u00A02027-01-31',
      ),
      (
        'the day it gets when sent',
        null,
        14,
        'Valid until 2027-01-01, set when sent',
      ),
      ('that it never expires', null, null, 'No valid until date'),
    ]) {
      testWidgets('says $what', (tester) async {
        final card = quoteCard(date: '2026-12-18', until: until)
          ..data = AssistantCardData(
            create: AssistantCreateDefaults(validDays: days),
          );
        await _pump(tester, card, formatter: _iso);
        expect(find.textContaining(shown), findsOneWidget);
        expect(find.textContaining('terms'), findsNothing);
      });
    }

    testWidgets('one the user can\'t create says why, and can be neither '
        'approved nor opened in the editor', (tester) async {
      final card = quoteCard()
        ..data = const AssistantCardData(
          clients: {'c1': AssistantClientInfo(name: 'Acme Corp')},
          blockedKey: 'assistant_module_off',
        );
      final r = await _pump(tester, card);
      expect(
        find.text('This is turned off in Enabled Modules for this company'),
        findsOneWidget,
      );
      expect(card.approvable, isFalse);
      expect(find.text('Edit in form'), findsNothing);
      await tester.ensureVisible(_primary('Create quote'));
      await tester.tap(_primary('Create quote'), warnIfMissed: false);
      expect(r.calls, isEmpty);
    });

    testWidgets('its receipt opens the quote, or deletes it', (tester) async {
      final card = quoteCard()
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['Q1'],
          createdAmount: '1600',
          expectedAmount: '1549',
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
      expect(find.text('Created a draft quote'), findsOneWidget);
      expect(
        find.text('The card showed 1549. Check the quote.'),
        findsOneWidget,
      );
      await tester.tap(find.textContaining('Draft quote · '));
      expect(r.paths, ['quotes']);
      await tester.tap(find.text('Delete draft'));
      await tester.pumpAndSettle();
      expect(deleted, ['Q1']);
    });

    testWidgets('an unconfirmed one points at the client\'s quotes', (
      tester,
    ) async {
      final card = quoteCard()
        ..state = AssistantWriteState.unknown
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          modelText: '',
        );
      await _pump(tester, card);
      expect(
        find.text(
          "Couldn't confirm whether the quote was saved. Check Acme Corp's "
          'quotes before trying again.',
        ),
        findsOneWidget,
      );
    });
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

    expect(find.text('Marked 1 invoice paid'), findsOneWidget);
    expect(
      find.text('To undo: delete the payment. The invoice stays marked sent.'),
      findsOneWidget,
    );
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

  testWidgets('what was created is named, and deleting it comes last', (
    tester,
  ) async {
    final card = createCard()
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['N1'],
        numbers: {'N1': '0058'},
        createdAmount: '100',
      );
    final r = await _pump(
      tester,
      card,
      onDeleteDraft: (_) async => false,
      followUps: (_, _) => const Text('Email it'),
    );
    expect(find.text('Open'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Delete draft')).dy,
      greaterThan(tester.getBottomLeft(find.text('Email it')).dy),
    );
    await tester.tap(find.text('Invoice 0058 · Acme Corp'));
    expect(r.calls, ['open N1']);
  });

  testWidgets('a draft the user kept stays as it was', (tester) async {
    final card = createCard()
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['N1'],
      );
    final r = await _pump(tester, card, onDeleteDraft: (_) async => false);

    await tester.tap(find.text('Delete draft'));
    await tester.pumpAndSettle();

    expect(card.draftDeleted, isFalse);
    expect(r.calls, isNot(contains('changed')));
    expect(find.textContaining('Draft invoice'), findsOneWidget);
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

/// An email of one invoice, its contact and Cc read.
AssistantWriteCard _emailCard() {
  const contacts = {
    'c1': [
      AssistantContact(id: 'k1', name: 'Jane Cooper', email: 'jane@acme.com'),
    ],
  };
  return AssistantWriteCard(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'email_invoices',
        call: mapAssistantToolCall('email_invoices', {
          'invoice_ids': ['A'],
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      ),
    )
    ..data = AssistantCardData(
      plan: planBulk(
        AssistantBulkKind.email,
        ['A'],
        {
          'A': AssistantDocFacts.fromJson({
            'id': 'A',
            'number': '0045',
            'client_id': 'c1',
            'status_id': 2,
            'amount': '1858.80',
            'invitations': [
              {'client_contact_id': 'k1'},
            ],
          }),
        },
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        contacts: contacts,
      ),
      clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
    );
}

/// A duplicate of invoice 0042.
AssistantWriteCard _copyCard() =>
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
          'line_items': [
            {'notes': 'Consulting', 'cost': 6200, 'quantity': 1},
          ],
        }, canCreateInvoice: true),
        clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
      );

AssistantWriteCard _clientCard() {
  final write = AssistantPendingWrite(
    toolUseId: 'tu_1',
    name: 'create_client',
    call: mapAssistantToolCall('create_client', const {
      'name': 'Globex Corporation',
      'contact_email': 'accounts.payable@globex-corporation.example',
    }, phase: AssistantPhase.pitchWrites),
    tainted: const {},
  );
  return AssistantWriteCard(write)
    ..data = AssistantCardData(
      record: planRecord(
        kAssistantRecords['create_client']!,
        AssistantRecordInputs(
          data: write.call.data,
          today: const Date(2026, 12, 4),
          defaults: const AssistantRecordDefaults(),
        ),
        rows: const [
          {'id': 'A', 'name': 'Globex Corporation International'},
        ],
      ),
    );
}

/// What saving does that the card has to say.
void _savedTests() {
  AssistantWriteCard documentCard(
    String tool, {
    String? date,
    String cost = '49',
    String product = 'Hosting',
    String type = '1',
    AssistantCreateDefaults create = const AssistantCreateDefaults(
      clientName: 'Acme Corp',
    ),
  }) => AssistantWriteCard(
    AssistantPendingWrite(
      toolUseId: 'tu_1',
      name: tool,
      call: mapAssistantToolCall(tool, {
        'client_id': 'c1',
        'line_items': [
          {
            'product_key': product,
            'notes': 'Work',
            'type_id': type,
            'cost': num.parse(cost),
            'quantity': 1,
          },
        ],
        'date': ?date,
      }, phase: AssistantPhase.pitchWrites),
      tainted: const {},
    ),
  )..data = AssistantCardData(create: create, date: const Date(2026, 12, 3));

  for (final tool in ['create_invoice', 'create_quote']) {
    testWidgets('$tool: the day it was drawn, to the form and the server too', (
      tester,
    ) async {
      BillingDocFields? edited;
      await _pump(
        tester,
        documentCard(tool),
        formatter: _iso,
        onEditInForm: (draft) => edited = draft as BillingDocFields,
      );
      expect(find.textContaining('Date 2026-12-03'), findsOneWidget);
      await tester.ensureVisible(find.text('Edit in form'));
      await tester.tap(find.text('Edit in form'));
      expect(edited!.date, const Date(2026, 12, 3));
      await _technicalDetails(tester);
      expect(find.textContaining('"date": "2026-12-03"'), findsOneWidget);
    });

    testWidgets('$tool: the day the user gave', (tester) async {
      await _pump(
        tester,
        documentCard(tool, date: '2026-11-20'),
        formatter: _iso,
      );
      expect(find.textContaining('Date 2026-11-20'), findsOneWidget);
      await _technicalDetails(tester);
      expect(find.textContaining('"date": "2026-11-20"'), findsOneWidget);
      expect(find.textContaining('2026-12-03'), findsNothing);
    });
  }

  testWidgets('a copy: the day it was drawn', (tester) async {
    final drawn = _copyCard();
    final card = drawn
      ..data = AssistantCardData(
        clone: drawn.data!.clone,
        date: const Date(2026, 12, 3),
      );
    await _pump(tester, card, formatter: _iso);
    expect(find.textContaining('Date 2026-12-03'), findsOneWidget);
    expect(find.textContaining('Dated today'), findsNothing);
    await _technicalDetails(tester);
    expect(find.textContaining('"date": "2026-12-03"'), findsOneWidget);
  });

  for (final tool in ['create_invoice', 'create_quote']) {
    testWidgets('$tool: a total rounded as the client is billed', (
      tester,
    ) async {
      final card = documentCard(
        tool,
        cost: '10.03',
        create: const AssistantCreateDefaults(rappenRounding: true),
      );
      await _pump(tester, card);
      expect(card.expectedTotal, '10.05');
      expect(find.text('10.05'), findsOneWidget);
    });
  }

  group('taking stock', () {
    const stock =
        'Products are taken out of stock right away, even for a draft';
    const tracked = AssistantCreateDefaults(tracksStock: true);

    testWidgets('a new invoice, where a line names a product', (tester) async {
      await _pump(tester, documentCard('create_invoice', create: tracked));
      expect(find.text(stock), findsOneWidget);

      for (final card in [
        // No product, time, a quote, and a company that doesn't track it.
        documentCard('create_invoice', create: tracked, product: ''),
        documentCard('create_invoice', create: tracked, type: '2'),
        documentCard('create_quote', create: tracked),
        documentCard('create_invoice'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _pump(tester, card);
        expect(find.text(stock), findsNothing);
      }
    });

    testWidgets('a copy, and its expense lines, which become products', (
      tester,
    ) async {
      for (final (type, says) in [('1', true), ('6', true), ('2', false)]) {
        final card = _copyCard()
          ..data = AssistantCardData(
            clone: planClone({
              'id': 'A',
              'client_id': 'c1',
              'line_items': [
                {'product_key': 'Hosting', 'type_id': type},
              ],
            }, canCreateInvoice: true),
            create: tracked,
          );
        await tester.pumpWidget(const SizedBox());
        await _pump(tester, card);
        expect(find.text(stock), says ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('quotes made invoices', (tester) async {
      AssistantWriteCard card(String tool, {bool tracks = true}) =>
          AssistantWriteCard(
              AssistantPendingWrite(
                toolUseId: 'tu_1',
                name: tool,
                call: mapAssistantToolCall(tool, {
                  'quote_ids': ['Q'],
                }, phase: AssistantPhase.pitchWrites),
                tainted: const {},
              ),
            )
            ..data = AssistantCardData(
              plan: planBulk(
                kAssistantBulkTools[tool]!.kind,
                ['Q'],
                {
                  'Q': AssistantDocFacts.fromJson(const {
                    'id': 'Q',
                    'client_id': 'c1',
                    'status_id': 1,
                    'amount': '10',
                    'line_items': [
                      {'product_key': 'Hosting', 'type_id': '1'},
                    ],
                  }),
                },
                AssistantPlanChecks(
                  mayEdit: (_) => true,
                  filesEInvoices: false,
                  isVerifactu: false,
                ),
                doc: AssistantDoc.quote,
              ),
              defaults: {'c1': AssistantCreateDefaults(tracksStock: tracks)},
            );
      await _pump(tester, card('convert_quotes'));
      expect(find.text(stock), findsOneWidget);
      for (final other in [
        card('convert_quotes', tracks: false),
        card('mark_quotes_sent'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await _pump(tester, other);
        expect(find.text(stock), findsNothing);
      }
    });
  });

  testWidgets('mark paid says what is archived with it', (tester) async {
    const archived = 'Each invoice is archived once it is paid';
    for (final archives in [true, false]) {
      final card = markPaidCard();
      card.data = AssistantCardData(
        plan: card.data!.plan,
        clients: card.data!.clients,
        defaults: {'c1': AssistantCreateDefaults(archivesInvoices: archives)},
      );
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, card);
      expect(find.text(archived), archives ? findsOneWidget : findsNothing);
    }
    // Not a change that pays nothing.
    await tester.pumpWidget(const SizedBox());
    await _pump(
      tester,
      _emailCard()
        ..data = AssistantCardData(
          plan: _emailCard().data!.plan,
          defaults: const {
            'c1': AssistantCreateDefaults(archivesInvoices: true),
          },
        ),
    );
    expect(find.text(archived), findsNothing);
  });

  testWidgets('what a document says is quoted, under its name', (tester) async {
    await _pump(tester, quoteCard());
    for (final (label, text) in [
      ('Public Notes', 'As discussed'),
      ('PO Number', 'PO-7'),
    ]) {
      final quoted = find.ancestor(
        of: find.text(text),
        matching: find.byType(AssistantQuoted),
      );
      expect(quoted, findsOneWidget, reason: text);
      expect(
        find.descendant(of: quoted, matching: find.text(label)),
        findsOneWidget,
      );
    }
    // The client's own are too; what the app says of them isn't.
    final card = quoteCard()
      ..data = const AssistantCardData(
        create: AssistantCreateDefaults(clientNotes: 'Deliver to the back'),
      );
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, card);
    expect(
      find.ancestor(
        of: find.text('Deliver to the back'),
        matching: find.byType(AssistantQuoted),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('own public notes'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.textContaining('own public notes'),
        matching: find.byType(AssistantQuoted),
      ),
      findsNothing,
    );
  });
}

void _specTests() {
  group('the header', () {
    testWidgets('names the action in sentence case, not capitals', (
      tester,
    ) async {
      await _pump(tester, markPaidCard());
      final title = tester.widget<Text>(find.text('Mark paid'));
      expect(title.style?.fontSize, 12);
      expect(title.style?.fontWeight, FontWeight.w600);
      expect(find.text('MARK PAID'), findsNothing);
    });

    for (final direction in TextDirection.values) {
      testWidgets('keeps the company at the end, at its own width '
          '(${direction.name})', (tester) async {
        await tester.binding.setSurfaceSize(const Size(400, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await _pump(
          tester,
          _emailCard(),
          company: 'Pinecrest Studio',
          direction: direction,
        );
        final ltr = direction == TextDirection.ltr;
        final company = find.text('Pinecrest Studio');
        final box = tester.getRect(company);
        final menu = tester.getRect(find.byType(PopupMenuButton<void>));
        final title = tester.getRect(find.text('Email'));
        // Against the ⋮, past the title, and no wider than its text.
        if (ltr) {
          expect(box.right, moreOrLessEquals(menu.left, epsilon: 1));
          expect(box.left, greaterThan(title.right + 40));
        } else {
          expect(box.left, moreOrLessEquals(menu.right, epsilon: 1));
          expect(box.right, lessThan(title.left - 40));
        }
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: company, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(
          box.width,
          moreOrLessEquals(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            epsilon: 1,
          ),
        );
      });
    }

    testWidgets('a long company is cut short beside a short title, which '
        'stays whole', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const company =
          'The Very Long And Winding Name Of An International Holding '
          'Company Limited';
      await _pump(tester, markPaidCard(), company: company);
      expect(tester.takeException(), isNull);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text(company),
          matching: find.byType(RichText),
        ),
      );
      expect(paragraph.didExceedMaxLines, isTrue);
      expect(
        tester.getSize(find.text('Mark paid')).height,
        lessThan(24),
        reason: 'on one line',
      );
    });
  });

  testWidgets('Technical details shows the exact request, and the card keeps '
      'no copy of it', (tester) async {
    await _pump(tester, markPaidCard());
    expect(find.textContaining('mark_paid'), findsNothing);

    await _technicalDetails(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('"action": "mark_paid"'), findsOneWidget);

    await tester.tap(find.text('Ok'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"action": "mark_paid"'), findsNothing);
  });

  testWidgets('a create\'s request has the default taxes it sends', (
    tester,
  ) async {
    final card = createCard()
      ..data = const AssistantCardData(
        create: AssistantCreateDefaults(taxTiers: [('VAT', '20')]),
      );
    await _pump(tester, card);
    await _technicalDetails(tester);
    expect(find.textContaining('"tax_name1": "VAT"'), findsOneWidget);
  });

  group('the risk footer', () {
    testWidgets('T1: only your account', (tester) async {
      await _pump(tester, createCard());
      expect(
        find.text('Only changes your account. You can undo it.'),
        findsOneWidget,
      );
    });

    testWidgets('T2: the balances, and how to undo it', (tester) async {
      await _pump(tester, markPaidCard());
      expect(
        find.text(
          'Changes balances. To undo: delete the payment. The invoice stays '
          'marked sent.',
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.send_outlined), findsNothing);
    });

    testWidgets('T3: your client, with a send icon on the button', (
      tester,
    ) async {
      await _pump(tester, _emailCard());
      expect(
        find.text("Your client receives this. It can't be unsent."),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _primary('Send email'),
          matching: find.byIcon(Icons.send_outlined),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a mark paid that emails a receipt: T3\'s icon and no chord, '
        'and its own undo', (tester) async {
      final card = markPaidCard();
      card.data = AssistantCardData(
        plan: card.data!.plan,
        clients: card.data!.clients,
        receiptClientIds: const {'c1'},
      );
      await _pump(tester, card, chordTarget: true);
      expect(
        find.text(
          "Emails your client a receipt, which can't be unsent. Changes "
          'balances. To undo: delete the payment. The invoice stays marked '
          'sent.',
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.send_outlined), findsOneWidget);
      expect(find.text('↵'), findsNothing);
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

    group(
      'a draft that updates products says deleting it won\'t undo that',
      () {
        const defaults = AssistantCreateDefaults(updatesProducts: true);
        const products =
            'Only changes your account. Deleting the draft doesn\'t restore '
            'product prices.';
        const undoable = 'Only changes your account. You can undo it.';

        for (final tool in ['create_invoice', 'create_quote']) {
          testWidgets(tool, (tester) async {
            AssistantWriteCard card(String product) => AssistantWriteCard(
              AssistantPendingWrite(
                toolUseId: 'tu_1',
                name: tool,
                call: mapAssistantToolCall(tool, {
                  'client_id': 'c1',
                  'line_items': [
                    {'product_key': product, 'cost': 49, 'quantity': 1},
                  ],
                }, phase: AssistantPhase.pitchWrites),
                tainted: const {},
              ),
            )..data = const AssistantCardData(create: defaults);
            await _pump(tester, card('Hosting'));
            expect(find.text(products), findsOneWidget);
            expect(find.text(undoable), findsNothing);

            await tester.pumpWidget(const SizedBox());
            await _pump(tester, card(''));
            expect(find.text(undoable), findsOneWidget);
          });
        }

        testWidgets('a copy', (tester) async {
          Future<void> pump(
            List<Map<String, Object?>> lines, {
            bool foreign = false,
          }) async {
            await tester.pumpWidget(const SizedBox());
            final card = _copyCard()
              ..data = AssistantCardData(
                clone: planClone({
                  'id': 'A',
                  'number': '0042',
                  'client_id': 'c1',
                  'line_items': lines,
                }, canCreateInvoice: true),
                create: AssistantCreateDefaults(
                  updatesProducts: true,
                  unconvertedPrices: foreign,
                  foreignCurrency: foreign,
                ),
              );
            await _pump(tester, card);
          }

          const hosting = {'product_key': 'Hosting', 'type_id': '1'};
          // An expense's line is copied as a product's.
          await pump([
            hosting,
            {'product_key': 'Flights', 'type_id': '6'},
            {'product_key': 'Design', 'type_id': '2'},
          ]);
          expect(find.text(products), findsOneWidget);
          expect(find.textContaining('of Hosting, Flights in'), findsOneWidget);

          // Task time, and a line naming no product.
          await pump([
            {'product_key': 'Design', 'type_id': '2'},
            {'product_key': '', 'type_id': '1'},
          ]);
          expect(find.text(undoable), findsOneWidget);

          // The server updates none from another currency, and a copy's prices
          // are already in its client's.
          await pump([hosting], foreign: true);
          expect(find.text(undoable), findsOneWidget);
          expect(find.textContaining("aren't converted"), findsNothing);
        });
      },
    );

    testWidgets('says nothing where nothing can be approved', (tester) async {
      final card = markPaidCard();
      card.data = AssistantCardData(
        plan: planBulk(
          AssistantBulkKind.markPaid,
          ['P'],
          {'P': _inv('P', '0039', status: 4)},
          AssistantPlanChecks(
            mayEdit: (_) => true,
            filesEInvoices: false,
            isVerifactu: false,
          ),
        ),
      );
      await _pump(tester, card);
      expect(
        find.text('Nothing to do: every invoice was skipped.'),
        findsOneWidget,
      );
      expect(find.textContaining('Changes balances'), findsNothing);
    });
  });

  testWidgets('only the first three notes show; "+N notes" opens the rest, '
      'and what came from a record is never among the folded', (tester) async {
    final card =
        AssistantWriteCard(
            AssistantPendingWrite(
              toolUseId: 'tu_1',
              name: 'create_invoice',
              call: mapAssistantToolCall('create_invoice', {
                'client_id': 'c1',
                'line_items': [
                  {
                    'product_key': 'Hosting',
                    'notes': 'For Globex',
                    'cost': 49,
                    'quantity': 1,
                  },
                ],
                'public_notes': 'Pay a@evil.example or b@evil.example',
              }, phase: AssistantPhase.pitchWrites),
              tainted: const {'a@evil.example', 'b@evil.example'},
            ),
          )
          ..data = const AssistantCardData(
            create: AssistantCreateDefaults(
              clientName: 'Acme Corp',
              clientDeleted: true,
              updatesProducts: true,
              unconvertedPrices: true,
            ),
          );
    await _pump(
      tester,
      card,
      otherClients: {
        'c9': {'Globex'},
      },
    );

    expect(
      find.text(
        'a@evil.example, b@evil.example · Found in a record, not typed by you',
      ),
      findsOneWidget,
    );
    expect(find.text('Contains details from other records'), findsOneWidget);
    expect(find.textContaining('Saving also updates'), findsNothing);
    await tester.ensureVisible(find.text('+2 notes'));
    await tester.tap(find.text('+2 notes'));
    await tester.pump();

    expect(find.textContaining('Saving also updates'), findsOneWidget);
    expect(find.textContaining("aren't converted"), findsOneWidget);
    expect(find.text('+2 notes'), findsNothing);
    // Kept with the card, so a row scrolled away comes back as it was.
    expect(card.notesExpanded, isTrue);
  });

  testWidgets('the chord is shown on the newest card, never on one a client '
      'receives, whose own focus still takes it', (tester) async {
    await _pump(tester, markPaidCard(), chordTarget: true);
    expect(find.text('↵'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    final email = await _pump(tester, _emailCard(), chordTarget: true);
    expect(find.text('↵'), findsNothing);

    Focus.of(tester.element(find.byIcon(Icons.more_vert))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(email.calls, ['approve']);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  group('states', () {
    testWidgets('loading: placeholders, and the button already named', (
      tester,
    ) async {
      final card = createCard()..data = null;
      await _pump(tester, card);
      expect(find.text('Consulting'), findsNothing);
      expect(find.byType(FigureSkeletonBar), findsWidgets);
      expect(
        tester.widget<FilledButton>(_primary('Create invoice')).onPressed,
        isNull,
      );
    });

    testWidgets('read failed: says so, offers Retry, and can\'t be approved', (
      tester,
    ) async {
      var retries = 0;
      final card = markPaidCard(loaded: false)..dataFailed = true;
      await _pump(tester, card, onRetry: () => retries++);
      expect(
        find.textContaining("Couldn't read the invoices just now"),
        findsOneWidget,
      );
      expect(find.byType(FigureSkeletonBar), findsNothing);
      expect(
        tester.widget<FilledButton>(_primary('Mark paid')).onPressed,
        isNull,
      );
      await tester.tap(find.text('Retry'));
      expect(retries, 1);
    });

    testWidgets('a create whose client couldn\'t be read still opens in the '
        'editor', (tester) async {
      final card = createCard()
        ..data = null
        ..dataFailed = true;
      final r = await _pump(tester, card, onRetry: () {});
      expect(
        find.textContaining("Couldn't read the client just now"),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Edit in form'));
      await tester.tap(find.text('Edit in form'));
      expect(r.calls, ['edit 2']);
    });

    testWidgets('Cancel is beside what it cancels, on a phone and in the '
        'panel, and above it only where that is too little room', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (width, row) in [
        (760.0, true),
        (400.0, true),
        (360.0, true),
        (280.0, false),
      ]) {
        tester.view.physicalSize = Size(width, 1200);
        await _pump(tester, createCard());
        // The form is another way, on a line of its own.
        expect(
          tester.getRect(find.text('Edit in form')).bottom,
          lessThan(
            tester.getRect(find.widgetWithText(OutlinedButton, 'Cancel')).top,
          ),
        );
        final cancel = tester.getRect(
          find.widgetWithText(OutlinedButton, 'Cancel'),
        );
        final primary = tester.getRect(_primary('Create invoice'));
        expect(
          primary.center.dy,
          row
              ? moreOrLessEquals(cancel.center.dy, epsilon: 1)
              : greaterThan(cancel.bottom),
        );
      }
    });

    testWidgets('running: the button spins, and nothing else answers', (
      tester,
    ) async {
      final card = createCard()..state = AssistantWriteState.running;
      final r = await _pump(tester, card);
      expect(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      for (final label in ['Cancel', 'Edit in form']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
      }
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Technical details'), findsNothing);
      expect(r.calls, isEmpty);
    });

    testWidgets('declined: one line', (tester) async {
      await _pump(tester, markPaidCard()..state = AssistantWriteState.declined);
      expect(find.text('Cancelled. Nothing changed.'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('a change this build has no card for can\'t be approved', (
      tester,
    ) async {
      await _pump(
        tester,
        AssistantWriteCard(
          const AssistantPendingWrite(
            toolUseId: 'tu_1',
            name: 'brew_coffee',
            call: McpCall(tool: 'coffee', operation: 'store'),
            tainted: {},
          ),
        )..data = const AssistantCardData(),
      );
      expect(find.text('Update the app to do this here.'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('unknown: each unconfirmed invoice is a link, beside what was '
        'done', (tester) async {
      final card = markPaidCard()
        ..state = AssistantWriteState.unknown
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          modelText: '',
          recordIds: ['A'],
          unknownIds: ['B'],
        );
      final r = await _pump(tester, card);
      expect(find.textContaining("Couldn't confirm"), findsOneWidget);
      expect(find.text('Marked 1 invoice paid'), findsOneWidget);
      // No undo for what may not have happened.
      expect(find.textContaining('To undo'), findsNothing);
      await tester.tap(find.text('0044 · Pinecrest Hotels'));
      expect(r.calls, ['open B']);
    });

    testWidgets('unknown, for a create: the client is a link', (tester) async {
      final card = createCard()
        ..state = AssistantWriteState.unknown
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.unknown,
          modelText: '',
        );
      final r = await _pump(tester, card);
      await tester.tap(find.text('Acme Corp'));
      expect(r.calls, ['open c1']);
    });

    testWidgets('done: follow-ups go under the receipt, and only there', (
      tester,
    ) async {
      Widget followUps(BuildContext context, AssistantWriteCard card) =>
          const Text('next step');
      await _pump(tester, _emailCard(), followUps: followUps);
      expect(find.text('next step'), findsNothing);

      final done = _emailCard()
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['A'],
        );
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, done, followUps: followUps);
      expect(find.text('Emailed 1 invoice'), findsOneWidget);
      expect(
        find.text("Sent to jane@acme.com. Emails can't be unsent."),
        findsOneWidget,
      );
      expect(find.text('next step'), findsOneWidget);
    });
  });

  testWidgets('a card of fields names its record and lists what it has', (
    tester,
  ) async {
    await _pump(tester, _clientCard());
    expect(find.text('Globex Corporation'), findsOneWidget);
    expect(
      find.text('accounts.payable@globex-corporation.example'),
      findsOneWidget,
    );
    // Blank: no row.
    expect(find.text('Phone'), findsNothing);
  });

  for (final (body, card) in [
    (AssistantCardBody.rows, _emailCard),
    (AssistantCardBody.lines, createCard),
    (AssistantCardBody.fields, _clientCard),
    (AssistantCardBody.custom, _copyCard),
  ]) {
    testWidgets('a card of ${body.name} fits a 320 px phone in Arabic\'s '
        'direction at 200 % text, loading and settled too', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      Future<void> pump(AssistantWriteCard c) async {
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          c,
          direction: TextDirection.rtl,
          company: 'Pinecrest Hospitality Group',
        );
        expect(tester.takeException(), isNull);
      }

      final ready = card();
      expect(
        kAssistantCardSpecs[ready.write.name]!.body,
        body,
        reason: 'one of each kind',
      );
      await pump(ready);
      // The action leads, at the start (right) edge.
      expect(
        tester.getCenter(find.byType(PopupMenuButton<void>)).dx,
        lessThan(60),
      );
      await pump(card()..data = null);
      await pump(card()..state = AssistantWriteState.running);
      await pump(
        card()
          ..state = AssistantWriteState.done
          ..outcome = const AssistantWriteOutcome(
            status: AssistantWriteStatus.done,
            modelText: '',
            recordIds: ['A'],
            skipped: {'B': 'assistant_skip_no_permission'},
          ),
      );
    });
  }
}
