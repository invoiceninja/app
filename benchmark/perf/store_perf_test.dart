// The local database as a device runs it: an encrypted file on disk, opened
// through the production opener (`openDatabaseExecutorAt`) with its journal
// mode, pragmas and read pool, seeded with 10,000 invoices and 2,000 clients.
//
// `data_perf_test` times the same queries over an in-memory store, which has
// no journal, no fsync and no page decryption — the costs a commit and a
// whole-table scan pay on a real device, and the ones a slow Windows laptop
// pays most for (docs/performance-tracking.md § The store on disk, measured).
//
// docs/performance-tracking.md. Run through `dart tools/perf/main.dart run`.

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart'
    show
        ApplyInterceptor,
        DatabaseConnection,
        QueryExecutor,
        QueryInterceptor,
        driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/database_opener_io.dart';
import 'package:admin/data/db/store_lock.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

import '../workloads.dart';
import '_perf.dart';

const _co = 'co';
const _invoiceCount = 10000;
const _clientCount = 2000;
const _pageSize = 50;

/// A fixed test key, in the raw 64-hex form `_getOrCreateDbKey` mints.
const _key = '5ea1ed0f1e2d3c4b5a69788796a5b4c3d2e1f00112233445566778899aabbcc';

Future<({String key, bool minted})> _fetchKey() async =>
    (key: _key, minted: false);

/// Serves pre-parsed pages, the way the network would after `page.parse`.
class _InvoicePages implements InvoicesApi {
  _InvoicePages(this.rows);
  final List<InvoiceApi> rows;

