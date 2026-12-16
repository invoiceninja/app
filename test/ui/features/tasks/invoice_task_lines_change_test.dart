import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/services/invoices_api.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

class _UnusedInvoices implements InvoicesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

LineItem _line(String notes) => emptyLineItem().copyWith(notes: notes);

/// One-click Invoice task's toast: Change makes the action's lines again the
/// picked way, in the same unsaved invoice (docs/invoice-task-lines.md).
void main() {
  late AppDatabase db;
  late InvoiceEditViewModel editor;
  final staged = [_line('Task a'), _line('Task b')];
  final remembered = <TaskLineGrouping>[];

  List<LineItem> build(TaskLineGrouping g, Map<String, String> _) =>
      g == TaskLineGrouping.perDay
      ? [_line('a Mon'), _line('a Tue'), _line('b Mon')]
      : staged;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    remembered.clear();
    editor = InvoiceEditViewModel(
      repo: InvoiceRepository(
        db: db,
        api: _UnusedInvoices(),
        settings: SettingsRepository(db: db),
      ),
      companyId: 'co',
      clientRequiredMessage: 'client',
      crossClientLineItemsMessage: '',
      partialInvalidMessage: '',
      cloneFrom: emptyInvoice().copyWith(lineItems: staged),
    );
  });
  tearDown(() async {
    editor.dispose();
    await db.close();
  });

  Future<void> change(WidgetTester tester, {required String pick}) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final done = TaskActions.regroupInvoiceTaskLines(
      context,
      editor: editor,
      staged: staged,
      current: TaskLineGrouping.perTask,
      personNames: () async => const {},
      build: build,
      remember: (g) async => remembered.add(g),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(pick).first);
    await tester.pumpAndSettle();
    await done;
  }

  List<String> notes() => [
    for (final l in editor.lineItemsOf(editor.draft)) l.notes,
  ];

  testWidgets('the lines are made again where they stood, and the choice '
      'is remembered', (tester) async {
    editor.replaceLineItems([_line('Intro'), ...staged, _line('Outro')]);
    await change(tester, pick: 'task_lines_per_day');
    expect(notes(), ['Intro', 'a Mon', 'a Tue', 'b Mon', 'Outro']);
    expect(remembered, [TaskLineGrouping.perDay]);
  });

  testWidgets('lines edited since are left as they are', (tester) async {
    editor.replaceLineItems([_line('Task a, edited'), staged[1]]);
    await change(tester, pick: 'task_lines_per_day');
    expect(notes(), ['Task a, edited', 'Task b']);
    expect(remembered, isEmpty);
  });

  test('the toast names each grouping', () {
    expect({
      for (final g in TaskLineGrouping.values) TaskActions.taskLinesAddedKey(g),
    }, hasLength(TaskLineGrouping.values.length));
  });
}
