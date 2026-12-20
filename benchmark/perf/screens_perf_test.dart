// Screens — the frame work of opening, scrolling and resizing real screens,
// mounted over the real `Services` graph and an in-memory database.
//
// What a widget test can time is build + layout + paint *recording*, in a
// debug (JIT, asserts on) build; rasterising is not part of it. So read these
// as "how much Dart work a frame does", which is what a code change moves.
//
// The AI assistant's panel is the exception: it needs no `Services`, only its
// controller over a mocked HTTP client, the way its widget tests build it.
//
// docs/performance-tracking.md. Run through `dart tools/perf/main.dart run`.

import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart'
    show emptyPayment;
import 'package:admin/ui/core/detail/standing_card.dart';
import 'package:admin/ui/features/clients/views/client_detail_screen.dart';
import 'package:admin/ui/features/clients/widgets/client_list_tile.dart';
import 'package:admin/ui/features/invoices/views/invoice_edit_screen.dart';
import 'package:admin/ui/features/invoices/views/invoice_list_screen.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_list_tile.dart';
import 'package:admin/ui/features/payments/views/payment_edit_screen.dart';

import '../../test/_assistant_turn_harness.dart';
import '../../test/_localization_helper.dart';
import '../../test/_support/record_screen_harness.dart' show seedUsd;
import '../../test/ui/features/shell/_shell_test_helpers.dart';
import '../workloads.dart';
import '_perf.dart';

const _co = 'co1';
const _wide = Size(1440, 1000);

/// A phone in portrait — `flutter_test` reports Android, so touch layout too.
const _phone = Size(390, 844);

/// The mounted app around one screen, and the waits a sample needs.
class _Screen {
  _Screen(this.tester, this.fixture);

  final WidgetTester tester;
  final ShellFixture fixture;

  Services get services => fixture.services;

  Widget app(Widget screen) => Provider<Services>.value(
    value: services,
    child: MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: screen,
    ),
  );

  /// Lets Drift (real async) answer, untimed.
  Future<void> settleData() => tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 5)),
  );

  /// Pumps — timing only the frames — until [finder] matches.
  ///
  /// The timed frames move no fake time. How many rounds Drift needs before
  /// the rows land varies with the machine; a frame that also advanced the
  /// clock would fire whatever debounce came due inside it, and the figure
  /// would jump with the round count. With the clock still, an extra round is
  /// one idle frame, and the timers fire in [unmount], untimed.
  Future<void> openUntil(PerfTimer timer, Widget screen, Finder finder) async {
    await timer.time(() => tester.pumpWidget(app(screen)));
    for (var i = 0; i < 200; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await settleData();
      await timer.time(() => tester.pump());
    }
    fail('the screen never showed $finder');
  }

  Future<void> unmount() async {
    await tester.pumpWidget(const SizedBox.shrink());
    // Let the debounce timers a list arms on dispose fire, untimed — and a
    // toast's (6 s), which outlives the screen on the global host.
    await tester.pump(const Duration(seconds: 10));
  }

  Future<void> dispose() async {
    await unmount();
    await tester.runAsync(
      () => fixture.dispose().timeout(const Duration(seconds: 30)),
    );
  }
}

