// Settings at group / client scope → Company Details → Logo
// (invoiceninja/invoiceninja#13499): the repository queues a `logo_upload`
// row against the group or client, and the real handlers send it to that
// record's own endpoint — `POST /group_settings/{id}` or `/clients/{id}`,
// multipart with `_method=PUT` and the file under `company_logo`, as React
// sends — never to the company. The client's upload is followed by a PUT that
// restores the settings overrides the server's multipart update reset.

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/app/services_logo_handlers.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/group_setting_api_model.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/group_settings_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/mutation.dart';

const _logoUrl = 'https://cdn.example.com/co_key/abc123.png';

/// The value of the multipart part named [name], or null.
String? _multipartField(Uint8List body, String name) {
  final text = utf8.decode(body, allowMalformed: true);
  final start = text.indexOf('name="$name"');
  if (start < 0) return null;
  final bodyStart = text.indexOf('\r\n\r\n', start);
  if (bodyStart < 0) return null;
  final boundary = text.indexOf('\r\n--', bodyStart + 4);
  if (boundary < 0) return null;
  return text.substring(bodyStart + 4, boundary);
}

void main() {
  late AppDatabase db;
  late List<http.Request> requests;
  late ApiClient client;

  /// Replies to each request with [reply]'s record under `data`.
  void serve(Map<String, dynamic> Function(http.Request req) reply) {
    client = ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(baseUrl: 'https://test', token: 't'),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((req) async {
        requests.add(req);
        return http.Response(jsonEncode({'data': reply(req)}), 200);
      }),
    );
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    requests = [];
  });
  tearDown(() async => db.close());

  Future<OutboxRow> onlyRow() async {
    final rows = await db.select(db.outbox).get();
    expect(rows, hasLength(1));
    return rows.single;
  }

  final logo = BytesUploadSource(Uint8List.fromList([1, 2, 3]), 'logo.png');

  test(
    'a group logo goes to POST /group_settings/{id}, and only there',
    () async {
      serve(
        (_) => {
          'id': 'g1',
          'name': 'Europe',
          'settings': {'company_logo': _logoUrl, 'name': 'Brand EU'},
        },
      );
      final api = GroupSettingsApi(client);
      final repo = GroupSettingRepository(db: db, api: api);
      await repo.uploadLogo(companyId: 'co', entityId: 'g1', source: logo);

      final row = await onlyRow();
      expect(row.mutationKind, MutationKind.logoUpload.wireName);
      expect(row.entityId, 'g1');
      // Replacing the one logo slot is safe to re-send.
      expect(MutationKind.logoUpload.deliverySafety.autoResendable, isTrue);

      final dispatcher =
          BaseEntitySyncDispatcher<GroupSettingItemApi, GroupSettingApi>(
            api: api,
            repo: repo,
            dataOf: (item) => item.data,
            customActions: logoUploadHandlers<GroupSettingApi>(
              upload: api.uploadLogo,
            ),
          );
      await dispatcher.dispatch(row: row, kind: MutationKind.logoUpload);

      expect(requests, hasLength(1));
      final req = requests.single;
      expect(req.method, 'POST');
      expect(req.url.path, '/api/v1/group_settings/g1');
      expect(_multipartField(req.bodyBytes, '_method'), 'PUT');
      expect(
        utf8.decode(req.bodyBytes, allowMalformed: true),
        contains('name="company_logo"'),
      );
      // The reply lands on the group's local row.
      final group = await repo
          .watch(companyId: 'co', id: 'g1')
          .firstWhere((g) => g != null);
      expect(group!.settings?['company_logo'], _logoUrl);
    },
  );

  test("a client logo goes to POST /clients/{id}, then restores the client's "
      'settings the multipart update reset', () async {
    serve(
      (req) => req.method == 'POST'
          // What the server answers a logo-only update: its own
          // `{currency_id}` seed plus the logo — every other override gone.
          ? {
              'id': 'c1',
              'name': 'Acme',
              'settings': {'currency_id': '1', 'company_logo': _logoUrl},
            }
          : {
              'id': 'c1',
              'name': 'Acme',
              'settings':
                  (jsonDecode(req.body) as Map<String, dynamic>)['settings'],
            },
    );
    final api = ClientsApi(client);
    final repo = ClientRepository(db: db, api: api);
    await repo.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const ClientApi(
        id: 'c1',
        name: 'Acme',
        settings: {
          'currency_id': '3',
          'language_id': '2',
          'payment_terms': '14',
          'name': 'Acme Brand',
        },
      ),
    );
    await repo.uploadLogo(companyId: 'co', entityId: 'c1', source: logo);

    final row = await onlyRow();
    expect(row.mutationKind, MutationKind.logoUpload.wireName);
    expect(row.entityId, 'c1');

    final dispatcher = BaseEntitySyncDispatcher<ClientItemApi, ClientApi>(
      api: api,
      repo: repo,
      dataOf: (item) => item.data,
      customActions: logoUploadHandlers<ClientApi>(
        upload: api.uploadLogo,
        afterUpload: restoreClientSettingsAfterLogo(api, repo),
      ),
    );
    await dispatcher.dispatch(row: row, kind: MutationKind.logoUpload);

    expect(requests, hasLength(2));
    final upload = requests.first;
    expect(upload.method, 'POST');
    expect(upload.url.path, '/api/v1/clients/c1');
    expect(_multipartField(upload.bodyBytes, '_method'), 'PUT');
    expect(
      utf8.decode(upload.bodyBytes, allowMalformed: true),
      contains('name="company_logo"'),
    );

    final restore = requests.last;
    expect(restore.method, 'PUT');
    expect(restore.url.path, '/api/v1/clients/c1');
    expect(jsonDecode(restore.body), {
      'settings': {
        'currency_id': '3',
        'language_id': '2',
        'payment_terms': '14',
        'name': 'Acme Brand',
        'company_logo': _logoUrl,
      },
    });
    // Two requests, two stable keys.
    expect(
      restore.headers['Idempotency-Key'],
      isNot(upload.headers['Idempotency-Key']),
    );

    final stored = (await repo.getByIds(companyId: 'co', ids: ['c1'])).single;
    expect(stored.settings?['company_logo'], _logoUrl);
    expect(stored.settings?['language_id'], '2');
  });
}
