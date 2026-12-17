import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/report_payload.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/data/repositories/reports_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/reports_api.dart';
import 'package:admin/data/services/statics_service.dart';
import 'package:admin/domain/reports/report_column_types.dart';
import 'package:admin/domain/reports/report_csv.dart';
import 'package:admin/domain/reports/report_table_model.dart';
import 'package:admin/ui/features/reports/view_models/reports_view_model.dart';

/// One application of a payment, as `PaymentExport` reads a paymentable.
typedef _Applied = ({
  String invoice,
  String invoiceAmount,
  String amount,
  String date,
});

typedef _Payment = ({
  String id,
  String number,
  String client,
  String amount,
  List<_Applied> applied,
});

/// Answers as `PaymentExport` does (5.13.23 and later): the keys asked for,
/// or its default set; a row per applied invoice once `invoice.number` is
/// among them, with the three applied keys added; otherwise one row per
/// payment, the applied keys blank and an invoice key answered from the
/// payment's first invoice.
class _PaymentServer implements ReportsRepository {
  static const defaults = [
    'client.name',
    'payment.date',
    'payment.amount',
    'payment.refunded',
    'payment.applied',
    'payment.applied_date',
    'payment.applied_amount',
    'payment.applied_refunded',
    'payment.number',
  ];
  static const _injected = [
    'payment.applied_date',
    'payment.applied_amount',
    'payment.applied_refunded',
  ];

  // P1 of 100 paid INV-1 (60) and INV-2 (40, a month later); P2 of 50 paid
  // INV-3.
  static const List<_Payment> payments = [
    (
      id: 'P1',
      number: '0001',
      client: 'Acme',
      amount: '100',
      applied: [
        (
          invoice: 'INV-1',
          invoiceAmount: '60',
          amount: '60',
          date: '2026-03-10',
        ),
        (
          invoice: 'INV-2',
          invoiceAmount: '500',
          amount: '40',
          date: '2026-04-02',
        ),
      ],
    ),
    (
      id: 'P2',
      number: '0002',
      client: 'Acme',
      amount: '50',
      applied: [
        (
          invoice: 'INV-3',
          invoiceAmount: '50',
          amount: '50',
          date: '2026-03-12',
        ),
      ],
    ),
  ];

  final List<List<String>> requests = [];

  ReportCell _cell(String key, _Payment p, _Applied? a, {required bool split}) {
    ReportCell money(String? v) => v == null
        ? const ReportNumberCell(isMoney: true, displayValue: '')
        : ReportNumberCell(
            value: Decimal.parse(v),
            isMoney: true,
            displayValue: v,
          );
    ReportCell text(String v) => ReportStringCell(value: v, displayValue: v);
    ReportCell date(String? v) => ReportDateCell(
      value: v == null ? null : Date.tryParse(v),
      displayValue: v ?? '',
    );
    // Unsplit, `InvoiceDecorator` falls back to the first invoice.
    final invoice = a ?? p.applied.first;
    return switch (key) {
      'client.name' => text(p.client),
      'payment.id' => text(p.id),
      'payment.number' => text(p.number),
      'payment.date' => date('2026-03-10'),
      'payment.amount' || 'payment.applied' => money(p.amount),
      'payment.refunded' => money('0'),
      'payment.applied_amount' => money(split ? a?.amount : null),
      'payment.applied_refunded' => money(split && a != null ? '0' : null),
      'payment.applied_date' => date(split ? a?.date : null),
      'invoice.number' => text(invoice.invoice),
      'invoice.amount' => money(invoice.invoiceAmount),
      'invoice.date' => date(invoice.date),
      _ => text(key),
    };
  }

  @override
  Future<ReportPreview> runPreview({
    bool endsAtTimestamp = false,
    required String reportIdentifier,
    required String endpoint,
    required ReportPayload payload,
    List<String> reportKeys = const [],
    List<String> addedColumns = const [],
    FormattedNumberStyle? numberStyle,
    String? companyId,
    int maxRetries = ReportsApi.defaultPreviewRetries,
    Duration pollInterval = ReportsApi.defaultPollInterval,
    ReportPollingCancellation? isCancelled,
  }) async {
    requests.add(reportKeys);
    var keys = reportKeys.isEmpty ? defaults : reportKeys;
    final split = keys.contains('invoice.number');
    if (split) {
      keys = [
        ...keys,
        for (final k in _injected)
          if (!keys.contains(k)) k,
      ];
    }
    return ReportPreview(
      columns: [
        for (final k in keys)
          ReportColumn(
            identifier: k,
            displayLabel: k == 'invoice.number' ? 'Invoice Invoice Number' : k,
            type: inferColumnType(k),
          ),
      ],
      rows: [
        for (final p in payments)
          for (final a in split ? p.applied : <_Applied?>[null])
            ReportRow(
              cells: [for (final k in keys) _cell(k, p, a, split: split)],
            ),
      ],
    );
  }

