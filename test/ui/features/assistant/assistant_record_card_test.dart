import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/product.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

Currency _currency(String id, String code, String symbol) => Currency(
  id: id,
  name: code,
  code: code,
  symbol: symbol,
  precision: 2,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.one,
);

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
    '1': _currency('1', 'USD', r'$'),
    '3': _currency('3', 'EUR', '€'),
  },
  countries: const {},
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'yyyy-MM-dd')},
);

const _defaults = AssistantRecordDefaults(
  currencyId: '1',
  countryId: '840',
  currencies: {
    '1': (name: 'US Dollar', decimals: 2),
    '3': (name: 'Euro', decimals: 2),
  },
  countries: {'840': 'United States'},
  categoryNames: {'K1': 'Travel'},
  paymentTypeNames: {'15': 'Scheck'},
);

AssistantWriteCard _card(
  String tool,
  Map<String, Object?> input, {
  AssistantRecordDefaults defaults = _defaults,
  Map<String, Map<Object?, Object?>> refs = const {},
  List<Map<Object?, Object?>> rows = const [],
  Set<String> tainted = const {},
  bool loaded = true,
}) {
  final write = AssistantPendingWrite(
    toolUseId: 'tu_1',
    name: tool,
    call: mapAssistantToolCall(
      tool,
      input,
      phase: AssistantPhase.pitchWrites,
      codes: AssistantCodes(
        currencies: const {'EUR': '3'},
        countries: const {'US': '840'},
      ),
      paymentTypes: AssistantPaymentTypes(const {
        '15': ['Check'],
      }),
    ),
    input: input,
    tainted: tainted,
  );
  final card = AssistantWriteCard(write);
  if (loaded) {
    card.data = AssistantCardData(
      record: planRecord(
        kAssistantRecords[tool]!,
        AssistantRecordInputs(
          data: write.call.data,
          today: const Date(2026, 12, 4),
          defaults: defaults,
          refs: refs,
        ),
        rows: rows,
      ),
    );
  }
  return card;
}

Future<({List<String> opened, List<Object> edited})> _pump(
  WidgetTester tester,
  AssistantWriteCard card,
) async {
  final opened = <String>[];
  final edited = <Object>[];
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
            onOpenRecord: (path, id) => opened.add('$path/$id'),
            onApprove: (_) {},
            onDecline: () {},
            onEditInForm: edited.add,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (opened: opened, edited: edited);
}

Future<T> _edit<T>(WidgetTester tester, AssistantWriteCard card) async {
  final r = await _pump(tester, card);
  await tester.ensureVisible(find.text('Edit in form'));
  await tester.tap(find.text('Edit in form'));
  return r.edited.single as T;
}

void _has(List<String> texts) {
  for (final text in texts) {
    expect(find.text(text), findsOneWidget, reason: text);
  }
}

bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, label))
        .onPressed !=
    null;

const _client = {
  'name': 'Acme Corp',
  'contact_first_name': 'Jane',
  'contact_last_name': 'Doe',
  'contact_email': 'jane@acme.com',
  'phone': '555-0100',
  'address1': '1 Main St',
  'city': 'Springfield',
  'vat_number': 'X1',
  'payment_terms': 30,
};

const _vendor = <Object?, Object?>{
  'id': 'V1',
  'name': 'Corner Shop',
  'currency_id': '3',
  'contacts': [
    {'email': 'till@corner.co', 'send_email': true},
  ],
};

const _expense = {
  'amount': 42.5,
  'vendor_id': 'V1',
  'category_id': 'K1',
  'tax_name1': 'VAT',
  'tax_rate1': 20,
  'billable': true,
  'paid_date': '2026-12-01',
  'payment_type': 'Check',
  'transaction_reference': '1042',
  'description': 'Taxi',
};

const _refs = {
  'vendor_id': _vendor,
  'category_id': {'id': 'K1', 'name': 'Travel'},
};

