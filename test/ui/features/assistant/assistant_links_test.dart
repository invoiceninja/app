import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/assistant/answers/links_answer.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/core/list/deep_link_filter_intent.dart';
import 'package:admin/ui/features/reports/state/report_handoff_controller.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_assistant_turn_harness.dart';
import '../../../_localization_helper.dart';

const _route = '/settings/company_details/defaults';

const _footer = AssistantLink(
  title: 'Invoice Footer',
  crumb: 'Settings › Company Details › Defaults',
  route: _route,
  revealKey: 'invoice_footer',
);

class _Auth implements AuthRepository {
  _Auth(this.session);
  @override
  final ValueNotifier<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Services implements Services {
  _Services(ValueNotifier<AuthSession?> session) : auth = _Auth(session);
  @override
  final AuthRepository auth;
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  final SettingsLevelController settingsLevel = SettingsLevelController();
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  Future<Formatter> formatterFor(String companyId) async => Formatter(
    settings: CompanyFormatSettings.fallback,
    currencies: const {},
    countries: const {},
    dateFormats: const {},
  );
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Device implements AssistantDevicePort {
  _Device(this.answers);
  final List<AssistantAnswer> answers;

  @override
  Future<AssistantDeviceOutcome> run(
    AssistantDeviceCall call, {
    required Future<void> stopped,
  }) async => AssistantDeviceAnswered(answers.removeAt(0));
}

/// One model turn as the SSE body the harness serves: [text], else a call of
/// `find_setting`.
String _turn({String? text}) {
  final block = text == null
      ? {
          'type': 'tool_use',
          'id': 'tu_1',
          'name': 'find_setting',
          'input': <String, Object?>{},
        }
      : {'type': 'text', 'text': ''};
  final delta = text == null
      ? {
          'type': 'input_json_delta',
          'partial_json': jsonEncode({'query': 'invoice footer'}),
        }
      : {'type': 'text_delta', 'text': text};
  return [
    for (final e in [
      {'type': 'message_start', 'message': <String, Object?>{}},
      {'type': 'content_block_start', 'index': 0, 'content_block': block},
      {'type': 'content_block_delta', 'index': 0, 'delta': delta},
      {'type': 'content_block_stop', 'index': 0},
      {
        'type': 'message_delta',
        'delta': {'stop_reason': text == null ? 'tool_use' : 'end_turn'},
      },
      {'type': 'message_stop'},
    ])
      'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n',
  ].join();
}

/// Where the chat sits.
enum _Place { docked, sheet, phone }

class _App {
  _App({
    List<AssistantAnswer>? answers,
    this.reply = 'It is in Company Details.',
    this.place = _Place.docked,
  }) : answers =
           answers ??
           [
             const AssistantLinksAnswer([_footer]),
           ];

  final List<AssistantAnswer> answers;
  final String reply;
  final _Place place;

  final session = ValueNotifier<AuthSession?>(
    const AuthSession(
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
          assistant: AssistantAvailability(
            available: true,
            consentVersion: 1,
            consentedVersion: 1,
            toolsHash: 'h',
            tools: ['find_setting'],
          ),
        ),
      ],
    ),
  );
  late final services = _Services(session);
  final reveal = SettingsRevealController();
  final handoff = ReportHandoffController();
  final reports = <String>[];

  late final AssistantController controller = () {
    final turns = [_turn(), _turn(text: reply)];
    return AssistantController(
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
        httpClient: assistantTurnClient(
          // Each reply is seen while it is still being written.
          firstFetchEmpty: true,
          (_) async => http.Response(
            turns.removeAt(0),
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          ),
        ),
      ),
      loadClients: (_, _) async => const {},
      saveAvailability: (_, _) async {},
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
      sendReport: (message) async => reports.add(message),
      deviceTools: (_) => _Device(List.of(answers)),
    );
  }();

  late final GoRouter router = GoRouter(
    initialLocation: '/invoices',
    routes: [
      ShellRoute(
        builder: (context, _, child) => Scaffold(
          body: Row(
            children: [
              Expanded(child: child),
              if (place != _Place.phone)
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => controller.isOpen
                      ? SizedBox(
                          width: 380,
                          child: AssistantPanelHost(
                            controller: controller,
                            mode: place == _Place.sheet
                                ? AssistantPanelMode.sheet
                                : AssistantPanelMode.docked,
                          ),
                        )
                      : const SizedBox(),
                ),
            ],
          ),
        ),
        routes: [
          GoRoute(
            path: '/invoices',
            builder: (context, _) => TextButton(
              onPressed: () => AssistantPhonePage.open(context, controller),
              child: const Text('the invoices'),
            ),
          ),
          GoRoute(
            path: '/reports/invoice',
            builder: (_, state) => Text('${state.uri}'),
          ),
          GoRoute(
            path: _route,
            builder: (_, _) => SettingsFormShell(
              sections: [
                for (var i = 0; i < 40; i++)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(i == 30 ? 'Invoice Footer' : 'Field $i'),
                  ),
              ],
            ),
          ),
        ],
      ),
    ],
  );

  /// Opens the chat where [place] says and asks where the footer is.
  Future<void> ask(WidgetTester tester) async {
    // The view, not the surface: the page measures itself against the window.
    tester.view
      ..physicalSize = const Size(1200, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<SettingsRevealController>.value(value: reveal),
          Provider<ReportHandoffController>.value(value: handoff),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          routerConfig: router,
        ),
      ),
    );
    if (place == _Place.phone) {
      await tester.tap(find.text('the invoices'));
    } else {
      controller.open();
    }
    await tester.pumpAndSettle();
    final vm = controller.conversation;
    unawaited(vm.send('Where do I change the invoice footer?'));
    await tester.pump();
    for (var i = 0; i < 50 && vm.isWorking; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  String get location => router.routerDelegate.currentConfiguration.uri.path;
}

