import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';
import 'package:admin/ui/features/assistant/assistant_suggestion_chips.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_assistant_turn_harness.dart';
import '../../../_localization_helper.dart';

String _sse(List<Map<String, Object?>> events) => [
  for (final e in events) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n',
].join();

List<Map<String, Object?>> _turn({
  String? text,
  String? tool,
  Map<String, Object?> input = const {'status': 'overdue'},
}) => [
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
      'delta': {'type': 'input_json_delta', 'partial_json': jsonEncode(input)},
    },
    {'type': 'content_block_stop', 'index': 1},
  ],
  {
    'type': 'message_delta',
    'delta': {'stop_reason': tool == null ? 'end_turn' : 'tool_use'},
  },
  {'type': 'message_stop'},
];

AuthSession _session(
  AssistantAvailability assistant, {
  String companyId = 'co1',
}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: companyId,
  companies: [
    AuthCompany(
      id: companyId,
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: true,
      isOwner: false,
      // Every module.
      enabledModules: -1,
      assistant: assistant,
    ),
  ],
);

const _agreed = AssistantAvailability(
  available: true,
  consentVersion: 1,
  consentedVersion: 1,
  toolsHash: 'h',
);

AssistantController _controller(
  AssistantAvailability availability,
  Future<http.Response> Function(http.Request) handler, {
  bool writes = false,
  bool firstFetchEmpty = false,
  List<AssistantOverdueTotal>? overdue,
  Future<bool> Function(String companyId)? isNew,
  Map<String, AssistantRecordInfo> records = const {},
  ValueNotifier<AuthSession?>? sessions,
  bool filesEInvoices = false,
  bool receipts = false,
  Future<void>? recordsHeld,
}) {
  final session = sessions ?? ValueNotifier<AuthSession?>(null);
  session.value ??= _session(availability);
  late final AssistantController controller;
  controller = AssistantController(
    session: session,
    // Agreed on this install too (an Apple build asks per install).
    prefs: DevicePrefsStore(null)
      ..write(DevicePrefKeys.assistantInstallConsent, '1'),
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
      httpClient: assistantTurnClient(
        handler,
        firstFetchEmpty: firstFetchEmpty,
      ),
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
    writesEnabled: ValueNotifier(writes),
    deviceChecks: (_, _, _) async => AssistantDeviceChecks(
      filesEInvoices: filesEInvoices,
      isVerifactu: false,
    ),
    refreshAfterWrite: (_, _, _) async {},
    markPaidReceipts: (_, ids) async => receipts ? ids : const {},
    loadOverdue: overdue == null ? null : (_) async => overdue,
    loadIsNew: isNew,
    loadRecords: (_, refs, {fetchMissing = false}) async {
      await recordsHeld;
      return {
        for (final r in refs)
          if (records['${r.type}:${r.id}'] case final info?)
            '${r.type}:${r.id}': info,
      };
    },
  );
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AssistantController controller, {
  void Function(String, String)? onOpen,
  Formatter? formatter,
}) async {
  await tester.binding.setSurfaceSize(const Size(420, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      home: Scaffold(
        body: AssistantPanel(
          controller: controller,
          formatter: formatter,
          onOpenRecord: onOpen ?? (_, _) {},
          onClose: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Formatter _usd() => Formatter(
  settings: CompanyFormatSettings.fallback,
  currencies: {
    '1': Currency(
      id: '1',
      name: 'US Dollar',
      code: 'USD',
      symbol: r'$',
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

/// Lets the reply's async work (the HTTP mock, the turn's poll) finish,
/// then draws the result.
Future<void> _settleReply(
  WidgetTester tester,
  AssistantController controller,
) async {
  for (var i = 0; i < 50 && controller.conversation.isWorking; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    // Time, too: a turn the fetch didn't bring yet is polled a second later.
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('consent first, then the empty chat', (tester) async {
    final requests = <String>[];
    final controller = _controller(
      const AssistantAvailability(
        available: true,
        consentVersion: 1,
        toolsHash: 'h',
      ),
      (req) async {
        requests.add('${req.method} ${req.url.path}');
        return http.Response('{}', 200);
      },
    );
    await _pump(tester, controller);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Before you turn it on'), findsOneWidget);
    expect(requests, isEmpty, reason: 'nothing leaves before consent');

    await tester.ensureVisible(find.text('Allow and continue'));
    await tester.pump();
    await tester.tap(find.text('Allow and continue'));
    await tester.pumpAndSettle();

    expect(requests, ['POST /api/v1/assistant/consent']);
    expect(find.text('Ask, check or get things done'), findsOneWidget);
  });

  testWidgets('a starter question streams an answer with result rows', (
    tester,
  ) async {
    final turns = [
      _turn(text: 'Checking. ', tool: 'find_invoices'),
      _turn(text: 'Two are overdue: [[results:r1]]'),
    ];
    final controller = _controller(_agreed, (req) async {
      if (req.url.path == '/api/v1/assistant/messages') {
        return http.Response(_sse(turns.removeAt(0)), 200);
      }
      return http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'result': {
            'structuredContent': {
              'status': 200,
              'body': {
                'data': [
                  {'id': 'A', 'number': '0042', 'client_id': 'c1'},
                  {'id': 'B', 'number': '0039', 'client_id': 'c1'},
                ],
                'meta': {
                  'pagination': {'total': 2, 'current_page': 1},
                },
              },
            },
          },
        }),
        200,
      );
    });
    final opened = <String>[];
    await _pump(
      tester,
      controller,
      onOpen: (path, id) => opened.add('$path/$id'),
    );

    await tester.tap(find.text('Which invoices are overdue, and by how much?'));
    await _settleReply(tester, controller);

    expect(
      find.text('Which invoices are overdue, and by how much?'),
      findsOneWidget,
    );
    expect(find.text('Read 2 invoices'), findsOneWidget);
    expect(find.textContaining('Two are overdue'), findsOneWidget);
    expect(find.textContaining('0042', findRichText: true), findsOneWidget);
    expect(find.textContaining('0039', findRichText: true), findsOneWidget);

    await tester.tap(find.textContaining('0042', findRichText: true));
    expect(opened, ['invoices/A']);
  });

  String mcp(List<Map<String, Object?>> rows) => jsonEncode({
    'jsonrpc': '2.0',
    'id': 1,
    'result': {
      'structuredContent': {
        'status': 200,
        'body': {
          'data': rows,
          'meta': {
            'pagination': {'total': rows.length, 'current_page': 1},
          },
        },
      },
    },
  });

  testWidgets('a reply offers the next step, which is sent as the user\'s own '
      'message', (tester) async {
    final sent = <String>[];
    final turns = [
      _turn(tool: 'find_invoices'),
      _turn(text: 'Two are overdue: [[results:r1]]'),
      _turn(text: 'Which of them?'),
    ];
    final controller = _controller(_agreed, writes: true, (req) async {
      if (req.url.path == '/api/v1/assistant/messages') {
        sent.add(req.body);
        return http.Response(_sse(turns.removeAt(0)), 200);
      }
      return http.Response(
        mcp([
          for (final id in ['A', 'B'])
            {
              'id': id,
              'number': id,
              'client_id': 'c1',
              'status_id': '2',
              'due_date': '2020-01-01',
              'balance': '10',
            },
        ]),
        200,
      );
    });
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'What is overdue?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);

    await tester.tap(find.text('Draft reminders for these 2'));
    await _settleReply(tester, controller);

    expect(sent.last, contains('Send reminders for these 2'));
    // Said now; the chip went with the reply it was under.
    expect(find.byType(AssistantChip), findsNothing);
    expect(find.text('Send reminders for these 2'), findsOneWidget);
  });

  testWidgets('where e-invoices are filed, it offers no reminder the card '
      'would skip', (tester) async {
    final turns = [
      _turn(tool: 'find_invoices'),
      _turn(text: 'Two are overdue: [[results:r1]]'),
    ];
    final controller = _controller(
      _agreed,
      writes: true,
      filesEInvoices: true,
      overdue: [
        AssistantOverdueTotal(
          currencyId: '',
          count: 2,
          total: Decimal.fromInt(20),
        ),
      ],
      (req) async => req.url.path == '/api/v1/assistant/messages'
          ? http.Response(_sse(turns.removeAt(0)), 200)
          : http.Response(
              mcp([
                for (final id in ['A', 'B'])
                  {
                    'id': id,
                    'number': id,
                    'client_id': 'c1',
                    'status_id': '2',
                    'due_date': '2020-01-01',
                    'balance': '10',
                  },
              ]),
              200,
            ),
    );
    await _pump(tester, controller, formatter: _usd());
    expect(find.textContaining('Which ones?'), findsOneWidget);
    expect(find.textContaining('Chase them?'), findsNothing);

    await tester.enterText(find.byType(TextField), 'What is overdue?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    expect(find.textContaining('Two are overdue'), findsOneWidget);
    expect(find.byType(AssistantChip), findsNothing);
  });

  testWidgets('a company switch brings the other company\'s own starters', (
    tester,
  ) async {
    final sessions = ValueNotifier<AuthSession?>(null);
    final controller = _controller(
      _agreed,
      (_) async => http.Response('{}', 200),
      sessions: sessions,
      overdue: [
        AssistantOverdueTotal(
          currencyId: '',
          count: 3,
          total: Decimal.parse('9840'),
        ),
      ],
    );
    await _pump(tester, controller, formatter: _usd());
    expect(find.textContaining('3 invoices overdue'), findsOneWidget);

    sessions.value = _session(_agreed, companyId: 'co2');
    await tester.pumpAndSettle();
    expect(find.textContaining('3 invoices overdue'), findsOneWidget);
  });

  testWidgets('a name still being read is neither read aloud nor copied', (
    tester,
  ) async {
    final announced = <String>[];
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler(SystemChannels.accessibility, (
      message,
    ) async {
      final data = (message as Map)['data'] as Map;
      if (data['message'] case final String m) announced.add(m);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add('${(call.arguments as Map)['text']}');
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      );
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    final controller = _controller(
      _agreed,
      (_) async => http.Response(
        _sse(_turn(text: 'It is [[invoice:A1|0042]], for [[client:c9]].')),
        200,
      ),
      firstFetchEmpty: true,
      recordsHeld: Completer<void>().future,
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'Which one?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await _settleReply(tester, controller);
    expect(controller.conversation.recordLabel('client', 'c9'), '…');

    await tester.tap(find.byTooltip('Copy this reply'));
    await tester.pump();
    const said = 'It is 0042, for this client.';
    expect(announced.first, said);
    expect(copied, [said]);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('the composer stays open while a reply is written: sending stops '
      'it', (tester) async {
    final sent = <String>[];
    final controller = _controller(_agreed, (req) async {
      sent.add(req.body);
      return http.Response(_sse(_turn(text: 'Answer ${sent.length}.')), 200);
    }, firstFetchEmpty: true);
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'One?');
    await tester.pump();
    expect(find.text('Sending stops this reply.'), findsNothing);
    await tester.tap(find.byTooltip('Send'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    // Written: Stop, and Send beside it once there is something to send.
    expect(controller.conversation.isStreaming, isTrue);
    expect(find.byTooltip('Stop'), findsOneWidget);
    expect(find.byTooltip('Send'), findsNothing);
    final field = tester.state(find.byType(EditableText));
    await tester.enterText(find.byType(TextField), 'Two?');
    await tester.pump();
    expect(find.byTooltip('Stop'), findsOneWidget);
    expect(find.text('Sending stops this reply.'), findsOneWidget);
    // The field it is typed in is the same one throughout.
    expect(tester.state(find.byType(EditableText)), same(field));

    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await _settleReply(tester, controller);
    expect(sent, hasLength(2));
    expect(sent.last, contains('Two?'));
    expect(sent.last, isNot(contains('One?')));
    expect(find.text('Stopped.'), findsOneWidget);
    expect(find.textContaining('Answer 2.'), findsOneWidget);
    expect(find.text('Sending stops this reply.'), findsNothing);
  });

  testWidgets('a reply running elsewhere can be stopped from its notice', (
    tester,
  ) async {
    final seen = <String>[];
    var busy = true;
    final controller = _controller(_agreed, (req) async {
      seen.add('${req.method} ${req.url.path}');
      if (req.method == 'DELETE') {
        busy = false;
        return http.Response('{"status":"stopped"}', 200);
      }
      return busy
          ? http.Response(
              '{"error_type":"message_in_progress","message_id":"m9"}',
              409,
            )
          : http.Response(_sse(_turn(text: 'Here it is.')), 200);
    });
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'One?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    expect(find.text('Another reply is still running.'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);

    await tester.tap(find.text('Stop it and send'));
    await _settleReply(tester, controller);
    expect(seen, [
      'POST /api/v1/assistant/messages',
      'DELETE /api/v1/assistant/messages/m9',
      'POST /api/v1/assistant/messages',
    ]);
    expect(find.textContaining('Here it is.'), findsOneWidget);
  });

  testWidgets('the empty chat leads with what is overdue', (tester) async {
    final sent = <String>[];
    final controller = _controller(
      _agreed,
      (req) async {
        if (req.url.path == '/api/v1/assistant/messages') sent.add(req.body);
        return http.Response(_sse(_turn(text: 'Three.')), 200);
      },
      writes: true,
      overdue: [
        AssistantOverdueTotal(
          currencyId: '',
          count: 3,
          total: Decimal.parse('9840'),
        ),
      ],
    );
    await _pump(tester, controller, formatter: _usd());
    const said = '3 invoices overdue · \$9,840.00. Which ones?';
    final starter = find.text(said);
    expect(starter, findsOneWidget);
    expect(find.text('Create an invoice for…'), findsOneWidget);

    await tester.tap(starter);
    await _settleReply(tester, controller);
    // Their own bubble says what they tapped.
    expect(find.text(said), findsOneWidget);
    expect(sent.single, contains('3 invoices overdue'));
  });

  testWidgets('a new account is offered what works without invoices', (
    tester,
  ) async {
    Future<void> open(
      Future<bool> Function(String)? isNew, {
      List<AssistantOverdueTotal> overdue = const [],
    }) async {
      await tester.pumpWidget(const SizedBox());
      await _pump(
        tester,
        _controller(
          _agreed,
          (req) async => http.Response('', 500),
          writes: true,
          overdue: overdue,
          isNew: isNew,
        ),
      );
      await tester.pump();
    }

    final others = find.textContaining(RegExp('overdue|owes me|payments came'));
    await open((_) async => true);
    expect(find.text('Create an invoice for…'), findsOneWidget);
    expect(others, findsNothing);
    // Not new, or it can't be told.
    await open((_) async => false);
    expect(others, findsWidgets);
    await open((_) async => throw StateError('offline'));
    expect(others, findsWidgets);
    // Not asked where something is overdue.
    var asked = false;
    await open(
      (_) async => asked = true,
      overdue: [
        AssistantOverdueTotal(
          currencyId: '',
          count: 1,
          total: Decimal.parse('5'),
        ),
      ],
    );
    expect(asked, isFalse);
    expect(others, findsWidgets);
  });

  testWidgets('on an invoice, the chip names it and the starters are its own', (
    tester,
  ) async {
    final sent = <String>[];
    final controller = _controller(
      _agreed,
      (req) async {
        if (req.url.path == '/api/v1/assistant/messages') sent.add(req.body);
        return http.Response(_sse(_turn(text: 'It is.')), 200);
      },
      writes: true,
      records: const {
        'invoice:A1': AssistantRecordInfo(
          label: '0042 · Acme',
          clientName: 'Acme',
          overdue: true,
        ),
      },
    );
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Widget page(_, _) => Scaffold(
      body: AssistantPanel(
        controller: controller,
        formatter: null,
        onOpenRecord: (_, _) {},
        onClose: () {},
      ),
    );
    final router = GoRouter(
      initialLocation: '/invoices/A1',
      routes: [
        GoRoute(path: '/invoices/:id', builder: page),
        GoRoute(path: '/dashboard', builder: page),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Invoice \u20680042 · Acme\u2069'), findsOneWidget);
    expect(find.text('What has Acme paid this year?'), findsOneWidget);
    expect(find.text('Remind Acme about this invoice'), findsOneWidget);
    expect(find.text('Create an invoice for…'), findsNothing);

    await tester.tap(find.text('Explain this invoice'));
    await _settleReply(tester, controller);
    expect(sent.single, contains('invoice A1'));

    // Dismissed, the record no longer rides along: the usual starters.
    controller.conversation.newChat();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Explain this invoice'), findsNothing);
    expect(find.text('Create an invoice for…'), findsOneWidget);
  });

  group('"Ask about this"', () {
    Future<(AssistantController, GoRouter, List<String>)> ask(
      WidgetTester tester, {
      String at = '/invoices',
    }) async {
      final sent = <String>[];
      final controller = _controller(
        const AssistantAvailability(
          available: true,
          consentVersion: 1,
          consentedVersion: 1,
          toolsHash: 'h',
          tools: ['explain_invoice', 'late_payers'],
        ),
        (req) async {
          if (req.url.path == '/api/v1/assistant/messages') sent.add(req.body);
          return http.Response(_sse(_turn(text: 'It is.')), 200);
        },
        records: const {
          'invoice:A1': AssistantRecordInfo(
            label: '0042 · Acme',
            clientName: 'Acme',
          ),
          'client:C1': AssistantRecordInfo(label: 'Beta', clientName: 'Beta'),
        },
      );
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = GoRouter(
        initialLocation: at,
        routes: [
          for (final path in ['/invoices', '/invoices/:id', '/clients/:id'])
            GoRoute(path: path, builder: (_, _) => const SizedBox()),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          routerConfig: router,
          // Beside the pages, as docked: it outlives them.
          builder: (context, child) => InheritedGoRouter(
            goRouter: router,
            child: Overlay.wrap(
              child: Stack(
                children: [
                  child!,
                  Scaffold(
                    body: AssistantPanel(
                      controller: controller,
                      formatter: null,
                      onOpenRecord: (_, _) {},
                      onClose: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controller, router, sent);
    }

    final chip = find.text('Invoice \u20680042 · Acme\u2069');
    const invoice = (type: 'invoice', id: 'A1');

    testWidgets('from a list: its record is named, offered and sent', (
      tester,
    ) async {
      final (controller, _, sent) = await ask(tester);
      expect(chip, findsNothing);
      controller.conversation.attach(invoice);
      await tester.pumpAndSettle();
      expect(chip, findsOneWidget);
      await tester.tap(find.text('Explain this total'));
      await _settleReply(tester, controller);
      expect(sent.single, contains('Explain this total'));
      expect(sent.single, contains('invoice A1'));

      // And what is typed next is about it still.
      await tester.enterText(find.byType(TextField), 'And the tax?');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await _settleReply(tester, controller);
      expect(sent.last, contains('And the tax?'));
      expect('invoice A1'.allMatches(sent.last), hasLength(1));
    });

    testWidgets('in the middle of a conversation, which goes on', (
      tester,
    ) async {
      final (controller, _, sent) = await ask(tester);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await _settleReply(tester, controller);
      expect(find.text('Explain this total'), findsNothing);

      controller.conversation.attach(invoice);
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsOneWidget);
      expect(chip, findsOneWidget);
      await tester.tap(find.text('Explain this total'));
      await _settleReply(tester, controller);
      expect(sent.last, contains('invoice A1'));
      // Said now.
      expect(
        find.widgetWithText(AssistantChip, 'Explain this total'),
        findsNothing,
      );
      expect(chip, findsOneWidget);
    });

    for (final (name, size, keyboard, scale) in const [
      ('a landscape phone', Size(667, 375), 209.0, 1.0),
      ('a phone with text twice the size', Size(360, 640), 300.0, 2.0),
    ]) {
      testWidgets('on $name with its keyboard up, all of it fits or scrolls', (
        tester,
      ) async {
        final (controller, _, _) = await ask(tester);
        await tester.binding.setSurfaceSize(null);
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Hello');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await _settleReply(tester, controller);

        await tester.showKeyboard(find.byType(TextField));
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        controller.conversation.attach(invoice);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // What is being typed is what shows, and the keyboard stays with it.
        expect(
          tester.getRect(find.byTooltip('Send')).bottom,
          lessThanOrEqualTo(size.height - keyboard),
        );
        expect(tester.testTextInput.hasAnyClients, isTrue);
        // The rest is a scroll away.
        await tester.ensureVisible(find.text('Explain this total'));
        await tester.pumpAndSettle();
        expect(find.text('Explain this total').hitTestable(), findsOneWidget);
      });
    }

    testWidgets('its chip taken away, it goes with nothing', (tester) async {
      final (controller, _, sent) = await ask(tester, at: '/clients/C1');
      controller.conversation.attach(invoice, over: (type: 'client', id: 'C1'));
      await tester.pumpAndSettle();
      expect(chip, findsOneWidget);
      await tester.tap(find.byTooltip('Remove'));
      await tester.pumpAndSettle();
      // Nor the one it was in front of.
      expect(find.byType(InputChip), findsNothing);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await _settleReply(tester, controller);
      expect(sent.single, isNot(contains('invoice A1')));

      // Asked about again, it is back.
      controller.conversation.attach(invoice, over: (type: 'client', id: 'C1'));
      await tester.pumpAndSettle();
      expect(chip, findsOneWidget);
    });

    testWidgets('on to another record, that is the one; a list is none', (
      tester,
    ) async {
      final (controller, router, _) = await ask(tester, at: '/clients/C1');
      // From a list on that client's page: the invoice, not the client.
      controller.conversation.attach(invoice, over: (type: 'client', id: 'C1'));
      await tester.pumpAndSettle();
      expect(chip, findsOneWidget);
      router.go('/invoices');
      await tester.pumpAndSettle();
      expect(chip, findsOneWidget);
      router.go('/clients/C2');
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
      expect(controller.conversation.attached, isNull);
    });

    testWidgets('the start of a new chat is about nothing', (tester) async {
      final (controller, _, _) = await ask(tester);
      controller.conversation.attach(invoice);
      await tester.pumpAndSettle();
      controller.conversation.newChat();
      await tester.pumpAndSettle();
      expect(chip, findsNothing);
    });
  });

  testWidgets('a plan without it still says what it can do', (tester) async {
    final controller = _controller(
      const AssistantAvailability(
        available: false,
        reason: AssistantUnavailableReason.plan,
        consentVersion: 1,
        toolsHash: 'h',
      ),
      (req) async => http.Response('{}', 200),
    );
    await _pump(tester, controller);
    await tester.tap(find.text('What can the assistant do?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('About your invoices'), findsOneWidget);
  });

  testWidgets('a server refusal shows its notice', (tester) async {
    final controller = _controller(
      _agreed,
      (_) async =>
          http.Response('{"error_type":"budget_exhausted","message":"x"}', 429),
    );
    await _pump(tester, controller);

    await tester.enterText(find.byType(TextField), 'How much am I owed?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);

    expect(
      find.textContaining("You've used today's assistant allowance"),
      findsOneWidget,
    );
  });

  testWidgets('a chat whose history is refused offers a new one', (
    tester,
  ) async {
    final controller = _controller(
      _agreed,
      (_) async =>
          http.Response('{"error_type":"invalid_request","message":"x"}', 422),
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'How much am I owed?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);

    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('New chat'));
    await tester.pumpAndSettle();
    expect(controller.conversation.items, isEmpty);
    expect(find.text('Ask, check or get things done'), findsOneWidget);
  });

  testWidgets('what an answer offers to say waits while a reply is written '
      'and while a change waits, like the chips', (tester) async {
    var messages = 0;
    final controller = _controller(_agreed, writes: true, (req) async {
      if (!req.url.path.endsWith('/assistant/messages')) {
        return http.Response('{}', 500);
      }
      messages++;
      return http.Response(
        _sse(
          messages == 1
              ? _turn(text: 'Here is what is on its way.')
              : _turn(
                  tool: 'mark_invoices_paid',
                  input: {
                    'invoice_ids': ['A1'],
                  },
                ),
        ),
        200,
      );
    }, firstFetchEmpty: true);
    await _pump(tester, controller);

    Future<void> say(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
    }

    await say('When will I be paid?');
    await _settleReply(tester, controller);
    (controller.conversation.items.last as AssistantReplyItem).addResult(
      AssistantResultProjector(clientLookup: (_) => null).projectAnswer(
        AssistantCashflowAnswer(
          spans: {AssistantCashflowSpan.byNow: (amount: Decimal.one, count: 1)},
          until: const Date(2027, 3, 6),
          recurring: (amount: Decimal.zero, count: 0),
          quotes: (amount: Decimal.zero, count: 0),
          expenses: (amount: Decimal.zero, count: 0),
          currencyId: '1',
        ),
      ),
      tool: 'cashflow_outlook',
    );
    controller.conversation.cardChanged();
    await tester.pumpAndSettle();
    final button = find.text('Which invoices are overdue, and by how much?');
    bool taps() =>
        tester
            .widget<InkWell>(
              find.ancestor(of: button, matching: find.byType(InkWell)).first,
            )
            .onTap !=
        null;
    expect(taps(), isTrue);

    // It stays where it is, and waits.
    await say('Mark A1 paid');
    expect(controller.conversation.isWorking, isTrue);
    expect(taps(), isFalse);

    await _settleReply(tester, controller);
    expect(controller.conversation.hasWaitingChange, isTrue);
    expect(taps(), isFalse);

    await controller.conversation.decline(
      controller.conversation.latestWaitingCard!,
    );
    await tester.pumpAndSettle();
    expect(taps(), isTrue);
  });

  testWidgets('scrolled up, the chat offers the way back to the latest', (
    tester,
  ) async {
    final long = [for (var i = 0; i < 60; i++) 'Line $i.'].join('\n\n');
    final controller = _controller(
      _agreed,
      (_) async => http.Response(
        _sse(_turn(text: long)),
        200,
        headers: {'content-type': 'text/event-stream'},
      ),
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'Tell me a lot');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    // It opens at its start (assistant_following_test.dart).
    await tester.tap(find.byTooltip('Jump to latest'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Jump to latest'), findsNothing);

    // Reversed: dragging down moves toward the older messages.
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Jump to latest'), findsOneWidget);

    await tester.tap(find.byTooltip('Jump to latest'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Jump to latest'), findsNothing);
  });

  testWidgets('a short chat starts at the top, and its question stays in view '
      'as it fills', (tester) async {
    final controller = _controller(
      _agreed,
      (_) async => http.Response(
        _sse(_turn(text: 'Hello.')),
        200,
        headers: {'content-type': 'text/event-stream'},
      ),
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'Hi');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    final header = tester.getBottomLeft(find.byType(Divider).first).dy;
    final hi = find.text('Hi');
    expect(tester.getTopLeft(hi).dy - header, inInclusiveRange(0, 60));

    final reply = controller.conversation.items.last as AssistantReplyItem;
    reply.text.write('\n\nMore.' * 60);
    controller.conversation.cardChanged();
    await tester.pump();
    await tester.pump();
    expect(tester.getTopLeft(hi).dy - header, inInclusiveRange(0, 60));
    expect(find.byTooltip('Jump to latest'), findsOneWidget);
  });

  testWidgets('a line typed is as big as the chat\'s, and level with Send', (
    tester,
  ) async {
    final controller = _controller(
      _agreed,
      (_) async => http.Response('', 200),
    );
    await _pump(tester, controller);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).style.fontSize,
      16,
    );
    expect(
      tester.getCenter(find.byType(EditableText)).dy,
      moreOrLessEquals(
        tester.getCenter(find.byIcon(Icons.arrow_upward)).dy,
        epsilon: 1,
      ),
    );
  });

  testWidgets('scrolled up to read, the text stays put while the newest '
      'reply grows', (tester) async {
    final long = [for (var i = 0; i < 60; i++) 'Line $i.'].join('\n\n');
    final controller = _controller(
      _agreed,
      (_) async => http.Response(
        _sse(_turn(text: long)),
        200,
        headers: {'content-type': 'text/event-stream'},
      ),
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'Tell me a lot');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);

    // Back up to the question, above the long reply.
    await tester.drag(find.byType(ListView), const Offset(0, 5000));
    await tester.pumpAndSettle();
    final question = find.text('Tell me a lot');
    final before = tester.getTopLeft(question).dy;

    // The newest reply grows (as a streaming one does).
    final reply = controller.conversation.items.last as AssistantReplyItem;
    reply.text.write('\n\nOne more line.\n\nAnd another.');
    controller.conversation.cardChanged();
    await tester.pump();
    await tester.pump();

    expect(
      tester.getTopLeft(question).dy,
      moreOrLessEquals(before, epsilon: 1),
    );
  });

  testWidgets('a reply is announced once, when it is complete, and up in an '
      'empty composer brings the last message back', (tester) async {
    final announced = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      (message) async {
        final data = (message as Map)['data'] as Map;
        if (data['message'] case final String m) announced.add(m);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      ),
    );
    final controller = _controller(
      _agreed,
      (_) async => http.Response(
        _sse(_turn(text: 'Two are overdue.')),
        200,
        headers: {'content-type': 'text/event-stream'},
      ),
      // The reply is still being written at the first frame.
      firstFetchEmpty: true,
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'What is overdue?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    // The reply's row is on screen while it streams.
    await tester.pump();
    expect(announced, isEmpty);
    await _settleReply(tester, controller);
    await tester.pumpAndSettle();

    expect(announced, ['Two are overdue.']);

    // Rebuilding the list announces nothing again.
    controller.conversation.notifyListeners();
    await tester.pumpAndSettle();
    expect(announced, hasLength(1));

    // The next reply is announced too: its row is its own, not the last
    // reply's state reused.
    await tester.enterText(find.byType(TextField), 'And now?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await _settleReply(tester, controller);
    await tester.pumpAndSettle();
    expect(announced, hasLength(2));

    await tester.tap(find.byType(TextField));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'And now?',
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('Cmd/Ctrl+Enter in the composer approves the waiting change; '
      'it never sends the text', (tester) async {
    final sent = <String>[];
    var messages = 0;
    String rpc(Map<String, Object?> body) => jsonEncode({
      'jsonrpc': '2.0',
      'id': 1,
      'result': {
        'isError': false,
        'structuredContent': {'status': 200, 'body': body},
      },
    });
    final invoice = {
      'id': 'A1',
      'number': '0042',
      'client_id': 'c1',
      'status_id': '2',
      'amount': '100',
      'balance': '100',
      'is_deleted': false,
    };
    final controller = _controller(_agreed, writes: true, (req) async {
      final path = req.url.path;
      if (path.endsWith('/assistant/messages')) {
        messages++;
        return http.Response(
          _sse(
            messages == 1
                ? _turn(
                    tool: 'mark_invoices_paid',
                    input: {
                      'invoice_ids': ['A1'],
                    },
                  )
                : _turn(text: 'Done.'),
          ),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      if (path.endsWith('/assistant/writes')) {
        return http.Response('{"write_id":"w1"}', 200);
      }
      if (path.contains('/assistant/writes/')) {
        return http.Response('{"status":"done"}', 200);
      }
      // MCP: a read of the invoice, then the bulk mark paid.
      final call =
          ((jsonDecode(req.body) as Map)['params'] as Map)['arguments'] as Map;
      sent.add('${call['operation']}');
      return http.Response(
        rpc(
          call['operation'] == 'bulk'
              ? {
                  'data': [
                    {...invoice, 'status_id': '4', 'balance': '0'},
                  ],
                }
              : {'data': invoice},
        ),
        200,
      );
    });
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'Mark 0042 paid');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    await tester.pumpAndSettle();
    expect(find.text('Mark paid'), findsWidgets);
    // Seen from outside the panel (the sidebar row's dot), a change waits.
    expect(controller.activity, AssistantActivity.waiting);

    Future<void> chord() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await _settleReply(tester, controller);
      await tester.pumpAndSettle();
    }

    // A follow-up half typed ("no, don't…"), then the chord by habit:
    // neither approved nor sent.
    await tester.enterText(find.byType(TextField), 'and also');
    await chord();
    expect(sent, isNot(contains('bulk')));
    expect(messages, 1);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'and also',
    );

    // From an empty composer the chord approves it.
    await tester.enterText(find.byType(TextField), '');
    await chord();
    expect(sent, contains('bulk'));
    expect(controller.activity, AssistantActivity.idle);
    // Two model turns, both for the change.
    expect(messages, 2);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  for (final (tool, button) in [
    ('email_invoices', 'Send email'),
    ('email_quotes', 'Send email'),
    // Emailing a receipt as it marks it paid.
    ('mark_invoices_paid', 'Mark paid'),
  ]) {
    testWidgets('Cmd/Ctrl+Enter in the composer never approves what emails a '
        'client: $tool', (tester) async {
      final sent = <String>[];
      final controller = _controller(_agreed, writes: true, receipts: true, (
        req,
      ) async {
        if (req.url.path.endsWith('/assistant/messages')) {
          return http.Response(
            _sse(
              _turn(
                tool: tool,
                input: {
                  tool.contains('quotes') ? 'quote_ids' : 'invoice_ids': ['A1'],
                },
              ),
            ),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        // An approved change is logged before it is made.
        if (req.url.path.contains('/assistant/writes')) {
          sent.add('approved');
          return http.Response('{"write_id":"w1"}', 200);
        }
        // MCP: the invoice and its client's contacts.
        final params = (jsonDecode(req.body) as Map)['params'] as Map;
        final call = params['arguments'] as Map;
        sent.add('${call['operation']}');
        return http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'result': {
              'isError': false,
              'structuredContent': {
                'status': 200,
                'body': {
                  'data': '${params['name']}'.contains('client')
                      ? {
                          'id': 'c1',
                          'contacts': [
                            {'id': 'k1', 'email': 'jane@acme.com'},
                          ],
                        }
                      : {
                          'id': 'A1',
                          'number': '0042',
                          'client_id': 'c1',
                          'status_id': '2',
                          'amount': '100',
                          'balance': '100',
                          'is_deleted': false,
                          'invitations': [
                            {'client_contact_id': 'k1'},
                          ],
                        },
                },
              },
            },
          }),
          200,
        );
      });
      await _pump(tester, controller);
      await tester.enterText(find.byType(TextField), 'Email 0042');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await _settleReply(tester, controller);
      await tester.pumpAndSettle();
      // Read, and its own button would send it.
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, button))
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.byType(TextField));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await _settleReply(tester, controller);
      expect(sent, isNot(contains('approved')));
      expect(sent, isNot(contains('bulk')));
      expect(controller.activity, AssistantActivity.waiting);
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
  }

  testWidgets('with changes on, the empty chat says so and its create '
      'starter is filled in for the user to finish, never sent', (
    tester,
  ) async {
    var messages = 0;
    final controller = _controller(_agreed, writes: true, (req) async {
      if (req.url.path.endsWith('/assistant/messages')) messages++;
      return http.Response('{}', 200);
    });
    await _pump(tester, controller);

    expect(
      find.text(
        'I can look things up and prepare changes. Nothing changes until '
        'you approve it.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Create an invoice for…'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Create an invoice for ',
    );
    expect(messages, 0);
  });

  testWidgets('read-only, the empty chat offers no change and What can it '
      'do? says only what it reads', (tester) async {
    final controller = _controller(
      _agreed,
      (req) async => http.Response('{}', 200),
    );
    await _pump(tester, controller);
    expect(find.text('Create an invoice for…'), findsNothing);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('What can the assistant do?'));
    await tester.pumpAndSettle();

    expect(find.textContaining('About your invoices'), findsOneWidget);
    expect(find.textContaining('Invoices: create'), findsNothing);
    expect(find.textContaining('Payments: enter them'), findsNothing);
    // This server names no tools: an older one, which finds no settings.
    expect(find.text('Where any setting or screen is.'), findsNothing);
    expect(find.textContaining('Delete, refund'), findsOneWidget);
  });

  test('the panel docks from 1424 px and floats as a sheet below; closed or '
      'on the phone page there is none', () {
    final controller = _controller(
      _agreed,
      (req) async => http.Response('{}', 200),
    );
    expect(assistantPanelMode(controller, 1440), isNull);

    controller.open();
    expect(assistantPanelMode(controller, 1440), AssistantPanelMode.docked);
    expect(assistantPanelMode(controller, 1424), AssistantPanelMode.docked);
    expect(assistantPanelMode(controller, 1423), AssistantPanelMode.sheet);
    expect(assistantPanelMode(controller, 1280), AssistantPanelMode.sheet);
    expect(assistantPanelMode(controller, 900), AssistantPanelMode.sheet);
    expect(assistantPanelMode(null, 1440), isNull);

    controller.close();
    expect(assistantPanelMode(controller, 1440), isNull);
  });

  testWidgets('right to left at twice the text size on a narrow phone, the '
      'empty chat and its menu lay out without overflowing', (tester) async {
    final controller = _controller(
      _agreed,
      writes: true,
      (req) async => http.Response('{}', 200),
    );
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: child!,
          ),
        ),
        home: Scaffold(
          body: AssistantPanel(
            controller: controller,
            formatter: null,
            onOpenRecord: (_, _) {},
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Create an invoice for…'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('What can the assistant do?'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Invoices: create'), findsOneWidget);
    expect(find.textContaining('convert to invoices'), findsOneWidget);
    expect(find.textContaining('Payments: enter them'), findsOneWidget);
  });
}
