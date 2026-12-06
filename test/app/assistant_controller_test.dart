import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';

import '../_assistant_turn_harness.dart';

AuthSession _session({
  String companyId = 'co1',
  bool hosted = true,
  bool admin = false,
  AssistantAvailability assistant = const AssistantAvailability(
    available: true,
    consentVersion: 1,
    consentedVersion: 1,
    toolsHash: 'h',
  ),
}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: hosted,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: companyId,
  companies: [
    AuthCompany(
      id: companyId,
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: admin,
      isOwner: false,
      assistant: assistant,
    ),
  ],
);

class _Harness {
  _Harness({AuthSession? session, this.status = 200, this.hold}) {
    this.session.value = session ?? _session();
    controller = AssistantController(
      session: this.session,
      prefs: prefs,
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
          requests.add('${req.method} ${req.url.path} ${req.body}');
          await hold?.future;
          return http.Response(body, status);
        }),
      ),
      loadClients: (_, _) async => {},
      saveAvailability: (companyId, json) async => saved[companyId] = json,
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
      selfHostedEnabled: selfHosted,
      sendReport: (message) async => reports.add(message),
      requestRefresh: () => refreshes++,
    );
  }

  int status;
  String body = '{}';
  var refreshes = 0;

  /// Holds every response until completed.
  final Completer<void>? hold;
  final session = ValueNotifier<AuthSession?>(null);
  final prefs = DevicePrefsStore(null);
  final selfHosted = ValueNotifier(false);
  final requests = <String>[];
  final saved = <String, String>{};
  final reports = <String>[];
  late final AssistantController controller;
}