bool _flashing(WidgetTester tester) => tester
    .widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(SettingsFormShell),
        matching: find.byType(CustomPaint),
      ),
    )
    .any((p) => p.foregroundPainter != null);

void main() {
  for (final place in _Place.values) {
    testWidgets('from the ${place.name} chat, the footer is one tap away: its '
        'page opens and the field flashes', (tester) async {
      final app = _App(place: place);
      await app.ask(tester);

      expect(find.text('Searched settings'), findsOneWidget);
      expect(find.textContaining('It is in Company Details'), findsOneWidget);
      expect(
        find.text('Settings › Company Details › Defaults'),
        findsOneWidget,
      );
      expect(app.location, '/invoices', reason: 'nothing opens by itself');

      await tester.tap(find.text('Invoice Footer'));
      // The page in, the field found and still.
      for (var i = 0; i < 40 && !_flashing(tester); i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(app.location, _route);
      expect(_flashing(tester), isTrue);
      await tester.pumpAndSettle();
      // Docked, the chat stays beside the page; else it is out of the way.
      expect(
        find.text('Searched settings'),
        place == _Place.docked ? findsOneWidget : findsNothing,
      );
      final field = find.descendant(
        of: find.byType(SettingsFormShell),
        matching: find.text('Invoice Footer'),
      );
      expect(tester.getCenter(field).dy, inInclusiveRange(0, 800));
    });
  }

  testWidgets('unsaved work is asked about first, and kept, the chat with it', (
    tester,
  ) async {
    final app = _App(place: _Place.sheet);
    await app.ask(tester);
    final dirty = ValueNotifier(true);
    app.services.unsavedChangesGuard.register(
      isDirty: () => dirty.value,
      source: dirty,
      onDiscard: () => dirty.value = false,
    );

    await tester.tap(find.text('Invoice Footer'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // away
    await tester.pumpAndSettle();
    expect(app.location, '/invoices');
    expect(app.reveal.request, isNull);
    expect(find.text('Searched settings'), findsOneWidget);

    await tester.tap(find.text('Invoice Footer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(app.location, _route);
  });

  testWidgets('already on its page, the field flashes with nothing asked', (
    tester,
  ) async {
    final app = _App();
    await app.ask(tester);
    app.router.go(_route);
    await tester.pumpAndSettle();
    app.services.unsavedChangesGuard.register(
      isDirty: () => true,
      source: ValueNotifier(0),
    );

    await tester.tap(
      find.descendant(
        of: find.byType(AssistantLinksView),
        matching: find.text('Invoice Footer'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AlertDialog), findsNothing);
    for (var i = 0; i < 40 && !_flashing(tester); i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(_flashing(tester), isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('a page of the whole company leaves the client\'s settings the '
      'user has since gone to, once their edits there are settled', (
    tester,
  ) async {
    for (final companyOnly in [true, false]) {
      final app = _App(
        answers: [
          AssistantLinksAnswer([
            AssistantLink(
              title: 'Modules',
              route: _route,
              companyOnly: companyOnly,
            ),
          ]),
        ],
      );
      await app.ask(tester);
      app.router.go(_route);
      await tester.pumpAndSettle();
      final level = app.services.settingsLevel
        ..setLevel(SettingsLevel.client, targetId: 'c1', targetName: 'Acme');
      final dirty = ValueNotifier(true);
      app.services.unsavedChangesGuard.register(
        isDirty: () => dirty.value,
        source: dirty,
        onDiscard: () => dirty.value = false,
      );
      await tester.tap(find.text('Modules'));
      await tester.pumpAndSettle();
      if (companyOnly) {
        // The same address, but not the same page.
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
      }
      expect(find.byType(AlertDialog), findsNothing);
      expect(level.isCompany, companyOnly);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a report opens as it was asked for, once', (tester) async {
    final app = _App(
      answers: [
        const AssistantLinksAnswer([
          AssistantLink(
            title: 'Invoices',
            route: '/reports/invoice',
            report: AssistantReportView('invoice', {'group': 'client.name'}),
          ),
        ]),
      ],
    );
    await app.ask(tester);
    await tester.tap(find.text('Invoices'));
    await tester.pumpAndSettle();
    expect(find.text('/reports/invoice?handoff=1'), findsOneWidget);
    expect(app.handoff.take(1, 'invoice'), {'group': 'client.name'});
    expect(app.handoff.take(1, 'invoice'), isNull);
  });

  testWidgets('a list opens on what the answer was about', (tester) async {
    final app = _App(
      answers: [
        const AssistantLinksAnswer([
          AssistantLink(
            title: 'Overdue',
            route: '/invoices',
            list: AssistantListView(
              filters: {
                'badge_mode': {'overdue'},
              },
            ),
          ),
        ]),
      ],
    );
    await app.ask(tester);
    await tester.tap(find.text('Overdue'));
    await tester.pumpAndSettle();
    final extra = app.router.routerDelegate.currentConfiguration.extra;
    expect((extra! as ListFilterIntent).extraFilters, {
      'badge_mode': {'overdue'},
    });
  });

  testWidgets('a placed answer is drawn where the model put it, once', (
    tester,
  ) async {
    final app = _App(reply: 'Here: [[results:r1]] That is all.');
    await app.ask(tester);
    expect(find.byType(AssistantLinksView), findsOneWidget);
    final links = tester.getTopLeft(find.byType(AssistantLinksView)).dy;
    expect(
      tester.getTopLeft(find.textContaining('That is all')).dy,
      greaterThan(links),
    );
    expect(find.textContaining('results:'), findsNothing);
  });

  testWidgets('an empty answer, and a ref nothing has, draw nothing', (
    tester,
  ) async {
    final app = _App(
      answers: [const AssistantLinksAnswer([])],
      reply: 'Nothing. [[results:r1]] [[results:r9]]',
    );
    await app.ask(tester);
    expect(find.textContaining('Nothing.'), findsOneWidget);
    expect(find.byType(AssistantLinksView), findsNothing);
  });

  testWidgets('copied and read aloud with its links; reported without', (
    tester,
  ) async {
    final heard = <String>[];
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler(SystemChannels.accessibility, (
      message,
    ) async {
      final data = (message! as Map)['data'] as Map;
      if (data['message'] case final String m) heard.add(m);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() {
      messenger
        ..setMockDecodedMessageHandler(SystemChannels.accessibility, null)
        ..setMockMethodCallHandler(SystemChannels.platform, null);
    });
    final app = _App();
    await app.ask(tester);

    expect(heard, ['It is in Company Details.\nLinks to open: Invoice Footer']);

    await tester.tap(find.byTooltip('Copy this reply'));
    await tester.pump();
    expect(
      copied,
      'It is in Company Details.\n'
      'Settings › Company Details › Defaults › Invoice Footer',
    );

    await tester.tap(find.byTooltip('Report a problem with this reply'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PrimaryDialogAction));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(app.reports.single, contains('It is in Company Details.'));
    expect(app.reports.single, isNot(contains('Invoice Footer')));
    // The toast's timer.
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('What can it do? says it finds settings, on a server that has '
      'it', (tester) async {
    final app = _App();
    await app.ask(tester);
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('What can the assistant do?'));
    await tester.pumpAndSettle();
    expect(find.text('Where any setting or screen is.'), findsOneWidget);
  });

  testWidgets('a page the plan lacks says which, and still opens', (
    tester,
  ) async {
    final opened = <AssistantLink>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              // A narrow phone at a large text size: the crumb wraps.
              width: 320,
              child: MediaQuery.withClampedTextScaling(
                minScaleFactor: 2,
                child: AssistantLinksView(
                  links: const [
                    AssistantLink(
                      title: 'Email Settings',
                      crumb: 'Settings › Einstellungen für E-Mail-Versand',
                      route: '/settings/email_settings',
                      plan: PlanTier.pro,
                    ),
                    AssistantLink(title: 'Reports', route: '/reports'),
                  ],
                  onOpen: opened.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Pro'), findsOneWidget);
    expect(find.byIcon(Icons.bar_chart_outlined), findsOneWidget);
    expect(find.textContaining('Upgrade'), findsNothing);

    final row = tester.getSemantics(find.text('Email Settings'));
    expect(row.flagsCollection.isButton, isTrue);
    expect(row.label, contains('Settings › Einstellungen'));
    expect(row.label, contains('Pro'));

    await tester.tap(find.text('Email Settings'));
    expect(opened.single.route, '/settings/email_settings');
  });

  testWidgets('touch rows are a finger tall', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          body: AssistantLinksView(
            links: const [AssistantLink(title: 'Tasks', route: '/tasks')],
            onOpen: (_) {},
          ),
        ),
      ),
    );
    final height = tester.getSize(find.byType(InkWell)).height;
    debugDefaultTargetPlatformOverride = null;
    expect(height, greaterThanOrEqualTo(48));
  });
}
