import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/ui/core/widgets/add_to_invoice_dialog.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';

import '../../features/shell/_shell_test_helpers.dart';

/// The Add to invoice dialog asks how tasks become lines only when tasks are
/// being added, and lays the four choices out inside an `AlertDialog` (whose
/// intrinsic sizing a lazy list would break).
Task _task() => Task(
  id: 't1',
  number: '1',
  description: 'Design',
  rate: Decimal.zero,
  invoiceId: '',
  clientId: 'c1',
  projectId: '',
  statusId: '',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: [
    TimeEntry(
      start: DateTime.utc(2026, 3, 2, 12),
      stop: DateTime.utc(2026, 3, 2, 13),
    ),
    TimeEntry(
      start: DateTime.utc(2026, 3, 3, 12),
      stop: DateTime.utc(2026, 3, 3, 13),
    ),
  ],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
);

void main() {
  Future<void> open(WidgetTester tester, {List<Task>? tasks}) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async {
        throw http.ClientException('offline (test fixture)');
      }),
    );
    addTearDown(fixture.dispose);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => showAddToInvoiceDialog(
              context,
              services: context.read<Services>(),
              companyId: 'co1',
              clientId: 'c1',
              formatter: await context.read<Services>().formatterFor('co1'),
              tasks: tasks,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('with tasks: the four choices, each with its line count', (
    tester,
  ) async {
    await open(tester, tasks: [_task()]);
    expect(find.text('Task lines'), findsOneWidget);
    expect(find.byKey(const Key('task_lines_radio_per_day')), findsOneWidget);
    expect(find.text('2 lines'), findsOneWidget);
    expect(find.text('1 line'), findsNWidgets(3));
    await tester.tap(find.byKey(const Key('task_lines_radio_per_day')));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('without tasks: no choice', (tester) async {
    await open(tester);
    expect(find.text('Task lines'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  test('the line counts leave out tasks already on the chosen invoice, as '
      'adding does', () {
    final on = _task();
    final off = _task().copyWith(id: 't2');
    final invoice = emptyInvoice().copyWith(
      lineItems: [emptyLineItem().copyWith(taskId: 't1')],
    );
    expect(tasksNotOnInvoice([on, off], invoice).map((t) => t.id), ['t2']);
    expect(tasksNotOnInvoice([on, off], null), hasLength(2));
  });
}
