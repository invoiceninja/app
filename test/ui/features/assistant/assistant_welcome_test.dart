// The way in (docs/ai-assistant.md § Welcome): an admin turns the assistant on
// and agrees in one place, everyone else agrees, and a plan without it says so.

import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/assistant_switch.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shortcuts/keyboard_shortcuts_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/assistant/assistant_welcome.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/assistant_settings_screen.dart';
import 'package:admin/ui/features/whats_new/whats_new_dialog.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_assistant_turn_harness.dart';
import '../../../_localization_helper.dart';

const _off = AssistantAvailability(
  available: false,
  reason: AssistantUnavailableReason.companyOff,
  consentVersion: 1,
  toolsHash: 'h',
);
const _plan = AssistantAvailability(
  available: false,
  reason: AssistantUnavailableReason.plan,
  consentVersion: 1,
  toolsHash: 'h',
);
const _unagreed = AssistantAvailability(
  available: true,
  consentVersion: 1,
  toolsHash: 'h',
);

const _turnOn = 'Turn on the AI assistant';
const _allow = 'Allow and continue';
const _continue = 'Continue';

/// Taps [f] where it is: what is agreed to comes before its button, so it may
/// need scrolling to, as it would by hand.
Future<void> _tapInView(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
}

class _Auth implements AuthRepository {
  _Auth(this.session);
  @override
  final ValueNotifier<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Companies implements CompanyRepository {
  @override
  final ValueNotifier<Set<String>> canonicalFetched = ValueNotifier({'co1'});
  @override
  Future<void> refresh(String companyId) async {}
  @override
  Stream<Company?> watchCompany(String companyId) =>
      Stream.value(Company(id: companyId, displayName: 'Acme'));
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Services implements Services {
  _Services(ValueNotifier<AuthSession?> session) : auth = _Auth(session);
  @override
  final AuthRepository auth;
  @override
  final CompanyRepository company = _Companies();
  @override
  final ToastController toasts = ToastController();
  @override
  final keyboardShortcuts = KeyboardShortcutsController();
  final _formatter = Formatter(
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
  @override
  Formatter? formatterIfReady(String companyId) => _formatter;
  @override
  Future<Formatter> formatterFor(String companyId) async => _formatter;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _App {
  _App(
    AssistantAvailability availability, {
    bool admin = true,
    bool owner = true,
  }) {
    _availability['co1'] = availability;
    _admin = admin;
    _owner = owner;
    _rebuild('co1');
    controller = AssistantController(
      session: session,
      prefs: DevicePrefsStore(null)
        // Agreed on this install before: a company turned back on is enough
        // for a user who has consented.
        ..write(DevicePrefKeys.assistantInstallConsent, '1'),
      online: online.stream,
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
          requests.add('${req.method} ${req.url.path}');
          return http.Response(body, status);
        }),
      ),
      loadClients: (_, _) async => const {},
      saveAvailability: (companyId, json) async {
        _availability[companyId] = AssistantAvailability.fromStored(json);
        _rebuild(session.value!.currentCompanyId);
      },
      saveSwitch: (companyId, {required on, required fetchFirst}) async {
        saves.add((companyId, on, fetchFirst));
        return save();
      },
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
      writesEnabled: ValueNotifier(true),
      deviceChecks: (_, _, _) async => const AssistantDeviceChecks(
        filesEInvoices: false,
        isVerifactu: false,
      ),
      refreshAfterWrite: (_, _, _) async {},
      loadOverdue: (_) async => overdue,
    );
    addTearDown(controller.dispose);
  }

  late final bool _admin;
  late final bool _owner;
  final _availability = <String, AssistantAvailability>{'co2': _off};
  final session = ValueNotifier<AuthSession?>(null);
  final online = StreamController<bool>.broadcast(sync: true);
  final requests = <String>[];
  final saves = <(String, bool, bool)>[];
  Future<AssistantSwitchResult> Function() save = () async =>
      AssistantSwitchResult.saved;
  List<AssistantOverdueTotal> overdue = const [];
  int status = 200;
  String body = '{}';
  late final AssistantController controller;
  late final services = _Services(session);

  void _rebuild(String companyId) => session.value = AuthSession(
    baseUrl: 'https://example.com',
    isHosted: true,
    accountId: 'acc',
    userId: 'u1',
    userFirstName: 'Jo',
    userLastName: 'Bloggs',
    currentCompanyId: companyId,
    companies: [
      for (final (id, name) in const [('co1', 'Acme'), ('co2', 'Globex')])
        AuthCompany(
          id: id,
          name: name,
          displayName: name,
          permissions: '',
          isAdmin: _admin,
          isOwner: _owner,
          enabledModules: 0xFFFFFF,
          assistant: _availability[id]!,
        ),
    ],
  );

  void switchTo(String companyId) => _rebuild(companyId);

  late final router = GoRouter(
    routes: [
      ShellRoute(
        builder: (context, _, child) => Scaffold(
          body: Row(
            children: [
              Expanded(child: child),
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) =>
                    switch (assistantPanelMode(controller, 1200)) {
                      null => const SizedBox.shrink(),
                      final mode => SizedBox(
                        width: 400,
                        child: AssistantPanelHost(
                          controller: controller,
                          mode: mode,
                        ),
                      ),
                    },
              ),
            ],
          ),
        ),
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => const AssistantSettingsScreen(),
          ),
          GoRoute(
            path: '/settings/account_management',
            builder: (_, _) => const Text('the Plan page'),
          ),
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              appBar: AppBar(actions: const [AssistantAppBarButton()]),
              body: AssistantSidebarRow(compact: false, touch: false),
            ),
          ),
        ],
      ),
    ],
  );

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<AssistantController>.value(value: controller),
          ChangeNotifierProvider(create: (_) => SettingsLevelController()),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
  }

  /// Opens it as the user does, from its row or, on a phone, the app bar.
  Future<void> open(
    WidgetTester tester, {
    bool appBar = false,
    bool read = true,
  }) async {
    await tester.tap(
      appBar
          ? find.byTooltip(RegExp('^AI assistant'))
          : find.text('AI assistant').first,
    );
    await tester.pumpAndSettle();
    if (read) await this.read(tester);
  }

  /// On from what it is good for, where that is what shows.
  Future<void> read(WidgetTester tester) async {
    if (find.text(_continue).evaluate().isEmpty) return;
    await tester.ensureVisible(find.text(_continue));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_continue));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
  }
}

