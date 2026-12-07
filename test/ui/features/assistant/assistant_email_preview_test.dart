import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/templates_api.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';

import '../../../_localization_helper.dart';

const _jane = AssistantContact(
  id: 'k1',
  name: 'Jane Cooper',
  email: 'jane@acme.com',
);
const _sam = AssistantContact(id: 'k2', name: 'Sam', email: 'sam@acme.com');
const _locked = AssistantContact(
  id: 'k3',
  name: 'Lee',
  email: 'lee@acme.com',
  canReceive: false,
);

Map<String, Object?> _row(
  String id,
  String number, {
  int status = 2,
  String? due = '2026-11-01',
  List<String> invited = const ['k1'],
}) => {
  'id': id,
  'number': number,
  'client_id': 'c1',
  'status_id': status,
  'amount': '100',
  'balance': '100',
  'due_date': due,
  'invitations': [
    for (final k in invited) {'client_contact_id': k},
  ],
};

/// A card of [tool] over [rows].
AssistantWriteCard _card(String tool, List<Map<String, Object?>> rows) {
  final (:doc, :kind) = kAssistantBulkTools[tool]!;
  final ids = [for (final r in rows) '${r['id']}'];
  return AssistantWriteCard(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: tool,
        call: mapAssistantToolCall(tool, {
          '${doc.type}_ids': ids,
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      ),
    )
    ..data = AssistantCardData(
      plan: planBulk(
        kind,
        ids,
        {for (final r in rows) '${r['id']}': AssistantDocFacts.fromJson(r)},
        AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        doc: doc,
        contacts: const {
          'c1': [_jane, _sam, _locked],
        },
      ),
      clients: const {'c1': AssistantClientInfo(name: 'Acme Corp')},
    );
}

TemplatePreview _email(String id, {String rawBody = r'Hi $client'}) =>
    TemplatePreview(
      subject: 'Subject $id',
      body: '<p>Body $id</p>',
      wrapper: '<html><body><p>Body $id</p></body></html>',
      rawSubject: r'Invoice $number',
      rawBody: rawBody,
    );

class _Pumped {
  final calls = <String>[];
  final reads = <String>[];
  late StateSetter rebuild;
  var mounted = true;
}

Future<_Pumped> _pump(
  WidgetTester tester,
  AssistantWriteCard card, {
  Future<TemplatePreview> Function(String id)? read,
  bool offered = true,
  Size size = const Size(1000, 900),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final p = _Pumped();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) {
            p.rebuild = setState;
            if (!p.mounted) return const SizedBox();
            return SingleChildScrollView(
              child: AssistantWriteCardView(
                card: card,
                formatter: null,
                onOpenRecord: (_, id) => p.calls.add('open $id'),
                onApprove: (_) => p.calls.add('approve'),
                onDecline: () => p.calls.add('decline'),
                readEmail: !offered
                    ? null
                    : (plan, record) {
                        p.reads.add('${plan.previewTemplate} ${record.id}');
                        return read?.call(record.id) ??
                            Future.value(_email(record.id));
                      },
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  return p;
}

Finder get _button => find.widgetWithText(TextButton, 'Preview');
Finder get _next => find.byTooltip('Next');
Finder get _previous => find.byTooltip('Previous');
Finder _body(String id) => find.textContaining('Body $id', findRichText: true);

Future<void> _open(WidgetTester tester) async {
  await tester.ensureVisible(_button);
  await tester.tap(_button);
  await tester.pumpAndSettle();
}

/// A platform with no web view, so the email is drawn by the app.
const _linux = TargetPlatformVariant({TargetPlatform.linux});

void main() {
  test('the template is the one the server sends, and a receipt has none', () {
    String? of(String tool, [Map<String, Object?>? row]) =>
        _card(tool, [row ?? _row('A', '1')]).data!.plan!.previewTemplate;
    expect(of('email_invoices'), 'invoice');
    expect(of('email_quotes'), 'quote');
    expect(of('send_invoice_reminders'), 'reminder1');
    expect(
      of('send_invoice_reminders', {
        ..._row('A', '1'),
        'reminder1_sent': '2026-10-01',
        'reminder2_sent': '2026-10-08',
      }),
      'reminder3',
    );
    // The server sends one another way than it previews it.
    expect(of('email_payment_receipts'), isNull);
    expect(of('mark_invoices_sent'), isNull);
    expect(of('mark_invoices_paid'), isNull);
  });

  testWidgets('only a card that emails offers it, and only while it waits', (
    tester,
  ) async {
    Future<bool> offers(AssistantWriteCard card, {bool offered = true}) async {
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, card, offered: offered);
      return tester.any(_button);
    }

    for (final tool in [
      'email_invoices',
      'send_invoice_reminders',
      'email_quotes',
    ]) {
      expect(await offers(_card(tool, [_row('A', '1')])), isTrue, reason: tool);
    }
    for (final tool in [
      'email_payment_receipts',
      'mark_invoices_sent',
      'mark_invoices_paid',
    ]) {
      expect(
        await offers(_card(tool, [_row('A', '1')])),
        isFalse,
        reason: tool,
      );
    }
    final card = _card('email_invoices', [_row('A', '1')]);
    // Where this build can't read one; where nothing is left to send; while
    // it is being sent; and after.
    expect(await offers(card, offered: false), isFalse);
    expect(
      await offers(_card('email_invoices', [_row('A', '1', status: 5)])),
      isFalse,
    );
    card.state = AssistantWriteState.running;
    expect(await offers(card), isTrue);
    expect(tester.widget<TextButton>(_button).onPressed, isNull);
    card.state = AssistantWriteState.declined;
    expect(await offers(card), isFalse);
  }, variant: _linux);

  testWidgets('one email: who it goes to, its subject and its words', (
    tester,
  ) async {
    final p = await _pump(
      tester,
      _card('send_invoice_reminders', [_row('A', '0042')]),
    );
    // Nothing is read until it is asked for.
    expect(p.reads, isEmpty);
    await _open(tester);
    expect(p.reads, ['reminder1 A']);
    expect(find.byType(Dialog), findsOneWidget);
    Finder inside(Finder f) =>
        find.descendant(of: find.byType(Dialog), matching: f);
    expect(inside(find.text('0042 · Acme Corp')), findsOneWidget);
    expect(inside(find.text('Jane Cooper <jane@acme.com>')), findsOneWidget);
    expect(inside(find.text('Subject A')), findsOneWidget);
    expect(inside(_body('A')), findsOneWidget);
    // One: nothing to step through, and nothing to say about it.
    expect(_next, findsNothing);
    expect(find.byIcon(Icons.info_outline), findsNothing);
    // The only way on is Close, which changes nothing.
    expect(inside(find.byType(FilledButton)), findsNothing);
    expect(inside(find.byType(TextButton)), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(p.calls, isEmpty);
  }, variant: _linux);

  testWidgets('several: one at a time, each read once, never a skipped one', (
    tester,
  ) async {
    final p = await _pump(
      tester,
      _card('email_invoices', [
        _row('A', '0042'),
        _row('X', '0043', status: 5),
        _row('B', '0044'),
        _row('C', '0045'),
      ]),
    );
    await _open(tester);
    expect(p.reads, ['invoice A']);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(of: _previous, matching: find.byType(IconButton)),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(_next);
    await tester.pumpAndSettle();
    expect(p.reads, ['invoice A', 'invoice B']);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(_body('B'), findsOneWidget);
    await tester.tap(_previous);
    await tester.pumpAndSettle();
    expect(_body('A'), findsOneWidget);
    expect(p.reads, hasLength(2));
  }, variant: _linux);

  testWidgets('the last email never shows under the next one\'s name', (
    tester,
  ) async {
    final slow = Completer<TemplatePreview>();
    await _pump(
      tester,
      _card('email_invoices', [_row('A', '0042'), _row('B', '0044')]),
      read: (id) => id == 'A' ? Future.value(_email('A')) : slow.future,
    );
    await _open(tester);
    expect(_body('A'), findsOneWidget);
    await tester.tap(_next);
    await tester.pump(const Duration(milliseconds: 400));
    expect(_body('A'), findsNothing);
    expect(find.text('Subject A'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // It lands once the user has gone back: nothing of it shows.
    await tester.tap(_previous);
    await tester.pump(const Duration(milliseconds: 400));
    slow.complete(_email('B'));
    await tester.pumpAndSettle();
    expect(_body('A'), findsOneWidget);
    expect(_body('B'), findsNothing);
    await tester.tap(_next);
    await tester.pumpAndSettle();
    expect(_body('B'), findsOneWidget);
  }, variant: _linux);

  for (final (name, error, text) in [
    ('offline', const NetworkException('no'), 'No internet connection'),
    ('refused', Exception('500'), 'Couldn\'t load'),
  ]) {
    testWidgets('$name, it says so and can be tried again', (tester) async {
      var fails = true;
      await _pump(
        tester,
        _card('email_invoices', [_row('A', '0042')]),
        read: (id) async => fails ? throw error : _email(id),
      );
      await _open(tester);
      expect(find.text(text), findsOneWidget);
      fails = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text(text), findsNothing);
      expect(_body('A'), findsOneWidget);
    }, variant: _linux);
  }

  testWidgets('an answer with no email in it is never drawn as a blank one', (
    tester,
  ) async {
    await _pump(
      tester,
      _card('email_invoices', [_row('A', '0042')]),
      read: (_) async => const TemplatePreview(
        subject: '',
        body: '',
        wrapper: '',
        rawSubject: '',
        rawBody: '',
      ),
    );
    await _open(tester);
    expect(find.text('Couldn\'t load'), findsOneWidget);
  }, variant: _linux);

  testWidgets('closed while it loads, its answer changes nothing', (
    tester,
  ) async {
    final slow = Completer<TemplatePreview>();
    await _pump(
      tester,
      _card('email_invoices', [_row('A', '0042')]),
      read: (_) => slow.future,
    );
    await tester.tap(_button);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    slow.complete(_email('A'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _linux);

  testWidgets('it closes once its card is approved or cancelled, or goes', (
    tester,
  ) async {
    for (final end in <void Function(AssistantWriteCard, _Pumped)>[
      (card, _) => card.state = AssistantWriteState.running,
      (card, _) => card.state = AssistantWriteState.declined,
      // New chat, or another company.
      (_, p) => p.mounted = false,
    ]) {
      await tester.pumpWidget(const SizedBox());
      final card = _card('email_invoices', [_row('A', '0042')]);
      final p = await _pump(tester, card);
      await _open(tester);
      expect(find.byType(Dialog), findsOneWidget);
      p.rebuild(() => end(card, p));
      // Not settled: a change being made spins.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(Dialog), findsNothing);
    }
  }, variant: _linux);

  testWidgets('Esc and Cmd/Ctrl+Enter in it reach nothing of the card', (
    tester,
  ) async {
    final p = await _pump(tester, _card('email_invoices', [_row('A', '0042')]));
    await _open(tester);
    for (final key in [LogicalKeyboardKey.control, LogicalKeyboardKey.meta]) {
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(key);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(p.calls, isEmpty);
  }, variant: _linux);

  testWidgets('a phone gets a sheet', (tester) async {
    await _pump(
      tester,
      _card('email_invoices', [_row('A', '0042'), _row('B', '0044')]),
      size: const Size(360, 640),
    );
    await _open(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(_body('A'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  }, variant: _linux);

  group('what it can\'t show as it will be sent, it says:', () {
    const number = 'Invoice Number: Assigned when sent';
    const due = 'Due Date: Assigned when sent';

    testWidgets('a draft\'s number, and a date the email names', (
      tester,
    ) async {
      await _pump(
        tester,
        _card('email_invoices', [
          _row('A', '', status: 1, due: null),
          _row('B', '', status: 1, due: null),
          _row('C', '0044', status: 1),
        ]),
        read: (id) async => id == 'B'
            ? _email(id, rawBody: r'Pay by $invoice.due_date')
            : _email(id),
      );
      await _open(tester);
      expect(find.text(number), findsOneWidget);
      expect(find.text(due), findsNothing);
      await tester.tap(_next);
      await tester.pumpAndSettle();
      expect(find.text(number), findsOneWidget);
      expect(find.text(due), findsOneWidget);
      // A draft that has both.
      await tester.tap(_next);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.info_outline), findsNothing);
    }, variant: _linux);

    testWidgets('a quote\'s, in its own words', (tester) async {
      await _pump(
        tester,
        _card('email_quotes', [_row('A', '', status: 1, due: null)]),
        read: (id) async => _email(id, rawBody: r'Until $valid_until'),
      );
      await _open(tester);
      expect(find.text('Quote Number: Assigned when sent'), findsOneWidget);
      expect(find.text('Valid Until: Assigned when sent'), findsOneWidget);
    }, variant: _linux);

    testWidgets('whose details it has, where it goes to anyone else', (
      tester,
    ) async {
      const jane =
          'Shown with Jane Cooper\'s details. Each person gets their own.';
      const lee = 'Shown with Lee\'s details. Each person gets their own.';
      await _pump(
        tester,
        _card('email_invoices', [
          _row('A', '0042', invited: ['k1', 'k2']),
          // The server fills in the first invited, whom it doesn't email.
          _row('B', '0044', invited: ['k3', 'k1']),
          _row('C', '0045'),
        ]),
      );
      await _open(tester);
      expect(find.text(jane), findsOneWidget);
      await tester.tap(_next);
      await tester.pumpAndSettle();
      expect(find.text(lee), findsOneWidget);
      await tester.tap(_next);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.info_outline), findsNothing);
    }, variant: _linux);
  });
}
