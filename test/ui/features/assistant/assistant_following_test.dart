import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';

import '../../../_assistant_turn_harness.dart';
import '../../../_localization_helper.dart';

String _turn({String? text, String? tool, Map<String, Object?>? input}) {
  final events = <Map<String, Object?>>[
    {'type': 'message_start', 'message': <String, Object?>{}},
    if (text != null) ...[
      {
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': text},
      },
      {'type': 'content_block_stop', 'index': 0},
    ],
    if (tool != null) ...[
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {
          'type': 'tool_use',
          'id': 'tu_1',
          'name': tool,
          'input': <String, Object?>{},
        },
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': jsonEncode(input),
        },
      },
      {'type': 'content_block_stop', 'index': 1},
    ],
    {
      'type': 'message_delta',
      'delta': {'stop_reason': tool == null ? 'end_turn' : 'tool_use'},
    },
    {'type': 'message_stop'},
  ];
  return [
    for (final e in events) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n',
  ].join();
}

const _agreed = AssistantAvailability(
  available: true,
  consentVersion: 1,
  consentedVersion: 1,
  toolsHash: 'h',
);

AuthSession _session(AssistantAvailability assistant) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: 'co1',
  companies: [
    AuthCompany(
      id: 'co1',
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: true,
      isOwner: false,
      enabledModules: -1,
      assistant: assistant,
    ),
  ],
);

/// What the model says, a turn a message; null: it never answers.
AssistantController _controller(
  List<String?> turns, {
  bool online = true,
  Future<void>? lastHeld,
}) {
  final left = [...turns];
  final session = ValueNotifier<AuthSession?>(_session(_agreed));
  final invoice = {
    'id': 'A1',
    'number': '0042',
    'client_id': 'c1',
    'status_id': '2',
    'amount': '100',
    'balance': '100',
    'is_deleted': false,
  };
  return AssistantController(
    session: session,
    prefs: DevicePrefsStore(null)
      ..write(DevicePrefKeys.assistantInstallConsent, '1'),
    online: Stream<bool>.value(online),
    api: ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(
          baseUrl: 'https://example.com',
          token: 't',
          companyId: 'co1',
        ),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: assistantTurnClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/assistant/messages')) {
          final turn = left.removeAt(0);
          if (turn == null) await Completer<void>().future;
          if (left.isEmpty) await lastHeld;
          return http.Response(
            turn!,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        if (path.endsWith('/assistant/writes')) {
          return http.Response('{"write_id":"w1"}', 200);
        }
        if (path.contains('/assistant/')) return http.Response('{}', 200);
        final call =
            ((jsonDecode(req.body) as Map)['params'] as Map)['arguments']
                as Map;
        return http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'result': {
              'isError': false,
              'structuredContent': {
                'status': 200,
                'body': call['operation'] == 'bulk'
                    ? {
                        'data': [
                          {...invoice, 'status_id': '4', 'balance': '0'},
                        ],
                      }
                    : {'data': invoice},
              },
            },
          }),
          200,
        );
      }),
    ),
    loadClients: (_, ids) async => {
      for (final id in ids)
        id: const AssistantClientInfo(name: 'Acme', currencyId: '1'),
    },
    saveAvailability: (_, json) async {
      session.value = _session(AssistantAvailability.fromStored(json));
    },
    companyCurrencyId: (_) => '1',
    companyCurrencyCode: (_) => 'USD',
    locale: ValueNotifier(null),
    writesEnabled: ValueNotifier(true),
    deviceChecks: (_, _, _) async =>
        const AssistantDeviceChecks(filesEInvoices: false, isVerifactu: false),
    refreshAfterWrite: (_, _, _) async {},
    markPaidReceipts: (_, ids) async => const {},
  );
}

Widget _app(Widget child) => MaterialApp(
  theme: buildInTheme(InTheme.light),
  localizationsDelegates: kTestLocalizationsDelegates,
  home: Scaffold(body: child),
);

Widget _panel(AssistantController controller) => AssistantPanel(
  controller: controller,
  formatter: null,
  onOpenRecord: (_, _) {},
  onClose: () {},
);

