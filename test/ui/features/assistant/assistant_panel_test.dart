import 'package:flutter/services.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';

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
}) {
  final session = ValueNotifier<AuthSession?>(_session(availability));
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
      httpClient: MockClient(handler),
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
    deviceChecks: (_, _) async =>
        const AssistantDeviceChecks(filesEInvoices: false, isVerifactu: false),
    refreshAfterWrite: (_, _) async {},
  );
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AssistantController controller, {
  void Function(String, String)? onOpen,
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
          formatter: null,
          onOpenRecord: onOpen ?? (_, _) {},
          onClose: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Lets the reply's real async work (the HTTP mock, the stream's idle timer)
/// finish, then draws the result.
Future<void> _settleReply(
  WidgetTester tester,
  AssistantController controller,
) async {
  for (var i = 0; i < 50 && controller.conversation.isWorking; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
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

    expect(find.text('Use the AI assistant?'), findsOneWidget);
    expect(requests, isEmpty, reason: 'nothing leaves before consent');

    await tester.tap(find.text('Allow and continue'));
    await tester.pumpAndSettle();

    expect(requests, ['POST /api/v1/assistant/consent']);
    expect(
      find.text('Ask about your invoices, clients and payments'),
      findsOneWidget,
    );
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

  testWidgets('a server refusal shows its notice', (tester) async {
    final controller = _controller(
      _agreed,
      (_) async =>
          http.Response('{"error_type":"budget_exhausted","message":"x"}', 429),
    );
    await _pump(tester, controller);

    await tester.enterText(find.byType(TextField), 'How much am I owed?');
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);

    expect(
      find.textContaining("You've used today's assistant allowance"),
      findsOneWidget,
    );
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
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    expect(find.text('Jump to latest'), findsNothing);

    // Reversed: dragging down moves toward the older messages.
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('Jump to latest'), findsOneWidget);

    await tester.tap(find.text('Jump to latest'));
    await tester.pumpAndSettle();
    expect(find.text('Jump to latest'), findsNothing);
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
    );
    await _pump(tester, controller);
    await tester.enterText(find.byType(TextField), 'What is overdue?');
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
    await tester.tap(find.byTooltip('Send'));
    await _settleReply(tester, controller);
    await tester.pumpAndSettle();
    expect(find.text('Mark paid'), findsWidgets);

    // A follow-up half typed, then the chord.
    await tester.enterText(find.byType(TextField), 'and also');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await _settleReply(tester, controller);
    await tester.pumpAndSettle();

    expect(sent, contains('bulk'));
    // The typed text was not sent: two model turns, both for the change.
    expect(messages, 2);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'and also',
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
}
