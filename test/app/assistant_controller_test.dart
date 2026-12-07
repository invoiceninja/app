import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/assistant_switch.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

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
      saveSwitch: (companyId, {required on, required fetchFirst}) async {
        switches.add((companyId, on));
        return switched;
      },
      now: () => clock,
    );
  }

  int status;
  String body = '{}';
  var refreshes = 0;

  /// The company switches saved, and what came of them.
  final switches = <(String, bool)>[];
  var switched = AssistantSwitchResult.saved;
  var clock = DateTime.utc(2026, 12, 7, 12);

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

  test('the assistant off for everyone is not the company\'s doing: the chat '
      'says it is off, and a refresh is asked for', () async {
    final h = _Harness(session: _session(admin: true))
      ..status = 403
      ..body = '{"error_type":"assistant_disabled","message":"Off"}';
    h.controller.open();
    await h.controller.conversation.send('What is overdue?');

    expect(h.controller.entry, AssistantEntry.chat);
    expect(h.controller.isOpen, isTrue);
    expect(h.saved, isEmpty);
    expect(
      (h.controller.conversation.items.last as AssistantReplyItem).notice,
      AssistantNotice.off,
    );
    expect(h.refreshes, 1);

    // The company did turn it off: the refresh says so.
    h.session.value = _session(
      admin: true,
      assistant: const AssistantAvailability(
        available: false,
        reason: AssistantUnavailableReason.companyOff,
      ),
    );
    expect(h.controller.entry, AssistantEntry.optIn);
  });

  test('a company turned on here before the server had it goes back to off '
      'when consent is refused', () async {
    final h =
        _Harness(
            session: _session(
              admin: true,
              assistant: const AssistantAvailability(
                available: false,
                reason: AssistantUnavailableReason.companyOff,
                consentVersion: 1,
              ),
            ),
          )
          ..status = 403
          ..body = '{"error_type":"assistant_disabled","message":"Off"}';
    await h.controller.companyOptIn(on: true);
    expect(h.controller.entry, AssistantEntry.consent);

    await expectLater(h.controller.giveConsent(), throwsA(anything));
    expect(h.controller.entry, AssistantEntry.optIn);
    expect(h.refreshes, 1);
  });

  group('turning it on for the company', () {
    const off = AssistantAvailability(
      available: false,
      reason: AssistantUnavailableReason.companyOff,
      consentVersion: 1,
      toolsHash: 'h',
    );

    test('is new to its admin until they open it', () {
      final h = _Harness(session: _session(admin: true, assistant: off));
      expect(h.controller.isNew, isTrue);
      h.controller.open();
      expect(h.controller.isOpen, isTrue);
      expect(h.controller.isNew, isFalse);

      final member = _Harness(session: _session(assistant: off));
      expect(member.controller.isNew, isFalse);
    });

    test('once the server has it, asks for the admin\'s own consent and '
        'for a refresh', () async {
      final h = _Harness(session: _session(admin: true, assistant: off));
      final saved = h.controller.setForCompany(on: true);
      expect(h.controller.isSwitching, isTrue);
      expect(await saved, AssistantSwitchResult.saved);
      expect(h.controller.isSwitching, isFalse);
      expect(h.switches, [('co1', true)]);
      expect(h.controller.entry, AssistantEntry.consent);
      expect(h.refreshes, 1);
    });

    test('until the server has it, asks for nothing', () async {
      for (final result in [
        AssistantSwitchResult.queued,
        AssistantSwitchResult.failed,
        AssistantSwitchResult.refused,
      ]) {
        final h = _Harness(session: _session(admin: true, assistant: off))
          ..switched = result;
        expect(await h.controller.setForCompany(on: true), result);
        expect(h.controller.entry, AssistantEntry.optIn, reason: '$result');
        expect(h.saved, isEmpty);
      }
    });

    test('is not undone by a refresh already under way, but is by a later '
        'one', () async {
      final h = _Harness(session: _session(admin: true, assistant: off));
      await h.controller.setForCompany(on: true);
      h.session.value = _session(admin: true, assistant: off);
      expect(h.controller.entry, AssistantEntry.consent);

      h.clock = h.clock.add(const Duration(minutes: 2));
      h.session.value = _session(admin: true, assistant: off);
      expect(h.controller.entry, AssistantEntry.optIn);
    });

    test('is undone by turning it off again', () async {
      final h = _Harness(session: _session(admin: true, assistant: off));
      await h.controller.setForCompany(on: true);
      await h.controller.setForCompany(on: false);
      h.session.value = _session(admin: true, assistant: off);
      expect(h.controller.entry, AssistantEntry.optIn);
    });

    test('is an admin\'s', () async {
      final h = _Harness();
      await expectLater(
        h.controller.setForCompany(on: false),
        throwsStateError,
      );
      expect(h.switches, isEmpty);
    });

    test('starts no conversation: one pins its tools when it is made', () {
      final h = _Harness(session: _session(admin: true, assistant: off));
      h.controller
        ..open()
        ..focus();
      h.session.value = _session(
        admin: true,
        assistant: const AssistantAvailability(
          available: true,
          consentVersion: 1,
          consentedVersion: 1,
          toolsHash: 'newer',
        ),
      );
      expect(h.controller.conversation.toolsHash, 'newer');
    });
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

  group('a change to quotes', () {
    const quote = {
      'id': 'Q1',
      'number': 'Q-1',
      'client_id': 'c1',
      'status_id': '1',
      'amount': 100,
      'user_id': 'someone',
    };
    final checked = <(AssistantDoc, List<String>)>[];

    AssistantController controller({
      String permissions = 'edit_quote',
      int modules = -1,
      bool clientUnread = false,
    }) {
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
              permissions: permissions,
              isAdmin: false,
              isOwner: false,
              enabledModules: modules,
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
      return AssistantController(
        session: session,
        prefs: DevicePrefsStore(null),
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
            final tool =
                ((jsonDecode(req.body) as Map)['params'] as Map)['name'];
            return http.Response(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': 1,
                'result': {
                  'isError': false,
                  'structuredContent': {
                    'status': 200,
                    'body': {
                      'data': tool == 'quotes'
                          ? quote
                          : {'id': 'c1', 'contacts': <Object?>[]},
                    },
                  },
                },
              }),
              200,
            );
          }),
        ),
        loadClients: (_, _) async => {},
        saveAvailability: (_, _) async {},
        companyCurrencyId: (_) => '1',
        companyCurrencyCode: (_) => 'USD',
        locale: ValueNotifier(null),
        writesEnabled: ValueNotifier(true),
        deviceChecks: (_, doc, ids) async {
          checked.add((doc, ids));
          return const AssistantDeviceChecks(
            filesEInvoices: true,
            isVerifactu: true,
          );
        },
        refreshAfterWrite: (_, _, _) async {},
        createDefaults: (_, id) async => clientUnread
            ? throw const AssistantReadFailed()
            : const AssistantCreateDefaults(validDays: 14),
      );
    }

    Future<AssistantCardData> card(AssistantController c, String tool) =>
        c.conversation.loadCard!(
          AssistantPendingWrite(
            toolUseId: 'tu_1',
            name: tool,
            call: mapAssistantToolCall(tool, {
              'quote_ids': ['Q1'],
            }, phase: AssistantPhase.pitchWrites),
            tainted: const {},
          ),
        );

    test('is checked as quotes: this device\'s, and by the quote '
        'permission', () async {
      checked.clear();
      final data = await card(controller(), 'mark_quotes_sent');
      expect(checked.single.$1, AssistantDoc.quote);
      expect(checked.single.$2, ['Q1']);
      expect(data.plan!.sendIds, ['Q1']);
      expect(data.blockedKey, isNull);
      expect(data.defaults['c1']!.validDays, 14);

      final invoicesOnly = await card(
        controller(permissions: 'edit_invoice'),
        'mark_quotes_sent',
      );
      expect(
        invoicesOnly.plan!.rows.single.skipReasonKey,
        'assistant_skip_no_edit',
      );

      final off = await card(controller(modules: 0), 'mark_quotes_sent');
      expect(off.blockedKey, 'assistant_module_off');
    });

    test('a conversion whose client this device can\'t load fails, to be '
        'retried; marking one sent only says less', () async {
      final c = controller(clientUnread: true);
      await expectLater(
        card(c, 'convert_quotes'),
        throwsA(isA<AssistantReadFailed>()),
      );
      final sent = await card(c, 'mark_quotes_sent');
      expect(sent.defaults, isEmpty);
      expect(sent.plan!.sendIds, ['Q1']);
    });
  });

  group('a payment', () {
    AssistantController controller({
      String permissions = 'create_payment',
      int modules = -1,
      required List<String> refreshed,
      bool clientUnread = false,
      bool clientMissing = false,
      bool clientArchived = false,
      AssistantCreateDefaults? defaults,
    }) => AssistantController(
      session: ValueNotifier<AuthSession?>(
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
              permissions: permissions,
              isAdmin: false,
              isOwner: false,
              enabledModules: modules,
              assistant: const AssistantAvailability(
                available: true,
                consentVersion: 1,
                consentedVersion: 1,
                toolsHash: 'h',
              ),
            ),
          ],
        ),
      ),
      prefs: DevicePrefsStore(null),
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
          final params = (jsonDecode(req.body) as Map)['params'] as Map;
          if (clientMissing && params['name'] == 'clients') {
            return http.Response(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': 1,
                'result': {
                  'isError': true,
                  'structuredContent': {
                    'status': 400,
                    'body': {'message': 'No query results for model'},
                  },
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'result': {
                'isError': false,
                'structuredContent': {
                  'status': 200,
                  'body': {
                    'data': switch (params['name']) {
                      'vendors' => [
                        {'id': 'V1', 'name': 'Staples Inc'},
                      ],
                      'invoices' => {
                        'id': 'A',
                        'client_id': 'c1',
                        'status_id': defaults == null ? '2' : '1',
                        'amount': 100,
                        'balance': 100,
                      },
                      'payments' => <Object?>[],
                      'recurring_invoices' => [
                        {'id': 'R1', 'number': 'R0001', 'frequency_id': '5'},
                      ],
                      _ => {
                        'id': 'c1',
                        'contacts': <Object?>[],
                        'archived_at': clientArchived ? 5 : 0,
                      },
                    },
                  },
                },
              },
            }),
            200,
          );
        }),
      ),
      loadClients: (_, ids) async => {
        for (final id in ids) id: const AssistantClientInfo(name: 'Acme'),
      },
      saveAvailability: (_, _) async {},
      companyCurrencyId: (_) => '1',
      companyCurrencyCode: (_) => 'USD',
      locale: ValueNotifier(null),
      writesEnabled: ValueNotifier(true),
      deviceChecks: (_, _, _) async => const AssistantDeviceChecks(
        filesEInvoices: false,
        isVerifactu: false,
      ),
      refreshAfterWrite: (_, _, _) async {},
      refreshClients: (_, ids) async => refreshed.addAll(ids),
      // Never asked for a payment, which has no lines or taxes.
      createDefaults: (_, _) async => clientMissing
          ? throw const AssistantReadFailed()
          : defaults ?? (throw StateError('not a document')),
      recordDefaults: (companyId, doc) async {
        expect((companyId, doc), ('co1', AssistantDoc.vendor));
        return const AssistantRecordDefaults(currencyId: '1');
      },
      paymentDefaults: (_, clientId, date) async => clientUnread
          ? throw const AssistantReadFailed()
          : AssistantPaymentDefaults(
              currencyCode: refreshed.contains(clientId) ? 'USD' : null,
            ),
    );

    Future<AssistantCardData> card(
      AssistantController c, {
      bool receipt = false,
    }) => c.conversation.loadCard!(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'enter_payment',
        call: mapAssistantToolCall('enter_payment', {
          'client_id': 'c1',
          'amount': 100,
          'email_receipt': receipt,
          'invoices': [
            {'invoice_id': 'A', 'amount': 100},
          ],
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      ),
    );

    test('its card is read with the client as the server has it now', () async {
      final data = await card(controller(refreshed: []));
      expect(data.payment!.isBlocked, isFalse);
      expect(data.clients['c1']!.name, 'Acme');
      expect(data.create, isNull);
      expect(data.blockedKey, isNull);
    });

    test('needs the permission, the module, and emails for a '
        'receipt', () async {
      final none = await card(controller(refreshed: [], permissions: ''));
      expect(none.blockedKey, 'assistant_no_create_payments');
      final off = await card(controller(refreshed: [], modules: 0));
      expect(off.blockedKey, 'assistant_module_off');
      expect(controller(refreshed: []).abilities.mayEnterPayment, isTrue);
      expect(
        controller(refreshed: [], modules: 0).abilities.mayEnterPayment,
        isFalse,
      );
    });

    test('marking invoices sent reads whether reminders follow', () async {
      final c = controller(
        refreshed: [],
        permissions: 'edit_invoice',
        defaults: const AssistantCreateDefaults(invoiceReminders: true),
      );
      final data = await c.conversation.loadCard!(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'mark_invoices_sent',
          call: mapAssistantToolCall('mark_invoices_sent', {
            'invoice_ids': ['A'],
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      );
      expect(data.plan!.sendIds, ['A']);
      expect(data.defaults['c1']!.invoiceReminders, isTrue);
    });

    test(
      'marking invoices paid reads whether they are then archived',
      () async {
        final c = controller(
          refreshed: [],
          permissions: 'edit_invoice,create_payment',
          defaults: const AssistantCreateDefaults(archivesInvoices: true),
        );
        final data = await c.conversation.loadCard!(
          AssistantPendingWrite(
            toolUseId: 'tu_1',
            name: 'mark_invoices_paid',
            call: mapAssistantToolCall('mark_invoices_paid', {
              'invoice_ids': ['A'],
            }, phase: AssistantPhase.pitchWrites),
            tainted: const {},
          ),
        );
        expect(data.plan!.sendIds, ['A']);
        expect(data.defaults['c1']?.archivesInvoices, isTrue);
      },
    );

    test('a new document\'s card has the day it was drawn', () async {
      final before = Date.today();
      final data =
          await controller(
            refreshed: [],
            defaults: const AssistantCreateDefaults(),
          ).conversation.loadCard!(
            AssistantPendingWrite(
              toolUseId: 'tu_1',
              name: 'create_invoice',
              call: mapAssistantToolCall('create_invoice', {
                'client_id': 'c1',
                'line_items': [
                  {'cost': 1, 'quantity': 1},
                ],
              }, phase: AssistantPhase.pitchWrites),
              tainted: const {},
            ),
          );
      expect(data.date, isNotNull);
      expect(data.date!.compareTo(before), greaterThanOrEqualTo(0));
      expect(data.date!.compareTo(Date.today()), lessThanOrEqualTo(0));
      // A payment has its own.
      expect((await card(controller(refreshed: []))).date, isNull);
    });

    test('a recurring invoice\'s card has its schedule, its client\'s defaults '
        'and what they have already, and needs the permission', () async {
      for (final (name, input) in [
        (
          'create_recurring_invoice',
          {
            'client_id': 'c1',
            'line_items': [
              {'cost': 1, 'quantity': 1},
            ],
            'frequency': 'weekly',
            'first_send_date': '2099-01-01',
          },
        ),
        (
          'make_invoice_recurring',
          {
            'invoice_id': 'A',
            'frequency': 'weekly',
            'first_send_date': '2099-01-01',
          },
        ),
      ]) {
        final write = AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: name,
          input: input,
          call: mapAssistantToolCall(
            name,
            input,
            phase: AssistantPhase.pitchWrites,
          ),
          tainted: const {},
        );
        Future<AssistantCardData> load(
          String permissions, {
          int modules = -1,
          bool archived = false,
        }) => controller(
          refreshed: [],
          permissions: permissions,
          modules: modules,
          clientArchived: archived,
          defaults: const AssistantCreateDefaults(autoBill: 'always'),
        ).conversation.loadCard!(write);

        final data = await load('create_recurring_invoice');
        expect(data.recurring!.schedule.first, const Date(2099, 1, 1));
        expect(data.recurring!.existing.single.id, 'R1');
        expect(
          data.recurring!.source?.id,
          name.startsWith('make') ? 'A' : null,
        );
        expect(data.create!.autoBill, 'always');
        expect(data.clients['c1']!.name, 'Acme');
        expect(data.date, isNotNull);
        expect(data.blockedKey, isNull);
        expect((AssistantWriteCard(write)..data = data).approvable, isTrue);
        expect(AssistantWriteCard(write).doc, AssistantDoc.recurringInvoice);

        expect(
          (await load('create_invoice')).blockedKey,
          'assistant_no_create_recurring',
        );
        // Nothing would ever be made for one; the model hears what would
        // help.
        final archived = AssistantWriteCard(write)
          ..data = await load('create_recurring_invoice', archived: true);
        expect(
          archived.data!.blockedKey,
          'assistant_recurring_client_archived',
        );
        expect(archived.approvable, isFalse);
        expect(archived.blockedText, contains('restore_records'));
        // The server asks only the permission: the app asks this too.
        expect(
          (await load('create_recurring_invoice', modules: 0)).blockedKey,
          'assistant_module_off',
        );
      }
    });

    test('a client this device can\'t load fails the card, to be '
        'retried', () async {
      await expectLater(
        card(controller(refreshed: [], clientUnread: true)),
        throwsA(isA<AssistantReadFailed>()),
      );
    });

    test('a client there isn\'t is refused, not retried', () async {
      final c = controller(refreshed: [], clientMissing: true);
      final paid = await card(c);
      expect(paid.payment!.problemKey, 'assistant_client_missing');

      final invoice = AssistantWriteCard(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'create_invoice',
          call: mapAssistantToolCall('create_invoice', {
            'client_id': 'c9',
            'line_items': [
              {'cost': 1, 'quantity': 1},
            ],
          }, phase: AssistantPhase.pitchWrites),
          tainted: const {},
        ),
      );
      invoice.data = await c.conversation.loadCard!(invoice.write);
      expect(invoice.data!.blockedKey, 'assistant_client_missing');
      expect(invoice.approvable, isFalse);
      // The model hears why, and can look again.
      expect(invoice.blockedText, contains('find_clients'));
    });

    test('adding a record reads this device\'s defaults and those like it, '
        'and needs the permission', () async {
      final write = AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: 'create_vendor',
        call: mapAssistantToolCall('create_vendor', {
          'name': 'Staples',
        }, phase: AssistantPhase.pitchWrites),
        tainted: const {},
      );
      final data = await controller(
        refreshed: [],
        permissions: 'create_vendor',
      ).conversation.loadCard!(write);
      expect(data.record!.draft.currencyId, '1');
      expect(data.record!.similar.single.label, 'Staples Inc');
      // No document's client, nor its defaults.
      expect(data.create, isNull);
      expect(data.blockedKey, isNull);

      final refused = await controller(refreshed: []).conversation.loadCard!(
        write,
      );
      expect(refused.blockedKey, 'assistant_no_create_vendors');
    });
  });
}
