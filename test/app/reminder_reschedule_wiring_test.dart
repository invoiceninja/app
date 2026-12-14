import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/group_setting_api_model.dart';
import 'package:admin/data/repositories/sync_repository.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

/// Through the real `Services` graph: a company, group or client save that
/// changes a reminder setting is followed by exactly one
/// `POST /invoices/update_reminders`, sent after the save has landed, and a
/// save that changes none sends none (docs/settings-screens.md § A reminder
/// setting change reschedules the invoices already sent).
void main() {
  const co = 'co1';
  const reminders = 'POST update_reminders';

  late ShellFixture fixture;
  late List<String> requests;
  // Holds the next company PUT while non-null.
  Completer<void>? companyGate;
  late int remindersStatus;

  setUp(() async {
    requests = [];
    companyGate = null;
    remindersStatus = 200;
    var stamp = 1800000100;
    fixture = await buildFixture(
      companies: const [
        FakeCompany(
          id: co,
          name: 'Acme Ltd',
          settings: {'enable_reminder1': false, 'num_days_reminder1': 7},
        ),
      ],
      currentCompanyId: co,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        final json = {'content-type': 'application/json'};
        http.Response echo(String label, String id) {
          requests.add(label);
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'data': {...sent, 'id': id, 'updated_at': ++stamp},
            }),
            200,
            headers: json,
          );
        }

        if (request.method == 'PUT' && path == '/api/v1/companies/$co') {
          final gate = companyGate;
          if (gate != null) {
            companyGate = null;
            await gate.future;
          }
          return echo('PUT company', co);
        }
        if (request.method == 'PUT' && path == '/api/v1/group_settings/g_1') {
          return echo('PUT group', 'g_1');
        }
        if (request.method == 'PUT' && path == '/api/v1/clients/cl_1') {
          return echo('PUT client', 'cl_1');
        }
        if (request.method == 'POST' &&
            path == '/api/v1/invoices/update_reminders') {
          requests.add(reminders);
          return http.Response(
            jsonEncode(
              remindersStatus == 200
                  ? {'message': 'Updating reminders'}
                  : {'message': 'This action is unauthorized.'},
            ),
            remindersStatus,
            headers: json,
          );
        }
        throw http.ClientException('unexpected ${request.method} $path');
      }),
    );
    final services = fixture.services;
    await services.groupSettings.applyUpdateResponse(
      companyId: co,
      serverResponse: const GroupSettingApi(
        id: 'g_1',
        name: 'Premium',
        settings: {'currency_id': '1'},
        updatedAt: 1800000000,
      ),
    );
    await services.clients.applyUpdateResponse(
      companyId: co,
      serverResponse: ClientApi.fromJson(const {
        'id': 'cl_1',
        'name': 'Acme',
        'contacts': <Object>[],
        'settings': {'enable_reminder1': false},
        'updated_at': 1800000000,
      }),
    );
    requests.clear();
  });

  tearDown(() async {
    final gate = companyGate;
    if (gate != null && !gate.isCompleted) gate.complete();
    await fixture.dispose();
  });

  /// Waits for [rowId] to land, then drains what was queued behind it.
  Future<void> settle(int rowId) async {
    final services = fixture.services;
    final result = await services.sync
        .awaitRow(rowId: rowId, companyId: co)
        .timeout(const Duration(seconds: 5));
    expect(result.outcome, SyncRowOutcome.success);
    await services.sync.drainOnce(companyId: co);
    expect(await services.sync.pendingCountFor(co), 0);
  }

  Future<int> saveCompany({bool? enableReminder1, String? invoiceTerms}) async {
    final company = fixture.services.company;
    final stored = (await company.get(co))!;
    return company.enqueueUpdate(
      draft: stored.copyWith(
        settings: stored.settings.copyWith(
          enableReminder1: enableReminder1 ?? stored.settings.enableReminder1,
          invoiceTerms: invoiceTerms ?? stored.settings.invoiceTerms,
        ),
      ),
    );
  }

  Future<int> saveGroup(Map<String, dynamic> overrides) async {
    final groups = fixture.services.groupSettings;
    final stored = (await groups.watch(companyId: co, id: 'g_1').first)!;
    final saved = await groups.save(
      companyId: co,
      group: stored.copyWith(settings: {...?stored.settings, ...overrides}),
    );
    return saved.outboxRowId;
  }

  Future<int> saveClient({
    Map<String, dynamic>? overrides,
    String? name,
  }) async {
    final clients = fixture.services.clients;
    final stored = (await clients.watch(companyId: co, id: 'cl_1').first)!;
    final saved = await clients.save(
      companyId: co,
      client: stored.copyWith(
        name: name ?? stored.name,
        settings: {...?stored.settings, ...?overrides},
      ),
    );
    return saved.outboxRowId;
  }

  group('company', () {
    test('turning a reminder on sends one update_reminders after the '
        'save', () async {
      await settle(await saveCompany(enableReminder1: true));
      expect(requests, ['PUT company', reminders]);
    });

    test('a change to no reminder setting sends none', () async {
      await settle(await saveCompany(invoiceTerms: 'Thanks'));
      expect(requests, ['PUT company']);
    });
  });

  group('group', () {
    test('a reminder override sends one update_reminders after the '
        'save', () async {
      await settle(await saveGroup({'schedule_reminder1': 'after_due_date'}));
      expect(requests, ['PUT group', reminders]);
    });

    test('a change to no reminder setting sends none', () async {
      await settle(await saveGroup({'currency_id': '2'}));
      expect(requests, ['PUT group']);
    });
  });

  group('client', () {
    test('a reminder override sends one update_reminders after the '
        'save', () async {
      await settle(await saveClient(overrides: {'enable_reminder1': true}));
      expect(requests, ['PUT client', reminders]);
    });

    test('a change to no reminder setting sends none', () async {
      await settle(await saveClient(name: 'Acme Renamed'));
      expect(requests, ['PUT client']);
    });

    test('send_reminders counts as a reminder setting', () async {
      await settle(await saveClient(overrides: {'send_reminders': true}));
      expect(requests, ['PUT client', reminders]);
    });
  });

  test('a save queued behind one that changed a reminder takes its '
      'reschedule: one, after the last save has landed', () async {
    final gate = companyGate = Completer<void>();
    await saveCompany(enableReminder1: true);
    // The first PUT is out; its update_reminders row is still queued.
    await pumpEventQueue();
    final last = await saveCompany(invoiceTerms: 'Thanks');
    gate.complete();
    await settle(last);
    expect(requests, ['PUT company', 'PUT company', reminders]);
  });

  test('a refusal (a user who is not an admin) is dropped, the save '
      'unaffected', () async {
    remindersStatus = 403;
    await settle(await saveClient(overrides: {'enable_reminder1': true}));
    expect(requests, ['PUT client', reminders]);
  });
}