  @override
  Future<({ReportPreview preview, DateTime fetchedAt})?> cachedPreview({
    required String companyId,
    required String reportIdentifier,
    required ReportPayload payload,
    List<String> addedColumns = const [],
    FormattedNumberStyle? numberStyle,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NullStaticsService implements StaticsService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late StaticsRepository statics;
  late _PaymentServer server;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    statics = StaticsRepository(db: db, service: _NullStaticsService());
    server = _PaymentServer();
  });

  tearDown(() async {
    await db.close();
  });

  ReportsViewModel paymentVm({bool serverSplits = true}) {
    final vm = ReportsViewModel(
      repo: server,
      statics: statics,
      initialReport: 'payment',
      fetchRowIds: true,
      companyCurrencyId: () async => null,
      supportsRowSplit: (_) => serverSplits,
    );
    addTearDown(vm.dispose);
    return vm;
  }

  /// Let the silent row-id run finish.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<ReportsViewModel> opened({bool serverSplits = true}) async {
    final vm = paymentVm(serverSplits: serverSplits);
    await vm.runReport();
    await settle();
    return vm;
  }

  Set<String> columnIds(ReportsViewModel vm) => {
    for (final c in vm.run.preview!.columns) c.identifier,
  };

  List<String> offeredUnder(ReportsViewModel vm, String heading) => [
    for (final g in vm.relatedColumnGroups)
      if (g.labelKey == heading)
        for (final o in g.columns) o.id,
  ];

  test('the invoice columns are offered, the applied ones among them — a '
      'plain run leaves those blank, so they are off the table', () async {
    final vm = await opened();
    expect(vm.relatedColumnGroups.first.labelKey, 'invoice');
    expect(
      offeredUnder(vm, 'invoice'),
      containsAll([
        'invoice.number',
        'payment.applied_amount',
        'payment.applied_date',
        'invoice.amount',
        'invoice.due_date',
      ]),
    );
    expect(columnIds(vm), isNot(contains('payment.applied_amount')));
    expect(columnIds(vm), contains('payment.applied'));
    expect(vm.rowsAreSplit, isFalse);
    expect(vm.run.preview!.rows, hasLength(2));
  });

  // Before 5.13.23 `invoice.number` is answered from the payment's first
  // invoice, on one row.
  test('a server that does not split the rows is not asked to', () async {
    final vm = await opened(serverSplits: false);
    expect(offeredUnder(vm, 'invoice'), isEmpty);
    expect(offeredUnder(vm, 'client'), contains('client.city'));
  });

  test('a payment applied to two invoices shows both, and its amount '
      'counts once in the total and in a group', () async {
    final vm = await opened();
    // An invoice column alone still brings the number that splits the rows.
    vm.addColumns(['invoice.amount']);
    await vm.runReport();
    await settle();

    final request = server.requests.last;
    expect(request, containsAllInOrder(['invoice.number', 'invoice.amount']));
    expect(request.last, 'payment.id');
    expect(vm.addedColumnIds, ['invoice.number', 'invoice.amount']);
    expect(vm.rowsAreSplit, isTrue);
    // The number, the column asked for and the amount applied are shown.
    expect(
      vm.visibleColumnIds,
      containsAll([
        'invoice.number',
        'invoice.amount',
        'payment.applied_amount',
      ]),
    );

    // Payments opens grouped; the rows first.
    vm.setGroup(null);
    final view = vm.buildView();
    final numberAt = view.cellIndexByColumn['invoice.number']!;
    expect(
      [for (final r in view.rows) r.cells[numberAt].displayValue],
      ['INV-1', 'INV-2', 'INV-3'],
    );
    expect([for (final r in view.rows) r.recordId], ['P1', 'P1', 'P2']);
    expect(
      view.visibleColumns
          .firstWhere((c) => c.identifier == 'invoice.number')
          .displayLabel,
      'Invoice Number',
    );
    // 100 + 50, not 100 + 100 + 50.
    expect(
      view.grandTotalsByCurrency['payment.amount']!.values.single,
      Decimal.fromInt(150),
    );
    expect(
      view.grandTotalsByCurrency['payment.applied']!.values.single,
      Decimal.fromInt(150),
    );
    // The applied amount is the row's own: 60 + 40 + 50.
    expect(
      view.grandTotalsByCurrency['payment.applied_amount']!.values.single,
      Decimal.fromInt(150),
    );
    // An invoice's amount is not the payment's to add up.
    expect(view.grandTotalsByCurrency.containsKey('invoice.amount'), isFalse);

    vm.setGroup('client.name');
    final grouped = vm.buildView();
    final acme = grouped.groups.single;
    expect(acme.count, 3);
    expect(
      acme.numericTotals['payment.amount']!.values.single,
      Decimal.fromInt(150),
    );

    // The table marks the second row of P1 as a repeat.
    final lines = buildReportTableLines(view).cast<ReportTableRowLine>();
    expect([for (final l in lines) l.repeatsRecord], [false, true, false]);
  });

  test('every file carries the invoice columns: the server\'s is asked for '
      'the number even when it is hidden, and the group totals written here '
      'count the payment once', () async {
    final vm = await opened();
    vm.addColumns(['invoice.number']);
    await vm.runReport();
    await settle();
    expect(vm.serverReportKeys(ordered: true), contains('invoice.number'));
    expect(
      vm.serverReportKeys(ordered: true),
      contains('payment.applied_amount'),
    );

    // The view written on the device.
    final csv = buildReportCsv(view: vm.buildView(), groupLabel: (k) => k);
    expect(csv, contains('Invoice Number'));
    expect(csv, contains('INV-2'));

    vm.setGroup('client.name');
    final totals = buildReportCsv(
      view: vm.buildView(),
      groupLabel: (k) => k,
      summary: true,
    ).trim().split('\r\n');
    final header = totals.first.split(',');
    expect(totals[1].split(',')[header.indexOf('payment.amount')], '150');
    vm.setGroup(null);

    // Hide the number and keep the applied amount: unsplit, the server
    // would write one row per payment with the amount blank.
    vm.setVisibleColumns(
      vm.visibleColumnIds.difference({'invoice.number'}),
      order: vm.columnOrder,
    );
    final keys = vm.serverReportKeys(ordered: true);
    expect(
      keys,
      containsAllInOrder(['invoice.number', 'payment.applied_amount']),
    );
    // Still a row per invoice on screen, and still counted once.
    await vm.runReport();
    await settle();
    expect(vm.rowsAreSplit, isTrue);
    expect(
      vm.buildView().grandTotalsByCurrency['payment.amount']!.values.single,
      Decimal.fromInt(150),
    );
  });

  test(
    'a date of one invoice is not a period to split a grouping by',
    () async {
      final vm = await opened();
      vm.addColumns(['invoice.number', 'invoice.date', 'payment.applied_date']);
      await vm.runReport();
      await settle();
      final candidates = [for (final c in vm.periodCandidates) c.identifier];
      expect(candidates, contains('payment.date'));
      expect(candidates, isNot(contains('payment.applied_date')));
      expect(candidates, isNot(contains('invoice.date')));
    },
  );

  test('a reset goes back to a row per payment', () async {
    final vm = await opened();
    vm.addColumns(['invoice.number']);
    await vm.runReport();
    await settle();
    expect(vm.run.preview!.rows, hasLength(3));

    vm.resetEverything();
    await vm.runReport();
    await settle();
    expect(server.requests.last, isNot(contains('invoice.number')));
    expect(vm.rowsAreSplit, isFalse);
    expect(vm.run.preview!.rows, hasLength(2));
    expect(columnIds(vm), isNot(contains('payment.applied_amount')));
    expect(offeredUnder(vm, 'invoice'), contains('invoice.number'));
    expect(
      vm.buildView().grandTotalsByCurrency['payment.amount']!.values.single,
      Decimal.fromInt(150),
    );
  });

  test(
    'a saved view with an invoice column brings the number with it',
    () async {
      final vm = await opened();
      vm.applyReportView('v1', {
        ...vm.reportViewState(),
        'addedColumns': ['invoice.amount'],
      });
      expect(vm.addedColumnIds, ['invoice.number', 'invoice.amount']);
    },
  );
}
