import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/report_payload.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/reports/local_report_source.dart';
import 'package:admin/domain/reports/task_items_source.dart';

import '_report_screen_harness.dart';

/// Task Items' Uninvoiced view: what is still to be billed, by client, and the
/// way from a client's group to its tasks (docs/reports.md § What is still to
/// be billed, and to whom).
class _Source implements LocalReportSource {
  Task _task(String id, String clientId, {String invoiceId = ''}) =>
      Task.fromApi(
        TaskApi(
          id: id,
          description: 'Task $id',
          clientId: clientId,
          invoiceId: invoiceId,
        ),
      ).copyWith(
        timeLog: [
          TimeEntry(
            start: DateTime(2026, 9, 1, 9),
            stop: DateTime(2026, 9, 1, 11),
          ),
        ],
      );

  @override
  Future<ReportPreview> fromDevice(ReportQuery query) async =>
      buildTaskItemsPreview(
        tasks: [
          _task('a', 'c1'),
          _task('b', 'c1', invoiceId: 'i1'),
          _task('c', ''),
        ],
        query: query,
        names: TaskItemNames(
          clients: const {'c1': 'Acme'},
          rateOf: (_) => Decimal.fromInt(50),
        ),
      );

  @override
  Future<ReportPreview> refresh(
    ReportQuery query, {
    bool Function()? isCancelled,
  }) => fromDevice(query);
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  Future<ReportScreenHarness> open(
    WidgetTester tester, {
    bool isAdmin = true,
    Size size = const Size(1200, 900),
  }) async {
    final h = await pumpReports(
      tester,
      preview: invoiceReportFixture(rows: 1),
      location: '/reports/task_item?starter=0',
      size: size,
      now: () => DateTime(2026, 10, 18, 12),
      localSourceFor: (_) => _Source(),
      services: (s) => s.signIn(isAdmin: isAdmin),
    );
    await settleReports(tester);
    return h;
  }

  final link = find.text('Choose tasks to invoice');

  testWidgets('it holds every hour not invoiced, by client', (tester) async {
    final h = await open(tester);
    expect(h.vm.payload.status, 'uninvoiced');
    expect(h.vm.group, 'client.name');
    expect(find.text('Acme'), findsWidgets);
    // Two of the three: never the invoiced one.
    expect(h.vm.run.preview!.rows, hasLength(2));
  }, variant: kDesktop);

  testWidgets('a client opens onto its tasks; time with no client does not', (
    tester,
  ) async {
    await open(tester);
    expect(link, findsNothing);
    await tester.tap(find.text('Acme').last);
    await settleReports(tester);
    expect(link, findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Acme: Choose tasks to invoice')),
      findsOneWidget,
    );
    await tester.tap(find.text('—').last, warnIfMissed: false);
    await settleReports(tester);
    expect(link, findsOneWidget);
  }, variant: kDesktop);

  testWidgets('someone who may not invoice is not sent to', (tester) async {
    await open(tester, isAdmin: false);
    await tester.tap(find.text('Acme').last);
    await settleReports(tester);
    expect(link, findsNothing);
  }, variant: kDesktop);

  testWidgets('nor from a range: the list it opens has every date', (
    tester,
  ) async {
    final h = await open(tester);
    final client = h.vm.definition.starterViews.firstWhere(
      (v) => v.labelKey == 'client',
    );
    // Picked here, or by the assistant, it only groups what is on screen.
    h.vm.applyStarterView(client);
    expect(h.vm.payload.status, 'uninvoiced');
    // Opened from the gallery, it keeps nothing Uninvoiced set.
    h.vm.applyStarterView(client, arriving: true);
    expect(h.vm.payload.status, isNull);
    h.vm.setPayload(
      h.vm.payload.copyWith(
        datePreset: ReportDatePreset.custom,
        startDate: () => Date(2026, 9, 1),
        endDate: () => Date(2026, 9, 30),
        status: () => 'uninvoiced',
      ),
    );
    await settleReports(tester);
    await tester.tap(find.text('Acme').last);
    await settleReports(tester);
    expect(link, findsNothing);
  }, variant: kDesktop);

  testWidgets('a phone shows what each group is ranked by, and names its rows '
      'by the task', (tester) async {
    await open(tester, size: const Size(390, 844));
    await tester.scrollUntilVisible(
      find.text('AMOUNT').last,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settleReports(tester);
    final list = find.byType(CustomScrollView).first;
    await tester.drag(list, const Offset(0, -300));
    await settleReports(tester);
    await tester.tap(find.text('Acme').last);
    await settleReports(tester);
    await tester.drag(list, const Offset(0, -200));
    await settleReports(tester);
    expect(find.text('Task a'), findsWidgets);
    final heading = tester.getRect(find.text('AMOUNT').last);
    expect(heading.right, lessThanOrEqualTo(390));
    // Every hour is listed, so no date is filtered by.
    expect(find.textContaining('Filtered by'), findsNothing);
    // A task's amount ends where its client's does.
    final amounts = {
      for (final e in find.textContaining(r'$').evaluate())
        if (tester.getRect(find.byWidget(e.widget)) case final r
            when r.top > heading.bottom)
          r.right.round(),
    };
    expect(amounts, hasLength(1));
    expect(find.textContaining(' / '), findsOneWidget);
  }, variant: kPhone);
}
