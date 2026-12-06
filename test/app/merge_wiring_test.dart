import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/ui/core/widgets/notify_async.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

/// A merge through the real `Services` graph (beta feedback, 2026-12-06): the
/// absorbed record leaves the device with the server's copy, and "merged" is
/// said only once the server has agreed.
void main() {
  const co = 'co1';
  late ShellFixture fixture;
  late bool refuse;
  late List<String> posts;

  Future<void> start({bool online = true}) async {
    refuse = false;
    posts = [];
    fixture = await buildFixture(
      companies: const [FakeCompany(id: co, name: 'Acme Ltd')],
      currentCompanyId: co,
      online: online,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'POST' && path.endsWith('/merge')) {
          posts.add(path);
          return refuse
              ? http.Response('{"message":"Client not found"}', 400)
              : http.Response(
                  jsonEncode({
                    'data': {
                      'id': 'keep',
                      'name': 'Kept',
                      'contacts': <Object>[],
                      'updated_at': 1800000100,
                    },
                  }),
                  200,
                  headers: {'content-type': 'application/json'},
                );
        }
        throw http.ClientException('offline (test)');
      }),
    );
    addTearDown(fixture.dispose);
    final services = fixture.services;
    services.passwordCache.set('secret');
    for (final id in ['keep', 'dup']) {
      await services.clients.applyUpdateResponse(
        companyId: co,
        serverResponse: ClientApi(id: id, name: id),
      );
      await services.vendors.applyUpdateResponse(
        companyId: co,
        serverResponse: VendorApi(id: id, name: id),
      );
    }
  }

  Future<ToastController> confirm(int rowId) async {
    final toasts = ToastController();
    addTearDown(toasts.dispose);
    await confirmQueuedAction(
      toasts,
      services: fixture.services,
      companyId: co,
      rowId: rowId,
      successMsg: 'merged',
      offlineMsg: 'will sync',
    );
    return toasts;
  }

  List<String> said(ToastController toasts) => [
    for (final t in toasts.toasts) t.message,
  ];

  test('an accepted client merge removes the absorbed client, not just flags '
      'it deleted, and then says so', () async {
    await start();
    final clients = fixture.services.clients;
    final toasts = await confirm(
      await clients.merge(
        companyId: co,
        mergeIntoId: 'keep',
        mergeFromId: 'dup',
      ),
    );
    expect(posts, ['/api/v1/clients/keep/dup/merge']);
    expect(await clients.watch(companyId: co, id: 'dup').first, isNull);
    expect(
      (await clients.watch(companyId: co, id: 'keep').first)!.name,
      'Kept',
    );
    expect(said(toasts), ['merged']);
  });

  test('and a vendor merge the same', () async {
    await start();
    final vendors = fixture.services.vendors;
    final toasts = await confirm(
      await vendors.merge(
        companyId: co,
        mergeIntoId: 'keep',
        mergeFromId: 'dup',
      ),
    );
    expect(posts, ['/api/v1/vendors/keep/dup/merge']);
    expect(await vendors.watch(companyId: co, id: 'dup').first, isNull);
    expect(await vendors.watch(companyId: co, id: 'keep').first, isNotNull);
    expect(said(toasts), ['merged']);
  });

  test('a merge the server refuses keeps both clients and never says '
      'merged', () async {
    await start();
    refuse = true;
    final services = fixture.services;
    final rowId = await services.clients.merge(
      companyId: co,
      mergeIntoId: 'keep',
      mergeFromId: 'dup',
    );
    expect(said(await confirm(rowId)), isEmpty);
    expect(
      (await services.sync.awaitRow(rowId: rowId, companyId: co)).outcome,
      SyncRowOutcome.serverError,
    );
    for (final id in ['keep', 'dup']) {
      final stored = await services.clients.watch(companyId: co, id: id).first;
      expect(stored!.isDeleted, isFalse);
    }
  });

  // The usual case on a password sign-in: the merge waits for the password.
  test('it waits for the password, and then says merged', () async {
    await start();
    final services = fixture.services;
    services.passwordCache.clear();
    final rowId = await services.clients.merge(
      companyId: co,
      mergeIntoId: 'keep',
      mergeFromId: 'dup',
    );
    final confirmed = confirm(rowId);
    for (var i = 0; i < 100; i++) {
      final row = await fixture.db.outboxDao.byId(rowId);
      if (row?.lastStatusCode == 412) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(posts, isEmpty, reason: 'nothing sent without it');
    await Future<void>.delayed(const Duration(milliseconds: 300));

    services.passwordCache.set('secret');
    await services.sync.retryPasswordRows(companyId: co);
    expect(said(await confirmed), ['merged']);
    expect(posts, ['/api/v1/clients/keep/dup/merge']);
  });

  test('offline, it says the change will sync', () async {
    await start(online: false);
    final rowId = await fixture.services.clients.merge(
      companyId: co,
      mergeIntoId: 'keep',
      mergeFromId: 'dup',
    );
    expect(said(await confirm(rowId)), ['will sync']);
  });
}