Future<_Screen> _mount(
  WidgetTester tester, {
  Size size = _wide,
  Future<void> Function(Services services) seed = _seed,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late ShellFixture fixture;
  await tester.runAsync(() async {
    fixture = await buildFixture(
      companies: const [FakeCompany(id: _co, name: 'Acme Ltd')],
      currentCompanyId: _co,
      closeStreamsSynchronously: true,
    );
    await seedUsd(fixture.services, companyId: _co);
    await seed(fixture.services);
  });
  return _current = _Screen(tester, fixture);
}

/// The screen [_mount] built for the benchmark now running — null once
/// released, so a benchmark whose setUp threw does not tear down the one
/// before it and bury its own error under that one's.
_Screen? _current;

Future<void> _release(WidgetTester tester) async {
  final screen = _current;
  _current = null;
  await screen?.dispose();
}

/// The invoice the editor benchmarks open: 50 lines.
const _bigInvoiceId = 'inv_9000';

/// 600 invoices across 200 clients, plus one 50-line invoice, written the way
/// a sync writes them.
Future<void> _seed(Services services) async {
  await services.invoices.applyUpdateResponse(
    companyId: _co,
    serverResponse: InvoiceApi.fromJson(invoiceJson(9000, lines: 50)),
  );
  for (var i = 0; i < 200; i++) {
    await services.clients.applyUpdateResponse(
      companyId: _co,
      serverResponse: ClientApi.fromJson(clientJson(i)),
    );
  }
  for (var i = 0; i < 600; i++) {
    await services.invoices.applyUpdateResponse(
      companyId: _co,
      serverResponse: InvoiceApi.fromJson(invoiceJson(i)),
    );
  }
}

/// The account behind the payment-editor benchmarks: 5,000 clients and
/// 10,000 invoices (two a client, every status), stored the way a `/refresh`
/// delta stores them — the size of the slow-laptop report that asked for
/// these (applying a payment slower than in v1).
const _payClients = 5000;
const _payInvoices = 10000;

Future<void> _seedPayments(Services services) async {
  const chunk = 500;
  for (var start = 0; start < _payClients; start += chunk) {
    await services.clients.applyRefreshDelta(
      companyId: _co,
      bundle: [
        for (var i = start; i < start + chunk; i++)
          ClientApi.fromJson(clientJson(i)),
      ],
    );
  }
  for (var start = 0; start < _payInvoices; start += chunk) {
    await services.invoices.applyRefreshDelta(
      companyId: _co,
      bundle: [
        for (var i = start; i < start + chunk; i++)
          InvoiceApi.fromJson(invoiceJson(i, lines: 3, clients: _payClients)),
      ],
    );
  }
  // A benchmark that measures nothing must fail: the rows really landed.
  final clients = await services.db
      .customSelect('SELECT COUNT(*) AS n FROM clients')
      .getSingle();
  final invoices = await services.db
      .customSelect('SELECT COUNT(*) AS n FROM invoices')
      .getSingle();
  expect(clients.read<int>('n'), _payClients);
  expect(invoices.read<int>('n'), _payInvoices);
}

/// The whole app's shell — the real router, sidebar and every branch — over
/// the large account [_seedPayments] stores, mounted the way `main.dart`
/// mounts it. What a user moving around a big account waits on: a branch
/// switch, a record opening in the list's side pane.
class _Shell {
  _Shell(this.screen, this.router, this.history);

  final _Screen screen;
  final GoRouter router;
  final NavHistoryController history;

  WidgetTester get tester => screen.tester;

  /// Pumps — timing only the frames — until [finder] matches on stage
  /// (`find` skips offstage widgets, so a hidden branch's rows never count).
  Future<void> until(PerfTimer timer, Finder finder) async {
    for (var i = 0; i < 200; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await screen.settleData();
      await timer.time(() => tester.pump());
    }
    fail('the shell never showed $finder');
  }

  /// Lets a navigation finish and its data land, untimed.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await screen.settleData();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> dispose() async {
    await screen.unmount();
    router.dispose();
    history.dispose();
  }
}

_Shell? _shell;

Future<_Shell> _mountShell(WidgetTester tester, String location) async {
  final screen = await _mount(tester, seed: _seedPayments);
  final services = screen.services;
  final router = buildRouter(
    isAuthenticated: () => true,
    postLoginRoute: () => location,
    refreshListenable: ValueNotifier<int>(0),
    registry: services.entityRegistry,
    initialLocation: location,
  );
  final history = NavHistoryController.fromRouter(
    router: router,
    session: services.auth.session,
  );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<Services>.value(value: services),
        ChangeNotifierProvider<NavHistoryController>.value(value: history),
      ],
      child: MaterialApp.router(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
      ),
    ),
  );
  return _shell = _Shell(screen, router, history);
}

Future<void> _releaseShell(WidgetTester tester) async {
  final shell = _shell;
  _shell = null;
  await shell?.dispose();
  await _release(tester);
}

