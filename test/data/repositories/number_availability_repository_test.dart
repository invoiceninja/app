import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/number_availability_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/number_lookup.dart';

/// docs/form-fields.md § A number the server holds unique is checked before
/// the save. The server's rule counts every record of the company — archived
/// and soft-deleted included — except the one being saved; both halves of
/// the lookup have to agree with that.
void main() {
  late AppDatabase db;
  late _FakeApi api;
  const co = 'co';

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    api = _FakeApi();
  });
  tearDown(() => db.close());

  NumberAvailabilityRepository repo({bool online = true}) =>
      NumberAvailabilityRepository(
        db: db,
        api: api,
        connectivity: ConnectivityWatcher.fixed(online: online),
      );

  Future<void> invoice(
    String id,
    String number, {
    bool deleted = false,
    bool dirty = false,
    String company = co,
  }) => db.invoiceDao.upsert(
    InvoicesCompanion.insert(
      id: id,
      companyId: company,
      updatedAt: 1,
      payload: '{}',
      number: Value(number),
      isDeleted: Value(deleted),
      isDirty: Value(dirty),
    ),
  );

  Future<void> quote(String id, String number, {bool deleted = false}) =>
      db.quoteDao.upsert(
        QuotesCompanion.insert(
          id: id,
          companyId: co,
          updatedAt: 1,
          payload: '{}',
          number: Value(number),
          isDeleted: Value(deleted),
        ),
      );

  Future<NumberLookup> lookup(
    NumberAvailabilityRepository r,
    String value, {
    String? recordId,
    String field = 'number',
    String type = 'invoice',
  }) => r.lookup(
    companyId: co,
    entityType: type,
    field: field,
    value: value,
    recordId: recordId,
  );

  group('local', () {
    test('offline, another stored record with the number is taken', () async {
      await invoice('a', 'INV-1');
      expect(await lookup(repo(online: false), 'INV-1'), NumberLookup.taken);
    });

    test('an unsynced record with the number is taken, without asking the '
        'server — it has not seen it yet', () async {
      await invoice('a', 'INV-1', dirty: true);
      expect(await lookup(repo(), 'INV-1'), NumberLookup.taken);
      expect(api.gets, isEmpty);
      await invoice('tmp_b', 'INV-2');
      expect(await lookup(repo(), 'INV-2'), NumberLookup.taken);
      expect(api.gets, isEmpty);
    });

    test('a soft-deleted record still holds its number', () async {
      await quote('a', 'Q-1', deleted: true);
      expect(
        await lookup(repo(online: false), 'Q-1', type: 'quote'),
        NumberLookup.taken,
      );
    });

    test('a deleted invoice gives its number up — the server renames it to '
        '<n>_deleted (MarkInvoiceDeleted::cleanup)', () async {
      await invoice('a', 'INV-42', deleted: true);
      expect(await lookup(repo(online: false), 'INV-42'), NumberLookup.unknown);
      await invoice('b', 'INV-43', deleted: true, dirty: true);
      expect(await lookup(repo(), 'INV-43'), NumberLookup.free);
    });

    test('the record itself never collides with its own number', () async {
      await invoice('a', 'INV-1');
      expect(await lookup(repo(), 'INV-1', recordId: 'a'), NumberLookup.free);
    });

    test('a tmp_ record is not taken by its own landed copy', () async {
      await invoice('real', 'INV-1');
      await db.idRemapDao.remember(
        entityType: 'invoice',
        tempId: 'tmp_x',
        realId: 'real',
        now: 0,
      );
      api.next = {
        'data': [
          {'id': 'real', 'number': 'INV-1'},
        ],
      };
      expect(
        await lookup(repo(), 'INV-1', recordId: 'tmp_x'),
        NumberLookup.free,
      );
    });

    test('another company\'s record is not a conflict', () async {
      await invoice('a', 'INV-1', company: 'other');
      expect(await lookup(repo(), 'INV-1'), NumberLookup.free);
    });

    test('a blank value is never looked up', () async {
      expect(await lookup(repo(), '  '), NumberLookup.free);
      expect(api.gets, isEmpty);
    });

    test('a client id_number is checked on its own column', () async {
      await db.clientDao.upsert(
        ClientsCompanion.insert(
          id: 'c1',
          companyId: co,
          name: 'Acme',
          number: '',
          email: '',
          displayName: 'Acme',
          balance: '0',
          updatedAt: 1,
          payload: '{}',
          idNumber: const Value('ID-9'),
        ),
      );
      expect(
        await lookup(
          repo(online: false),
          'ID-9',
          field: 'id_number',
          type: 'client',
        ),
        NumberLookup.taken,
      );
    });
  });

  group('a stored copy vs the server', () {
    test('online, the server outvotes a stale stored record (renumbered on '
        'another device)', () async {
      await invoice('a', 'INV-1');
      api.next = {'data': <Object?>[]};
      expect(await lookup(repo(), 'INV-1'), NumberLookup.free);
      expect(api.gets, hasLength(1));
    });

    test(
      'the server could not answer: a stored record still says taken',
      () async {
        await invoice('a', 'INV-1');
        api.error = Exception('boom');
        expect(await lookup(repo(), 'INV-1'), NumberLookup.taken);
      },
    );
  });

  group('server', () {
    test('asks for every state, exactly the number, two rows', () async {
      api.next = {'data': <Object?>[]};
      expect(await lookup(repo(), 'INV-7'), NumberLookup.free);
      expect(api.gets.single.path, '/api/v1/invoices');
      expect(api.gets.single.query, {
        'number': 'INV-7',
        'status': 'active,archived,deleted',
        'page': '1',
        'per_page': '2',
      });
    });

    test('a match the device does not hold is taken (a deleted row the '
        'cache never saw)', () async {
      api.next = {
        'data': [
          {'id': 'srv', 'number': 'INV-7', 'is_deleted': true},
        ],
      };
      expect(await lookup(repo(), 'INV-7'), NumberLookup.taken);
    });

    test('only the record itself coming back is free', () async {
      api.next = {
        'data': [
          {'id': 'a', 'number': 'INV-7'},
        ],
      };
      expect(await lookup(repo(), 'INV-7', recordId: 'a'), NumberLookup.free);
    });

    test('offline: unknown, and the server is not asked', () async {
      expect(await lookup(repo(online: false), 'INV-7'), NumberLookup.unknown);
      expect(api.gets, isEmpty);
    });

    test('a failed request is unknown, never taken', () async {
      api.error = Exception('boom');
      expect(await lookup(repo(), 'INV-7'), NumberLookup.unknown);
    });

    test('a request slower than the bound is unknown', () async {
      api.delay = const Duration(milliseconds: 200);
      final slow = NumberAvailabilityRepository(
        db: db,
        api: api,
        connectivity: ConnectivityWatcher.fixed(online: true),
        serverTimeout: const Duration(milliseconds: 20),
      );
      expect(await lookup(slow, 'INV-7'), NumberLookup.unknown);
    });

    test('an entity without the rule is never checked', () async {
      expect(await lookup(repo(), 'P-1', type: 'product'), NumberLookup.free);
      expect(api.gets, isEmpty);
    });
  });
}

class _FakeApi extends ApiClient {
  _FakeApi()
    : super(
        credentials: ValueNotifier<ApiCredentials?>(
          const ApiCredentials(baseUrl: 'https://test', token: 't'),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: _noop,
      );

  final List<({String path, Map<String, String>? query})> gets = [];
  Object? next;
  Object? error;
  Duration? delay;

  @override
  Future<dynamic> getOneWithQuery(
    String path, {
    Map<String, String>? query,
  }) async {
    gets.add((path: path, query: query));
    if (delay != null) await Future<void>.delayed(delay!);
    if (error != null) throw error!;
    return next ?? const {'data': <Object?>[]};
  }
}

Future<void> _noop() async {}
