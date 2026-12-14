import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/tasks/widgets/budget_alert_host.dart';

import '../shell/_shell_test_helpers.dart';

/// A save that carries a task past its estimate is announced once; the state
/// it was in when first seen is not.
void main() {
  testWidgets('a save past the estimate is announced, once', (tester) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async => throw http.ClientException('x')),
    );
    addTearDown(fixture.dispose);
    final start = DateTime.utc(2026, 3, 2, 9).millisecondsSinceEpoch ~/ 1000;
    Future<void> seed(int minutes, int updated) => fixture.db.taskDao.upsert(
      TasksCompanion.insert(
        id: 't1',
        companyId: 'co1',
        updatedAt: updated,
        description: const Value('Design'),
        payload: jsonEncode({
          'id': 't1',
          'description': 'Design',
          'estimated_duration': 3600,
          'updated_at': updated,
          'time_log': jsonEncode([
            [start, start + minutes * 60, '', true],
          ]),
        }),
      ),
    );
    await tester.runAsync(() => seed(30, 1));
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const BudgetAlertHost(child: SizedBox.shrink()),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    expect(fixture.services.toasts.toasts, isEmpty);

    await tester.runAsync(() => seed(70, 2));
    await settle();
    final toasts = fixture.services.toasts.toasts;
    expect(toasts.single.message, 'Design is over its estimate');
    expect(toasts.single.detail, '10m over 1h');

    await tester.runAsync(() => seed(80, 3));
    await settle();
    expect(fixture.services.toasts.toasts, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
