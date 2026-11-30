import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/clients_api.dart';

/// `ensureLoaded` says what happened, so a detail screen can tell "the server
/// has no such record" from "the server could not be reached".
class _Api implements ClientsApi {
  _Api(this.onGet);

  final Future<ClientItemApi> Function(String id) onGet;
  int gets = 0;

  @override
  Future<ClientItemApi> get(String id) {
    gets++;
    return onGet(id);
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('unexpected API call: ${invocation.memberName}');
}

ClientItemApi _item(String id) => ClientItemApi(
  data: ClientApi(id: id, name: 'Acme', updatedAt: 1),
);

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<EnsureLoadedOutcome> load(ClientRepository repo, String id) =>
      repo.ensureLoaded(companyId: 'co', id: id);

  test('fetched, then cached without a second request', () async {
    final api = _Api((id) async => _item(id));
    final repo = ClientRepository(db: db, api: api);
    expect(await load(repo, 'c1'), EnsureLoadedOutcome.fetched);
    expect(await load(repo, 'c1'), EnsureLoadedOutcome.cached);
    expect(api.gets, 1);
  });

  test(
    'a network failure is unreachable, and is tried again next time',
    () async {
      final api = _Api((id) async => throw const NetworkException('offline'));
      final repo = ClientRepository(db: db, api: api);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.unreachable);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.unreachable);
      expect(api.gets, 2, reason: 'not negative-cached');
    },
  );

  test('"never sent" is unreachable too', () async {
    final api = _Api(
      (id) async => throw const RequestNotSentException('no route to host'),
    );
    final repo = ClientRepository(db: db, api: api);
    expect(await load(repo, 'c1'), EnsureLoadedOutcome.unreachable);
  });

  test(
    'the server saying "no such record" is missing, and is remembered',
    () async {
      final api = _Api((id) async => throw const NotFoundException());
      final repo = ClientRepository(db: db, api: api);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.missing);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.missing);
      expect(api.gets, 1, reason: 'negative-cached for the session');
    },
  );

  test(
    'a record this user may not see is missing too, and is remembered',
    () async {
      // The server's 401 for a policy refusal — including a record that belongs
      // to another company, which is what a screen left mounted across a company
      // switch asks about. To the screen it is simply not there; asking again
      // would get the same answer.
      final api = _Api((id) async => throw const PermissionDeniedException());
      final repo = ClientRepository(db: db, api: api);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.missing);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.missing);
      expect(api.gets, 1);
    },
  );

  group('an answer that comes back after the session moved on', () {
    test('a refusal after a company switch is not remembered — switching back '
        'must not find the record "missing"', () async {
      // A screen left mounted across a switch asks for company `co`'s record
      // under the other company's token and is refused. That refusal is about
      // the other company; cached under `co/c1` it outlived the switch back.
      var live = 'co';
      final api = _Api((id) async {
        live = 'co_b';
        throw const PermissionDeniedException();
      });
      final repo = ClientRepository(db: db, api: api)
        ..activeCompanyId = () => live;
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.failed);
      live = 'co';
      await load(repo, 'c1');
      expect(api.gets, 2, reason: 'asked again, not answered from the cache');
    });

    test('a 404 after a company switch is not remembered either', () async {
      var live = 'co';
      final api = _Api((id) async {
        live = 'co_b';
        throw const NotFoundException();
      });
      final repo = ClientRepository(db: db, api: api)
        ..activeCompanyId = () => live;
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.failed);
      live = 'co';
      await load(repo, 'c1');
      expect(api.gets, 2);
    });

    test('a record fetched after a sign-out is not written', () async {
      // `logout()` clears the credentials before it wipes the database, so a
      // response that lands in between found the hook answering null. Written,
      // it survived the wipe for the next user to inherit.
      String? live = 'co';
      final api = _Api((id) async {
        live = null;
        return _item(id);
      });
      final repo = ClientRepository(db: db, api: api)
        ..activeCompanyId = () => live;
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.failed);
      expect(await db.select(db.clients).get(), isEmpty);
    });

    test('refreshByIds after a sign-out writes nothing', () async {
      String? live = 'co';
      final api = _Api((id) async {
        live = null;
        return _item(id);
      });
      final repo = ClientRepository(db: db, api: api)
        ..activeCompanyId = () => live;
      await repo.refreshByIds(companyId: 'co', ids: ['c1']);
      expect(await db.select(db.clients).get(), isEmpty);
    });
  });

  test(
    'a sign-out forgets every remembered "missing" (clearPeekCache)',
    () async {
      // The outgoing user's refusals: an admin signing in next on the same
      // install must be able to open those records.
      var refuse = true;
      final api = _Api((id) async {
        if (refuse) throw const PermissionDeniedException();
        return _item(id);
      });
      final repo = ClientRepository(db: db, api: api);
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.missing);
      repo.clearPeekCache();
      refuse = false;
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.fetched);
    },
  );

  test('any other answer is a failure, and is tried again next time', () async {
    final api = _Api((id) async => throw const ServerException(503));
    final repo = ClientRepository(db: db, api: api);
    expect(await load(repo, 'c1'), EnsureLoadedOutcome.failed);
    expect(await load(repo, 'c1'), EnsureLoadedOutcome.failed);
    expect(api.gets, 2);
  });

  test('a local-only or empty id is skipped without a request', () async {
    final api = _Api((id) async => _item(id));
    final repo = ClientRepository(db: db, api: api);
    expect(await load(repo, 'tmp_abc'), EnsureLoadedOutcome.skipped);
    expect(await load(repo, ''), EnsureLoadedOutcome.skipped);
    expect(api.gets, 0);
  });

  test('only the retryable outcomes say so', () {
    expect(EnsureLoadedOutcome.unreachable.isRetryable, isTrue);
    expect(EnsureLoadedOutcome.failed.isRetryable, isTrue);
    for (final o in [
      EnsureLoadedOutcome.cached,
      EnsureLoadedOutcome.fetched,
      EnsureLoadedOutcome.missing,
      EnsureLoadedOutcome.skipped,
    ]) {
      expect(o.isRetryable, isFalse, reason: o.name);
    }
  });

  group('ids asked for together are stored together', () {
    // An invoice list page mounts a client-name label per row, and each one
    // asks for its client. Stored one at a time, fifty uncached clients were
    // fifty commits — each re-running every query on `clients` and, through
    // their client-name subqueries, every invoice list.
    Future<int> clientWritesDuring(Future<void> Function() body) async {
      var writes = 0;
      final sub = db
          .tableUpdates(TableUpdateQuery.onTable(db.clients))
          .listen((_) => writes++);
      await body();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      return writes;
    }

    Future<List<EnsureLoadedOutcome>> loadAll(
      ClientRepository repo,
      Iterable<String> ids,
    ) => Future.wait([for (final id in ids) load(repo, id)]);

    test('in one write', () async {
      final api = _Api((id) async => _item(id));
      final repo = ClientRepository(db: db, api: api);
      late List<EnsureLoadedOutcome> outcomes;
      final writes = await clientWritesDuring(() async {
        outcomes = await loadAll(repo, ['c1', 'c2', 'c3', 'c4', 'c5']);
      });
      expect(outcomes, everyElement(EnsureLoadedOutcome.fetched));
      expect(writes, 1);
      expect(api.gets, 5, reason: 'the server has no multi-id read');
      expect(await db.select(db.clients).get(), hasLength(5));
    });

    test('the same id asked for twice is fetched once', () async {
      final api = _Api((id) async => _item(id));
      final repo = ClientRepository(db: db, api: api);
      expect(
        await loadAll(repo, ['c1', 'c1', 'c2']),
        everyElement(EnsureLoadedOutcome.fetched),
      );
      expect(api.gets, 2);
    });

    test('a cached id among them asks nothing', () async {
      final api = _Api((id) async => _item(id));
      final repo = ClientRepository(db: db, api: api);
      await load(repo, 'c1');
      expect(await loadAll(repo, ['c1', 'c2']), [
        EnsureLoadedOutcome.cached,
        EnsureLoadedOutcome.fetched,
      ]);
      expect(api.gets, 2);
    });

    test('split past the batch size', () async {
      const size = BaseEntityRepository.ensureLoadedBatchSize;
      final api = _Api((id) async => _item(id));
      final repo = ClientRepository(db: db, api: api);
      final ids = [for (var i = 0; i < size * 2 + 1; i++) 'c$i'];
      late List<EnsureLoadedOutcome> outcomes;
      final writes = await clientWritesDuring(() async {
        outcomes = await loadAll(repo, ids);
      });
      expect(outcomes, everyElement(EnsureLoadedOutcome.fetched));
      expect(writes, 3);
      expect(await db.select(db.clients).get(), hasLength(ids.length));
    });

    test('a missing id is remembered while the rest are stored', () async {
      final api = _Api((id) async {
        if (id == 'gone') throw const NotFoundException();
        return _item(id);
      });
      final repo = ClientRepository(db: db, api: api);
      expect(await loadAll(repo, ['c1', 'gone', 'c2']), [
        EnsureLoadedOutcome.fetched,
        EnsureLoadedOutcome.missing,
        EnsureLoadedOutcome.fetched,
      ]);
      expect(await db.select(db.clients).get(), hasLength(2));
      expect(await load(repo, 'gone'), EnsureLoadedOutcome.missing);
      expect(api.gets, 3, reason: 'the missing id is not asked for again');
    });

    test('a company switch while they are on the wire stores none of them, '
        'and remembers nothing', () async {
      var live = 'co';
      var switching = true;
      final api = _Api((id) async {
        if (switching) live = 'co_b';
        if (id == 'gone') throw const NotFoundException();
        return _item(id);
      });
      final repo = ClientRepository(db: db, api: api)
        ..activeCompanyId = () => live;
      expect(
        await loadAll(repo, ['c1', 'gone', 'c2']),
        everyElement(EnsureLoadedOutcome.failed),
      );
      expect(await db.select(db.clients).get(), isEmpty);
      live = 'co';
      switching = false;
      expect(await load(repo, 'gone'), EnsureLoadedOutcome.missing);
      expect(api.gets, 4, reason: 'asked again after switching back');
    });

    test(
      'two companies asked for together are each stored under their own',
      () async {
        final api = _Api((id) async => _item(id));
        final repo = ClientRepository(db: db, api: api);
        await Future.wait([
          repo.ensureLoaded(companyId: 'co', id: 'c1'),
          repo.ensureLoaded(companyId: 'other', id: 'c2'),
        ]);
        final rows = {
          for (final r in await db.select(db.clients).get()) r.id: r.companyId,
        };
        expect(rows, {'c1': 'co', 'c2': 'other'});
      },
    );

    test('a request that hangs does not hold back the others', () async {
      final hung = Completer<ClientItemApi>();
      final api = _Api(
        (id) => id == 'slow' ? hung.future : Future.value(_item(id)),
      );
      final repo = ClientRepository(db: db, api: api);
      final slow = load(repo, 'slow');
      expect(await load(repo, 'c1'), EnsureLoadedOutcome.fetched);
      expect(await db.select(db.clients).get(), hasLength(1));
      hung.complete(_item('slow'));
      expect(await slow, EnsureLoadedOutcome.fetched);
      expect(await db.select(db.clients).get(), hasLength(2));
    });
  });
}
