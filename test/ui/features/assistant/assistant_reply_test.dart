import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_coverage_note.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_suggestion_chips.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_record_row.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

void main() {
  test('a copied reply reads as it does on screen', () {
    final text = assistantPlainText(
      'The **oldest** is [[invoice:A1]] for [[money:6200|1]], due '
      '[[date:2026-09-30]].\n\nAll of them: [[results:r1]]',
      labels: (type, id) =>
          type == 'invoice' && id == 'A1' ? '0042 · Pinecrest Hotels' : null,
      formatter: null,
    );
    expect(
      text,
      'The oldest is 0042 · Pinecrest Hotels for 6200, due 2026-09-30.\n\n'
      'All of them:',
    );
  });

  test('a record nothing names is never its bare type', () {
    expect(
      assistantPlainText(
        'See [[client:Z9]].',
        labels: (_, _) => null,
        formatter: null,
        unnamed: (type) => 'this $type',
      ),
      'See this client.',
    );
    // What the model called it comes first.
    expect(
      assistantPlainText(
        'See [[client:Z9|Acme]].',
        labels: (_, _) => null,
        formatter: null,
        unnamed: (type) => 'this $type',
      ),
      'See Acme.',
    );
  });

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Scaffold(
        body: Center(child: SizedBox(width: 380, child: child)),
      ),
    ),
  );

  AssistantReplyItem answered(String text) => AssistantReplyItem()
    ..streaming = false
    ..text.write(text);

  Widget view(
    AssistantReplyItem reply, {
    String? Function(String, String)? labels,
    VoidCallback? onWhatCan,
  }) => AssistantReplyView(
    reply: reply,
    results: (_) => null,
    labels: labels ?? (_, _) => null,
    formatter: null,
    onOpenRecord: (_, _) {},
    onWhatCan: onWhatCan,
  );

  testWidgets('a link reads by its label, then the model\'s words, then '
      '"this client"', (tester) async {
    Finder text(String s) => find.textContaining(s, findRichText: true);
    await pump(
      tester,
      view(answered('See [[client:c1|Anchor]].'), labels: (_, _) => 'Acme'),
    );
    expect(text('See \u2066Acme\u2069.'), findsOneWidget);

    await pump(tester, view(answered('See [[client:c1|Anchor]].')));
    expect(text('See \u2066Anchor\u2069.'), findsOneWidget);

    await pump(tester, view(answered('See [[client:c1]].')));
    expect(text('See \u2066this client\u2069.'), findsOneWidget);
  });

  testWidgets('a tool this app does not know has no words of its own', (
    tester,
  ) async {
    final reply = AssistantReplyItem()
      ..tools.add(AssistantToolRow(id: '1', name: 'brew_coffee'));
    await pump(tester, view(reply));
    expect(find.text('Working…'), findsOneWidget);
    expect(find.textContaining('brew_coffee'), findsNothing);
  });

  testWidgets('a refusal leads to what the assistant can do', (tester) async {
    var opened = 0;
    await pump(
      tester,
      view(
        AssistantReplyItem()
          ..streaming = false
          ..notice = AssistantNotice.refusal,
        onWhatCan: () => opened++,
      ),
    );
    await tester.tap(find.text('What can the assistant do?'));
    expect(opened, 1);

    // A busy server has its own way on (Retry).
    await pump(
      tester,
      view(
        AssistantReplyItem()
          ..streaming = false
          ..notice = AssistantNotice.busy,
        onWhatCan: () => opened++,
      ),
    );
    expect(find.text('What can the assistant do?'), findsNothing);
  });

  testWidgets('expenses, vendors and projects are listed, linked and '
      'opened', (tester) async {
    final opened = <String>[];
    Future<void> rows(String tool, List<Map<String, Object?>> data) async {
      await pump(
        tester,
        SingleChildScrollView(
          child: AssistantResultRows(
            projection: AssistantResultProjector(
              clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
              nameLookup: (type, id) =>
                  type == 'vendor' ? 'Corner Shop' : 'Travel',
            ).project(McpCall(tool: tool, operation: 'index'), {'data': data}),
            formatter: null,
            onOpenRecord: (path, id) => opened.add('$path/$id'),
          ),
        ),
      );
    }

    await rows('expenses', const [
      {
        'id': 'E1',
        'number': '0007',
        'amount': 100,
        'tax_rate1': 20,
        'currency_id': '1',
        'vendor_id': 'V1',
        'category_id': 'K1',
      },
    ]);
    expect(find.textContaining('Corner Shop'), findsOneWidget);
    expect(find.textContaining('Travel'), findsOneWidget);
    expect(find.text('120'), findsOneWidget);
    await tester.tap(find.textContaining('Corner Shop'));

    await rows('vendors', const [
      {'id': 'V1', 'name': 'Corner Shop', 'number': '7'},
    ]);
    await tester.tap(find.textContaining('Corner Shop'));

    await rows('projects', const [
      {'id': 'P1', 'name': 'Site', 'client_id': 'c1'},
    ]);
    await tester.tap(find.textContaining('Site'));
    expect(opened, ['expenses/E1', 'vendors/V1', 'projects/P1']);

    await rows('expense_categories', const [
      {'id': 'K1', 'name': 'Travel'},
    ]);
    expect(find.text('Travel'), findsNothing);
  });

  testWidgets('a vendor, an expense and a project read as links', (
    tester,
  ) async {
    await pump(
      tester,
      view(answered('[[vendor:v1]], [[expense:e1]] and [[project:p1]].')),
    );
    for (final name in ['this vendor', 'this expense', 'this project']) {
      expect(
        find.textContaining('\u2066$name\u2069', findRichText: true),
        findsOneWidget,
      );
    }
  });

  group('result rows', () {
    final today = Date.today();
    AssistantProjection read(String tool, List<Map<String, Object?>> rows) =>
        AssistantResultProjector(
          clientLookup: (_) =>
              const AssistantClientInfo(name: 'Acme', currencyId: '1'),
        ).project(McpCall(tool: tool, operation: 'index'), {'data': rows});
    Map<String, Object?> invoice(
      String id,
      String status, {
      Date? due,
      String balance = '100',
    }) => {
      'id': id,
      'number': 'N$id',
      'client_id': 'c1',
      'status_id': status,
      'date': '2026-10-02',
      'due_date': due?.toIso(),
      'amount': '100',
      'balance': balance,
    };
    final iso = Formatter(
      settings: CompanyFormatSettings.fallback,
      currencies: const {},
      countries: const {},
      dateFormats: {
        for (final id in [CompanyFormatSettings.fallback.dateFormatId])
          id: DatetimeFormat(id: id, format: 'yyyy-MM-dd'),
      },
    );
    Widget rows(AssistantProjection p, {Formatter? formatter}) =>
        SingleChildScrollView(
          child: AssistantResultRows(
            projection: p,
            formatter: formatter,
            onOpenRecord: (_, _) {},
          ),
        );
    Finder text(String s) => find.textContaining(s, findRichText: true);

    testWidgets('a date is never written before the formats load', (
      tester,
    ) async {
      await pump(
        tester,
        rows(
          read('invoices', [
            invoice('1', '2', due: today.addDays(-36)),
            invoice('2', '2', due: today.addDays(90)),
            invoice('3', '4', balance: '0'),
          ]),
        ),
      );
      expect(text('36 days late'), findsOneWidget);
      expect(text('Due '), findsNothing);
      expect(text('${today.year}-'), findsNothing);
      expect(text('2026-'), findsNothing);

      await pump(
        tester,
        rows(
          read('quotes', [
            {
              'id': '1',
              'number': 'Q1',
              'status_id': '2',
              'due_date': today.addDays(12).toIso(),
              'date': '2026-10-02',
              'amount': '100',
            },
          ]),
        ),
      );
      expect(text('expires in 12 days'), findsOneWidget);
      expect(text('Valid until'), findsNothing);
      expect(text('2026-'), findsNothing);
    });

    testWidgets('the total adds up what the rows show, or is not drawn', (
      tester,
    ) async {
      // One owes 40 of its 100; the other is paid, and shows its 100.
      final owed = invoice('1', '3', due: today, balance: '40');
      final paid = invoice('2', '4', balance: '0');
      await pump(tester, rows(read('invoices', [owed, paid])));
      expect(find.text('40'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
      expect(find.text('Balance'), findsNothing);
      expect(find.text('Total'), findsNothing);

      await pump(tester, rows(read('invoices', [owed, owed])));
      expect(find.text('Balance'), findsOneWidget);
      expect(find.text('80'), findsOneWidget);

      await pump(tester, rows(read('invoices', [paid, paid])));
      expect(find.text('Balance'), findsNothing);
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('200'), findsOneWidget);

      Map<String, Object?> payment(String refunded) => {
        'id': 'p$refunded',
        'number': '1',
        'client_id': 'c1',
        'status_id': refunded == '0' ? '4' : '5',
        'amount': '50',
        'refunded': refunded,
      };
      await pump(tester, rows(read('payments', [payment('0'), payment('0')])));
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
      await pump(tester, rows(read('payments', [payment('0'), payment('20')])));
      expect(find.text('50'), findsNWidgets(2));
      expect(find.text('Total'), findsNothing);
    });

    testWidgets('say when an invoice is due and how late, with its status', (
      tester,
    ) async {
      final late = today.addDays(-36);
      final far = today.addDays(90);
      await pump(
        tester,
        rows(
          read('invoices', [
            invoice('1', '2', due: late),
            invoice('2', '2', due: today.addDays(12)),
            invoice('3', '3', due: today.addDays(1)),
            invoice('4', '2', due: far),
            invoice('5', '4', due: late, balance: '0'),
          ]),
          formatter: iso,
        ),
      );
      expect(text('Due ${late.toIso()} · 36 days late'), findsOneWidget);
      expect(find.text('Past Due'), findsOneWidget);
      expect(text('Due in 12 days'), findsOneWidget);
      expect(text('Due tomorrow'), findsOneWidget);
      expect(find.text('Partial/Deposit'), findsOneWidget);
      expect(text('Due ${far.toIso()}'), findsOneWidget);
      // A paid one is dated, and its pill says the rest.
      expect(text('2026-10-02'), findsOneWidget);
      expect(find.text('Paid'), findsOneWidget);
    });

    testWidgets('a draft, and payments', (tester) async {
      await pump(
        tester,
        rows(read('invoices', [invoice('1', '1', balance: '0')])),
      );
      expect(find.text('Draft'), findsOneWidget);
      // Its amount: "0" would say nothing about it.
      expect(find.text('100'), findsOneWidget);

      await pump(
        tester,
        rows(
          read('payments', [
            {
              'id': 'p1',
              'number': '1',
              'client_id': 'c1',
              'status_id': '4',
              'date': '2026-10-02',
              'amount': '50',
            },
            {
              'id': 'p2',
              'number': '2',
              'client_id': 'c1',
              'status_id': '3',
              'date': '2026-10-03',
              'amount': '50',
            },
          ]),
          formatter: iso,
        ),
      );
      expect(text('Paid 2026-10-02'), findsOneWidget);
      expect(text('Paid 2026-10-03'), findsNothing);
      expect(find.text('Failed'), findsOneWidget);
    });

    testWidgets('a quote says until when it can be accepted, with its own '
        'status', (tester) async {
      Map<String, Object?> quote(String id, String status, {Date? until}) => {
        'id': id,
        'number': 'Q$id',
        'client_id': 'c1',
        'status_id': status,
        'date': '2026-10-0$id',
        'due_date': until?.toIso() ?? '',
        'amount': '100',
        'balance': '100',
      };
      final soon = today.addDays(12);
      final far = today.addDays(90);
      final past = today.addDays(-3);
      final opened = <String>[];
      await pump(
        tester,
        SingleChildScrollView(
          child: AssistantResultRows(
            projection: read('quotes', [
              quote('1', '2', until: soon),
              quote('2', '2', until: far),
              quote('3', '-1', until: past),
              quote('4', '3', until: past),
              quote('5', '2'),
            ]),
            formatter: iso,
            onOpenRecord: (path, id) => opened.add('$path/$id'),
          ),
        ),
      );
      expect(
        text('Valid until ${soon.toIso()} · expires in 12 days'),
        findsOneWidget,
      );
      expect(text('Valid until ${far.toIso()}'), findsOneWidget);
      // Over, answered, or with no such day: dated, and the pill says it.
      for (final day in ['2026-10-03', '2026-10-04', '2026-10-05']) {
        expect(text(day), findsOneWidget);
      }
      expect(find.text('Sent'), findsNWidgets(3));
      expect(find.text('Expired'), findsOneWidget);
      expect(find.text('Approved'), findsOneWidget);

      await tester.tap(find.text('Approved'));
      expect(opened, ['quotes/4']);
    });

    testWidgets('quotes of one status have a total, never a balance', (
      tester,
    ) async {
      await pump(
        tester,
        rows(
          read('quotes', [
            for (final id in ['1', '2'])
              {
                'id': id,
                'number': id,
                'client_id': 'c1',
                'status_id': '2',
                'amount': '100',
              },
          ]),
        ),
      );
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('Balance'), findsNothing);
      expect(find.text('200'), findsOneWidget);
    });

    testWidgets('the total sits in the list, ending where the amounts do, in '
        'the same face', (tester) async {
      await pump(
        tester,
        rows(
          read('invoices', [
            for (var i = 1; i <= 7; i++) invoice('$i', '2', due: today),
          ]),
        ),
      );
      final total = find.text('700');
      final list = find.byType(DashboardRecordRows);
      expect(find.descendant(of: list, matching: total), findsOneWidget);
      expect(
        tester.getTopRight(total).dx,
        moreOrLessEquals(
          tester.getTopRight(find.text('100').first).dx,
          epsilon: 0.5,
        ),
      );
      for (final amount in ['100', '700']) {
        final style = tester.widget<Text>(find.text(amount).first).style!;
        expect(style.fontFamily, kMonoFontFamily);
      }
      // Five, then all of them.
      expect(find.text('100'), findsNWidgets(5));
      expect(
        tester.getSemantics(find.text('Show all 7')),
        isSemantics(label: 'Show all 7', isButton: true, hasTapAction: true),
      );
      await tester.tap(find.text('Show all 7'));
      await tester.pump();
      expect(find.text('100'), findsNWidgets(7));
    });
  });

  testWidgets('a chip shows all of what it sends, however narrow', (
    tester,
  ) async {
    final name = 'Global Widgets Trading and Services Ltd';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: SizedBox(
              width: 260,
              child: AssistantFollowUpChips(
                suggestions: [
                  AssistantSuggestion(
                    AssistantSuggestionKind.records,
                    'assistant_next_client_invoices',
                    params: {'client': name},
                  ),
                ],
                onSend: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    final label = find.text("Show $name's invoices");
    final paragraph = tester.renderObject<RenderParagraph>(label);
    expect(paragraph.didExceedMaxLines, isFalse);
    // Wrapped, not cut off at the end of its one line.
    expect(
      paragraph.textSize.width,
      lessThanOrEqualTo(paragraph.constraints.maxWidth),
    );
    final chip = tester.getRect(find.byType(ActionChip));
    final text = tester.getRect(label);
    expect(chip.right, lessThanOrEqualTo(260));
    expect(text.top, greaterThanOrEqualTo(chip.top));
    expect(text.bottom, lessThanOrEqualTo(chip.bottom));
  });

  testWidgets('a check of this device says what it covered, until a Sync has '
      'brought everything', (tester) async {
    await pump(
      tester,
      const AssistantCoverageNote(
        coverage: AssistantCoverage(checked: 120, complete: false),
      ),
    );
    expect(
      find.text('Checked 120 invoices on this device. Sync for a full check.'),
      findsOneWidget,
    );
    await pump(
      tester,
      const AssistantCoverageNote(
        coverage: AssistantCoverage(checked: 120, complete: true),
      ),
    );
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a spent allowance says when it resets', (tester) async {
    final soon = DateTime.now().add(const Duration(minutes: 1));
    final reply = AssistantReplyItem()
      ..streaming = false
      ..notice = AssistantNotice.limit
      ..resetsAt = soon;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: AssistantReplyView(
            reply: reply,
            results: (_) => null,
            labels: (_, _) => null,
            formatter: null,
            onOpenRecord: (_, _) {},
          ),
        ),
      ),
    );
    final hour12 = soon.hour % 12 == 0 ? 12 : soon.hour % 12;
    final minute = soon.minute.toString().padLeft(2, '0');
    final tomorrow = soon.day != DateTime.now().day;
    expect(
      find.textContaining(
        tomorrow
            ? 'resets tomorrow at $hour12:$minute'
            : 'resets at $hour12:$minute',
      ),
      findsOneWidget,
    );
  });
}
