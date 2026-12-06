import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/ui/core/charts/bar_list.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/answers/breakdown_answer.dart';
import 'package:admin/ui/features/assistant/answers/cashflow_answer.dart';
import 'package:admin/ui/features/assistant/answers/payers_answer.dart';

import '../../../_localization_helper.dart';
import '../reports/_report_screen_harness.dart' show reportTestFormatter;

AssistantCashflowSum _sum(num amount, [int count = 1]) =>
    (amount: Decimal.parse('$amount'), count: amount == 0 ? 0 : count);

AssistantCashflowAnswer _outlook({
  num byNow = 1200,
  num quotes = 0,
  num recurring = 0,
  num expenses = 0,
  bool own = false,
  List<num> ahead = const [24300, 0, 800],
}) => AssistantCashflowAnswer(
  spans: {
    AssistantCashflowSpan.byNow: _sum(byNow),
    AssistantCashflowSpan.next30: _sum(ahead[0]),
    AssistantCashflowSpan.next60: _sum(ahead[1]),
    AssistantCashflowSpan.next90: _sum(ahead[2]),
  },
  until: const Date(2027, 3, 6),
  recurring: _sum(recurring),
  quotes: _sum(quotes),
  expenses: _sum(expenses),
  currencyId: '1',
  ownRecordsOnly: own,
);

const _acme = AssistantPayer(
  clientId: 'c1',
  averageDays: 41,
  paid: 12,
  late: 7,
  name: 'Acme',
  label: 'Acme Industrial Supplies & Sons',
);

AssistantPayersAnswer _payers({
  List<AssistantPayer> payers = const [
    _acme,
    AssistantPayer(clientId: 'c2', averageDays: 1, paid: 1, late: 1),
  ],
  bool oneClient = false,
  bool own = false,
}) => AssistantPayersAnswer(
  payers: payers,
  averageDays: 28,
  oneClient: oneClient,
  ownRecordsOnly: own,
);

AssistantBreakdownAnswer _breakdown({
  Map<String, dynamic> more = const {},
  String? currencyId = '3',
  bool currencyKnown = true,
  AssistantDoc doc = AssistantDoc.invoice,
}) => AssistantBreakdownAnswer.read(
  doc,
  {
    'id': 'A1',
    'number': '0042',
    'status_id': '3',
    'amount': 234,
    'balance': 200,
    'paid_to_date': 34,
    'custom_surcharge1': 24,
    'discount': 10,
    'line_items': [
      {
        'product_key': 'Design',
        'cost': 100,
        'quantity': 2,
        'tax_name1': 'VAT',
        'tax_rate1': 20,
      },
      {'notes': '<p>Two rounds</p><p>of changes</p>', 'cost': 20},
    ],
    ...more,
  },
  precision: 2,
  surcharges: ['Shipping', '', '', ''],
  clientLabel: 'Acme',
  currencyId: currencyId,
  currencyKnown: currencyKnown,
);