  @override
  Future<({InvoiceListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = _pageSize,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    final start = ((page - 1) * perPage).clamp(0, rows.length);
    final end = (start + perPage).clamp(0, rows.length);
    final slice = rows.sublist(start, end);
    return (
      data: InvoiceListApi(data: slice),
      cursorUpdatedAt: slice.isEmpty ? null : slice.last.updatedAt,
      cursorId: slice.isEmpty ? null : slice.last.id,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _ClientPages implements ClientsApi {
  _ClientPages(this.rows);
  final List<ClientApi> rows;

  @override
  Future<({ClientListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = _pageSize,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async {
    final start = ((page - 1) * perPage).clamp(0, rows.length);
    final end = (start + perPage).clamp(0, rows.length);
    final slice = rows.sublist(start, end);
    return (
      data: ClientListApi(data: slice),
      cursorUpdatedAt: slice.isEmpty ? null : slice.last.updatedAt,
      cursorId: slice.isEmpty ? null : slice.last.id,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Counts the SELECTs that reach SQLite (see `data_perf_test`'s `_query`).
class _SelectCounter extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runSelect(statement, args);
  }
}

final _selects = _SelectCounter();

Future<T> _query<T>(Future<T> Function() read) async {
  final before = _selects.count;
  final result = await read();
  if (_selects.count == before) {
    throw StateError('no SQL ran: the read was served from a cached stream');
  }
  return result;
}

void main() {
  perfCalibration();
  // The open benchmark opens a second database on the same file.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory dir;
  late File file;
  late AppDatabase db;
  late InvoiceRepository invoices;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('store_perf_');
    file = File(p.join(dir.path, 'invoiceninja.sqlite'));
    db = AppDatabase(
      DatabaseConnection(
        (await openDatabaseExecutorAt(
          file,
          fetchKey: _fetchKey,
        )).interceptWith(_selects),
        closeStreamsSynchronously: true,
      ),
    );
    invoices = InvoiceRepository(
      db: db,
      api: _InvoicePages([
        for (var i = 0; i < _invoiceCount; i++)
          InvoiceApi.fromJson(invoiceJson(i, clients: _clientCount)),
      ]),
      settings: SettingsRepository(db: db),
    );
    final clients = ClientRepository(
      db: db,
      api: _ClientPages([
        for (var i = 0; i < _clientCount; i++)
          ClientApi.fromJson(clientJson(i)),
      ]),
    );
    for (var page = 1; page <= _invoiceCount ~/ _pageSize; page++) {
      await invoices.ensurePageLoaded(
        companyId: _co,
        page: page,
        ignoreCursor: true,
      );
    }
    for (var page = 1; page <= _clientCount ~/ _pageSize; page++) {
      await clients.ensurePageLoaded(
        companyId: _co,
        page: page,
        ignoreCursor: true,
      );
    }
    // A benchmark over an empty table measures nothing and passes anyway.
    expect(
      await db.invoiceDao.watchBadgeCount(companyId: _co).first,
      _invoiceCount,
    );
    expect(
      await db.clientDao.watchBadgeCount(companyId: _co).first,
      _clientCount,
    );
    // ignore: avoid_print
    print(
      'store: ${(file.lengthSync() / 1e6).toStringAsFixed(1)} MB, '
      'journal_mode '
      '${(await db.customSelect('PRAGMA journal_mode').getSingle()).data}',
    );
  });
  tearDownAll(() async {
    await db.close();
    await releaseStoreLockForTesting(dir);
    await dir.delete(recursive: true);
  });

  // One outbox-sized write, committed on its own: the unit every save, every
  // outbox state change and every synced page pays at least once.
  var queued = 0;
  benchmark(
    'db.commit_small',
    title: 'Store on disk — commit one small write (an outbox row)',
    run: () => db.transaction(
      () => db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: _co,
          entityType: 'invoice',
          entityId: 'inv_${queued++}',
          mutationKind: 'update',
          payload: '{"id":"inv_$queued","private_notes":"edit $queued"}',
          idempotencyKey: 'perf-$queued',
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      ),
    ),
    tearDown: () => db.outboxDao.deletePendingForCompany(_co),
    samples: 30,
  );

  var edit = 0;
  late List<Invoice> editable;
  benchmark(
    'db.invoice_save',
    title: 'Store on disk — save an invoice edit offline (row + outbox)',
    setUp: () async {
      editable = await invoices.watchPage(companyId: _co, loadedPages: 4).first;
      expect(editable, hasLength(_pageSize * 4));
    },
    run: () {
      final invoice = editable[edit++ % editable.length];
      return invoices.save(
        companyId: _co,
        invoice: invoice.copyWith(privateNotes: 'edit $edit'),
      );
    },
    reset: () async => expect(
      await db.outboxDao.pendingCountForCompany(_co),
      edit,
      reason: 'a save did not reach the outbox',
    ),
    tearDown: () => db.outboxDao.deletePendingForCompany(_co),
    samples: 20,
  );

  benchmark(
    'invoices.badge_counts_10k',
    title: 'Store on disk — every invoice sidebar / status-tab count, 10,000',
    run: () async {
      var total = 0;
      for (final mode in kInvoiceBadgeModes) {
        if (mode.id == kBadgeModeNone) continue;
        total += await _query(
          () => db.invoiceDao
              .watchBadgeCount(companyId: _co, modeId: mode.id)
              .first,
        );
      }
      return total;
    },
  );

  benchmark(
    'invoices.status_tab_count_10k',
    title: 'Store on disk — the Paid tab count over 10,000 invoices',
    run: () => _query(
      () => db.invoiceDao.watchBadgeCount(companyId: _co, modeId: 'paid').first,
    ),
  );

  benchmark(
    'invoices.status_tab_page_10k',
    title: 'Store on disk — the Paid tab, first page of 50 of 10,000',
    run: () => _query(() async {
      final rows = await invoices
          .watchPage(companyId: _co, badgeModeId: 'paid')
          .first;
      if (rows.length != _pageSize) {
        throw StateError('expected $_pageSize rows, got ${rows.length}');
      }
      return rows.length;
    }),
  );

  // A list read issued while a sync's write transaction is open — 200
  // invoices rewritten, payload and all, the shape of a page or delta store
  // once its rows are built: what the user waits for when they open a list
  // mid-sync. One connection queues the read behind the whole transaction; a
  // read pool runs it beside it. The rows are built before the timing, and
  // the read is sent only once the transaction has begun, so what is timed
  // is the read and whatever it waits for, not the write's own Dart work.
  late List<({String id, String payload})> rewrites;
  var round = 0;
  Future<void>? writing;
  benchmark(
    'db.read_during_write',
    title: 'Store on disk — a list page read while a 200-invoice write is open',
    setUp: () async {
      rewrites = [
        for (final row
            in await db
                .customSelect(
                  'SELECT id, payload FROM invoices ORDER BY id LIMIT 200 '
                  'OFFSET 5000',
                )
                .get())
          (id: row.read<String>('id'), payload: row.read<String>('payload')),
      ];
      expect(rewrites, hasLength(200));
    },
    run: () async {
      round++;
      final begun = Completer<void>();
      writing = db.transaction(() async {
        for (final (i, row) in rewrites.indexed) {
          await db.customStatement(
            'UPDATE invoices SET payload = ?, updated_at = ? WHERE id = ?',
            [row.payload, 1800000000 + round * 1000 + i, row.id],
          );
          if (i == 0) begun.complete();
        }
      });
      await begun.future;
      return _query(() async {
        final rows = await invoices.watchPage(companyId: _co).first;
        return rows.length;
      });
    },
    reset: () async {
      await writing;
      writing = null;
    },
    samples: 10,
  );

  // Opening the populated store: the background isolate(s), the key, the
  // pragmas, drift's version check, and the probe `openAppDatabase` runs.
  benchmark(
    'db.open_10k',
    title: 'Store on disk — open the encrypted store of 10,000 invoices',
    run: () async {
      final opened = AppDatabase(
        await openDatabaseExecutorAt(file, fetchKey: _fetchKey),
      );
      final row = await opened.customSelect('SELECT 1 AS one').getSingle();
      await opened.close();
      return row.data['one'];
    },
    samples: 10,
  );
}
