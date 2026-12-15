@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as raw;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/database_opener_io.dart';
import 'package:admin/data/db/db_open_exception.dart';
import 'package:admin/data/db/open_failure.dart';
import 'package:admin/data/db/store_lock.dart';
import 'package:admin/data/repositories/product_repository.dart';
import 'package:admin/data/services/products_api.dart';

/// The native store runs in WAL with a read pool (docs/migrations.md § The
/// native store runs in WAL). A WAL store is three files, and its main file
/// alone is an older copy of the database: everything that moves, keeps or
/// reads a copy of the store has to carry `-wal` with it. These tests run the
/// production opener over real encrypted files — `flutter test` builds
/// sqlite3mc, so the cipher is the shipped one.

const _key = '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';

Future<({String key, bool minted})> _fetchKey() async =>
    (key: _key, minted: false);

Future<int> _queue(AppDatabase db, int n) => db.outboxDao.enqueue(
  OutboxCompanion.insert(
    companyId: 'co',
    entityType: 'client',
    entityId: 'tmp_$n',
    mutationKind: 'create',
    payload: '{"name":"Client $n"}',
    idempotencyKey: 'k$n',
    nextAttemptAt: 0,
    createdAt: 0,
  ),
);

/// What a build from before WAL runs on a connection: the cipher pragmas and
/// nothing else — no `journal_mode`.
raw.Database _openAsOlderBuild(String path) {
  final db = raw.sqlite3.open(path);
  unlockStore(db, _key);
  return db;
}