void main() {
  final l10n = bundledLocalization();
  final f = reportTestFormatter();

  Future<void> pump(
    WidgetTester tester,
    AssistantAnswer answer, {
    void Function(String path, String id)? onOpen,
    void Function(String text)? onSay,
    double width = 420,
    double scale = 1,
    InTheme? theme,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(theme ?? InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: MediaQuery.withClampedTextScaling(
                minScaleFactor: scale,
                maxScaleFactor: scale,
                child: SingleChildScrollView(
                  child: AssistantAnswerView(
                    answer: answer,
                    scope: AssistantAnswerScope(
                      formatter: f,
                      onOpenRecord: onOpen,
                      onSay: onSay,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  group('the outlook', () {
    testWidgets('says what is expected and when, and how it knows', (
      tester,
    ) async {
      await pump(tester, _outlook());
      expect(find.text('Expected by Mar 6, 2027'), findsOneWidget);
      expect(find.textContaining('26,300'), findsOneWidget);
      for (final span in [
        'Expected by now',
        'In the next 30 days',
        'In 31 to 60 days',
        'In 61 to 90 days',
      ]) {
        expect(find.text(span), findsOneWidget);
      }
      // The whole of it, in plain sight.
      expect(find.textContaining('or 14 days if no one has.'), findsOneWidget);
      expect(find.textContaining('converted to USD'), findsOneWidget);
      expect(find.textContaining('you created'), findsNothing);
      expect(find.text('Not included'), findsNothing);
      await pump(tester, _outlook(own: true));
      expect(find.textContaining('invoices you created'), findsOneWidget);
    });

    testWidgets('what isn\'t owed is beside it, never in it', (tester) async {
      await pump(tester, _outlook(recurring: 700, quotes: 5000, expenses: 150));
      expect(find.textContaining('26,300'), findsOneWidget);
      expect(find.text('Not included'), findsOneWidget);
      expect(find.text('Recurring invoices to be sent'), findsOneWidget);
      expect(find.text('Open quotes'), findsOneWidget);
      expect(find.text('Upcoming expenses'), findsOneWidget);
      expect(find.textContaining('5,000'), findsOneWidget);
    });

    testWidgets('what should be in already leads to what is overdue', (
      tester,
    ) async {
      final said = <String>[];
      await pump(tester, _outlook(), onSay: said.add);
      await tester.tap(
        find.text('Which invoices are overdue, and by how much?'),
      );
      expect(said, ['Which invoices are overdue, and by how much?']);
      // Nothing late, or nobody to ask.
      await pump(tester, _outlook(byNow: 0), onSay: said.add);
      expect(find.textContaining('are overdue'), findsNothing);
      await pump(tester, _outlook());
      expect(find.textContaining('are overdue'), findsNothing);
    });

    testWidgets('nothing on its way is said, not drawn', (tester) async {
      await pump(
        tester,
        _outlook(byNow: 0, ahead: const [0, 0, 0], quotes: 500),
      );
      expect(find.textContaining('No unpaid invoices'), findsOneWidget);
      expect(find.byType(BarList), findsNothing);
      expect(find.text('Open quotes'), findsOneWidget);
    });

    test('copied with how it knows; read aloud in a breath', () {
      final text = kAssistantCashflowSpec.copyText(
        l10n,
        _outlook(quotes: 500),
        f,
      );
      expect(
        text.split('\n').first,
        allOf(startsWith('Expected by Mar 6, 2027: '), contains('26,300')),
      );
      expect(text, contains('Open quotes: '));
      expect(text, contains('This is an estimate.'));
      expect(
        kAssistantCashflowSpec.announce(l10n, _outlook(), f),
        isNot(contains('\n')),
      );
    });
  });

  group('who pays late', () {
    testWidgets('is said as what happened, and opens the client', (
      tester,
    ) async {
      final opened = <(String, String)>[];
      await pump(
        tester,
        _payers(),
        onOpen: (path, id) => opened.add((path, id)),
      );
      expect(find.text('Paid after the due date'), findsOneWidget);
      expect(
        find.text('Across all clients: 28 days on average'),
        findsOneWidget,
      );
      expect(find.text('Pays in 41 days on average'), findsOneWidget);
      expect(find.text('7 of 12 paid after the due date'), findsOneWidget);
      expect(find.text('Pays within a day on average'), findsOneWidget);
      expect(find.text('1 of 1 paid after the due date'), findsOneWidget);
      // What "late" doesn't see.
      expect(
        find.textContaining('Late goes by the first payment of each invoice'),
        findsOneWidget,
      );
      // One the device can't name.
      expect(find.text('Client'), findsOneWidget);
      await tester.tap(find.text(_acme.label));
      expect(opened, [('clients', 'c1')]);
    });

    testWidgets('who hasn\'t paid at all isn\'t there, and that is said', (
      tester,
    ) async {
      final said = <String>[];
      await pump(tester, _payers(own: true), onSay: said.add);
      expect(
        find.textContaining("clients who haven't paid yet aren't here"),
        findsOneWidget,
      );
      expect(find.textContaining('invoices you created'), findsOneWidget);
      await tester.tap(
        find.text('Which invoices are overdue, and by how much?'),
      );
      expect(said, hasLength(1));
    });

    testWidgets('nobody, or one asked about that nothing is known of', (
      tester,
    ) async {
      await pump(tester, _payers(payers: const []));
      expect(
        find.text('None found among clients with two or more paid invoices.'),
        findsOneWidget,
      );
      expect(find.textContaining('no due date is never late'), findsOneWidget);
      await pump(
        tester,
        _payers(payers: const [], oneClient: true),
        onSay: (_) {},
      );
      expect(
        find.text('There are no paid invoices to go on yet.'),
        findsOneWidget,
      );
      expect(find.textContaining('are overdue'), findsNothing);
      await pump(tester, _payers(payers: const [_acme], oneClient: true));
      expect(find.text('How they pay'), findsOneWidget);
    });

    testWidgets(
      'nobody is said to have paid on time: the figures can\'t tell',
      (tester) async {
        await pump(
          tester,
          _payers(
            payers: const [
              AssistantPayer(clientId: 'c1', averageDays: 9, paid: 1, late: 0),
            ],
            oneClient: true,
          ),
        );
        expect(find.text('0 of 1 paid after the due date'), findsOneWidget);
        expect(find.textContaining('by the due date'), findsNothing);
        expect(
          find.textContaining('no due date is never late'),
          findsOneWidget,
        );
      },
    );

    test('in no word of it is anyone judged', () {
      for (final answer in [
        _payers(),
        _payers(payers: const []),
        _payers(payers: const [_acme], oneClient: true),
      ]) {
        final words =
            '${kAssistantPayersSpec.copyText(l10n, answer, f)} '
            '${kAssistantPayersSpec.announce(l10n, answer, f)}';
        expect(
          words.toLowerCase(),
          isNot(
            matches(
              RegExp(
                r'\b(risk|bad|poor|unreliable|credit|trust|score|worst)\w*',
              ),
            ),
          ),
        );
      }
    });

    test('copied a line each; read aloud in a breath', () {
      expect(
        kAssistantPayersSpec.copyText(l10n, _payers(), f).split('\n')[1],
        '${_acme.label}: Pays in 41 days on average; '
        '7 of 12 paid after the due date',
      );
      expect(
        kAssistantPayersSpec.announce(l10n, _payers(), f),
        'Clients who paid after the due date: ${_acme.label}, Client',
      );
    });
  });

  group('a total taken apart', () {
    testWidgets('a step at a time, in its own currency, to what is owed', (
      tester,
    ) async {
      await pump(tester, _breakdown());
      expect(
        find.text('Invoice \u20680042\u2069 · \u2068Acme\u2069'),
        findsOneWidget,
      );
      for (final step in [
        'Items \u2066(2)\u2069',
        'Discount \u206610%\u2069',
        'VAT \u206620%\u2069',
        'Shipping',
        'Total',
        'Paid',
        'Balance Due',
      ]) {
        expect(find.text(step), findsOneWidget, reason: step);
      }
      // 220 - 22 + 36 + 24 is 258, and the server says 234.
      expect(find.text('Adjustment'), findsOneWidget);
      final words = [
        for (final w in tester.widgetList<Text>(find.byType(Text))) w.data,
      ].join(' ');
      expect(words, contains('€'));
      expect(words, isNot(contains(r'$')));
    });

    testWidgets('the items open in place', (tester) async {
      await pump(tester, _breakdown());
      expect(find.text('Design'), findsNothing);
      await tester.tap(find.text('Items \u2066(2)\u2069'));
      await tester.pump();
      expect(find.text('Design'), findsOneWidget);
      // What was typed on it, plain.
      expect(find.text('Two rounds of changes'), findsOneWidget);
      expect(find.textContaining('2 ×'), findsOneWidget);
      await tester.tap(find.text('Items \u2066(2)\u2069'));
      await tester.pump();
      expect(find.text('Design'), findsNothing);
    });

    testWidgets('says why nothing is owed, or what is first', (tester) async {
      for (final (status, note) in [
        ('1', 'Not sent yet, so nothing is due.'),
        ('5', 'Cancelled, so nothing more is due.'),
        ('6', 'Reversed, so nothing is due.'),
      ]) {
        await pump(tester, _breakdown(more: {'status_id': status}));
        expect(find.text(note), findsOneWidget);
        expect(find.text('Balance Due'), findsNothing);
      }
      await pump(
        tester,
        _breakdown(more: {'partial': 30, 'partial_due_date': '2026-12-20'}),
      );
      expect(
        find.textContaining('is due first, by Dec 20, 2026.'),
        findsOneWidget,
      );
    });

    testWidgets('a tax in the prices is said to be, and no money is in a '
        'currency nobody knows', (tester) async {
      await pump(
        tester,
        _breakdown(
          more: {'uses_inclusive_taxes': true},
          currencyId: null,
          currencyKnown: false,
        ),
      );
      expect(find.text('Includes VAT \u206620%\u2069'), findsOneWidget);
      final words = [
        for (final w in tester.widgetList<Text>(find.byType(Text))) w.data,
      ].join(' ');
      expect(words, isNot(matches(RegExp(r'[$€]'))));
      expect(words, contains('234.00'));
    });

    testWidgets('opens the document it is of', (tester) async {
      final opened = <(String, String)>[];
      void open(String path, String id) => opened.add((path, id));
      await pump(tester, _breakdown(), onOpen: open);
      await tester.tap(find.text('View Invoice'));
      await pump(tester, _breakdown(doc: AssistantDoc.quote), onOpen: open);
      await tester.tap(find.text('View Quote'));
      expect(opened, [('invoices', 'A1'), ('quotes', 'A1')]);
    });

    test('the bars go from where the sum stood to where it goes', () {
      AssistantStep step(AssistantStepKind kind, int amount) =>
          AssistantStep(kind, Decimal.fromInt(amount));
      expect(
        assistantStepBars([
          step(AssistantStepKind.items, 100),
          step(AssistantStepKind.discount, -25),
          step(AssistantStepKind.includedTax, 5),
          step(AssistantStepKind.total, 75),
          step(AssistantStepKind.paid, -50),
          step(AssistantStepKind.balance, 25),
        ]),
        [
          (start: 0.0, end: 1.0),
          (start: 0.75, end: 1.0),
          null,
          (start: 0.0, end: 0.75),
          (start: 0.25, end: 0.75),
          (start: 0.0, end: 0.25),
        ],
      );
      // Below nothing.
      expect(
        assistantStepBars([
          step(AssistantStepKind.items, -100),
          step(AssistantStepKind.tax, 20),
          step(AssistantStepKind.total, -80),
        ]),
        [
          (start: 0.0, end: 1.0),
          (start: 0.0, end: 0.2),
          (start: 0.2, end: 1.0),
        ],
      );
      // Nothing to see.
      expect(
        assistantStepBars([
          step(AssistantStepKind.items, 100),
          step(AssistantStepKind.total, 100),
        ]),
        [null, null],
      );
    });

    test('copied a line each; read aloud, what it comes to', () {
      final text = kAssistantBreakdownSpec.copyText(l10n, _breakdown(), f);
      expect(text.split('\n').first, contains('0042'));
      expect(text, contains('Adjustment: '));
      final heard = kAssistantBreakdownSpec.announce(l10n, _breakdown(), f);
      expect(heard, allOf(contains('Total'), contains('Balance Due')));
      expect(heard, isNot(contains('Shipping')));
    });
  });

  testWidgets('to a screen reader a figure and what it is are one, and what '
      'opens says so', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, _breakdown(), onOpen: (_, _) {});
    expect(
      tester.getSemantics(find.text('Shipping')).label,
      allOf(contains('Shipping'), contains('24')),
    );
    final items = tester.getSemantics(find.text('Items \u2066(2)\u2069'));
    expect(items.flagsCollection.isButton, isTrue);
    expect(items.getSemanticsData().label, contains('220'));
    await pump(tester, _payers(), onOpen: (_, _) {});
    final payer = tester.getSemantics(find.text(_acme.label));
    expect(payer.flagsCollection.isButton, isTrue);
    expect(payer.label, contains('7 of 12'));
    await pump(tester, _outlook());
    final title = tester.getSemantics(find.text('Money expected'));
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.headingLevel, 2);
    handle.dispose();
  });

  for (final (name, width, theme, direction, scale) in [
    ('a phone', 328.0, InTheme.light, TextDirection.ltr, 1.0),
    ('a phone, 200 % text, dark', 328.0, InTheme.dark, TextDirection.ltr, 2.0),
    (
      'a narrow phone, right to left, 200 % text',
      288.0,
      InTheme.dark,
      TextDirection.rtl,
      2.0,
    ),
  ]) {
    testWidgets(name, (tester) async {
      for (final answer in <AssistantAnswer>[
        _outlook(quotes: 500000, recurring: 120, expenses: 33, own: true),
        _outlook(byNow: 0, ahead: const [0, 0, 0]),
        _payers(own: true),
        _payers(payers: const []),
        _breakdown()..showsLines = true,
        _breakdown(more: {'status_id': '1', 'uses_inclusive_taxes': true}),
      ]) {
        await pump(
          tester,
          answer,
          onOpen: (_, _) {},
          onSay: (_) {},
          width: width,
          scale: scale,
          theme: theme,
          direction: direction,
        );
        expect(tester.takeException(), isNull, reason: answer.kind);
      }
      // The label starts the row and the figure ends it.
      await pump(
        tester,
        _breakdown(),
        width: width,
        scale: scale,
        theme: theme,
        direction: direction,
      );
      final card = tester.getRect(find.byType(AssistantBreakdownView));
      expect(
        tester.getCenter(find.text('Shipping')).dx < card.center.dx,
        direction == TextDirection.ltr,
      );
    });
  }

  testWidgets('what is tapped is a finger tall on touch', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await pump(tester, _breakdown(), onOpen: (_, _) {});
    final rows = [
      for (final e in find.byType(InkWell).evaluate()) e.size!.height,
    ];
    await pump(tester, _payers(), onOpen: (_, _) {}, onSay: (_) {});
    rows.addAll([
      for (final e in find.byType(InkWell).evaluate()) e.size!.height,
    ]);
    debugDefaultTargetPlatformOverride = null;
    expect(rows, hasLength(5));
    expect(rows.every((h) => h >= 44), isTrue, reason: '$rows');
  });
}