void main() {
  test('available and agreed: the chat, which opens and closes', () {
    final h = _Harness();
    expect(h.controller.entry, AssistantEntry.chat);
    expect(h.controller.isNew, isTrue);
    h.controller.toggle();
    expect(h.controller.isOpen, isTrue);
    expect(h.controller.isNew, isFalse);
    expect(h.prefs.read(DevicePrefKeys.assistantSeen), isTrue);
    h.controller.toggle();
    expect(h.controller.isOpen, isFalse);
  });

  test('only what both the server and this app have is suggested', () {
    final h = _Harness(
      session: _session(
        assistant: const AssistantAvailability(
          available: true,
          consentVersion: 1,
          consentedVersion: 1,
          toolsHash: 'h',
          tools: ['find_setting', 'a_newer_apps_tool'],
        ),
      ),
    );
    expect(h.controller.offers('find_setting'), isTrue);
    expect(h.controller.offers('open_screen'), isFalse);
    expect(h.controller.offers('a_newer_apps_tool'), isFalse);
  });

  test('what a user may not use is not suggested to them', () {
    bool offers(String tool, {bool admin = false, String permissions = ''}) {
      final session = _session(
        admin: admin,
        assistant: const AssistantAvailability(
          available: true,
          consentVersion: 1,
          consentedVersion: 1,
          toolsHash: 'h',
          tools: [
            'get_settings',
            'build_report',
            'find_setting',
            'cashflow_outlook',
            'late_payers',
            'explain_invoice',
          ],
        ),
      );
      final me = session.companies.single;
      return _Harness(
        session: AuthSession(
          baseUrl: session.baseUrl,
          isHosted: false,
          accountId: 'acc',
          userId: 'u1',
          currentCompanyId: me.id,
          companies: [
            AuthCompany(
              id: me.id,
              name: 'Co',
              displayName: 'Co',
              permissions: permissions,
              isAdmin: admin,
              isOwner: false,
              assistant: me.assistant,
            ),
          ],
        ),
      ).controller.offers(tool);
    }

    expect(offers('get_settings'), isFalse);
    expect(offers('get_settings', admin: true), isTrue);
    expect(offers('build_report'), isFalse);
    expect(offers('build_report', permissions: 'view_reports'), isTrue);
    expect(offers('find_setting'), isTrue);
    // The dashboard's own figures.
    for (final tool in ['cashflow_outlook', 'late_payers']) {
      expect(offers(tool), isFalse);
      expect(offers(tool, permissions: 'view_dashboard'), isTrue);
      expect(offers(tool, admin: true), isTrue);
    }
    expect(offers('explain_invoice', permissions: 'view_client'), isFalse);
    expect(offers('explain_invoice', permissions: 'view_invoice'), isTrue);
  });

  test('hidden means it never opens', () {
    final h = _Harness(
      session: _session(assistant: AssistantAvailability.missing),
    );
    expect(h.controller.entry, AssistantEntry.hidden);
    h.controller.open();
    expect(h.controller.isOpen, isFalse);
  });

  test('self-hosted waits for the debug toggle', () {
    final h = _Harness(session: _session(hosted: false));
    expect(h.controller.entry, AssistantEntry.hidden);
    h.selfHosted.value = true;
    expect(h.controller.entry, AssistantEntry.chat);
  });

  test('consent is recorded on the server, then locally', () async {
    final h = _Harness(
      session: _session(
        assistant: const AssistantAvailability(
          available: true,
          consentVersion: 1,
          toolsHash: 'h',
        ),
      ),
    );
    expect(h.controller.entry, AssistantEntry.consent);

    await h.controller.giveConsent();

    expect(h.requests.single, 'POST /api/v1/assistant/consent {"version":1}');
    expect(jsonDecode(h.saved['co1']!)['consented_version'], 1);
    expect(h.controller.entry, AssistantEntry.chat);
  });

  test('a refused consent changes nothing', () async {
    final h = _Harness(
      status: 403,
      session: _session(
        assistant: const AssistantAvailability(
          available: true,
          consentVersion: 1,
          toolsHash: 'h',
        ),
      ),
    );
    await expectLater(h.controller.giveConsent(), throwsA(anything));
    expect(h.saved, isEmpty);
    expect(h.controller.entry, AssistantEntry.consent);
    expect(h.controller.isConsentBusy, isFalse);
  });

  test('turning it off withdraws consent and closes the panel', () async {
    final h = _Harness();
    h.controller.open();
    await h.controller.withdrawConsent();
    expect(h.requests.single, startsWith('DELETE /api/v1/assistant/consent'));
    expect(h.controller.entry, AssistantEntry.consent);
    expect(h.controller.isOpen, isFalse);
  });

  test('a company switch starts a new conversation', () {
    final h = _Harness();
    final first = h.controller.conversation;
    h.session.value = _session(companyId: 'co2');
    expect(identical(h.controller.conversation, first), isFalse);
  });

  test('a report carries the question and the reply', () async {
    final h = _Harness();
    expect(h.controller.canReport, isTrue);
    await h.controller.report(question: 'overdue?', reply: 'Two are.');
    expect(h.reports.single, contains('Question:\noverdue?'));
    expect(h.reports.single, contains('Reply:\nTwo are.'));
  });

  test('signing out closes the panel', () {
    final h = _Harness();
    h.controller.open();
    h.session.value = null;
    expect(h.controller.isOpen, isFalse);
    expect(h.controller.entry, AssistantEntry.hidden);
  });

  test(
    'an Apple build asks on this install too, whatever the server holds',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final h = _Harness();
        // Agreed on the server (another device), not here.
        expect(h.controller.entry, AssistantEntry.consent);

        await h.controller.giveConsent();

        expect(h.controller.entry, AssistantEntry.chat);
        expect(h.prefs.read(DevicePrefKeys.assistantInstallConsent), '1');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test(
    'a consent saves to the company it was given in, even after a switch',
    () async {
      final hold = Completer<void>();
      const offered = AssistantAvailability(
        available: true,
        consentVersion: 1,
        toolsHash: 'h',
      );
      final h = _Harness(
        hold: hold,
        session: _session(assistant: offered),
      );
      final consent = h.controller.giveConsent();

      // The user moves to another company while the request is out.
      h.session.value = AuthSession(
        baseUrl: 'https://example.com',
        isHosted: true,
        accountId: 'acc',
        userId: 'u1',
        currentCompanyId: 'co2',
        companies: [
          const AuthCompany(
            id: 'co2',
            name: 'Other',
            displayName: 'Other',
            permissions: '',
            isAdmin: true,
            isOwner: false,
            assistant: AssistantAvailability(
              available: false,
              reason: AssistantUnavailableReason.companyOff,
            ),
          ),
        ],
      );
      hold.complete();
      await consent;

      expect(h.saved.keys, ['co1']);
      final stored = jsonDecode(h.saved['co1']!) as Map;
      expect(stored['available'], isTrue);
      expect(stored['consented_version'], 1);
      // The company on screen keeps its own state.
      expect(h.controller.entry, isNot(AssistantEntry.chat));
    },
  );

  test('a stale refresh that lands after a consent does not undo it', () async {
    const offered = AssistantAvailability(
      available: true,
      consentVersion: 1,
      toolsHash: 'h',
    );
    final h = _Harness(session: _session(assistant: offered));
    await h.controller.giveConsent();
    expect(h.controller.entry, AssistantEntry.chat);

    // The row this device wrote echoes back, then a /refresh that left
    // before the consent writes the old answer over it.
    h.session.value = _session(assistant: offered.withConsent(1));
    h.session.value = _session(assistant: offered);

    expect(h.controller.entry, AssistantEntry.chat);
  });

  test(
    'a consent withdrawn elsewhere is followed, even against a refresh',
    () async {
      const offered = AssistantAvailability(
        available: true,
        consentVersion: 1,
        toolsHash: 'h',
      );
      final h = _Harness(session: _session(assistant: offered));
      await h.controller.giveConsent();
      expect(h.controller.entry, AssistantEntry.chat);

      // Withdrawn on the web: the server refuses the next message.
      h
        ..status = 403
        ..body = '{"error_type":"consent_required","message":"Consent"}';
      await h.controller.conversation.send('What is overdue?');
      expect(h.controller.entry, AssistantEntry.consent);

      // A refresh that still carries this device's old answer doesn't bring
      // the chat back.
      h.session.value = _session(assistant: offered);
      expect(h.controller.entry, AssistantEntry.consent);
    },
  );

  test('a changed tool set asks for a refresh', () async {
    final h = _Harness()
      ..status = 409
      ..body = '{"error_type":"tools_changed","message":"Changed"}';
    await h.controller.conversation.send('What is overdue?');
    expect(h.refreshes, 1);
  });

  test('while a company switch or sign-out is under way, no change may '
      'start', () async {
    final h = _Harness();
    final vm = h.controller.conversation;
    expect(vm.mayApprove, isTrue);

    final gate = Completer<void>();
    final change = h.controller.whileSessionChanges(() => gate.future);
    expect(h.controller.sessionChanging, isTrue);
    expect(vm.mayApprove, isFalse);

    gate.complete();
    await change;
    expect(h.controller.sessionChanging, isFalse);
    expect(vm.mayApprove, isTrue);
  });

  test('with no change being made, a sign-out waits for nothing', () async {
    final h = _Harness();
    await h.controller.changeSettled(timeout: const Duration(seconds: 1));
  });
}