/// One keystroke in a mounted form's [field], and everything it sets off —
/// the frame, and any Drift reads it starts (real async, so given a few turns
/// of the event loop inside the timing: a stream a rebuild re-created queries
/// and decodes there, and that is the cost being measured).
Future<void> _typeAndSettle(
  WidgetTester tester,
  PerfTimer timer,
  Finder field,
  String text,
) => timer.time(() async {
  await tester.enterText(field, text);
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
});

/// The AI assistant's panel over a mocked server, built as
/// `test/ui/features/assistant/assistant_panel_test.dart` builds it: the
/// controller's real loop, transcript, projector and view model, an
/// `ApiClient` whose HTTP client answers the model's turns from [_turns] and
/// every MCP read with five invoices. `assistantTurnClient` turns each
/// scripted SSE turn into the server's real delivery (a 202 ticket, then the
/// reply fetched), as the panel tests do.
class _AssistantChat {
  _AssistantChat() {
    final session = ValueNotifier<AuthSession?>(_assistantSession);
    controller = AssistantController(
      session: session,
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
        httpClient: assistantTurnClient(_answer),
      ),
      loadClients: (_, ids) async => {
        for (final id in ids)
          id: AssistantClientInfo(
            name: 'Pinecrest Hotels $id',
            currencyId: '1',
          ),
      },
      saveAvailability: (_, _) async {},
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
      writesEnabled: ValueNotifier(false),
      deviceChecks: (_, _, _) async => const AssistantDeviceChecks(
        filesEInvoices: false,
        isVerifactu: false,
      ),
      refreshAfterWrite: (_, _, _) async {},
    );
  }

  late final AssistantController controller;

  /// The model's next turns, as SSE bodies, oldest first.
  final List<String> _turns = [];

  /// Tool calls answered so far: the projector names each result `r<n>`.
  int _results = 0;

  Future<http.Response> _answer(http.Request req) async {
    // UTF-8 bodies: the invoices' notes carry an em dash, which the
    // `http.Response` string constructor's latin1 default cannot encode.
    if (req.url.path.endsWith('/assistant/messages')) {
      return http.Response.bytes(
        utf8.encode(_turns.removeAt(0)),
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    }
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'result': {
            'isError': false,
            'structuredContent': {
              'status': 200,
              'body': {
                'data': [
                  for (var i = 0; i < 5; i++)
                    {
                      ...invoiceJson(i + _results * 5, clients: 3),
                      'documents': const <Object?>[],
                    },
                ],
                'meta': {
                  'pagination': {'total': 5, 'current_page': 1},
                },
              },
            },
          },
        }),
      ),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Widget app() => MaterialApp(
    theme: buildInTheme(InTheme.light),
    localizationsDelegates: kTestLocalizationsDelegates,
    supportedLocales: kTestSupportedLocales,
    home: Scaffold(
      body: AssistantPanel(
        controller: controller,
        formatter: null,
        onOpenRecord: (_, _) {},
        onClose: () {},
      ),
    ),
  );

  /// Asks question [n] and draws the answer. Every third answer in the
  /// history ([withTool]) looks invoices up first and shows them as result
  /// rows; the timed ones are a plain answer — two paragraphs, a list, money,
  /// dates and record chips.
  ///
  /// Only the frames that have something new to draw are timed: the question
  /// and its empty reply appearing, then the answer — the mock hands over a
  /// turn's whole stream at once, so a plain answer lands in one frame, with
  /// every delta applied and the reply finished. How many event-loop turns
  /// the mocked reply takes varies with the machine; a round where the
  /// conversation did not change pumps untimed, so the figure does not move
  /// with the round count. The rows' fade-ins settle afterwards, untimed.
  Future<void> ask(
    WidgetTester tester,
    PerfTimer timer,
    int n, {
    bool withTool = false,
  }) async {
    if (withTool) {
      _turns
        ..add(_assistantSse(text: 'Let me look those up. ', tool: true))
        ..add(
          _assistantSse(
            text:
                'Five invoices are open for this client: '
                '[[results:r${++_results}]]\n\n${_assistantAnswer(n)}',
          ),
        );
    } else {
      _turns.add(_assistantSse(text: _assistantAnswer(n)));
    }
    final vm = controller.conversation;
    var changed = false;
    void mark() => changed = true;
    vm.addListener(mark);
    try {
      unawaited(
        vm.send('Question $n: which invoices are overdue, and by how much?'),
      );
      await timer.time(() => tester.pump());
      changed = false;
      for (var i = 0; i < 200 && (vm.isWorking || changed); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        if (changed) {
          changed = false;
          await timer.time(() => tester.pump());
        } else {
          await tester.pump();
        }
      }
    } finally {
      vm.removeListener(mark);
    }
    expect(vm.isWorking, isFalse, reason: 'reply $n never finished');
    expect(_turns, isEmpty, reason: 'reply $n left a model turn unasked');
    await tester.pumpAndSettle();
  }
}

