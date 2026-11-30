// A list nobody can see stops querying, and catches up once when shown —
// without losing its rows, pages or selection. Plus the two guarantees the
// list search relies on: a search the user typed past never shows its rows,
// and `OnStageStreamBuilder` pauses with `TickerMode`.
// docs/offstage-watches.md.

import 'dart:async';

import 'package:drift/drift.dart'
    show ApplyInterceptor, DatabaseConnection, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/ui/core/widgets/on_stage_stream_builder.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_list_view_model.dart';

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
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The list's own invoice watches — its page (`LIMIT`) and its custom-value
/// lists (`DISTINCT`) — and not the reads a write makes of its own rows.
class _InvoiceSelects extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('"invoices"') &&
        (statement.contains('LIMIT') || statement.contains('DISTINCT'))) {
      count++;
    }
    return executor.runSelect(statement, args);
  }
}

InvoiceApi _invoice(int n, {String number = ''}) => InvoiceApi.fromJson({
  'id': 'inv_$n',
  'client_id': 'c1',
  'number': number.isEmpty ? '${1000 + n}' : number,
  'amount': '10.00',
  'date': '2026-03-04',
  'updated_at': 100 + n,
  'created_at': 100 + n,
});

Future<void> _turns() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late AppDatabase db;
  late _InvoiceSelects selects;
  late InvoiceRepository repo;

  setUp(() async {
    selects = _InvoiceSelects();
    db = AppDatabase(
      DatabaseConnection(NativeDatabase.memory().interceptWith(selects)),
    );
    repo = InvoiceRepository(
      db: db,
      api: _EmptyInvoices(),
      settings: SettingsRepository(db: db),
    );
    await repo.applyRefreshDelta(
      companyId: 'co',
      bundle: [
        for (var i = 0; i < 5; i++) _invoice(i),
        _invoice(10, number: 'ALPHA-1'),
        _invoice(11, number: 'ALPHA-2'),
        _invoice(12, number: 'ALPHABET'),
      ],
    );
  });
  tearDown(() => db.close());

  InvoiceListViewModel vm() {
    final vm = InvoiceListViewModel(
      repo: repo,
      companyId: 'co',
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
      searchDebounce: Duration.zero,
      persistDebounce: Duration.zero,
    );
    addTearDown(vm.dispose);
    return vm;
  }

  test('offstage, a write re-runs none of the list\'s queries; shown again, '
      'one catch-up, and rows, pages and selection are kept', () async {
    final list = vm();
    await _turns();
    expect(list.items, hasLength(8));
    list.toggleSelected('inv_1');
    final pages = list.loadedPages;
    // What one write costs a visible list: each of its invoice watches (the
    // page, the custom-value lists) re-runs once.
    final onStageStart = selects.count;
    await repo.applyRefreshDelta(companyId: 'co', bundle: [_invoice(19)]);
    await _turns();
    final perWrite = selects.count - onStageStart;
    expect(perWrite, greaterThan(0));

    list.setOnStage(false);
    await _turns();
    final before = selects.count;
    var notified = 0;
    void onNotify() => notified++;
    list.addListener(onNotify);
    await repo.applyRefreshDelta(companyId: 'co', bundle: [_invoice(20)]);
    await repo.applyRefreshDelta(companyId: 'co', bundle: [_invoice(21)]);
    await _turns();
    expect(selects.count, before, reason: 'an offstage list re-queried');
    expect(notified, 0, reason: 'an offstage list rebuilt');
    expect(list.items, hasLength(9), reason: 'rows are kept, not cleared');

    list.setOnStage(true);
    await _turns();
    expect(
      selects.count,
      before + perWrite,
      reason: 'each watch catches up once, not once per write',
    );
    expect(list.items, hasLength(11));
    expect(list.items.map((i) => i.id), containsAll(['inv_20', 'inv_21']));
    expect(list.loadedPages, pages);
    expect(list.isSelected('inv_1'), isTrue);
    list.removeListener(onNotify);
  });

  test('back on stage with nothing written: no query at all', () async {
    final list = vm();
    await _turns();
    list.setOnStage(false);
    await _turns();
    final before = selects.count;
    list.setOnStage(true);
    await _turns();
    expect(selects.count, before);
    expect(list.items, hasLength(8));
  });

  test('a search typed past never shows its rows', () async {
    final list = vm();
    await _turns();
    final shown = <Set<String>>[];
    list.addListener(() => shown.add({for (final i in list.items) i.id}));
    // `alpha` matches three invoices; `alphab` one. The first is replaced
    // before its query answers.
    list.setSearch('alpha', immediate: true);
    list.setSearch('alphab', immediate: true);
    await _turns();
    expect(list.items.map((i) => i.id), ['inv_12']);
    expect(
      shown,
      isNot(contains(equals({'inv_10', 'inv_11', 'inv_12'}))),
      reason: 'the superseded search emitted its rows',
    );
  });

  test('a keystroke landing while the filters are saved is not undone by '
      "the save's own echo", () async {
    final list = vm();
    await _turns();
    // Each keystroke lands one event-loop turn after the last: the previous
    // term's save is mid-write when the next one arrives.
    for (final term in ['al', 'alp', 'alph', 'alpha', 'alphab']) {
      list.setSearch(term, immediate: true);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
    }
    await _turns();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await _turns();
    expect(list.search, 'alphab');
    expect(list.items.map((i) => i.id), ['inv_12']);
  });

  testWidgets('OnStageStreamBuilder pauses its subscription with TickerMode '
      'and shows the latest value when shown again', (tester) async {
    var pauses = 0;
    var resumes = 0;
    final controller = StreamController<int>(
      onPause: () => pauses++,
      onResume: () => resumes++,
    );
    addTearDown(controller.close);
    final enabled = ValueNotifier(true);
    var builds = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: OnStageStreamBuilder<int>(
            stream: controller.stream,
            builder: (_, snap) {
              builds++;
              return Text('${snap.data}');
            },
          ),
        ),
      ),
    );
    controller.add(1);
    await tester.pump();
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    enabled.value = false;
    await tester.pump();
    expect(pauses, 1);
    final built = builds;
    controller
      ..add(2)
      ..add(3);
    await tester.pump();
    await tester.pump();
    expect(builds, built, reason: 'an offstage builder rebuilt');
    expect(find.text('1', skipOffstage: false), findsOneWidget);

    enabled.value = true;
    await tester.pump();
    await tester.pump();
    expect(resumes, 1);
    expect(find.text('3'), findsOneWidget);
  });
}
