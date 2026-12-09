import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_list_link.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/ui/features/assistant/assistant_coverage_note.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_suggestion_chips.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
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

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double width = 380,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      builder: (_, child) =>
          Directionality(textDirection: direction, child: child!),
      home: Scaffold(
        body: Center(
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  );

  for (final (platform, direction, box) in [
    (TargetPlatform.macOS, TextDirection.ltr, 28.0),
    (TargetPlatform.macOS, TextDirection.rtl, 28.0),
    (TargetPlatform.iOS, TextDirection.ltr, 44.0),
    (TargetPlatform.iOS, TextDirection.rtl, 44.0),
  ]) {
    testWidgets(
      'copying and reporting a reply are icons that start where its words do '
      '(${direction.name})',
      (tester) async {
        final handle = tester.ensureSemantics();
        final done = <String>[];
        await pump(
          tester,
          AssistantReplyView(
            reply: AssistantReplyItem()
              ..streaming = false
              ..text.write('Hello.'),
            results: (_) => null,
            labels: (_, _) => null,
            formatter: null,
            onOpenRecord: (_, _) {},
            onCopy: () => done.add('copy'),
            onReport: () => done.add('report'),
          ),
          direction: direction,
        );
        final reply = tester.getRect(find.byType(AssistantReplyView));
        final copy = tester.getRect(find.byIcon(Icons.copy_outlined));
        direction == TextDirection.ltr
            ? expect(copy.left, moreOrLessEquals(reply.left, epsilon: 1))
            : expect(copy.right, moreOrLessEquals(reply.right, epsilon: 1));
        for (final tip in [
          'Copy this reply',
          'Report a problem with this reply',
        ]) {
          expect(
            tester.getSize(
              find.ancestor(
                of: find.byTooltip(tip),
                matching: find.byType(IconButton),
              ),
            ),
            Size.square(box),
          );
          expect(
            tester.getSemantics(find.byTooltip(tip)),
            isSemantics(isButton: true, hasTapAction: true, tooltip: tip),
          );
          await tester.tap(find.byTooltip(tip));
        }
        expect(done, ['copy', 'report']);
        handle.dispose();
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  AssistantReplyItem answered(String text) => AssistantReplyItem()
    ..streaming = false
    ..text.write(text);

  Widget view(
    AssistantReplyItem reply, {
    String? Function(String, String)? labels,
    VoidCallback? onWhatCan,
    VoidCallback? onNewChat,
  }) => AssistantReplyView(
    reply: reply,
    results: (_) => null,
    labels: labels ?? (_, _) => null,
    formatter: null,
    onOpenRecord: (_, _) {},
    onWhatCan: onWhatCan,
    onNewChat: onNewChat,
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

  testWidgets('a token still being written is not shown until it is whole, or '
      'the words end', (tester) async {
    Finder text(String s) => find.textContaining(s, findRichText: true);
    final reply = AssistantReplyItem()..startTurn();
    Future<void> draw() => pump(tester, view(reply));

    // Long enough to be shown as it comes.
    reply.addText('${'It was sent and has been waiting a while. ' * 3}See ');
    reply.addText('[[invoice:Wpmbk');
    await draw();
    expect(text('See'), findsOneWidget);
    expect(text('[['), findsNothing);

    reply.addText('5ezJn|0042]]');
    await draw();
    expect(text('0042'), findsWidgets);
    expect(text('[['), findsNothing);

    // Cut off by a lookup: the turn's words are over, as they are.
    reply.addText(' and [[inv');
    await draw();
    expect(text('[['), findsNothing);
    reply.dropPreamble(changes: false);
    await draw();
    expect(text('[[inv'), findsOneWidget);

    // And by the end.
    reply.startTurn();
    await draw();
    expect(text('[[inv'), findsOneWidget);
    reply.addText('${'It was sent and has been waiting a while. ' * 3}[[date:');
    await draw();
    expect(text('[[date:'), findsNothing);
    reply.streaming = false;
    await draw();
    expect(text('[[date:'), findsOneWidget);
  });

  testWidgets('a chat refused for good leads to a new one', (tester) async {
    var started = 0;
    await pump(
      tester,
      view(
        AssistantReplyItem()
          ..streaming = false
          ..notice = AssistantNotice.chatEnded,
        onNewChat: () => started++,
      ),
    );
    expect(find.textContaining('Start a new one'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('New chat'));
    expect(started, 1);
  });

  testWidgets('a notice warns only of what went wrong, with one way on under '
      'its words', (tester) async {
    const warnings = {
      AssistantNotice.interrupted,
      AssistantNotice.offline,
      AssistantNotice.error,
    };
    for (final notice in AssistantNotice.values) {
      if (notice == AssistantNotice.stopped) continue;
      await pump(
        tester,
        AssistantReplyView(
          reply: AssistantReplyItem()
            ..streaming = false
            ..notice = notice,
          results: (_) => null,
          labels: (_, _) => null,
          formatter: null,
          onOpenRecord: (_, _) {},
          onWhatCan: () {},
          onNewChat: () {},
          onContinue: () {},
          onRetry: () {},
        ),
      );
      final box = tester
          .widgetList<Container>(
            find.ancestor(
              of: find.byIcon(Icons.info_outline),
              matching: find.byType(Container),
            ),
          )
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .first;
      expect(
        box.color == InTheme.light.warningSoft,
        warnings.contains(notice),
        reason: notice.name,
      );
      final action = find.byType(TextButton);
      expect(action, findsOneWidget, reason: notice.name);
      final words = find.byType(Text).first;
      expect(
        tester.getTopLeft(action).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(words).dy),
        reason: notice.name,
      );
    }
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
      expect(find.text('Total due'), findsNothing);
      expect(find.text('Total'), findsNothing);

      await pump(tester, rows(read('invoices', [owed, owed])));
      expect(find.text('Total due'), findsOneWidget);
      expect(find.text('80'), findsOneWidget);

      await pump(tester, rows(read('invoices', [paid, paid])));
      expect(find.text('Total due'), findsNothing);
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
        width: 780,
      );
      expect(text('Due ${late.toIso()}'), findsOneWidget);
      // How late it is says that it is.
      expect(find.text('36 days late'), findsOneWidget);
      expect(find.text('Past Due'), findsNothing);
      expect(text('Due in 12 days'), findsOneWidget);
      expect(text('Due tomorrow'), findsOneWidget);
      expect(find.text('Partial/Deposit'), findsOneWidget);
      expect(text('Due ${far.toIso()}'), findsOneWidget);
      // A paid one is dated, and its pill says the rest.
      expect(text('2026-10-02'), findsOneWidget);
      expect(find.text('Paid'), findsOneWidget);
    });

    testWidgets('how late is never what a narrow row cuts off', (tester) async {
      final late = today.addDays(-36);
      await pump(
        tester,
        rows(read('invoices', [invoice('1', '2', due: late)]), formatter: iso),
        width: 300,
      );
      final line = find.text('36 days late');
      expect(
        tester.renderObject<RenderParagraph>(line).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester
            .getRect(line)
            .overlaps(tester.getRect(text('Due ${late.toIso()}'))),
        isFalse,
      );
      expect(tester.widget<Text>(line).style!.color, InTheme.light.overdue);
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
        width: 780,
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
      expect(find.text('Total due'), findsNothing);
      expect(find.text('200'), findsOneWidget);
    });

    testWidgets('the total sits in the list, ending where the amounts do, in '
        'the same face', (tester) async {
      await pump(
        tester,
        rows(
          read('invoices', [
            for (var i = 1; i <= 8; i++) invoice('$i', '2', due: today),
          ]),
        ),
      );
      final total = find.text('800');
      final list = find.byType(AssistantCard);
      expect(find.descendant(of: list, matching: total), findsOneWidget);
      expect(
        tester.getTopRight(total).dx,
        moreOrLessEquals(
          tester.getTopRight(find.text('100').first).dx,
          epsilon: 0.5,
        ),
      );
      for (final amount in ['100', '800']) {
        final style = tester.widget<Text>(find.text(amount).first).style!;
        expect(style.fontFeatures, const [FontFeature.tabularFigures()]);
      }
      // Five, then all of them, and back.
      expect(find.text('100'), findsNWidgets(5));
      expect(find.text('5 of 8'), findsOneWidget);
      await tester.tap(find.text('Show 3 more'));
      await tester.pump();
      expect(find.text('100'), findsNWidgets(8));
      expect(find.textContaining(' of 8'), findsNothing);
      await tester.ensureVisible(find.text('Show fewer'));
      await tester.tap(find.text('Show fewer'));
      await tester.pump();
      expect(find.text('100'), findsNWidgets(5));

      // Never to hide one or two.
      await pump(tester, const SizedBox());
      await pump(
        tester,
        rows(
          read('invoices', [
            for (var i = 1; i <= 7; i++) invoice('$i', '2', due: today),
          ]),
        ),
      );
      expect(find.text('100'), findsNWidgets(7));
      expect(find.textContaining('Show '), findsNothing);
    });
  });

  group('a list that isn\'t all of it', () {
    AssistantProjection read({
      int total = 42,
      int page = 1,
      int rows = 2,
      Map<String, String> query = const {'overdue': 'true'},
    }) =>
        AssistantResultProjector(
          clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
        ).project(McpCall(tool: 'invoices', operation: 'index', query: query), {
          'data': [
            for (var i = 0; i < rows; i++)
              {'id': '$i', 'number': 'N$i', 'client_id': 'c$i'},
          ],
          'meta': {
            'pagination': {'total': total, 'current_page': page},
          },
        });
    Widget list(
      AssistantProjection p, {
      void Function(AssistantLink link)? onOpenLink,
    }) => AssistantResultRows(
      projection: p,
      formatter: null,
      onOpenRecord: (_, _) {},
      onOpenLink: onOpenLink,
    );

    testWidgets('counts what is on screen, and the next page waits for it', (
      tester,
    ) async {
      final p = read(rows: 25);
      final reply = AssistantReplyItem()..results[p.ref] = p;
      expect((p.next, assistantHidesRows(reply)), (17, true));
      await pump(
        tester,
        SingleChildScrollView(
          child: AssistantResultRows(
            projection: p,
            formatter: null,
            onOpenRecord: (_, _) {},
            onExpand: (all) => all
                ? reply.expandedResults.add(p.ref)
                : reply.expandedResults.remove(p.ref),
          ),
        ),
      );
      expect(find.text('5 of 42'), findsOneWidget);
      await tester.tap(find.text('Show 20 more'));
      await tester.pump();
      expect(find.text('25 of 42'), findsOneWidget);
      expect(assistantHidesRows(reply), isFalse);
      // Nothing hidden, or nothing next.
      for (final other in [read(), read(rows: 25, total: 25)]) {
        expect(
          assistantHidesRows(AssistantReplyItem()..results[other.ref] = other),
          isFalse,
        );
      }
    });

    testWidgets('says how much it is, and leads to the app\'s own', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final opened = <AssistantLink>[];
      await pump(tester, list(read(), onOpenLink: opened.add));
      expect(find.text('2 of 42'), findsOneWidget);
      expect(
        tester.getSemantics(find.text('All 42 in Invoices')),
        isSemantics(
          label: 'All 42 in Invoices',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.text('All 42 in Invoices'));
      expect(opened.single.route, '/invoices');
      expect(opened.single.list!.filters, {
        'badge_mode': {'overdue'},
      });

      // A later page says which of them it has.
      await pump(tester, list(read(page: 2, total: 27)));
      expect(find.text('\u206626–27\u2069 of 27'), findsOneWidget);
      expect(find.textContaining('All 27'), findsNothing);

      // All of it: nothing to say.
      await pump(tester, list(read(total: 2), onOpenLink: opened.add));
      expect(find.textContaining(' of 2'), findsNothing);
      handle.dispose();
    });

    test('leads only to a list of just those', () {
      (String, Map<String, Set<String>>?)? to(
        Map<String, String> query, {
        String tool = 'invoices',
      }) => switch (assistantListOf(
        McpCall(tool: tool, operation: 'index', query: query),
      )) {
        null => null,
        final link => (link.route, link.list?.filters),
      };
      const page = {
        'per_page': '25',
        'page': '2',
        'sort': 'date|desc',
        'status': 'active,archived',
        'filter_deleted_clients': 'true',
      };
      // All of them, not as the list was last left.
      expect(to(page).toString(), '(/invoices, {})');
      for (final tab in ['draft', 'unpaid', 'paid']) {
        expect(
          to({...page, 'client_status': tab})?.$2.toString(),
          '{badge_mode: {$tab}}',
        );
      }
      expect(to(page, tool: 'clients').toString(), '(/clients, {})');
      expect(to(page, tool: 'tax_rates'), isNull);
      expect(to({'overdue': 'true'}, tool: 'quotes'), isNull);
      for (final narrower in [
        {'client_id': 'c1'},
        {'client_status': 'cancelled'},
        {'date_range': 'x'},
        {'overdue': 'true', 'filter': 'acme'},
        {'status': 'archived'},
      ]) {
        expect(to({...page, ...narrower}), isNull, reason: '$narrower');
      }
    });

    test('every tab it opens on is one the invoices have', () {
      for (final tab in ['draft', 'unpaid', 'overdue', 'paid']) {
        expect(kInvoiceBadgeModes.map((m) => m.id), contains(tab));
      }
    });
  });

  group('on touch', () {
    AssistantProjection read(String tool, List<Map<String, Object?>> rows) =>
        AssistantResultProjector(
          clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
        ).project(McpCall(tool: tool, operation: 'index'), {'data': rows});
    final late = read('invoices', [
      for (var i = 1; i <= 9; i++)
        {'id': 'I$i', 'number': 'N$i', 'client_id': 'C$i'},
    ]);
    Future<void> show(
      WidgetTester tester,
      String text, {
      AssistantProjection? result,
      bool expanded = false,
    }) async {
      final p = result ?? late;
      final reply = AssistantReplyItem()
        ..streaming = false
        ..text.write(text);
      reply.results[p.ref] = p;
      if (expanded) reply.expandedResults.add(p.ref);
      await pump(tester, const SizedBox());
      await pump(
        tester,
        SingleChildScrollView(
          child: AssistantReplyView(
            reply: reply,
            results: (ref) => ref == p.ref ? p : null,
            labels: (_, id) => 'record $id',
            formatter: null,
            onOpenRecord: (_, _) {},
            onCopy: () {},
            onReport: () {},
            followUps: const Text('next steps'),
          ),
        ),
      );
    }

    const touch = TargetPlatformVariant({TargetPlatform.iOS});
    Finder button(String id) => find.widgetWithText(ActionChip, 'record $id');

    testWidgets('a record the rows show has no button of its own', (
      tester,
    ) async {
      await show(
        tester,
        'From [[client:C1]], [[invoice:I2]], [[client:X]] and [[invoice:C2]]: '
        '[[results:r1]]',
      );
      expect(button('C1'), findsNothing);
      expect(button('I2'), findsNothing);
      expect(button('X'), findsOneWidget);
      // An invoice of a client's id is no such client.
      expect(button('C2'), findsOneWidget);

      // Past the rows that are in sight, until they are.
      await show(tester, 'See [[invoice:I8]]: [[results:r1]]');
      expect(button('I8'), findsOneWidget);
      await show(tester, 'See [[invoice:I8]]: [[results:r1]]', expanded: true);
      expect(button('I8'), findsNothing);

      // Read, and not shown.
      await show(tester, 'See [[client:C1]].');
      expect(button('C1'), findsOneWidget);
    }, variant: touch);

    testWidgets('nor one an answer opens', (tester) async {
      await show(
        tester,
        'How [[client:C1]] and [[client:C2]] pay.',
        result: AssistantResultProjector(clientLookup: (_) => null)
            .projectAnswer(
              const AssistantPayersAnswer(
                payers: [
                  AssistantPayer(
                    clientId: 'C1',
                    averageDays: 41,
                    paid: 3,
                    late: 2,
                    label: 'Acme',
                  ),
                ],
              ),
            ),
      );
      expect(button('C1'), findsNothing);
      expect(button('C2'), findsOneWidget);
    }, variant: touch);

    testWidgets('the next steps come before Copy and Report', (tester) async {
      await show(tester, 'Here: [[results:r1]]');
      expect(
        tester.getBottomLeft(find.text('next steps')).dy,
        lessThanOrEqualTo(
          tester.getTopLeft(find.byIcon(Icons.copy_outlined)).dy,
        ),
      );
    }, variant: touch);
  });

  testWidgets('the first next step stands out, and is filled only where it '
      'says it drafts; a record\'s questions are equals', (tester) async {
    Future<List<(bool, bool)>> chips({
      bool aboutScreen = false,
      String first = 'assistant_next_email_it',
    }) async {
      await pump(
        tester,
        AssistantFollowUpChips(
          suggestions: [
            for (final key in [first, 'assistant_next_sent_it'])
              AssistantSuggestion(
                AssistantSuggestionKind.email,
                key,
                params: const {'count': '2'},
                aboutScreen: aboutScreen,
              ),
          ],
          onSend: (_) {},
        ),
      );
      return [
        for (final c in tester.widgetList<AssistantChip>(
          find.byType(AssistantChip),
        ))
          (c.leads, c.filled),
      ];
    }

    expect(await chips(), [(true, false), (false, false)]);
    expect(await chips(aboutScreen: true), [(false, false), (false, false)]);
    expect(await chips(first: 'assistant_next_remind_all'), [
      (true, true),
      (false, false),
    ]);
    expect(
      find.widgetWithText(FilledButton, 'Draft reminders for these 2'),
      findsOneWidget,
    );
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
    final chip = tester.getRect(find.byType(AssistantChip));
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

  testWidgets('one that is spent for the month says the day it resets', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    String at(DateTime resets) => assistantNoticeMessage(
      context,
      AssistantNotice.limit,
      resetsAt: resets,
    );
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + 2);
    final iso = Date(day.year, day.month, day.day).toIso();
    expect(at(day), "You've used your assistant allowance. It resets on $iso.");
    expect(
      at(day.subtract(const Duration(minutes: 1))),
      contains('resets tomorrow at 11:59'),
    );
  });

  testWidgets('a pause for everyone says when it ends, never why', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    String said([DateTime? until]) => assistantNoticeMessage(
      context,
      AssistantNotice.paused,
      resetsAt: until,
    );
    final now = DateTime.now();
    final tonight = DateTime(now.year, now.month, now.day, 23, 30);
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 1);
    if (now.isBefore(tonight)) {
      expect(
        said(tonight),
        "The assistant is paused for now. It's back at 11:30 PM.",
      );
    }
    expect(
      said(tomorrow),
      "The assistant is paused for now. It's back tomorrow at 1:00 AM.",
    );
    expect(said(), 'The assistant is paused for now. Try again later.');
  });
}