/// The three files of a WAL store as they are at this moment, copied under
/// [to] — what a crash leaves on disk while the app has the store open.
void _copyAsCrashed(File from, String to) {
  for (final suffix in ['', '-wal', '-shm']) {
    final f = File('${from.path}$suffix');
    if (f.existsSync()) f.copySync('$to$suffix');
  }
}

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('store_wal_');
    file = File(p.join(dir.path, 'invoiceninja.sqlite'));
  });
  tearDown(() async {
    await releaseStoreLockForTesting(dir);
    await dir.delete(recursive: true);
  });

  Future<AppDatabase> open({int readPool = kStoreReadPool}) async {
    final db = AppDatabase(
      await openDatabaseExecutorAt(
        file,
        fetchKey: _fetchKey,
        readPool: readPool,
      ),
    );
    await db.customSelect('SELECT 1').get();
    return db;
  }

  test('the production opener runs the store in WAL, NORMAL, with the '
      'cache and temp-store pragmas, on the writer and every reader', () async {
    final db = await open();
    addTearDown(db.close);
    await _queue(db, 1);

    // Outside a transaction a SELECT runs on a reader; inside one, on the
    // writer. Both must carry the same setup.
    Future<Map<String, Object?>> pragmas() async => {
      for (final name in [
        'journal_mode',
        'synchronous',
        'cache_size',
        'temp_store',
        'busy_timeout',
        'journal_size_limit',
      ])
        name: (await db.customSelect('PRAGMA $name').getSingle())
            .data
            .values
            .single,
    };
    final expected = {
      'journal_mode': 'wal',
      'synchronous': 1,
      'cache_size': -kStoreCacheKib,
      'temp_store': 2,
      'busy_timeout': 5000,
      'journal_size_limit': kStoreWalSizeLimitBytes,
    };
    expect(await pragmas(), expected, reason: 'a reader');
    expect(await db.transaction(pragmas), expected, reason: 'the writer');
    expect(File('${file.path}-wal').existsSync(), isTrue);
  });

  test('a store written in WAL reopens with every row, and the last close '
      'checkpoints it into the main file', () async {
    final db = await open();
    for (var i = 0; i < 50; i++) {
      await _queue(db, i);
    }
    await db.close();

    // drift answers the close before its isolates have closed SQLite
    // (`terminateAll` replies without awaiting `shutdown()`), so the last
    // connection's checkpoint lands a moment after `close` returns. Up to
    // 30 s: on a loaded CI runner 5 s was not always enough (2026-12-15),
    // and a passing run leaves the loop at once.
    final wal = File('${file.path}-wal');
    for (var i = 0; i < 600 && wal.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(
      wal.existsSync(),
      isFalse,
      reason: 'the last connection to close checkpoints and removes the WAL',
    );
    final older = _openAsOlderBuild(file.path);
    addTearDown(older.close);
    expect(older.select('SELECT COUNT(*) AS c FROM outbox').single['c'], 50);
    expect(older.select('PRAGMA integrity_check').single.values.single, 'ok');
  });

  test('a store an older build left in rollback mode converts on its first '
      'open and keeps its rows', () async {
    final older = _openAsOlderBuild(file.path);
    expect(older.select('PRAGMA journal_mode').single.values.single, 'delete');
    older.close();
    // The older build's own drift schema, rows and all.
    final seeded = await open();
    await _queue(seeded, 1);
    await seeded.close();
    final rollback = _openAsOlderBuild(file.path)
      ..execute('PRAGMA journal_mode = DELETE');
    rollback.close();

    final db = await open();
    addTearDown(db.close);
    expect(
      (await db.customSelect('PRAGMA journal_mode').getSingle()).data.values,
      ['wal'],
    );
    expect(await db.outboxDao.byId(1), isNotNull);
  });

  test('downgrade: an older build opens a WAL store, commits still in its '
      '-wal included', () async {
    // The app killed with the store open leaves the WAL beside it; the build
    // installed over it next has no `journal_mode` pragma at all.
    final db = await open();
    addTearDown(db.close);
    for (var i = 0; i < 20; i++) {
      await _queue(db, i);
    }
    final crashed = p.join(dir.path, 'crashed.sqlite');
    _copyAsCrashed(file, crashed);
    expect(File('$crashed-wal').lengthSync(), greaterThan(0));

    final older = _openAsOlderBuild(crashed);
    addTearDown(older.close);
    expect(older.select('SELECT COUNT(*) AS c FROM outbox').single['c'], 20);
    expect(
      older.select('PRAGMA journal_mode').single.values.single,
      'wal',
      reason: 'the mode is stored in the file; the older build keeps it',
    );
  });

  test('the main file without its -wal is an older database — why every '
      'copy and move carries the sidecars', () async {
    final db = await open();
    addTearDown(db.close);
    for (var i = 0; i < 20; i++) {
      await _queue(db, i);
    }
    final alone = p.join(dir.path, 'alone.sqlite');
    file.copySync(alone);

    final copy = _openAsOlderBuild(alone);
    addTearDown(copy.close);
    final present = copy
        .select("SELECT name FROM sqlite_master WHERE name = 'outbox'")
        .isNotEmpty;
    final rows = present
        ? copy.select('SELECT COUNT(*) AS c FROM outbox').single['c'] as int
        : 0;
    expect(rows, lessThan(20));
  });

  test('a wrong key fails the open as corrupt, as it did in rollback mode — '
      'the journal_mode switch is the first read', () async {
    final db = await open();
    await _queue(db, 1);
    await db.close();
    // A copy under another path: the opener keeps the key it used per path
    // for the life of the process, so the same path would get the right one.
    final otherDir = Directory(p.join(dir.path, 'other'))..createSync();
    addTearDown(() => releaseStoreLockForTesting(otherDir));
    final copy = file.copySync(p.join(otherDir.path, 'invoiceninja.sqlite'));

    final wrong = AppDatabase(
      await openDatabaseExecutorAt(
        copy,
        fetchKey: () async => (key: 'f' * 64, minted: false),
      ),
    );
    addTearDown(wrong.close);
    Object? error;
    try {
      await wrong.customSelect('SELECT 1').get();
    } catch (e) {
      error = e;
    }
    expect(error, isNotNull);
    expect(classifyDbOpenFailure(error!), DbOpenFailureKind.corrupt);
  });

  test('a read outside a transaction runs beside an open write transaction '
      '(the read pool), and sees only committed rows', () async {
    final db = await open();
    addTearDown(db.close);
    await _queue(db, 1);

    final inside = Completer<void>();
    final release = Completer<void>();
    final writing = db.transaction(() async {
      await _queue(db, 2);
      inside.complete();
      await release.future;
    });
    await inside.future;

    // One connection would queue this behind the transaction and time out.
    final count = await db
        .customSelect('SELECT COUNT(*) AS c FROM outbox')
        .getSingle()
        .timeout(const Duration(seconds: 5));
    expect(count.data['c'], 1, reason: 'the open transaction is not visible');

    release.complete();
    await writing;
    final after = await db
        .customSelect('SELECT COUNT(*) AS c FROM outbox')
        .getSingle();
    expect(after.data['c'], 2, reason: 'a read after a commit sees it');
  });

  test('releasing a dirty flag never takes the flag of a save still being '
      'written — the check runs on the writer, behind it', () async {
    final db = await open();
    addTearDown(db.close);
    final repo = ProductRepository(db: db, api: _NoProductsApi());
    await db.customStatement(
      'INSERT INTO products (id, company_id, product_key, notes, price, '
      "cost, quantity, updated_at, payload) VALUES ('p1', 'co', 'P', '', "
      "'0', '0', '1', 1, '{}')",
    );

    // A save: the local row and its outbox row, one transaction, held open.
    final inside = Completer<void>();
    final release = Completer<void>();
    final saving = db.transaction(() async {
      await db.customStatement(
        "UPDATE products SET is_dirty = 1 WHERE id = 'p1'",
      );
      await db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: 'co',
          entityType: 'product',
          entityId: 'p1',
          mutationKind: 'update',
          payload: '{"id":"p1"}',
          idempotencyKey: 'k1',
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      );
      inside.complete();
      await release.future;
    });
    await inside.future;

    // An earlier verb of the record lands with no reply meanwhile.
    final releasing = repo.releaseLocalDirty(
      companyId: 'co',
      id: 'p1',
      exceptRowId: 999,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    release.complete();
    await saving;
    await releasing;

    final row = await db
        .customSelect("SELECT is_dirty FROM products WHERE id = 'p1'")
        .getSingle();
    expect(row.data['is_dirty'], 1, reason: 'the queued edit keeps its flag');
  });

  test('durably raises synchronous on the writer for its body and puts it '
      'back, overlapping calls included', () async {
    final db = await open();
    addTearDown(db.close);
    Future<Object?> writerSynchronous() => db.transaction(
      () async => (await db.customSelect('PRAGMA synchronous').getSingle())
          .data
          .values
          .single,
    );

    final gate = Completer<void>();
    final first = db.durably(() async {
      await gate.future;
      return writerSynchronous();
    });
    final second = db.durably(writerSynchronous);
    expect(await second, 2, reason: 'FULL while any call is running');
    gate.complete();
    expect(await first, 2);
    expect(await writerSynchronous(), 1, reason: 'NORMAL again after');
  });

  group('the quarantine and the salvage carry the WAL', () {
    test('a quarantine of a crashed store moves -wal and -shm with it, and '
        'the salvage reads the commits only the WAL holds', () async {
      final db = await open();
      addTearDown(db.close);
      for (var i = 0; i < 20; i++) {
        await _queue(db, i);
      }
      final crashedDir = Directory(p.join(dir.path, 'crashed'))..createSync();
      final crashed = File(p.join(crashedDir.path, 'invoiceninja.sqlite'));
      _copyAsCrashed(file, crashed.path);

      final snapshot = await quarantineDatabaseFile(crashed);

      expect(snapshot, isNotNull);
      for (final suffix in ['', '-wal', '-shm']) {
        expect(File('${crashed.path}$suffix').existsSync(), isFalse);
      }
      expect(File('$snapshot-wal').existsSync(), isTrue);
      final store = readQuarantinedStoreFrom(File(snapshot!), key: _key);
      expect(store.readable, isTrue, reason: '${store.error}');
      expect(store.tables['outbox'], hasLength(20));
    });

    test('a kept copy whose rename fails part-way stays whole under its old '
        'name', () async {
      final source = p.join(dir.path, 'invoiceninja.sqlite.broken.7');
      for (final suffix in ['', '-wal', '-shm']) {
        File('$source$suffix').writeAsStringSync('x$suffix');
      }
      // The `-shm` rename fails: a non-empty directory holds its target.
      final blocker = Directory(
        p.join(dir.path, 'invoiceninja.sqlite.unrecovered.7-shm'),
      )..createSync();
      File(p.join(blocker.path, 'in-the-way')).writeAsStringSync('');

      final kept = await retainQuarantinedStore(source);

      expect(kept, source);
      for (final suffix in ['', '-wal', '-shm']) {
        expect(File('$source$suffix').existsSync(), isTrue, reason: suffix);
      }
      expect(
        File(
          p.join(dir.path, 'invoiceninja.sqlite.unrecovered.7-wal'),
        ).existsSync(),
        isFalse,
      );
    });

    test('a quarantine that died between moving the sidecars and the store '
        'gets its sidecars back at the next open', () async {
      final db = await open();
      for (var i = 0; i < 20; i++) {
        await _queue(db, i);
      }
      final crashedDir = Directory(p.join(dir.path, 'crashed'))..createSync();
      final live = File(p.join(crashedDir.path, 'invoiceninja.sqlite'));
      _copyAsCrashed(file, live.path);
      await db.close();
      // What `quarantineDatabaseFile` had done when it died: the marker
      // written, the sidecars renamed, the store not yet.
      const snapshot = 'invoiceninja.sqlite.broken.42';
      File(
        p.join(crashedDir.path, 'invoiceninja.sqlite.salvage'),
      ).writeAsStringSync(snapshot);
      for (final suffix in ['-wal', '-shm']) {
        File(
          '${live.path}$suffix',
        ).renameSync(p.join(crashedDir.path, '$snapshot$suffix'));
      }

      await restoreStrandedSidecars(live);

      expect(File('${live.path}-wal').existsSync(), isTrue);
      expect(
        File(p.join(crashedDir.path, '$snapshot-wal')).existsSync(),
        isFalse,
      );
      final older = _openAsOlderBuild(live.path);
      addTearDown(older.close);
      expect(older.select('SELECT COUNT(*) AS c FROM outbox').single['c'], 20);
    });

    test('sidecars beside a snapshot that exists are its own, and stay', () {
      const snapshot = 'invoiceninja.sqlite.broken.42';
      file.writeAsStringSync('live');
      File(p.join(dir.path, snapshot)).writeAsStringSync('snapshot');
      File(p.join(dir.path, '$snapshot-wal')).writeAsStringSync('its wal');
      File(
        p.join(dir.path, 'invoiceninja.sqlite.salvage'),
      ).writeAsStringSync(snapshot);

      return restoreStrandedSidecars(file).then((_) {
        expect(File('${file.path}-wal').existsSync(), isFalse);
        expect(File(p.join(dir.path, '$snapshot-wal')).existsSync(), isTrue);
      });
    });

    test('without a marker naming them, stray sidecars are never put on the '
        'live store', () async {
      file.writeAsStringSync('live');
      // A kept copy deleted part-way leaves exactly this.
      File(
        p.join(dir.path, 'invoiceninja.sqlite.unrecovered.9-wal'),
      ).writeAsStringSync('stale');

      await restoreStrandedSidecars(file);

      expect(File('${file.path}-wal').existsSync(), isFalse);
    });
  });
}

class _NoProductsApi implements ProductsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
