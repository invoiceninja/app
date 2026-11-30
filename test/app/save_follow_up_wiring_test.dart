import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/repositories/sync_repository.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

/// Through the real `Services` graph: an invoice save is done when the server
/// accepts the PUT, and the client refresh it sets off
/// (`refreshRelatedEntities`, deferred by `RequestScope.afterLanding`) runs
/// after — and before the next queued row (docs/sync.md § A save is done when
/// the server accepts it; its follow-up reads run after).
void main() {
  const co = 'co1';

  Map<String, dynamic> invoice(String name) => {
    'id': 'inv_1',
    'number': '1001',
    'client_id': 'cl_1',
    'status_id': '2',
    'amount': 100,
    'balance': 100,
    'private_notes': name,
    'line_items': <Object>[],
    'invitations': <Object>[],
    'updated_at': 1800000000,
  };

  Map<String, dynamic> client(String name, int updatedAt) => {
    'id': 'cl_1',
    'name': name,
    'balance': '100',
    'contacts': <Object>[],
    'updated_at': updatedAt,
  };

  late ShellFixture fixture;
  late List<String> requests;
  // Holds GET /clients/cl_1 while non-null.
  Completer<void>? clientGate;
  late Map<String, dynamic> clientGetAnswer;

  setUp(() async {
    requests = [];
    clientGate = null;
    // Seeding the invoice below refreshes its client too, inline: the same
    // copy the client is seeded with.
    clientGetAnswer = client('Acme', 1800000000);
    var stamp = 1800000100;
    fixture = await buildFixture(
      companies: const [FakeCompany(id: co, name: 'Acme Ltd')],
      currentCompanyId: co,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        final json = {'content-type': 'application/json'};
        if (request.method == 'PUT' && path == '/api/v1/invoices/inv_1') {
          requests.add('PUT invoice');
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'data': {...sent, 'id': 'inv_1', 'updated_at': ++stamp},
            }),
            200,
            headers: json,
          );
        }
        if (request.method == 'PUT' && path == '/api/v1/clients/cl_1') {
          requests.add('PUT client');
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'data': {...sent, 'id': 'cl_1', 'updated_at': ++stamp},
            }),
            200,
            headers: json,
          );
        }
        if (request.method == 'GET' && path == '/api/v1/clients/cl_1') {
          final gate = clientGate;
          if (gate != null) {
            requests.add('GET client (held)');
            await gate.future;
          }
          requests.add('GET client');
          return http.Response(
            jsonEncode({'data': clientGetAnswer}),
            200,
            headers: json,
          );
        }
        throw http.ClientException('offline (test)');
      }),
    );
    final services = fixture.services;
    await services.clients.applyUpdateResponse(
      companyId: co,
      serverResponse: ClientApi.fromJson(client('Acme', 1800000000)),
    );
    await services.invoices.applyUpdateResponse(
      companyId: co,
      serverResponse: InvoiceApi.fromJson(invoice('before')),
    );
    requests.clear();
  });

  tearDown(() async {
    final gate = clientGate;
    if (gate != null && !gate.isCompleted) gate.complete();
    await fixture.dispose();
  });

  Future<String?> storedClientName() async =>
      (await fixture.db.clientDao.watchById(companyId: co, id: 'cl_1').first)
          ?.name;

  test('the save answers on the accepted PUT while its client refresh is '
      'still out, and the refresh still lands', () async {
    final services = fixture.services;
    final gate = clientGate = Completer<void>();
    clientGetAnswer = client('From the server', 1800000001);
    final stored = await services.invoices
        .watch(companyId: co, id: 'inv_1')
        .first;
    final saved = await services.invoices.save(
      companyId: co,
      invoice: stored!.copyWith(privateNotes: 'after'),
    );

    final result = await services.sync
        .awaitRow(rowId: saved.outboxRowId, companyId: co)
        .timeout(const Duration(seconds: 5));

    expect(result.outcome, SyncRowOutcome.success);
    expect(await services.sync.pendingCountFor(co), 0);
    await pumpEventQueue();
    expect(requests, ['PUT invoice', 'GET client (held)']);
    expect(await storedClientName(), 'Acme', reason: 'not yet refreshed');

    gate.complete();
    await services.sync.drainOnce(companyId: co);
    expect(requests.last, 'GET client');
    expect(await storedClientName(), 'From the server');
  });

  test('an edit of the refreshed client queued meanwhile goes after the '
      'refresh, and the refresh never overwrites it', () async {
    final services = fixture.services;
    final gate = clientGate = Completer<void>();
    // What the refresh reads: the client before the user's edit below.
    clientGetAnswer = client('Acme', 1800000050);
    final stored = await services.invoices
        .watch(companyId: co, id: 'inv_1')
        .first;
    final saved = await services.invoices.save(
      companyId: co,
      invoice: stored!.copyWith(privateNotes: 'after'),
    );
    await services.sync.awaitRow(rowId: saved.outboxRowId, companyId: co);

    final storedClient = await services.clients
        .watch(companyId: co, id: 'cl_1')
        .first;
    final edit = await services.clients.save(
      companyId: co,
      client: storedClient!.copyWith(name: 'Acme Renamed'),
    );
    await pumpEventQueue();
    expect(requests, ['PUT invoice', 'GET client (held)']);

    gate.complete();
    final result = await services.sync.awaitRow(
      rowId: edit.outboxRowId,
      companyId: co,
    );
    expect(result.outcome, SyncRowOutcome.success);
    expect(requests, [
      'PUT invoice',
      'GET client (held)',
      'GET client',
      'PUT client',
    ]);
    expect(await storedClientName(), 'Acme Renamed');
  });
}