const _desktop = TargetPlatformVariant({TargetPlatform.linux});
const _phone = TargetPlatformVariant({TargetPlatform.iOS});

void main() {
  testWidgets(
    'an admin turns it on, agrees and is in the chat, all in the '
    'panel the row opens',
    variant: _desktop,
    (tester) async {
      final app = _App(_off);
      await app.pump(tester);
      await app.open(tester, read: false);

      // What it is good for, then, on its own, exactly what they are asked.
      expect(
        find.text('Ask questions, check records, prepare changes'),
        findsOneWidget,
      );
      expect(
        find.text(
          '“Create a new invoice for [client] for 10 hours of consulting”',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('sub-processor for Acme'), findsNothing);
      // What it knows is how the account is set up.
      expect(
        find.textContaining('The assistant works from your settings'),
        findsOneWidget,
      );
      expect(find.text(_turnOn), findsNothing);
      await tester.tap(find.text(_continue));
      await tester.pump();
      // A second click of it turns nothing on.
      await tester.tap(find.text(_turnOn));
      await tester.pump();
      expect(app.saves, isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('People in Acme can ask'), findsOneWidget);
      expect(find.textContaining('sub-processor for Acme'), findsOneWidget);
      expect(find.text(_allow), findsNothing);
      expect(app.saves, isEmpty);

      await tester.tap(find.text(_turnOn));
      await tester.pump();
      await tester.pump();

      // Their own consent, in place: nothing to find, nothing sent yet.
      expect(app.saves, [('co1', true, true)]);
      expect(app.controller.entry, AssistantEntry.consent);
      expect(find.byType(AssistantWelcome), findsOneWidget);
      expect(find.text('Before you start'), findsOneWidget);
      expect(find.text('AI assistant · Active'), findsOneWidget);
      expect(app.requests, isEmpty);
      // What it is good for was read.
      expect(
        find.text('Ask questions, check records, prepare changes'),
        findsNothing,
      );
      expect(
        find.text(
          '“Create a new invoice for [client] for 10 hours of consulting”',
        ),
        findsNothing,
      );
      expect(find.text('What can the assistant do?'), findsNothing);

      // A second click of the first button is no answer to the second.
      await _tapInView(tester, find.text(_allow));
      await tester.pump();
      expect(app.requests, isEmpty);

      await tester.pump(const Duration(milliseconds: 600));
      await _tapInView(tester, find.text(_allow));
      await tester.pumpAndSettle();
      expect(app.requests, ['POST /api/v1/assistant/consent']);
      expect(app.controller.entry, AssistantEntry.chat);

      // Ready to type.
      await tester.pump();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
    },
  );

  testWidgets(
    'a company that has it on asks only for the consent',
    variant: _desktop,
    (tester) async {
      final app = _App(_unagreed, admin: false, owner: false);
      await app.pump(tester);
      await app.open(tester, read: false);

      expect(
        find.text('Ask questions, check records, prepare changes'),
        findsOneWidget,
      );
      expect(find.text(_allow), findsNothing);
      expect(find.text("What's sent to Anthropic"), findsNothing);
      await tester.tap(find.text(_continue));
      await tester.pump();
      // A second click of it agrees to nothing.
      await _tapInView(tester, find.text(_allow));
      await tester.pumpAndSettle();
      expect(app.requests, isEmpty);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Before you turn it on'), findsOneWidget);
      for (final fact in [
        'The assistant is AI: Claude, made by Anthropic.',
        "What's sent to Anthropic",
        'Your messages and what the assistant reads to answer them: your '
            "records, your company's settings and your reports. These can "
            "include your clients' names, email addresses and amounts. "
            'Anthropic deletes them within 30 days.',
        'You approve every change',
        'Answers can be wrong. Review before you approve.',
        'Turn it off any time',
        "Just for you, from the assistant's menu.",
      ]) {
        expect(find.text(fact), findsOneWidget, reason: fact);
      }
      // Said by the version of the consent that is agreed to with it.
      // Hosted: its use is limited, and the user is told before agreeing.
      expect(find.text('Use has a limit'), findsOneWidget);
      expect(
        find.text('Deleted from Invoice Ninja within 24 hours'),
        kAssistantConsentVersion >= 3 ? findsOneWidget : findsNothing,
      );
      expect(find.text(_turnOn), findsNothing);
      expect(find.text('AI assistant · Active'), findsNothing);

      await _tapInView(tester, find.text('Not now'));
      await tester.pumpAndSettle();
      expect(app.controller.isOpen, isFalse);
      expect(app.requests, isEmpty);
    },
  );

  testWidgets(
    'a member of a company that has it off sees no way in',
    variant: _desktop,
    (tester) async {
      final app = _App(_off, admin: false, owner: false);
      await app.pump(tester);
      expect(find.text('AI assistant'), findsNothing);
      app.controller.open();
      await tester.pump();
      expect(find.byType(AssistantWelcome), findsNothing);
    },
  );

  group('turning it on', () {
    testWidgets(
      'that fails says so and can be tried again',
      variant: _desktop,
      (tester) async {
        final app = _App(_off)
          ..save = () => Future.error(StateError('offline'));
        await app.pump(tester);
        await app.open(tester);
        await tester.tap(find.text(_turnOn));
        await tester.pumpAndSettle();
        expect(find.text("Couldn't reach the assistant."), findsOneWidget);
        expect(app.controller.entry, AssistantEntry.optIn);

        app.save = () async => AssistantSwitchResult.saved;
        await tester.tap(find.text(_turnOn));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text("Couldn't reach the assistant."), findsNothing);
        expect(find.text(_allow), findsOneWidget);
      },
    );

    testWidgets(
      'that is still on its way never asks for the consent the '
      'server would refuse',
      variant: _desktop,
      (tester) async {
        final app = _App(_off)..save = () async => AssistantSwitchResult.queued;
        await app.pump(tester);
        await app.open(tester);
        await tester.tap(find.text(_turnOn));
        await tester.pumpAndSettle();
        expect(app.controller.entry, AssistantEntry.optIn);
        expect(find.text("Couldn't reach the assistant."), findsOneWidget);
      },
    );

    testWidgets(
      'that the server does not keep says it is not available',
      variant: _desktop,
      (tester) async {
        final app = _App(_off)
          ..save = () async => AssistantSwitchResult.refused;
        await app.pump(tester);
        await app.open(tester);
        await tester.tap(find.text(_turnOn));
        await tester.pumpAndSettle();
        expect(app.controller.entry, AssistantEntry.optIn);
        expect(
          find.text("The AI assistant isn't available for this company yet."),
          findsOneWidget,
        );
      },
    );

    testWidgets('that fails says so of that company only', variant: _desktop, (
      tester,
    ) async {
      final app = _App(_off)..save = () => Future.error(StateError('offline'));
      await app.pump(tester);
      await app.open(tester);
      await tester.tap(find.text(_turnOn));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't reach the assistant."), findsOneWidget);
      app.switchTo('co2');
      await tester.pumpAndSettle();
      expect(find.text("Couldn't reach the assistant."), findsNothing);
    });

    testWidgets('works once at a time', variant: _desktop, (tester) async {
      final held = Completer<AssistantSwitchResult>();
      final app = _App(_off)..save = () => held.future;
      await app.pump(tester);
      await app.open(tester);
      await tester.tap(find.text(_turnOn));
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(app.saves, hasLength(1));
      held.complete(AssistantSwitchResult.saved);
      await tester.pumpAndSettle();
      expect(find.text(_allow), findsOneWidget);
    });

    testWidgets(
      'for a company the user then left turns nothing on in the '
      'one they went to',
      variant: _desktop,
      (tester) async {
        final held = Completer<AssistantSwitchResult>();
        final app = _App(_off)..save = () => held.future;
        await app.pump(tester);
        await app.open(tester);
        await tester.tap(find.text(_turnOn));
        await tester.pump();

        app.switchTo('co2');
        await tester.pumpAndSettle();
        // The other company's own welcome, and its button works.
        await app.read(tester);
        expect(find.textContaining('People in Globex can ask'), findsOneWidget);
        expect(find.text(_turnOn), findsOneWidget);

        held.complete(AssistantSwitchResult.saved);
        await tester.pumpAndSettle();
        expect(app.controller.entry, AssistantEntry.optIn);
        expect(app._availability['co2'], _off);
      },
    );

    testWidgets('waits for a connection, and says so', variant: _desktop, (
      tester,
    ) async {
      final app = _App(_off);
      await app.pump(tester);
      app.online.add(false);
      await app.open(tester);
      expect(find.text('The assistant needs a connection.'), findsOneWidget);
      await tester.tap(find.text(_turnOn), warnIfMissed: false);
      await tester.pump();
      expect(app.saves, isEmpty);

      app.online.add(true);
      await tester.pumpAndSettle();
      expect(find.text('The assistant needs a connection.'), findsNothing);
    });
  });

  testWidgets(
    'a consent the server refuses, the company being off after '
    'all, goes back and says why',
    variant: _desktop,
    (tester) async {
      final app = _App(_unagreed)
        ..status = 403
        ..body = '{"error_type":"assistant_disabled","message":"Off"}';
      await app.pump(tester);
      await app.open(tester);
      await _tapInView(tester, find.text(_allow));
      await tester.pumpAndSettle();
      expect(find.text(_turnOn), findsOneWidget);
      expect(
        find.text('The assistant is turned off right now.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('What\'s New opens it, and leaves it open', variant: _desktop, (
    tester,
  ) async {
    final app = _App(_off);
    await app.pump(tester);
    final context = tester.element(find.byType(AssistantSidebarRow));
    for (var i = 0; i < 2; i++) {
      await followWhatsNewResult(context, const WhatsNewOpenAssistant());
      await tester.pumpAndSettle();
      expect(find.byType(AssistantWelcome), findsOneWidget);
    }

    // Turned off while the notes were read.
    app.controller.close();
    app._availability['co1'] = _plan;
    app.switchTo('co1');
    if (!context.mounted) return;
    await followWhatsNewResult(context, const WhatsNewOpenAssistant());
    await tester.pumpAndSettle();
    expect(app.controller.isOpen, isFalse);
  });

  testWidgets(
    'Esc closes it, and neither Enter nor Space agrees to '
    'anything as it opens',
    variant: _desktop,
    (tester) async {
      final app = _App(_off);
      await app.pump(tester);
      await app.open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(app.saves, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.controller.isOpen, isFalse);
    },
  );

  testWidgets(
    'what is agreed to comes before the button that agrees, and fades out '
    'until it is read',
    variant: _desktop,
    (tester) async {
      double fade() => tester
          .widget<AnimatedOpacity>(
            find.descendant(
              of: find.byType(AssistantWelcome),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;
      final app = _App(_unagreed);
      await app.pump(tester, size: const Size(1200, 560));
      await app.open(tester);
      expect(fade(), 1);
      expect(find.text(_allow).hitTestable(), findsNothing);
      final words = find.descendant(
        of: find.byType(AssistantWelcome),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(words, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(fade(), 0);
      // They come after all of it.
      expect(
        tester.getTopLeft(find.text(_allow)).dy,
        greaterThan(
          tester
              .getBottomLeft(
                find.text("Just for you, from the assistant's menu."),
              )
              .dy,
        ),
      );

      // All of it in view.
      tester.view.physicalSize = const Size(1200, 1400);
      await tester.pumpAndSettle();
      expect(fade(), 0);
    },
  );

  testWidgets('a screen reader hears its headings', variant: _desktop, (
    tester,
  ) async {
    final app = _App(_unagreed);
    await app.pump(tester);
    await app.open(tester, read: false);
    for (final heading in [
      'Ask questions, check records, prepare changes',
      'Before you turn it on',
    ]) {
      if (heading.startsWith('Before')) await app.read(tester);
      final data = tester.getSemantics(find.text(heading)).getSemanticsData();
      expect(data.flagsCollection.isHeader, isTrue, reason: heading);
      expect(data.headingLevel, 2, reason: heading);
    }
  });

  group('the Settings page', () {
    testWidgets('turned on, opens it where it is', variant: _desktop, (
      tester,
    ) async {
      final app = _App(_off);
      await app.pump(tester);
      app.router.go('/settings');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      // The page waited for the server's copy of the company already.
      expect(app.saves, [('co1', true, false)]);
      expect(find.byType(AssistantWelcome), findsOneWidget);
      await app.read(tester);
      expect(find.text(_allow), findsOneWidget);
      expect(app.services.toasts.toasts, isEmpty);
    });

    testWidgets(
      'a change that failed does not say it is saved',
      variant: _desktop,
      (tester) async {
        final app = _App(_off)..save = () async => AssistantSwitchResult.failed;
        await app.pump(tester);
        app.router.go('/settings');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(app.controller.isOpen, isFalse);
        expect(app.services.toasts.toasts, isEmpty);
      },
    );

    testWidgets(
      'a change still on its way says it is saved, and opens '
      'nothing',
      variant: _desktop,
      (tester) async {
        final app = _App(_off)..save = () async => AssistantSwitchResult.queued;
        await app.pump(tester);
        app.router.go('/settings');
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(app.controller.isOpen, isFalse);
        expect(app.services.toasts.toasts, isNotEmpty);
        await tester.pump(const Duration(seconds: 10));
      },
    );
  });

  group('on a phone', () {
    testWidgets(
      'the app bar opens it as a page, dotted until then',
      variant: _phone,
      (tester) async {
        final app = _App(_off);
        await app.pump(tester, size: const Size(390, 844));
        Badge badge() => tester.widget<Badge>(
          find.descendant(
            of: find.byType(AssistantAppBarButton),
            matching: find.byType(Badge),
          ),
        );
        expect(badge().isLabelVisible, isTrue);
        expect(find.byTooltip('AI assistant · New'), findsOneWidget);

        await app.open(tester, appBar: true);
        expect(find.byType(AssistantPhonePage), findsOneWidget);
        expect(find.text(_turnOn), findsOneWidget);

        await _tapInView(tester, find.text('Not now'));
        await tester.pumpAndSettle();
        expect(find.byType(AssistantPhonePage), findsNothing);
        expect(badge().isLabelVisible, isFalse);
      },
    );

    for (final (name, size, scale) in [
      ('a small one', const Size(320, 568), 1.0),
      ('one on its side', const Size(667, 375), 1.0),
      ('twice the text size', const Size(390, 844), 2.0),
      ('one on its side at twice the text size', const Size(667, 375), 2.0),
    ]) {
      testWidgets('its buttons can be reached on $name', variant: _phone, (
        tester,
      ) async {
        final app = _App(_off);
        await app.pump(tester, size: size, textScale: scale);
        await app.open(tester, appBar: true);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text(_turnOn));
        await tester.pumpAndSettle();
        await tester.tap(find.text(_turnOn));
        await tester.pump(const Duration(seconds: 1));
        await tester.ensureVisible(find.text(_allow));
        await tester.pumpAndSettle();
        await _tapInView(tester, find.text(_allow));
        await tester.pumpAndSettle();
        expect(app.controller.entry, AssistantEntry.chat);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('a plan without it', () {
    testWidgets(
      'gets out of the way of the Plan page, on a narrow window '
      'too',
      variant: _desktop,
      (tester) async {
        final app = _App(_plan);
        await app.pump(tester, size: const Size(390, 844));
        await app.open(tester, appBar: true);
        expect(find.byType(AssistantPhonePage), findsOneWidget);
        // No billing portal to open: it goes to the Plan page.
        await tester.tap(find.text('Upgrade'));
        await tester.pumpAndSettle();
        expect(find.byType(AssistantPhonePage), findsNothing);
        expect(find.text('the Plan page'), findsOneWidget);
      },
    );

    testWidgets(
      'says which plans have it, and offers its owner the upgrade',
      variant: _desktop,
      (tester) async {
        final app = _App(_plan);
        await app.pump(tester);
        await app.open(tester);
        expect(
          find.text('Ask questions, check records, prepare changes'),
          findsOneWidget,
        );
        expect(
          find.text('The AI assistant is part of Pro and Enterprise.'),
          findsOneWidget,
        );
        expect(find.text('Upgrade'), findsOneWidget);
        expect(find.textContaining('Anthropic'), findsNothing);
        expect(app.requests, isEmpty);
      },
    );

    testWidgets(
      'sells nothing on a store build that may not',
      variant: _phone,
      (tester) async {
        final app = _App(_plan);
        await app.pump(tester, size: const Size(390, 844));
        await app.open(tester, appBar: true);
        expect(
          find.text('The AI assistant is part of Pro and Enterprise.'),
          findsOneWidget,
        );
        expect(find.text('Upgrade'), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
      },
    );

    testWidgets(
      'offers no upgrade to someone who can\'t make it',
      variant: _desktop,
      (tester) async {
        final app = _App(_plan, owner: false);
        await app.pump(tester);
        await app.open(tester);
        expect(
          find.text('The AI assistant is part of Pro and Enterprise.'),
          findsOneWidget,
        );
        expect(find.text('Upgrade'), findsNothing);
      },
    );
  });
}
