// A large account — 10,000 invoices and 5,000 clients, the size of the
// account whose report started docs/offstage-watches.md — and what it costs
// to change something while other screens are mounted, and to type a search.
//
// Real list view models over a real SQLite file, the way the screens
// drive them; no widgets. Every Drift query in a sample is counted, and each
// sample runs until no query is left in flight, so a write's whole fan-out —
// every watch it re-ran — is inside the time.
//
// docs/performance-tracking.md. Run through `dart tools/perf/main.dart run`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show ApplyInterceptor, DatabaseConnection, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/quote_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/assistant/assistant_account_reader.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/data/services/quotes_api.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/dashboard/billing_status_tabs.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/ui/features/clients/view_models/client_list_view_model.dart';
import 'package:admin/ui/features/dashboard/view_models/billing_pipeline_view_model.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_list_view_model.dart';
import 'package:admin/utils/pause_while_offstage.dart';

import '../workloads.dart';
import '_perf.dart';

const _co = 'co';

/// A second company holding the same invoices with every payload plain ASCII
/// — the workload's line notes carry an em dash, and an all-ASCII payload is
/// what an English-only account stores. The search pre-check
/// (`payloadTextMayMatch`) only applies there.
const _asciiCo = 'co_ascii';

/// Ids are per server, not per company, so the copy gets its own.
Map<String, dynamic> _ascii(Map<String, dynamic> json) {
  final copy =
      jsonDecode(jsonEncode(json).replaceAll('\u2014', '-'))
          as Map<String, dynamic>;
  return copy..['id'] = 'ascii_${copy['id']}';
}

const _invoiceCount = 10000;
const _clientCount = 5000;

