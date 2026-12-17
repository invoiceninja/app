// Invoice Project bills archived work too: the server's project invoice
// (`ProjectRepository::invoice`, what React's Invoice Project runs) reads a
// project's tasks and expenses `withTrashed`, so an archived task that was
// never invoiced is billed there and must be here.

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/ui/features/projects/widgets/project_actions.dart';

final _activeTask = Task.fromApi(const TaskApi(id: 't-active'));
final _archivedTask = Task.fromApi(
  const TaskApi(id: 't-archived', archivedAt: 1700000000),
);
final _activeExpense = Expense.fromApi(const ExpenseApi(id: 'e-active'));
final _archivedExpense = Expense.fromApi(
  const ExpenseApi(id: 'e-archived', archivedAt: 1700000000),
);

/// Answers as the DAO does: archived rows only when asked for.
class _FakeTasks implements TaskRepository {
  @override
  Stream<List<Task>> watchForProject({
    required String companyId,
    required String projectId,
    bool activeClientsOnly = false,
    bool includeArchived = false,
  }) => Stream.value([_activeTask, if (includeArchived) _archivedTask]);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeExpenses implements ExpenseRepository {
  @override
  Stream<List<Expense>> watchForProject({
    required String companyId,
    required String projectId,
    bool includeArchived = false,
  }) => Stream.value([_activeExpense, if (includeArchived) _archivedExpense]);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  @override
  final TaskRepository tasks = _FakeTasks();
  @override
  final ExpenseRepository expenses = _FakeExpenses();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  test('Invoice Project reads archived tasks and expenses too', () async {
    final work = await ProjectActions.projectWork(_FakeServices(), 'co', 'p1');
    expect([for (final t in work.tasks) t.id], ['t-active', 't-archived']);
    expect([for (final e in work.expenses) e.id], ['e-active', 'e-archived']);
  });
}
