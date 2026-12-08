import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_assistant_turn_harness.dart';
import '../../../_localization_helper.dart';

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
  final staged = <(String, Object?)>[];
  @override
  void stageCreateDraft(
    String basePath,
    Object? draft, {
    bool isClone = false,
    List<UploadSource> attachments = const [],
    List<UploadSource> laterReceipts = const [],
  }) => staged.add((basePath, draft));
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

String _sse(List<Map<String, Object?>> events) => [
  for (final e in events) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n',
].join();

/// The model proposes a new vendor.
final _proposal = _sse([
  {'type': 'message_start', 'message': <String, Object?>{}},
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {
      'type': 'tool_use',
      'id': 'tu_1',
      'name': 'create_vendor',
      'input': <String, Object?>{},
    },
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {
      'type': 'input_json_delta',
      'partial_json': jsonEncode({'name': 'Staples'}),
    },
  },
  {'type': 'content_block_stop', 'index': 0},
  {
    'type': 'message_delta',
    'delta': {'stop_reason': 'tool_use'},
  },
  {'type': 'message_stop'},
]);

/// Where the chat is when the card is opened in its form.
enum _Place { docked, sheet, phone }

class _App {
  _App(this.place);
  final _Place place;

  final session = ValueNotifier<AuthSession?>(
    AuthSession(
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
          assistant: const AssistantAvailability(
            available: true,
            consentVersion: 1,
            consentedVersion: 1,
            toolsHash: 'h',
          ),
        ),
      ],
    ),
  );
  late final services = _Services(session);

  late final controller = AssistantController(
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
      httpClient: assistantTurnClient((req) async {
        if (req.url.path.endsWith('/assistant/messages')) {
          return http.Response(
            _proposal,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        // MCP: no vendor like it.
        return http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'result': {
              'isError': false,
              'structuredContent': {
                'status': 200,
                'body': {'data': <Object?>[]},
              },
            },
          }),
          200,
        );
      }),
    ),
    loadClients: (_, _) async => const <String, AssistantClientInfo>{},
    saveAvailability: (_, _) async {},
    companyCurrencyId: (_) => '1',
    companyCurrencyCode: (_) => 'USD',
    locale: ValueNotifier(null),
    writesEnabled: ValueNotifier(true),
    deviceChecks: (_, _, _) async =>
        const AssistantDeviceChecks(filesEInvoices: false, isVerifactu: false),
    refreshAfterWrite: (_, _, _) async {},
    recordDefaults: (_, _) async => const AssistantRecordDefaults(),
  );

  late final router = GoRouter(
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
                          width: 420,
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
            path: '/vendors/new',
            builder: (_, _) => const Text('a new vendor'),
          ),
        ],
      ),
    ],
  );

  String get location => router.routerDelegate.currentConfiguration.uri.path;

  AssistantWriteCard get card => controller.conversation.items
      .whereType<AssistantReplyItem>()
      .expand((r) => r.writes)
      .single;

  Future<void> start(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1200, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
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
    unawaited(vm.send('Add Staples as a vendor'));
    await tester.pump();
    for (
      var i = 0;
      i < 50 && (vm.isWorking || vm.latestWaitingCard == null);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Edit in form'));
    await tester.tap(find.text('Edit in form'));
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final place in _Place.values) {
    testWidgets('from the ${place.name} chat, unsaved work is asked about '
        'before anything is staged: kept, the card waits as it was', (
      tester,
    ) async {
      final app = _App(place);
      await app.start(tester);
      final dirty = ValueNotifier(true);
      app.services.unsavedChangesGuard.register(
        isDirty: () => dirty.value,
        source: dirty,
        onDiscard: () => dirty.value = false,
      );

      await app.edit(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      // Nothing yet, or the next New Vendor would open on it.
      expect(app.services.staged, isEmpty);
      await tester.tapAt(const Offset(5, 5)); // away
      await tester.pumpAndSettle();
      expect(app.services.staged, isEmpty);
      expect(app.location, '/invoices');
      expect(app.card.state, AssistantWriteState.waiting);
      expect(find.text('Edit in form'), findsOneWidget);

      await app.edit(tester);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      final (path, draft) = app.services.staged.single;
      expect((path, (draft! as Vendor).name), ('/vendors', 'Staples'));
      expect(app.location, '/vendors/new');
      expect(app.card.state, AssistantWriteState.openedInEditor);
    });
  }

  testWidgets('with nothing unsaved it opens at once', (tester) async {
    final app = _App(_Place.docked);
    await app.start(tester);
    await app.edit(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.services.staged, hasLength(1));
    expect(app.location, '/vendors/new');
    expect(app.card.state, AssistantWriteState.openedInEditor);
  });
}