Future<void> _pump(
  WidgetTester tester,
  AssistantController controller, {
  Size size = const Size(420, 800),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(_panel(controller)));
  await tester.pumpAndSettle();
}

Future<void> _settle(WidgetTester tester, AssistantController c) async {
  for (var i = 0; i < 50 && c.conversation.isWorking; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// Asks, and sees the question in its place.
Future<void> _begin(
  WidgetTester tester,
  AssistantController c,
  String text,
) async {
  unawaited(c.conversation.send(text));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Ends a test whose reply never came: the request gives up.
Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 5));
}

/// Asks, and waits for the whole answer.
Future<void> _ask(
  WidgetTester tester,
  AssistantController c,
  String text,
) async {
  unawaited(c.conversation.send(text));
  await tester.pump();
  await _settle(tester, c);
}

String _lines(int n, [String word = 'Line']) =>
    [for (var i = 0; i < n; i++) '$word $i.'].join('\n\n');

/// Where the transcript starts, under the header.
double _top(WidgetTester tester) =>
    tester.getBottomLeft(find.byType(Divider).first).dy;

/// Where it ends, above the composer.
double _end(WidgetTester tester) =>
    tester.getBottomLeft(find.byType(ListView)).dy;

double _y(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

/// [f] is the first thing in the view, under its own margin.
Matcher _atTop(WidgetTester tester) =>
    inInclusiveRange(_top(tester), _top(tester) + 40);

final _jump = find.byTooltip('Jump to latest');
final _review = find.widgetWithText(FilledButton, 'Review');
final _card = find.byType(AssistantWriteCardView);

/// The reply on screen says more.
Future<void> _say(
  WidgetTester tester,
  AssistantController c,
  String text,
) async {
  (c.conversation.items.last as AssistantReplyItem).text.write(text);
  c.conversation.cardChanged();
  // One frame: what it shows is what the user sees.
  await tester.pump();
}

final _markPaid = _turn(
  text: 'I can do that.',
  tool: 'mark_invoices_paid',
  input: {
    'invoice_ids': ['A1'],
  },
);

void main() {
  group('a reply is read from its start', () {
    testWidgets('written out, it is followed until the question reaches the '
        'top, and never past it', (tester) async {
      final c = _controller([null]);
      await _pump(tester, c);
      await _begin(tester, c, 'Tell me');
      final question = find.text('Tell me');
      final start = _y(tester, question);

      await _say(tester, c, 'Line 0.');
      await tester.pump(const Duration(milliseconds: 400));
      expect(_y(tester, question), moreOrLessEquals(start, epsilon: 1));
      expect(_jump, findsNothing);

      var last = _y(tester, question);
      for (var i = 1; i < 60; i++) {
        await _say(tester, c, '\n\nLine $i.');
        final now = _y(tester, question);
        // Up, or still, and in view in every frame.
        expect(now, lessThanOrEqualTo(last + 1));
        expect(now, greaterThanOrEqualTo(_top(tester)));
        last = now;
      }
      expect(last, _atTop(tester));
      await tester.pump();
      expect(_jump, findsOneWidget);

      // The rest is a tap away, and from there it follows the end.
      await tester.tap(_jump);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(_jump, findsNothing);
      await _say(tester, c, '\n\nThe end of it.');
      await tester.pump();
      expect(_jump, findsNothing);
      expect(question.hitTestable(), findsNothing);
      await _leave(tester);
    });

    testWidgets('all at once, it opens at its start', (tester) async {
      final c = _controller([_turn(text: _lines(80))]);
      await _pump(tester, c);
      await _ask(tester, c, 'Tell me');
      expect(_y(tester, find.text('Tell me')), _atTop(tester));
      expect(_jump, findsOneWidget);

      await tester.tap(_jump);
      await tester.pumpAndSettle();
      expect(_jump, findsNothing);
      expect(
        tester.getBottomLeft(find.byTooltip('Copy this reply')).dy,
        lessThan(_end(tester)),
      );
    });

    testWidgets('a short one shows whole, with the chat before it', (
      tester,
    ) async {
      final c = _controller([
        _turn(text: 'Hello.'),
        _turn(text: _lines(7, 'Word')),
        _turn(text: 'Bye.'),
      ]);
      await _pump(tester, c);
      await _ask(tester, c, 'Hi');
      expect(find.text('Hello.', findRichText: true), findsOneWidget);
      expect(_y(tester, find.text('Hi')), _atTop(tester));
      await _ask(tester, c, 'More');
      await _ask(tester, c, 'Thanks');
      // The end of the chat is at the end of the view.
      expect(
        _end(tester) -
            // Newest first.
            tester.getBottomLeft(find.byTooltip('Copy this reply').first).dy,
        inInclusiveRange(0, 24),
      );
      expect(find.text('More').hitTestable(), findsOneWidget);
      expect(_jump, findsNothing);
    });

    testWidgets('a second question after a long answer is brought up, and its '
        'own long answer held', (tester) async {
      final c = _controller([
        _turn(text: _lines(80)),
        _turn(text: 'Fine.'),
        _turn(text: _lines(80, 'Word')),
      ]);
      await _pump(tester, c);
      await _ask(tester, c, 'Tell me');
      // From the top of the long one.
      await _ask(tester, c, 'And now?');
      expect(find.text('And now?').hitTestable(), findsOneWidget);
      expect(find.text('Fine.', findRichText: true), findsOneWidget);
      expect(_jump, findsNothing);

      // And from wherever the user was, a fling on its way included.
      await tester.fling(find.byType(ListView), const Offset(0, 500), 3000);
      await tester.pump(const Duration(milliseconds: 50));
      await _ask(tester, c, 'The rest?');
      expect(_y(tester, find.text('The rest?')), _atTop(tester));
    });

    testWidgets('a question longer than the view leaves its answer room', (
      tester,
    ) async {
      final c = _controller([_turn(text: 'Short.')]);
      await _pump(tester, c);
      await _ask(tester, c, _lines(80, 'Pasted'));
      expect(
        find.text('Short.', findRichText: true).hitTestable(),
        findsOneWidget,
      );
      expect(_jump, findsNothing);
    });

    testWidgets('scrolled meanwhile, what the user reads stays put', (
      tester,
    ) async {
      final c = _controller([_turn(text: _lines(40, 'Word')), null]);
      await _pump(tester, c);
      await _ask(tester, c, 'Before');
      await _begin(tester, c, 'Tell me');
      await _say(tester, c, 'Line 0.');
      // Back up to what was said before, while it is written.
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      final question = find.text('Tell me');
      expect(question.hitTestable(), findsNothing);
      // The one before, newest first.
      final row = find.byType(AssistantReplyView);
      final before = _y(tester, row.last);
      for (var i = 1; i < 20; i++) {
        await _say(tester, c, '\n\nLine $i.');
        await tester.pump();
      }
      expect(_y(tester, row.last), moreOrLessEquals(before, epsilon: 1));
      expect(_jump, findsOneWidget);
      await _leave(tester);
    });

    testWidgets('touched, and left at the end, it is still followed', (
      tester,
    ) async {
      final c = _controller([_turn(text: _lines(40, 'Word')), null]);
      await _pump(tester, c);
      await _ask(tester, c, 'Before');
      await _begin(tester, c, 'Tell me');
      await _say(tester, c, 'Line 0.');
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump(const Duration(seconds: 1));
      await _say(tester, c, '\n\n${_lines(80)}');
      expect(_y(tester, find.text('Tell me')), _atTop(tester));
      await _leave(tester);
    });

    testWidgets('the keyboard opening leaves it there', (tester) async {
      final c = _controller([_turn(text: _lines(80))]);
      await _pump(tester, c);
      await _ask(tester, c, 'Tell me');
      final question = find.text('Tell me');
      final before = _y(tester, question);
      for (final inset in [100.0, 200.0, 300.0, 150.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        expect(_y(tester, question), moreOrLessEquals(before, epsilon: 1));
      }
    });

    testWidgets('at the end of a short one, the keyboard opens under it', (
      tester,
    ) async {
      final c = _controller([
        _turn(text: '${_lines(10)}\n\nWhich client?'),
        null,
      ]);
      await _pump(tester, c);
      await _ask(tester, c, 'Tell me');
      expect(_jump, findsNothing);
      for (final inset in [100.0, 200.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        expect(
          _end(tester) -
              tester.getBottomLeft(find.byTooltip('Copy this reply')).dy,
          inInclusiveRange(0, 24),
        );
      }
      expect(_jump, findsNothing);
    });

    testWidgets('with reduced motion, the way to the end is at once', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final c = _controller([_turn(text: _lines(80))]);
      await _pump(tester, c);
      await _ask(tester, c, 'Tell me');
      expect(_y(tester, find.text('Tell me')), _atTop(tester));
      await tester.tap(_jump);
      await tester.pump();
      expect(
        tester.getBottomLeft(find.byTooltip('Copy this reply')).dy,
        lessThan(_end(tester)),
      );
    });

    testWidgets('closed and opened again, the chat is where it was', (
      tester,
    ) async {
      final c = _controller([
        _turn(text: _lines(80)),
        _turn(text: _lines(80, 'Word')),
      ]);
      await _pump(tester, c);
      Future<void> reopen() async {
        await tester.pumpWidget(_app(const SizedBox()));
        await tester.pumpWidget(_app(_panel(c)));
        await tester.pumpAndSettle();
      }

      await _ask(tester, c, 'Tell me');
      await reopen();
      expect(_y(tester, find.text('Tell me')), _atTop(tester));

      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      double offset() =>
          tester.widget<ListView>(find.byType(ListView)).controller!.offset;
      final left = offset();
      await reopen();
      expect(offset(), moreOrLessEquals(left, epsilon: 1));

      // Answered while closed: from its start.
      unawaited(c.conversation.send('And now?'));
      await tester.pumpWidget(_app(const SizedBox()));
      await _settle(tester, c);
      await tester.pumpWidget(_app(_panel(c)));
      await tester.pumpAndSettle();
      expect(_y(tester, find.text('And now?')), _atTop(tester));
    });
  });

  group('a change to approve', () {
    testWidgets('that fits shows whole', (tester) async {
      final c = _controller([_turn(text: _lines(80)), _markPaid]);
      await _pump(tester, c);
      await _ask(tester, c, 'Tell me');
      await _ask(tester, c, 'Mark 0042 paid');
      expect(_y(tester, _card), greaterThanOrEqualTo(_top(tester)));
      expect(tester.getBottomLeft(_card).dy, lessThanOrEqualTo(_end(tester)));
      expect(_review, findsNothing);
    });

    // Less room than the card takes.
    const small = Size(420, 420);

    testWidgets('taller than the view starts at its top, and the way to its '
        'buttons is offered', (tester) async {
      final c = _controller([_markPaid]);
      await _pump(tester, c, size: small);
      await _ask(tester, c, 'Mark 0042 paid');
      final room = _end(tester) - _top(tester);
      expect(tester.getSize(_card).height, greaterThan(room));
      expect(_y(tester, _card), moreOrLessEquals(_top(tester) + 8, epsilon: 2));
      final approve = find.widgetWithText(FilledButton, 'Mark paid');
      expect(approve.hitTestable(), findsNothing);

      await tester.tap(_review);
      await tester.pumpAndSettle();
      expect(approve.hitTestable(), findsOneWidget);
      expect(_review, findsNothing);
    });

    testWidgets('a new draft out of view is saved from the dock once it was '
        'drawn; anything else is looked at first', (tester) async {
      final c = _controller([
        _turn(
          tool: 'create_invoice',
          input: {
            'client_id': 'c1',
            'line_items': [
              {'product_key': 'Design', 'cost': 95, 'quantity': 12},
            ],
          },
        ),
        _turn(text: 'Saved.'),
      ]);
      await _pump(tester, c, size: small);
      await _ask(tester, c, 'Invoice Acme');
      final card = c.conversation.latestWaitingCard!;
      final dock = find.ancestor(
        of: find.text('WAITING FOR YOUR APPROVAL'),
        matching: find.byType(Row),
      );
      expect(dock, findsWidgets);
      final save = find.descendant(
        of: dock.first,
        matching: find.widgetWithText(FilledButton, 'Save draft'),
      );
      expect(card.approvable && card.drawnAsLoaded, isTrue);
      expect(_review, findsNothing);
      // With a note on it, it is looked at.
      card.drawnWithNotes = true;
      c.conversation.cardChanged();
      await tester.pump();
      expect(save, findsNothing);
      expect(_review, findsOneWidget);
      await tester.pump();
      card.drawnWithNotes = false;
      c.conversation.cardChanged();
      await tester.pump();
      await tester.tap(save);
      await tester.pump();
      expect(card.state, isNot(AssistantWriteState.waiting));
      await _settle(tester, c);
      // One that moves money is not.
      expect(assistantSavesDraft('mark_invoices_paid'), isFalse);
      for (final tool in kAssistantCardSpecs.keys.where(assistantSavesDraft)) {
        expect(
          assistantCardTier(kAssistantCardSpecs[tool]!, null),
          AssistantRiskTier.internal,
        );
      }
    });

    testWidgets('that comes while the user reads further up is led to from '
        'its top', (tester) async {
      final c = _controller([_turn(text: _lines(80)), _markPaid]);
      await _pump(tester, c, size: small);
      await _ask(tester, c, 'Tell me');
      unawaited(c.conversation.send('Mark 0042 paid'));
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, 3000));
      await tester.pump(const Duration(milliseconds: 100));
      await _settle(tester, c);
      // Left where they were.
      expect(_card.hitTestable(), findsNothing);

      await tester.tap(_review);
      await tester.pumpAndSettle();
      expect(_y(tester, _card), moreOrLessEquals(_top(tester) + 8, epsilon: 2));
      // It leads on.
      await tester.tap(_review);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(FilledButton, 'Mark paid').hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('made, its receipt takes its place and what is said of it '
        'shows', (tester) async {
      final c = _controller([_markPaid, _turn(text: 'It is paid.')]);
      await _pump(tester, c, size: small);
      await _ask(tester, c, 'Mark 0042 paid');
      await tester.tap(_review);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Mark paid'));
      await tester.pump();
      await _settle(tester, c);
      expect(
        find.text('It is paid.', findRichText: true).hitTestable(),
        findsOneWidget,
      );
      expect(_jump, findsNothing);
      expect(_review, findsNothing);
    });
  });

  group('the wait', () {
    Future<void> wait(WidgetTester tester, Set<String> heard) =>
        tester.pumpWidget(_app(AssistantWaiting(heard: heard)));

    testWidgets('says so after 4 seconds, and that it can take a minute after '
        '12', (tester) async {
      await wait(tester, {});
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Working…'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Working…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
      expect(find.text('Working…'), findsNothing);
      expect(
        find.text('Still working. This can take a minute.'),
        findsOneWidget,
      );
      // Over before its time, nothing is left running.
      await tester.pumpWidget(const SizedBox());
      await wait(tester, {});
      await _leave(tester);
    });

    testWidgets('is told to a screen reader once', (tester) async {
      final handle = tester.ensureSemantics();
      final heard = <String>{};
      bool live() => tester
          .getSemantics(find.byType(AssistantWaiting))
          .flagsCollection
          .isLiveRegion;
      await wait(tester, heard);
      expect(live(), isTrue);
      // A lookup came and went.
      await tester.pumpWidget(const SizedBox());
      await wait(tester, heard);
      expect(live(), isFalse);
      // News, once.
      await tester.pump(const Duration(seconds: 13));
      await tester.pump();
      expect(live(), isTrue);
      await tester.pumpWidget(const SizedBox());
      await wait(tester, heard);
      await tester.pump(const Duration(seconds: 13));
      await tester.pump();
      expect(live(), isFalse);
      handle.dispose();
      await _leave(tester);
    });

    testWidgets('shows no dots while a lookup says what it does', (
      tester,
    ) async {
      final c = _controller([null]);
      await _pump(tester, c);
      await _begin(tester, c, 'Tell me');
      expect(find.byType(AssistantTypingDots), findsOneWidget);
      final tool = AssistantToolRow(id: 't', name: 'find_invoices');
      (c.conversation.items.last as AssistantReplyItem).tools.add(tool);
      await _say(tester, c, '');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(AssistantTypingDots), findsNothing);
      tool.state = AssistantToolState.done;
      await _say(tester, c, '');
      expect(find.byType(AssistantTypingDots), findsOneWidget);
      await _leave(tester);
    });
  });

  group('New chat', () {
    final button = find.byTooltip('New chat');
    final undo = find.text('Undo');

    testWidgets('is offered once there is one to leave, and can be undone '
        'until something is said', (tester) async {
      final c = _controller([
        _turn(text: 'Hello.'),
        _turn(text: 'Again.'),
        _turn(text: 'New.'),
      ]);
      await _pump(tester, c);
      expect(button, findsNothing);
      expect(undo, findsNothing);

      await _ask(tester, c, 'Hi');
      expect(
        find.descendant(of: button, matching: find.byIcon(Icons.add)),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Hi'), findsNothing);
      expect(button, findsNothing);

      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(find.text('Hi'), findsOneWidget);
      expect(undo, findsNothing);
      // And goes on.
      await _ask(tester, c, 'Hi again');
      expect(find.text('Again.', findRichText: true), findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      await _ask(tester, c, 'Something else');
      expect(undo, findsNothing);
      c.conversation.undoNewChat();
      expect(c.conversation.items, hasLength(2));
    });

    testWidgets('of a reply being written, undone, has it stopped', (
      tester,
    ) async {
      final held = Completer<void>();
      final c = _controller([
        _turn(text: 'Hello.'),
        _turn(text: _lines(3)),
      ], lastHeld: held.future);
      await _pump(tester, c);
      await _ask(tester, c, 'Hi');
      unawaited(c.conversation.send('Tell me'));
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      // It ends while the new chat shows.
      held.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(find.text('Tell me'), findsOneWidget);
      final last = c.conversation.items.last as AssistantReplyItem;
      expect(last.streaming, isFalse);
      expect(last.notice, AssistantNotice.stopped);
      expect(c.conversation.isWorking, isFalse);
    });
  });

  testWidgets('"Turn off for me" asks first', (tester) async {
    final c = _controller([_turn(text: 'Hello.')]);
    await _pump(tester, c);
    await _ask(tester, c, 'Hi');
    Future<void> turnOff() async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off for me'));
      await tester.pumpAndSettle();
    }

    await turnOff();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(c.entry, AssistantEntry.chat);
    expect(find.text('Hi'), findsOneWidget);

    await turnOff();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Turn off for me'),
      ),
    );
    await _settle(tester, c);
    expect(c.entry, AssistantEntry.consent);
  });

  group('Send', () {
    bool sends(WidgetTester tester) =>
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.arrow_upward),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;

    testWidgets('waits for something to send, and the field stays itself', (
      tester,
    ) async {
      final c = _controller([null]);
      await _pump(tester, c);
      final field = tester.state(find.byType(EditableText));
      expect(sends(tester), isFalse);
      await tester.enterText(find.byType(TextField), '  ');
      await tester.pump();
      expect(sends(tester), isFalse);
      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      expect(sends(tester), isTrue);
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      // Nothing typed, and Stop can still be pressed.
      expect(find.byTooltip('Stop'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.stop_rounded),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      expect(tester.state(find.byType(EditableText)), same(field));
      await _leave(tester);
    });

    testWidgets('offline, or with nothing typed while a change waits, can\'t', (
      tester,
    ) async {
      final offline = _controller([], online: false);
      await _pump(tester, offline);
      await tester.enterText(find.byType(TextField), 'Hi');
      await tester.pump();
      expect(sends(tester), isFalse);

      final c = _controller([_markPaid]);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, c);
      await _ask(tester, c, 'Mark 0042 paid');
      expect(sends(tester), isFalse);
      await tester.enterText(find.byType(TextField), 'No, the other one');
      await tester.pump();
      expect(sends(tester), isTrue);
    });
  });

  test('in a record\'s menu the sparkle means the assistant only', () {
    final menus = [
      for (final f in Directory('lib/ui/features').listSync(recursive: true))
        if (f is File && f.path.endsWith('_actions.dart')) f,
    ];
    expect(menus, isNotEmpty);
    expect([
      for (final f in menus)
        if (f.readAsStringSync().contains('Icons.auto_awesome')) f.path,
    ], isEmpty);
  });
}