final _assistantSession = AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: 'co1',
  companies: [
    AuthCompany(
      id: 'co1',
      name: 'Acme Ltd',
      displayName: 'Acme Ltd',
      permissions: '',
      isAdmin: true,
      isOwner: false,
      assistant: const AssistantAvailability(
        available: true,
        consentVersion: 1,
        consentedVersion: 1,
        toolsHash: 'h',
      ),
    ),
  ],
);

/// A reply of the length and markup the assistant writes for a question
/// about a client's invoices.
String _assistantAnswer(int n) =>
    'Pinecrest Hotels has three overdue invoices, '
    '[[money:${1520 + n}.00|1]] in all. The oldest, [[invoice:inv_$n]], was '
    'due on [[date:2026-10-25]] and has been reminded twice.\n\n'
    '- [[invoice:inv_${n + 1}]]: [[money:640.00|1]], due '
    '[[date:2026-11-02]]\n'
    '- [[invoice:inv_${n + 2}]]: [[money:480.00|1]], due '
    '[[date:2026-11-09]]\n'
    '- [[invoice:inv_${n + 3}]]: [[money:400.00|1]], due '
    '[[date:2026-11-16]]\n\n'
    'Would you like me to look at their payments this year as well?';

/// One model turn as the proxy relays it: [text] in deltas of a few words,
/// then — with [tool] — a `find_invoices` call.
String _assistantSse({required String text, bool tool = false}) {
  final out = StringBuffer();
  void event(Map<String, Object?> data) => out
    ..write('event: ${data['type']}\n')
    ..write('data: ${jsonEncode(data)}\n\n');
  event({
    'type': 'message_start',
    'message': {'model': 'claude-opus-5-5'},
  });
  event({
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'text', 'text': ''},
  });
  final words = text.split(' ');
  for (var i = 0; i < words.length; i += 3) {
    event({
      'type': 'content_block_delta',
      'index': 0,
      'delta': {
        'type': 'text_delta',
        'text': '${words.skip(i).take(3).join(' ')} ',
      },
    });
  }
  event({'type': 'content_block_stop', 'index': 0});
  if (tool) {
    event({
      'type': 'content_block_start',
      'index': 1,
      'content_block': {
        'type': 'tool_use',
        'id': 'toolu_${out.length}',
        'name': 'find_invoices',
        'input': <String, Object?>{},
      },
    });
    event({
      'type': 'content_block_delta',
      'index': 1,
      'delta': {
        'type': 'input_json_delta',
        'partial_json': jsonEncode({'status': 'overdue'}),
      },
    });
    event({'type': 'content_block_stop', 'index': 1});
  }
  event({
    'type': 'message_delta',
    'delta': {'stop_reason': tool ? 'tool_use' : 'end_turn'},
  });
  event({'type': 'message_stop'});
  return out.toString();
}

