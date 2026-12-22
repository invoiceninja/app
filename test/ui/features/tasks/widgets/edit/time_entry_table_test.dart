import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/tasks/widgets/edit/duration_menu_button.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/edit/time_entry_table.dart';

import '../../../../../_responsive_helper.dart';

class _FakeTasksApi implements TasksApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Guards the row keying in [TimeEntryTable]. A running entry is keyed by its
/// running-sequence rank rather than a constant, so a task whose `timeLog`
/// carries TWO open (`stop == null`) entries — which the app never validates
/// out of server / legacy / imported data — renders without a Flutter
/// duplicate-key crash. (A constant `running-entry` key collided and crashed
/// the task editor on open.)
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() async => db.close());

  TimeEntry running(int hour) =>
      TimeEntry(start: DateTime(2026, 6, 5, hour), stop: null);
  TimeEntry stopped(int hour) => TimeEntry(
    start: DateTime(2026, 6, 5, hour),
    stop: DateTime(2026, 6, 5, hour + 1),
  );

  TaskEditViewModel vmWith(List<TimeEntry> log) => TaskEditViewModel(
    repo: TaskRepository(db: db, api: _FakeTasksApi()),
    companyId: 'co',
    now: () => DateTime.utc(2026, 6, 5, 12),
    existing: emptyTask().copyWith(id: 't1', timeLog: log),
  );

  Future<void> pumpTable(WidgetTester tester, TaskEditViewModel vm) => pumpAt(
    tester,
    900, // wide → the table layout (not the phone row fallback)
    TimeEntryTable(vm: vm, locked: false),
  );

  /// Drain any captured exceptions and assert none is a duplicate-key error
  /// (the regression under test). A benign RenderFlex overflow from the
  /// running-duration ticker inside the constrained test viewport is
  /// tolerated — it's pre-existing and unrelated to the row keying.
  void expectNoDuplicateKey(WidgetTester tester) {
    for (
      Object? ex = tester.takeException();
      ex != null;
      ex = tester.takeException()
    ) {
      expect(
        ex.toString(),
        isNot(contains('Duplicate keys')),
        reason: 'two running entries collided on the same widget key',
      );
    }
  }

  testWidgets('renders two running entries without a duplicate-key crash', (
    tester,
  ) async {
    await pumpTable(tester, vmWith([stopped(8), running(9), running(10)]));

    expectNoDuplicateKey(tester);
    expect(find.byType(TimeEntryTable), findsOneWidget);

    // Tear down the running entries' live-ticking duration timers.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('renders the normal single-running log fine', (tester) async {
    await pumpTable(tester, vmWith([stopped(8), running(9)]));

    expectNoDuplicateKey(tester);
    expect(find.byType(TimeEntryTable), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  // The editable cells were pinned with `SizedBox(height: 36)` while the
  // fields inside want 49 px at normal text size and 57 px at the app's
  // 1.4x setting — so every time-log row shipped visibly sliced. A tight
  // `SizedBox` throws nothing, so `expectNoOverflow` never caught it; the
  // check has to compare rendered height against intrinsic height.
  group('editable cells are not vertically crushed', () {
    for (final scale in const [1.0, kTextScaleMax]) {
      testWidgets('@ ${scale}x text scale', (tester) async {
        await pumpAt(
          tester,
          900, // wide → the table layout, not the phone row fallback
          TimeEntryTable(vm: vmWith([stopped(8)]), locked: false),
          textScale: scale,
        );

        expectNotVerticallyCrushed(tester, find.byType(InDateField));
        for (final f in find.byType(InTimeField).evaluate()) {
          expectNotVerticallyCrushed(
            tester,
            find.byElementPredicate((e) => e == f),
          );
        }

        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  // Regression: `_onChanged` bails on unparseable input BEFORE updating its
  // `_externalText` shadow, so `didUpdateWidget`'s re-seed guard saw no change
  // and never restored the field. Clearing a duration therefore left the cell
  // blank for the rest of the screen's life while the entry still held — and
  // still saved and invoiced — its original duration. A blur revert is the
  // contract `InDateField` / `InTimeField` already implement.
  group('duration cell reverts unparseable input on blur', () {
    testWidgets('clearing the field restores the stored duration', (
      tester,
    ) async {
      final vm = vmWith([stopped(9)]); // 09:00 → 10:00, i.e. 1:00:00
      await pumpTable(tester, vm);

      final cell = find.widgetWithText(TextField, '1:00:00');
      expect(cell, findsOneWidget);

      await tester.enterText(cell, '');
      await tester.pump();
      // Blur: focus something else on the row.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.widgetWithText(TextField, '1:00:00'),
        findsOneWidget,
        reason: 'the cell must not keep showing a value the entry never had',
      );
      // ...and the entry itself is untouched.
      expect(vm.draft.timeLog.single.stop, DateTime(2026, 6, 5, 10));
    });

    testWidgets('garbage input reverts too', (tester) async {
      final vm = vmWith([stopped(9)]);
      await pumpTable(tester, vm);

      await tester.enterText(find.widgetWithText(TextField, '1:00:00'), 'abc');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.widgetWithText(TextField, 'abc'), findsNothing);
      expect(find.widgetWithText(TextField, '1:00:00'), findsOneWidget);
    });

    testWidgets('a VALID edit is still committed, not reverted', (
      tester,
    ) async {
      final vm = vmWith([stopped(9)]);
      await pumpTable(tester, vm);

      await tester.enterText(find.widgetWithText(TextField, '1:00:00'), '2:30');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        vm.draft.timeLog.single.stop,
        DateTime(2026, 6, 5, 11, 30),
        reason: '09:00 + 2:30',
      );
      // The field keeps the user's own spelling — `2:30` means the same thing
      // as `2:30:00`, so there is nothing to correct. What matters is that the
      // blur handler did NOT roll it back to the old value.
      expect(find.widgetWithText(TextField, '1:00:00'), findsNothing);
    });
  });

  // invoiceninja/app#257: Add time ends the entry now, so a longer duration
  // began earlier; it used to push the end into the future.
  group('setting the duration', () {
    Future<void> pick(WidgetTester tester, String label) async {
      await tester.tap(find.byType(DurationMenuButton).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(label),
        100,
        scrollable: find
            .ancestor(of: find.text('0:15'), matching: find.byType(Scrollable))
            .first,
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    Future<TaskEditViewModel> pumpLive(
      WidgetTester tester,
      List<TimeEntry> log,
    ) async {
      final vm = vmWith(log);
      await pumpAt(
        tester,
        900,
        ListenableBuilder(
          listenable: vm,
          builder: (_, _) => TimeEntryTable(vm: vm, locked: false),
        ),
        height: 800,
      );
      return vm;
    }

    final noon = DateTime.utc(2026, 6, 5, 12);

    testWidgets('moves the start of an entry just added', (tester) async {
      final vm = await pumpLive(tester, [stopped(1)]);
      vm.addEntry();
      await tester.pumpAndSettle();

      await pick(tester, '8:00');
      expect(vm.draft.timeLog.last.stop, noon);
      expect(vm.draft.timeLog.last.start, DateTime.utc(2026, 6, 5, 4));

      // Typed, it goes the same way, and a shorter one comes back.
      await tester.enterText(
        find.descendant(
          of: find.ancestor(
            of: find.byType(DurationMenuButton).first,
            matching: find.byType(TextField),
          ),
          matching: find.byType(EditableText),
        ),
        '1:00',
      );
      await tester.pump();
      expect(vm.draft.timeLog.last.stop, noon);
      expect(vm.draft.timeLog.last.start, DateTime.utc(2026, 6, 5, 11));
    });

    testWidgets('moves the end once the start was picked', (tester) async {
      final vm = await pumpLive(tester, const []);
      vm.addEntry();
      await tester.pumpAndSettle();
      final startField = find.descendant(
        of: find.byType(InTimeField).first,
        matching: find.byType(EditableText),
      );
      await tester.enterText(startField, '7:00');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      final start = vm.draft.timeLog.last.start!;
      expect(start.toLocal().hour, 7);

      await pick(tester, '2:00');
      expect(vm.draft.timeLog.last.start, start);
      expect(vm.draft.timeLog.last.stop, start.add(const Duration(hours: 2)));
    });

    testWidgets('moves the end of an entry already in the log', (tester) async {
      final vm = await pumpLive(tester, [stopped(8)]);

      await pick(tester, '2:30');
      expect(vm.draft.timeLog.single.start, stopped(8).start);
      expect(
        vm.draft.timeLog.single.stop,
        stopped(8).start!.add(const Duration(minutes: 150)),
      );
    });
  });
}
