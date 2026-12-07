import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/company_switched_exception.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

import '../_assistant_turn_harness.dart';

AuthSession _session(String companyId) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: companyId,
  companies: [
    for (final id in ['co1', 'co2'])
      AuthCompany(
        id: id,
        name: id,
        displayName: id,
        permissions: '',
        isAdmin: true,
        isOwner: true,
        assistant: const AssistantAvailability(
          available: true,
          consentVersion: 1,
          consentedVersion: 1,
          toolsHash: 'h',
        ),
      ),
  ],
);

ApiCredentials _credentials(String companyId) => ApiCredentials(
  baseUrl: 'https://example.com',
  token: 't_$companyId',
  companyId: companyId,
);

final _invoice = AssistantDocFacts.fromJson(const {
  'id': 'A1',
  'number': '0042',
  'client_id': 'c1',
  'status_id': '2',
});

AssistantBulkPlan _plan(
  AssistantBulkKind kind, {
  AssistantDoc doc = AssistantDoc.invoice,
  int? level,
}) => AssistantBulkPlan(
  kind,
  [AssistantPlanRow(_invoice)],
  doc: doc,
  reminderLevel: level,
);

void main() {
  late ValueNotifier<AuthSession?> session;
  late ValueNotifier<ApiCredentials?> credentials;
  late List<http.Request> requests;
  late AssistantController controller;

  setUp(() {
    session = ValueNotifier(_session('co1'));
    credentials = ValueNotifier(_credentials('co1'));
    requests = [];
    controller = AssistantController(
      session: session,
      prefs: DevicePrefsStore(null),
      api: ApiClient(
        credentials: credentials,
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
        httpClient: assistantTurnClient((req) async {
          requests.add(req);
          return http.Response(
            jsonEncode({
              'subject': 'Reminder 0042',
              'body': '<p>Please pay</p>',
              'wrapper': r'<html>$body</html>',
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
      deviceChecks: (_, _, _) async => const AssistantDeviceChecks(
        filesEInvoices: false,
        isVerifactu: false,
      ),
      refreshAfterWrite: (_, _, _) async {},
    );
  });

  test('an email is read as the server renders it for that record, with the '
      'template saved for its client, and nothing else is asked', () async {
    final read = controller.conversation.readEmail!;
    for (final (plan, template, entity) in [
      (_plan(AssistantBulkKind.email), 'email_template_invoice', 'invoice'),
      (
        _plan(AssistantBulkKind.remind, level: 2),
        'email_template_reminder2',
        'invoice',
      ),
      (
        _plan(AssistantBulkKind.email, doc: AssistantDoc.quote),
        'email_template_quote',
        'quote',
      ),
    ]) {
      requests.clear();
      final email = await read(plan, _invoice);
      expect(email.subject, 'Reminder 0042');
      expect(email.wrapper, '<html><p>Please pay</p></html>');
      expect(requests.single.url.path, '/api/v1/templates');
      expect(jsonDecode(requests.single.body), {
        'entity': entity,
        'entity_id': 'A1',
        'template': template,
        // Blank, which the server fills from the client's own settings.
        'subject': '',
        'body': '',
      });
    }
  });

  test('after a company switch the old chat\'s is refused, never read with the '
      'other company\'s token', () async {
    final read = controller.conversation.readEmail!;
    session.value = _session('co2');
    credentials.value = _credentials('co2');
    await expectLater(
      read(_plan(AssistantBulkKind.email), _invoice),
      throwsA(isA<CompanySwitchedException>()),
    );
    expect(requests, isEmpty);
  });
}