/// Every page fetch answers "nothing new": the rows are already stored, the
/// way a list a sync has filled sees the server. No network in a sample.
class _EmptyInvoices implements InvoicesApi {
  @override
  Future<({InvoiceListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async => (
    data: const InvoiceListApi(data: []),
    cursorUpdatedAt: null,
    cursorId: null,
  );

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _EmptyClients implements ClientsApi {
  @override
  Future<({ClientListApi data, int? cursorUpdatedAt, String? cursorId})> list({
    required int page,
    int perPage = 50,
    String? search,
    int? sinceUpdatedAt,
    String? sinceId,
    Map<String, String> filters = const {},
  }) async => (
    data: const ClientListApi(data: []),
    cursorUpdatedAt: null,
    cursorId: null,
  );

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _NoQuotes implements QuotesApi {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// Counts every SELECT and how many are still running.
class _Selects extends QueryInterceptor {
  int started = 0;
  int inFlight = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    started++;
    inFlight++;
    try {
      return await executor.runSelect(statement, args);
    } finally {
      inFlight--;
    }
  }
}

final _selects = _Selects();

/// Turns the event loop until no query is running and none has started for
/// a few turns — every watch a change woke has answered.
Future<void> _settle() async {
  var quiet = 0;
  var last = _selects.started;
  while (quiet < 4) {
    await Future<void>.delayed(Duration.zero);
    if (_selects.inFlight == 0 && _selects.started == last) {
      quiet++;
    } else {
      quiet = 0;
      last = _selects.started;
    }
  }
}

void main() {
  perfCalibration();

  late Directory dir;
  late AppDatabase db;
  late InvoiceRepository invoices;
  late ClientRepository clients;
  late QuoteRepository quotes;

  setUpAll(() async {
    // A file on a background isolate, as the app opens its store: one
    // connection that serialises every query, and that Drift can cancel a
    // query on before it starts.
    dir = Directory.systemTemp.createTempSync('large_account_perf');
    db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.createInBackground(
          File('${dir.path}/perf.sqlite'),
        ).interceptWith(_selects),
      ),
    );
    invoices = InvoiceRepository(
      db: db,
      api: _EmptyInvoices(),
      settings: SettingsRepository(db: db),
    );
    clients = ClientRepository(db: db, api: _EmptyClients());
    quotes = QuoteRepository(db: db, api: _NoQuotes());
    for (var start = 0; start < _clientCount; start += 1000) {
      await clients.applyRefreshDelta(
        companyId: _co,
        bundle: [
          for (var i = start; i < start + 1000; i++)
            ClientApi.fromJson(clientJson(i)),
        ],
      );
    }
    for (var start = 0; start < _invoiceCount; start += 1000) {
      await invoices.applyRefreshDelta(
        companyId: _co,
        bundle: [
          for (var i = start; i < start + 1000; i++)
            InvoiceApi.fromJson(invoiceJson(i, clients: _clientCount)),
        ],
      );
    }
    for (var start = 0; start < _invoiceCount; start += 1000) {
      await invoices.applyRefreshDelta(
        companyId: _asciiCo,
        bundle: [
          for (var i = start; i < start + 1000; i++)
            InvoiceApi.fromJson(_ascii(invoiceJson(i, clients: _clientCount))),
        ],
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
    expect(
      await db.invoiceDao.watchBadgeCount(companyId: _asciiCo).first,
      _invoiceCount,
    );
  });
  tearDownAll(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  InvoiceListViewModel invoiceList({String? clientId}) => InvoiceListViewModel(
    repo: invoices,
    companyId: _co,
    navStateDao: db.navStateDao,
    userSettings: UserSettingsRepository(db: db),
    clientId: clientId,
  );

  // ── One write with other screens mounted ──────────────────────────────

  final mounted = <({void Function() dispose})>[];
  final counts = <StreamSubscription<int>>[];
  late InvoiceListViewModel onScreen;
  late List<Invoice> editable;
  OnStageGate? dashboardStage;
  var edit = 0;
  var selectsPerSave = 0.0;

  benchmark(
    'invoices.write_fanout',
    title:
        'Invoices — one offline save on the invoice list, with the client '
        "list, a client's Invoices tab and the dashboard's invoice panel "
        'mounted offstage, until every live query has answered (10,000)',
    setUp: () async {
      // On screen: the invoice list and its status-tab counts.
      onScreen = invoiceList();
      mounted.add((dispose: onScreen.dispose));
      for (final mode in kInvoiceBadgeModes) {
        if (mode.id == kBadgeModeNone) continue;
        counts.add(
          invoices
              .watchBadgeCount(companyId: _co, modeId: mode.id)
              .listen((_) {}),
        );
      }
      // Offstage: branches visited earlier and kept mounted by the shell.
      final clientList = ClientListViewModel(
        repo: clients,
        companyId: _co,
        navStateDao: db.navStateDao,
        userSettings: UserSettingsRepository(db: db),
      );
      final clientTab = invoiceList(clientId: 'cl_7');
      final stage = dashboardStage = OnStageGate();
      final tabs = billingStatusTabsFor(
        invoiceModes: kInvoiceBadgeModes,
        quoteModes: kQuoteBadgeModes,
        includeInvoices: true,
        includeQuotes: false,
      );
      final panel = BillingPipelineViewModel(
        invoices: invoices,
        quotes: quotes,
        companyId: _co,
        includeInvoices: true,
        includeQuotes: false,
        tabs: tabs,
        rowLimit: 8,
        initialTab: tabs.first,
        stage: stage,
      );
      mounted
        ..add((dispose: clientList.dispose))
        ..add((dispose: clientTab.dispose))
        ..add((dispose: panel.dispose));
      await _settle();
      expect(onScreen.items, isNotEmpty, reason: 'the list never loaded');
      expect(clientTab.items, isNotEmpty, reason: 'the tab never loaded');
      expect(clientList.items, isNotEmpty, reason: 'clients never loaded');
      clientList.setOnStage(false);
      clientTab.setOnStage(false);
      stage.onStage = false;
      editable = await invoices.watchPage(companyId: _co, loadedPages: 4).first;
    },
    run: () async {
      // A different invoice each time: a second edit of the same one merges
      // into its pending outbox row, a cheaper path.
      final invoice = editable[edit++ % editable.length];
      final before = _selects.started;
      await invoices.save(
        companyId: _co,
        invoice: invoice.copyWith(privateNotes: 'edit $edit'),
      );
      await _settle();
      selectsPerSave = _selects.started - before.toDouble();
      return selectsPerSave;
    },
    tearDown: () async {
      // ignore: avoid_print
      print('invoices.write_fanout: $selectsPerSave queries per save');
      for (final c in counts) {
        await c.cancel();
      }
      for (final m in mounted) {
        m.dispose();
      }
      dashboardStage?.dispose();
    },
    samples: 20,
  );

  // ── Typing into the search ────────────────────────────────────────────

  late InvoiceListViewModel searching;
  var round = 0;
  const terms = ['zq', 'zqx', 'zqxw'];
  benchmark(
    'invoices.list_search_typing',
    title:
        'Invoices list — three search keystrokes landing back to back, for a '
        'word no invoice holds, until the last one is answered (10,000)',
    setUp: () async {
      searching = invoiceList();
      await _settle();
      expect(searching.items, isNotEmpty, reason: 'the list never loaded');
    },
    run: () async {
      // A suffix per round, so no round is answered from an earlier one.
      final suffix = '${round++}';
      for (final term in terms) {
        searching.setSearch('$term$suffix', immediate: true);
      }
      await _settle();
      expect(searching.search, '${terms.last}$suffix');
      expect(searching.items, isEmpty);
      return searching.items.length;
    },
    reset: () async {
      searching.setSearch('', immediate: true);
      await _settle();
    },
    tearDown: () async => searching.dispose(),
    samples: 10,
  );

  // The client list, the same three keystrokes: the list a user types a
  // name into most (5,000 clients, each with its contacts).
  late ClientListViewModel clientSearching;
  var clientRound = 0;
  benchmark(
    'clients.list_search_typing',
    title:
        'Clients list — three search keystrokes landing back to back, for a '
        'word no client holds, until the last one is answered (5,000)',
    setUp: () async {
      clientSearching = ClientListViewModel(
        repo: clients,
        companyId: _co,
        navStateDao: db.navStateDao,
        userSettings: UserSettingsRepository(db: db),
      );
      await _settle();
      expect(clientSearching.items, isNotEmpty, reason: 'never loaded');
    },
    run: () async {
      final suffix = '${clientRound++}';
      for (final term in terms) {
        clientSearching.setSearch('$term$suffix', immediate: true);
      }
      await _settle();
      expect(clientSearching.search, '${terms.last}$suffix');
      expect(clientSearching.items, isEmpty);
      return clientSearching.items.length;
    },
    reset: () async {
      clientSearching.setSearch('', immediate: true);
      await _settle();
    },
    tearDown: () async => clientSearching.dispose(),
    samples: 10,
  );

  // ── The AI assistant's account review ────────────────────────────────

  benchmark(
    'assistant.account_review',
    title:
        'AI assistant — the account review: every check over 10,000 invoices '
        'and 5,000 clients, until its findings are in hand',
    run: () async {
      final facts = await AssistantAccountReader(db).review(
        _co,
        sees: const {
          EntityType.invoice,
          EntityType.client,
          EntityType.payment,
          EntityType.credit,
          EntityType.quote,
          EntityType.recurringInvoice,
          EntityType.task,
          EntityType.project,
          EntityType.expense,
        },
      );
      final review = reviewAccount(facts);
      expect(facts.overdue.count, greaterThan(1000), reason: 'nothing to sum');
      return review.findings.length;
    },
    samples: 10,
  );

  // The same search's query alone: what one keystroke's scan costs.
  benchmark(
    'invoices.list_search_no_match',
    title:
        'Invoices list — a search no invoice matches: every row read (10,000)',
    run: () async {
      final before = _selects.started;
      final rows = await invoices
          .watchPage(companyId: _co, search: 'zqxw${round++}')
          .first;
      expect(_selects.started, greaterThan(before), reason: 'no SQL ran');
      expect(rows, isEmpty);
      return rows.length;
    },
    samples: 10,
  );

  benchmark(
    'invoices.list_search_no_match_ascii',
    title:
        'Invoices list — a search no invoice matches, every payload ASCII '
        '(10,000)',
    run: () async {
      final before = _selects.started;
      final rows = await invoices
          .watchPage(companyId: _asciiCo, search: 'zqxw${round++}')
          .first;
      expect(_selects.started, greaterThan(before), reason: 'no SQL ran');
      expect(rows, isEmpty);
      return rows.length;
    },
    samples: 10,
  );
}