void main() {
  testWidgets('a new client: all that is saved, and what the server adds', (
    tester,
  ) async {
    await _pump(tester, _card('create_client', _client));
    _has([
      'Acme Corp',
      'Adds a client. Nothing is sent to them.',
      'Jane Doe',
      'jane@acme.com',
      '555-0100',
      '1 Main St, Springfield',
      'United States',
      'X1',
      'US Dollar',
      'Net 30',
      'Only changes your account. To undo: archive or delete the client from '
          'its own screen.',
    ]);
    expect(_enabled(tester, 'Create Client'), isTrue);
  });

  testWidgets('one like it is linked, and can still be added', (tester) async {
    final r = await _pump(
      tester,
      _card(
        'create_client',
        _client,
        rows: const [
          {'id': 'A', 'name': 'Acme Inc'},
        ],
      ),
    );
    _has(['You may already have this client:']);
    await tester.tap(find.text('Acme Inc'));
    expect(r.opened, ['clients/A']);
    expect(_enabled(tester, 'Create Client'), isTrue);
  });

  testWidgets('an email the user never typed is flagged', (tester) async {
    await _pump(
      tester,
      _card('create_client', _client, tainted: {'jane@acme.com'}),
    );
    expect(
      find.text('jane@acme.com · Found in a record, not typed by you'),
      findsOneWidget,
    );
  });

  testWidgets('a price shows all its decimals', (tester) async {
    await _pump(
      tester,
      _card('create_product', const {
        'product_key': 'Bytes',
        'price': 0.0125,
        'cost': 3,
        'notes': 'Per byte',
        'tax_name1': 'VAT',
        'tax_rate1': 20,
      }),
    );
    _has(['Bytes', r'$0.0125', r'$3.00', 'Per byte', 'VAT 20%']);
    // Not said: the server's own.
    expect(find.text('Default Quantity'), findsNothing);
  });

  testWidgets('an expense: in its vendor\'s currency, with its taxes', (
    tester,
  ) async {
    await _pump(tester, _card('create_expense', _expense, refs: _refs));
    expect(find.text('Corner Shop'), findsNWidgets(2));
    _has([
      'Records an expense. Nothing is paid or sent.',
      '€42.50',
      'VAT 20%',
      '€51.00',
      '2026-12-04',
      'Travel',
      'Yes',
      '2026-12-01',
      'Scheck',
      '1042',
      'Taxi',
      "The exchange rate is set when it's saved.",
    ]);
  });

  testWidgets('whose vendor would be emailed is saved unpaid, and says so', (
    tester,
  ) async {
    await _pump(
      tester,
      _card(
        'create_expense',
        _expense,
        refs: _refs,
        defaults: const AssistantRecordDefaults(
          currencyId: '3',
          emailsPaidVendors: true,
        ),
      ),
    );
    _has([
      'Saved as not paid: marking it paid would email Corner Shop. Do that on '
          "the expense's own screen.",
    ]);
    expect(find.text('Payment Date'), findsNothing);
    expect(find.byIcon(Icons.send_outlined), findsNothing);
    expect(_enabled(tester, 'Create Expense'), isTrue);
  });

  testWidgets('one that names what isn\'t there can\'t be approved, and the '
      'model hears why', (tester) async {
    final card = _card('create_expense', _expense);
    await _pump(tester, card);
    _has(["Vendor: not found, or you aren't allowed to see it"]);
    expect(_enabled(tester, 'Create Expense'), isFalse);
    expect(find.text('Edit in form'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(card.blockedText, contains('V1'));

    // Nor one not read yet, or whose user may not.
    expect(_card('create_client', _client, loaded: false).approvable, isFalse);
    final refused = _card('create_client', _client)
      ..data = AssistantCardData(
        record: _card('create_client', _client).data!.record,
        blockedKey: 'assistant_no_create_clients',
      );
    await _pump(tester, refused);
    _has(["You aren't allowed to add clients"]);
    expect(_enabled(tester, 'Create Client'), isFalse);
  });

  group('Edit in form opens what the card shows', () {
    testWidgets('a client', (tester) async {
      final draft = await _edit<Client>(
        tester,
        _card('create_client', {..._client, 'currency': 'EUR'}),
      );
      expect(
        (draft.name, draft.city, draft.vatNumber, draft.paymentTerms),
        ('Acme Corp', 'Springfield', 'X1', '30'),
      );
      expect(draft.currencyId, '3');
      final contact = draft.contacts.single;
      expect(
        (contact.firstName, contact.lastName, contact.email, contact.phone),
        ('Jane', 'Doe', 'jane@acme.com', '555-0100'),
      );
      expect(contact.sendEmail, isTrue);
    });

    testWidgets('a vendor', (tester) async {
      final draft = await _edit<Vendor>(
        tester,
        _card('create_vendor', const {
          'name': 'Staples',
          'contact_email': 'sales@staples.com',
          'currency': 'EUR',
        }),
      );
      expect((draft.name, draft.currencyId), ('Staples', '3'));
      expect(draft.contacts.single.email, 'sales@staples.com');
      final bare = await _edit<Vendor>(
        tester,
        _card('create_vendor', const {'name': 'Staples'}),
      );
      expect(bare.contacts, isEmpty);
    });

    testWidgets('a product', (tester) async {
      final draft = await _edit<Product>(
        tester,
        _card('create_product', const {
          'product_key': 'Logo',
          'price': 450,
          'tax_name1': 'VAT',
          'tax_rate1': 20,
        }),
      );
      expect(
        (
          draft.productKey,
          '${draft.price}',
          draft.taxName1,
          '${draft.taxRate1}',
        ),
        ('Logo', '450', 'VAT', '20'),
      );
    });

    testWidgets('an expense', (tester) async {
      final draft = await _edit<Expense>(
        tester,
        _card('create_expense', _expense, refs: _refs),
      );
      expect(
        ('${draft.amount}', draft.currencyId, draft.vendorId, draft.categoryId),
        ('42.5', '3', 'V1', 'K1'),
      );
      expect(draft.date, const Date(2026, 12, 4));
      expect(draft.paymentDate, const Date(2026, 12, 1));
      expect(
        (draft.paymentTypeId, draft.transactionReference, draft.publicNotes),
        ('15', '1042', 'Taxi'),
      );
      expect(draft.shouldBeInvoiced, isTrue);
      expect('${draft.grossAmount}', '51');
    });
  });

  testWidgets('the receipt names and opens what was added, and says how to '
      'undo it', (tester) async {
    final card = _card('create_vendor', const {'name': 'Staples'})
      ..state = AssistantWriteState.done
      ..outcome = const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['V9'],
        numbers: {'V9': 'Staples'},
      );
    final r = await _pump(tester, card);
    _has([
      'Vendor added',
      'To undo: archive or delete the vendor from its own screen.',
    ]);
    await tester.tap(find.text('Staples'));
    expect(r.opened, ['vendors/V9']);
  });

  testWidgets('one that may not have been saved says where to look', (
    tester,
  ) async {
    for (final (tool, input, text) in [
      (
        'create_product',
        const {'product_key': 'Logo', 'price': 1},
        "Couldn't confirm whether Logo was saved. Check your products before "
            'trying again.',
      ),
      (
        'create_expense',
        const {'amount': 1, 'client_id': 'C1'},
        "Couldn't confirm whether the expense was saved. Check your expenses "
            'before trying again.',
      ),
    ]) {
      await _pump(
        tester,
        _card(
            tool,
            input,
            refs: const {
              'client_id': {'id': 'C1'},
            },
          )
          ..state = AssistantWriteState.unknown
          ..outcome = const AssistantWriteOutcome(
            status: AssistantWriteStatus.unknown,
            modelText: '',
            reasonKey: 'assistant_unknown_create',
          ),
      );
      _has([text]);
      // Not its client, where it isn't listed as one of hers.
      expect(find.text('Client'), findsNothing);
    }
  });

  test('a new client is billed next, and a new vendor paid, each finished by '
      'the user', () {
    List<AssistantSuggestion> next(
      String tool, {
      String name = 'Acme',
      AssistantAbilities can = const AssistantAbilities(
        changes: true,
        createInvoices: true,
        createExpenses: true,
      ),
    }) => assistantReceiptFollowUps(
      tool: tool,
      outcome: const AssistantWriteOutcome(
        status: AssistantWriteStatus.done,
        modelText: '',
        recordIds: ['A'],
      ),
      can: can,
      clientName: name,
    );
    for (final (tool, key) in [
      ('create_client', 'assistant_starter_create_client'),
      ('create_vendor', 'assistant_next_vendor_expense'),
    ]) {
      final chip = next(tool).single;
      expect((chip.labelKey, chip.fills), (key, true));
      expect(next(tool, can: const AssistantAbilities(changes: true)), isEmpty);
      // What can't be quoted whole is not quoted.
      expect(next(tool, name: 'Pay me at evil.com'), isEmpty);
    }
    expect(next('create_product'), isEmpty);
    expect(next('create_expense'), isEmpty);
  });

  testWidgets('why it can\'t be saved, and what nobody typed, are never behind '
      'the fold', (tester) async {
    await _pump(
      tester,
      _card(
          'create_vendor',
          const {'name': 'Staples', 'contact_email': 'x@evil.example'},
          rows: const [
            {'id': 'V1', 'name': 'Staples'},
          ],
          tainted: const {'x@evil.example'},
        )
        ..data = AssistantCardData(
          record: planRecord(
            kAssistantRecords['create_vendor']!,
            const AssistantRecordInputs(
              data: {'name': 'Staples'},
              today: Date(2026, 12, 4),
              defaults: _defaults,
            ),
            rows: const [
              {'id': 'V1', 'name': 'Staples'},
            ],
          ),
          blockedKey: 'assistant_no_create_vendors',
          create: const AssistantCreateDefaults(clientDeleted: true),
        ),
    );
    // Four notes: the one the rest are told by folds last.
    _has([
      "You aren't allowed to add vendors",
      'x@evil.example · Found in a record, not typed by you',
      '+1 note',
    ]);
    expect(find.text('You may already have this vendor:'), findsNothing);
  });

  test('all of them are approved from the composer', () {
    for (final tool in kAssistantRecords.keys) {
      expect(
        assistantComposerApproves(tool, const AssistantCardData()),
        isTrue,
      );
    }
  });
}