void main() {
  perfCalibration();

  late _Screen screen;
  final tiles = find.byType(InvoiceListTile);

  widgetBenchmark(
    'screens.invoice_list_open',
    title: 'Invoices list — open it, until the first rows are drawn',
    setUp: (tester) async => screen = await _mount(tester),
    run: (tester, timer) async {
      await screen.openUntil(timer, const InvoiceListScreen(), tiles);
      await screen.unmount();
    },
    tearDown: _release,
    samples: 9,
  );

  var offset = 0.0;
  var down = true;
  widgetBenchmark(
    'screens.invoice_list_scroll',
    title: 'Invoices list — one frame of scrolling 240 px',
    setUp: (tester) async {
      screen = await _mount(tester);
      await screen.openUntil(PerfTimer(), const InvoiceListScreen(), tiles);
    },
    run: (tester, timer) async {
      final position = tester
          .state<ScrollableState>(
            find
                .ancestor(of: tiles.first, matching: find.byType(Scrollable))
                .first,
          )
          .position;
      // Back and forth inside the loaded window and short of the list's
      // 600 px load-more threshold, so no sample starts a page fetch or
      // measures an emission from Drift.
      final max = position.maxScrollExtent - 700;
      expect(max, greaterThan(1000), reason: 'too few rows to scroll');
      offset += down ? 240 : -240;
      if (offset >= max) down = false;
      if (offset <= 0) down = true;
      position.jumpTo(offset.clamp(0, max));
      await timer.time(() => tester.pump());
    },
    tearDown: _release,
    warmup: 10,
    samples: 40,
  );

  // A wheel scroll on web or desktop: the mouse rests over the rows while they
  // move under it, so every few frames a different row is hovered and its
  // highlight fades in while the last one's fades out. Each sample is one
  // wheel-sized step and the frame after it, which is where the hover
  // highlight's own frames land. Short of the load-more threshold, like the
  // plain scroll above.
  var hoverOffset = 0.0;
  var hoverDown = true;
  TestGesture? mouse;
  widgetBenchmark(
    'screens.invoice_list_scroll_hover',
    title:
        'Invoices list — one wheel step of 40 px with the mouse over the rows',
    setUp: (tester) async {
      screen = await _mount(tester);
      await screen.openUntil(PerfTimer(), const InvoiceListScreen(), tiles);
      mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse!.addPointer(location: tester.getCenter(tiles.at(3)));
      await tester.pump(const Duration(milliseconds: 500));
    },
    run: (tester, timer) async {
      final position = tester
          .state<ScrollableState>(
            find
                .ancestor(of: tiles.first, matching: find.byType(Scrollable))
                .first,
          )
          .position;
      final max = position.maxScrollExtent - 700;
      expect(max, greaterThan(1000), reason: 'too few rows to scroll');
      hoverOffset += hoverDown ? 40 : -40;
      if (hoverOffset >= max) hoverDown = false;
      if (hoverOffset <= 0) hoverDown = true;
      position.jumpTo(hoverOffset.clamp(0, max));
      await timer.time(() async {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      });
    },
    tearDown: (tester) async {
      await mouse?.removePointer();
      mouse = null;
      await _release(tester);
    },
    warmup: 10,
    samples: 60,
  );

  var narrower = true;
  widgetBenchmark(
    'screens.invoice_list_resize',
    title: 'Invoices list — one frame of resizing the window by 80 px',
    setUp: (tester) async {
      screen = await _mount(tester);
      await screen.openUntil(PerfTimer(), const InvoiceListScreen(), tiles);
    },
    run: (tester, timer) async {
      final width = narrower ? _wide.width - 80 : _wide.width;
      narrower = !narrower;
      tester.view.physicalSize = Size(width, _wide.height);
      await timer.time(() => tester.pump());
    },
    tearDown: _release,
    warmup: 6,
    samples: 30,
  );

  // The first line's cost cell, found by the text the editor shows for it.
  final cost = Decimal.parse(
    '${((invoiceJson(9000, lines: 50)['line_items'] as List).first as Map)['cost']}',
  );
  final costText = cost.toString();
  final otherCostText = (cost + Decimal.one).toString();
  final firstCost = find.byWidgetPredicate(
    (w) => w is TextField && w.controller?.text == costText,
  );
  // The last line's description — drawn only once the table's staged mount
  // has reached it (docs/line-item-table-staged-mount.md).
  final lastLine = find.byWidgetPredicate(
    (w) =>
        w is TextField &&
        (w.controller?.text.startsWith('Consulting — phase 50,') ?? false),
  );
  // Until the editor can be used: the first lines drawn. Since the staged
  // mount that is the first screenful of rows, not all fifty — what the rest
  // costs is `screens.invoice_edit_all_lines`.
  widgetBenchmark(
    'screens.invoice_edit_open',
    title:
        'Invoice editor — open a 50-line invoice, until its first lines are '
        'drawn',
    setUp: (tester) async => screen = await _mount(tester),
    run: (tester, timer) async {
      await screen.openUntil(
        timer,
        const InvoiceEditScreen(existingId: _bigInvoiceId),
        firstCost,
      );
      await screen.unmount();
    },
    tearDown: _release,
    samples: 9,
  );

  // Every frame from the open until the fiftieth line is drawn: the whole
  // mount, staged or not, so spreading the rows over frames can't hide a
  // slower total.
  widgetBenchmark(
    'screens.invoice_edit_all_lines',
    title: 'Invoice editor — open a 50-line invoice, until every line is drawn',
    setUp: (tester) async => screen = await _mount(tester),
    run: (tester, timer) async {
      await screen.openUntil(
        timer,
        const InvoiceEditScreen(existingId: _bigInvoiceId),
        lastLine,
      );
      await screen.unmount();
    },
    tearDown: _release,
    samples: 9,
  );

  late Finder costCell;
  var typed = false;
  widgetBenchmark(
    'screens.invoice_edit_typing',
    title:
        'Invoice editor — one keystroke in a line of a 50-line invoice, '
        'through the totals recompute',
    setUp: (tester) async {
      screen = await _mount(tester);
      await screen.openUntil(
        PerfTimer(),
        const InvoiceEditScreen(existingId: _bigInvoiceId),
        lastLine,
      );
      // Pinned by position once found: the cell's text is what changes.
      expect(firstCost, findsOneWidget);
      final all = find.byType(TextField);
      final index = all.evaluate().toList().indexOf(
        firstCost.evaluate().single,
      );
      costCell = all.at(index);
    },
    run: (tester, timer) async {
      typed = !typed;
      await timer.time(() async {
        await tester.enterText(costCell, typed ? otherCostText : costText);
        // The keystroke's own frame, then the cell's 250 ms debounce landing
        // on the draft — which recomputes the totals — and its frame.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
      });
    },
    tearDown: _release,
    warmup: 4,
    samples: 20,
  );

  var phoneOffset = 0.0;
  var phoneDown = true;
  widgetBenchmark(
    'screens.invoice_list_scroll_phone',
    title: 'Invoices list on a phone — one frame of scrolling 240 px',
    setUp: (tester) async {
      screen = await _mount(tester, size: _phone);
      await screen.openUntil(PerfTimer(), const InvoiceListScreen(), tiles);
    },
    run: (tester, timer) async {
      final position = tester
          .state<ScrollableState>(
            find
                .ancestor(of: tiles.first, matching: find.byType(Scrollable))
                .first,
          )
          .position;
      expect(position.axis, Axis.vertical);
      // Inside the loaded window and short of the load-more threshold, as on
      // the wide list.
      final max = position.maxScrollExtent - 700;
      expect(max, greaterThan(1000), reason: 'too few rows to scroll');
      phoneOffset += phoneDown ? 240 : -240;
      if (phoneOffset >= max) phoneDown = false;
      if (phoneOffset <= 0) phoneDown = true;
      position.jumpTo(phoneOffset.clamp(0, max));
      await timer.time(() => tester.pump());
    },
    tearDown: _release,
    warmup: 10,
    samples: 40,
  );

  // On a phone the editor is tabbed and the lines are cards, built when the
  // Items tab opens — the moment a 50-line invoice makes a phone wait.
  final lineCards = find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('line_item_'),
  );
  widgetBenchmark(
    'screens.invoice_edit_items_tab_phone',
    title:
        'Invoice editor on a phone — open the Items tab of a 50-line invoice',
    setUp: (tester) async {
      screen = await _mount(tester, size: _phone);
      await screen.openUntil(
        PerfTimer(),
        const InvoiceEditScreen(existingId: _bigInvoiceId),
        find.text('Items'),
      );
      // Let the record and the client land before the first sample.
      for (var i = 0; i < 10; i++) {
        await screen.settleData();
        await tester.pump(const Duration(milliseconds: 50));
      }
    },
    run: (tester, timer) async {
      await tester.tap(find.text('Items'));
      await timer.time(() async {
        await tester.pump();
        // The tab's slide, frame by frame.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      expect(lineCards, findsWidgets, reason: 'the Items tab drew no lines');
      // Back to Details, untimed, so the next sample builds the cards again.
      await tester.tap(find.text('Details'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    },
    tearDown: _release,
    warmup: 2,
    samples: 9,
  );

  widgetBenchmark(
    'screens.client_record_open',
    title: 'Client record — open it, until the standing card is drawn',
    setUp: (tester) async => screen = await _mount(tester, size: _wide),
    run: (tester, timer) async {
      await screen.openUntil(
        timer,
        const ClientDetailScreen(id: 'cl_7'),
        find.byType(StandingCard),
      );
      await screen.unmount();
    },
    tearDown: _release,
    samples: 9,
  );

  // The wide invoice list over 10,000 invoices, its pane closed: one row
  // opened in the side pane, until the record's standing card draws. Each
  // sample opens a different row, then closes the pane untimed.
  var openRow = 0;
  widgetBenchmark(
    'screens.invoice_record_open_large',
    title:
        'Invoice record — open a row of the wide list in its side pane, until '
        'the standing card is drawn (5,000 clients, 10,000 invoices)',
    setUp: (tester) async {
      final shell = await _mountShell(tester, '/invoices');
      await shell.until(PerfTimer(), tiles);
      await shell.settle();
      expect(find.byType(StandingCard), findsNothing);
    },
    run: (tester, timer) async {
      final shell = _shell!;
      // The row's own tap handler, as a click on its number runs it — a
      // tap at the row's centre can land on a link cell (the client).
      final row = tester.widget<InvoiceListTile>(tiles.at(1 + openRow++ % 5));
      final id = row.invoice.id;
      await timer.time(() async {
        row.onTap();
        await tester.pump();
      });
      await shell.until(
        timer,
        find.descendant(
          of: find.byKey(ValueKey('detail:/invoices:$id')),
          matching: find.byType(StandingCard),
        ),
      );
      shell.router.go('/invoices');
      await shell.settle();
      expect(find.byType(StandingCard), findsNothing);
    },
    tearDown: _releaseShell,
    warmup: 2,
    samples: 9,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  // The same list with a record already open beside it: the next row
  // opened in its place (a click on another row, or J), until that record's
  // standing card draws. The list does not change width, so nothing in it
  // should rebuild but the selection highlight.
  var stepRow = 0;
  widgetBenchmark(
    'screens.invoice_record_step_large',
    title:
        'Invoice record — with one open beside the wide list, open another '
        'row in its place, until its standing card is drawn (5,000 clients, '
        '10,000 invoices)',
    setUp: (tester) async {
      final shell = await _mountShell(tester, '/invoices');
      await shell.until(PerfTimer(), tiles);
      tester.widget<InvoiceListTile>(tiles.at(0)).onTap();
      await shell.until(PerfTimer(), find.byType(StandingCard));
      await shell.settle();
    },
    run: (tester, timer) async {
      final shell = _shell!;
      // The row's own tap handler, as a click on its number would run it:
      // with the pane open the narrower row's centre can fall on a link
      // cell (the client), which opens another record.
      final row = tester.widget<InvoiceListTile>(tiles.at(1 + stepRow++ % 5));
      final id = row.invoice.id;
      await timer.time(() async {
        row.onTap();
        await tester.pump();
      });
      await shell.until(
        timer,
        find.descendant(
          of: find.byKey(ValueKey('detail:/invoices:$id')),
          matching: find.byType(StandingCard),
        ),
      );
      await shell.settle();
    },
    tearDown: _releaseShell,
    warmup: 2,
    samples: 9,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  // Two lists already visited and kept mounted by the shell — Invoices and
  // Clients — and a switch between them from the sidebar, until the
  // destination's rows are drawn on stage.
  var toClients = true;
  widgetBenchmark(
    'screens.branch_switch_large',
    title:
        'Sidebar — switch between the Invoices and Clients lists, both '
        'already open, until the rows are drawn (5,000 clients, 10,000 '
        'invoices)',
    setUp: (tester) async {
      final shell = await _mountShell(tester, '/invoices');
      await shell.until(PerfTimer(), tiles);
      shell.router.go('/clients');
      await shell.until(PerfTimer(), find.byType(ClientListTile));
      await shell.settle();
      shell.router.go('/invoices');
      await shell.until(PerfTimer(), tiles);
      await shell.settle();
    },
    run: (tester, timer) async {
      final shell = _shell!;
      final location = toClients ? '/clients' : '/invoices';
      final rows = toClients ? find.byType(ClientListTile) : tiles;
      toClients = !toClients;
      await timer.time(() async {
        shell.router.go(location);
        await tester.pump();
      });
      await shell.until(timer, rows);
      await shell.settle();
    },
    tearDown: _releaseShell,
    warmup: 2,
    samples: 10,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  // New payment, no client chosen yet: the Client picker and the invoice
  // picker under it are both mounted, over 5,000 clients and 10,000 invoices.
  final amountField = find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == 'Amount',
  );
  var amountTyped = false;
  widgetBenchmark(
    'screens.payment_edit_typing',
    title:
        'New payment — one keystroke in Amount, 5,000 clients and 10,000 '
        'invoices cached',
    setUp: (tester) async {
      screen = await _mount(tester, seed: _seedPayments);
      await screen.openUntil(
        PerfTimer(),
        const PaymentEditScreen(),
        amountField,
      );
      for (var i = 0; i < 10; i++) {
        await screen.settleData();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(amountField, findsOneWidget);
    },
    run: (tester, timer) async {
      amountTyped = !amountTyped;
      await _typeAndSettle(
        tester,
        timer,
        amountField,
        amountTyped ? '12' : '1',
      );
    },
    tearDown: _release,
    warmup: 3,
    samples: 15,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  // The same, with a client chosen: its open invoices are the Apply table.
  var clientAmountTyped = false;
  widgetBenchmark(
    'screens.payment_edit_typing_client',
    title:
        'New payment for a client — one keystroke in Amount, 5,000 clients '
        'and 10,000 invoices cached',
    setUp: (tester) async {
      screen = await _mount(tester, seed: _seedPayments);
      screen.services.stageCreateDraft(
        '/payments',
        emptyPayment().copyWith(clientId: 'cl_7'),
      );
      await screen.openUntil(
        PerfTimer(),
        const PaymentEditScreen(),
        amountField,
      );
      for (var i = 0; i < 10; i++) {
        await screen.settleData();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(amountField, findsOneWidget);
    },
    run: (tester, timer) async {
      clientAmountTyped = !clientAmountTyped;
      await _typeAndSettle(
        tester,
        timer,
        amountField,
        clientAmountTyped ? '12' : '1',
      );
    },
    tearDown: _release,
    warmup: 3,
    samples: 15,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  // The AI assistant's panel, at its docked width, 30 answers into a
  // conversation (every third with five result rows): one more question and
  // its streamed answer. The transcript grows by one exchange a sample, from
  // 30 to 48 — the reversed list builds only what is on screen, so the cost
  // should not climb with it; if it does, that is the regression to catch.
  late _AssistantChat chat;
  var question = 0;
  widgetBenchmark(
    'screens.assistant_transcript_append',
    title:
        'AI assistant — one more question and its streamed answer drawn, '
        '30 answers in',
    setUp: (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      chat = _AssistantChat();
      await tester.pumpWidget(chat.app());
      await tester.pumpAndSettle();
      for (; question < 30; question++) {
        await chat.ask(
          tester,
          PerfTimer(),
          question,
          withTool: question % 3 == 0,
        );
      }
      expect(
        chat.controller.conversation.items,
        hasLength(60),
        reason: 'thirty questions and thirty answers',
      );
      // Every third answer read invoices: its result rows are in the history
      // (a failed lookup would leave the ref unresolved).
      expect(chat.controller.conversation.result('r10'), isNotNull);
      expect(find.textContaining('payments this year'), findsWidgets);
    },
    run: (tester, timer) => chat.ask(tester, timer, question++),
    tearDown: (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    },
    samples: 15,
  );
}
