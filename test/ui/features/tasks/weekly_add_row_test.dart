import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/tasks/views/task_weekly_screen.dart';

import '../shell/_shell_test_helpers.dart';

/// Add row on the real weekly screen: the field takes focus when it opens,
/// and picking an option from its popover adds the row (the popover lies
/// outside the field's subtree, so a tap-outside close would lose the pick).
void main() {
  testWidgets('Add row: search, pick, and the row is on the sheet, kept on '
      'this device', (tester) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async => throw http.ClientException('x')),
    );
    addTearDown(fixture.dispose);
    await fixture.db.taskDao.upsertAll([
      TasksCompanion.insert(
        id: 'sup',
        companyId: 'co1',
        updatedAt: 1,
        description: const Value('Support retainer'),
        invoiceId: const Value(''),
        clientId: const Value(''),
        payload: jsonEncode({
          'id': 'sup',
          'description': 'Support retainer',
          'updated_at': 1,
          'time_log': '[]',
        }),
      ),
    ]);
    tester.view.physicalSize = const Size(1300, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TaskWeeklyScreen()),
    );
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    await tester.tap(find.byKey(const Key('weekly_add_row')));
    await settle();
    final field = find.descendant(
      of: find.byKey(const Key('weekly_add_row_field')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);

    await tester.enterText(field, 'Supp');
    await settle();
    await tester.tap(find.text('Support retainer').last);
    await settle();

    expect(find.byKey(const Key('weekly_add_row_field')), findsNothing);
    expect(find.byKey(const ValueKey('weekly_device_row_sup')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
