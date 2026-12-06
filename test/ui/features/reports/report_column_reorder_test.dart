import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/reports/report_csv.dart';
import 'package:admin/ui/features/reports/view_models/reports_view_model.dart';
import 'package:admin/ui/features/reports/widgets/report_table.dart';

import '_report_screen_harness.dart';

/// Dragging a column in the Columns dialog, end to end: the table, the file
/// written from it and the columns asked of the server all follow (beta
/// feedback, 2026-12-06).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadReportTestFonts);

  List<String> shown(ReportsViewModel vm) => [
    for (final c in vm.buildView().visibleColumns) c.identifier,
  ];

  /// Drags the [from]th column of the dialog to the top, and presses Done.
  Future<void> dragToTop(WidgetTester tester, int from) async {
    await tester.tap(find.byKey(const Key('report-columns')));
    await tester.pumpAndSettle();
    final handles = find.descendant(
      of: find.byType(Dialog),
      matching: find.byIcon(Icons.drag_indicator),
    );
    final start = tester.getCenter(handles.at(from));
    final end = tester.getCenter(handles.at(0)) - const Offset(0, 10);
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(Offset.lerp(start, end, i / 10)!);
      await tester.pump(const Duration(milliseconds: 30));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await settleReports(tester);
  }

  Finder header(String label) => find.descendant(
    of: find.byType(ReportTableHeader),
    matching: find.text(label),
  );

  testWidgets('ungrouped: the dragged column leads', (tester) async {
    final h = await pumpReports(
      tester,
      preview: invoiceReportFixture(),
      size: const Size(1800, 1000),
    );
    h.vm.groupBy('');
    await settleReports(tester);
    expect(shown(h.vm).first, 'client.name');

    await dragToTop(tester, 4); // Status
    const order = ['invoice.status', 'client.name', 'invoice.number'];
    expect(shown(h.vm).take(3), order);
    expect(
      tester.getTopLeft(header('STATUS')).dx,
      lessThan(tester.getTopLeft(header('CLIENT')).dx),
    );
    expect(h.vm.serverReportKeys(ordered: true).take(3), order);
    final csv = buildReportCsv(view: h.vm.buildView(), groupLabel: (k) => k);
    expect(csv, startsWith('Status,Client,Number'));

    // And it stays there when the report runs again.
    await h.vm.runReport();
    await settleReports(tester);
    expect(shown(h.vm).take(3), order);
  }, variant: kDesktop);

  testWidgets('grouped: the column it is grouped by stays first, and the '
      'rest follow the drag', (tester) async {
    final h = await pumpReports(
      tester,
      preview: invoiceReportFixture(),
      size: const Size(1800, 1000),
    );
    expect(h.vm.group, 'invoice.date');

    await dragToTop(tester, 4);
    expect(shown(h.vm).take(3), [
      'invoice.date',
      'invoice.status',
      'client.name',
    ]);
    expect(
      tester.getTopLeft(header('STATUS')).dx,
      lessThan(tester.getTopLeft(header('CLIENT')).dx),
    );
  }, variant: kDesktop);
}
