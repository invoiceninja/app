import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/edit/task_edit_timer_card.dart';

import '../../../shell/_shell_test_helpers.dart';

/// The task form's timer card shows the draft's project budget: what is left
/// of the tighter of its budgets, and the project's figures, counting the
/// draft's own unsaved time.
void main() {
  testWidgets('Project budget: the draft\'s time counts, and over reads over', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async => throw http.ClientException('x')),
    );
    addTearDown(fixture.dispose);
    await fixture.db.projectDao.upsert(
      ProjectsCompanion.insert(
        id: 'p1',
        companyId: 'co1',
        updatedAt: 1,
        name: const Value('Q1 relaunch'),
        payload: jsonEncode({
          'id': 'p1',
          'name': 'Q1 relaunch',
          'budgeted_hours': 4,
        }),
      ),
    );
    final now = DateTime.utc(2026, 6, 5, 12);
    final vm = TaskEditViewModel(
      repo: fixture.services.tasks,
      companyId: 'co1',
      now: () => now,
      existing: emptyTask().copyWith(
        id: 't1',
        projectId: 'p1',
        timeLog: [
          TimeEntry(
            start: DateTime.utc(2026, 6, 4, 9),
            stop: DateTime.utc(2026, 6, 4, 12),
          ),
        ],
      ),
    );
    addTearDown(vm.dispose);
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: TaskEditTimerCard(vm: vm, locked: false, allowBillable: true),
        ),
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
    expect(find.byKey(const Key('task_edit_project_budget')), findsOneWidget);
    expect(find.text('1h left'), findsOneWidget);

    // Two more hours on the draft, not yet saved: 5h of 4h.
    vm.updateDraft(
      vm.draft.copyWith(
        timeLog: [
          ...vm.draft.timeLog,
          TimeEntry(
            start: DateTime.utc(2026, 6, 5, 9),
            stop: DateTime.utc(2026, 6, 5, 11),
          ),
        ],
      ),
    );
    await settle();
    expect(find.text('1h over'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
