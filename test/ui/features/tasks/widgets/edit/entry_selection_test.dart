import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/edit/entry_bulk_dialogs.dart';
import 'package:admin/ui/features/tasks/widgets/edit/entry_selection_bar.dart';

class _FakeTasksApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DateTime at(int day, int h, [int m = 0]) =>
    DateTime(2026, 3, day, h, m).toUtc();

TimeEntry e(int day, int h, int minutes, {bool billable = true}) => TimeEntry(
  start: at(day, h),
  stop: at(day, h).add(Duration(minutes: minutes)),
  billable: billable,
);

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  TaskEditViewModel vmWith(
    List<TimeEntry> log, {
    Future<TaskRounding> Function(String)? roundingLookup,
  }) => TaskEditViewModel(
    roundingLookup: roundingLookup,
    repo: TaskRepository(db: db, api: _FakeTasksApi()),
    companyId: 'co',
    now: () => at(20, 12),
    existing: emptyTask().copyWith(id: 't1', timeLog: log),
  );

  test('choosing entries, all or none; an entry added or removed ends the '
      'choice, since its indices moved', () async {
    final vm = vmWith([e(17, 9, 60), e(17, 11, 30), e(18, 9, 60)]);
    addTearDown(vm.dispose);
    vm.toggleChosen(0);
    vm.toggleChosen(2);
    expect(vm.chosenEntries, {0, 2});
    vm.toggleChosen(2);
    expect(vm.chosenEntries, {0});
    vm.chooseAll(true);
    expect(vm.chosenEntries, {0, 1, 2});
    vm.removeEntry(1);
    expect(vm.chosenEntries, isEmpty);
  });

  test('a bulk edit becomes the draft and ends the choice', () async {
    final vm = vmWith([e(17, 9, 60), e(17, 11, 30)]);
    addTearDown(vm.dispose);
    vm.chooseAll(true);
    vm.applyChosenEdit([e(17, 9, 60, billable: false), e(17, 11, 30)]);
    expect(vm.draft.timeLog.first.billable, isFalse);
    expect(vm.hasChosenEntries, isFalse);
    expect(vm.isDirty, isTrue);
  });

  test('merge needs two or more stopped entries from one day', () {
    final log = [
      e(17, 9, 60),
      e(17, 11, 30),
      e(18, 9, 60),
      TimeEntry(start: at(17, 13), stop: null),
    ];
    expect(mergeEntriesRefusal(log, {0}), 'entries_merge_two');
    expect(mergeEntriesRefusal(log, {0, 2}), 'entries_merge_one_day');
    expect(mergeEntriesRefusal(log, {0, 3}), 'entries_merge_running');
    expect(mergeEntriesRefusal(log, {0, 1}), isNull);
  });

  testWidgets('the bar\'s Billable menu sets every chosen entry, and Delete '
      'takes them out of the draft', (tester) async {
    final vm = vmWith([e(17, 9, 60), e(17, 11, 30), e(18, 9, 60)]);
    addTearDown(vm.dispose);
    vm.toggleChosen(0);
    vm.toggleChosen(1);
    tester.view.physicalSize = const Size(1400, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [InTheme.lightSand]),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: vm,
            builder: (_, _) => vm.hasChosenEntries
                ? EntrySelectionBar(vm: vm, formatter: null)
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('billable'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('not_billable').last);
    await tester.pumpAndSettle();
    expect(vm.draft.timeLog.where((x) => !x.billable), hasLength(2));
    vm.toggleChosen(2);
    await tester.pump();
    await tester.tap(find.byTooltip('delete'));
    await tester.pump();
    expect(vm.draft.timeLog, hasLength(2));
  });

  group('Split where the server rounds task time', () {
    Future<TaskEditViewModel> open(WidgetTester tester, TimeEntry entry) async {
      final vm = vmWith(
        [entry],
        roundingLookup: (_) async => const TaskRounding(seconds: 900, up: true),
      );
      addTearDown(vm.dispose);
      vm.toggleChosen(0);
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [InTheme.lightSand]),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: vm,
              builder: (_, _) => vm.hasChosenEntries
                  ? EntrySelectionBar(vm: vm, formatter: null)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('entries_split').last);
      await tester.pumpAndSettle();
      return vm;
    }

    testWidgets('a time typed in the dialog moves to a step, and that is what '
        'is saved', (tester) async {
      final vm = await open(
        tester,
        TimeEntry(start: at(17, 9, 7), stop: at(17, 10, 37)),
      );
      await tester.enterText(find.byType(EditableText), '9:45 am');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        contains('9:52'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'entries_split'));
      await tester.pumpAndSettle();
      expect(vm.draft.timeLog.map((e) => e.start), [
        at(17, 9, 7),
        at(17, 9, 52),
      ]);
    });

    testWidgets('one step long: too short, said so', (tester) async {
      final vm = await open(
        tester,
        TimeEntry(start: at(17, 9, 7), stop: at(17, 9, 22)),
      );
      expect(find.text('entries_split_too_short'), findsOneWidget);
      expect(find.text('entries_split_inside'), findsNothing);
      expect(vm.draft.timeLog, hasLength(1));
    });
  });
}
