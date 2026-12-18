import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/ui/features/tasks/view_models/task_weekly_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/weekly/weekly_grid.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

/// Two and a quarter hours on Monday 2026-06-08 — local times, so the VM's
/// local-day bucketing puts it on that Monday in any timezone.
Task _task({Duration worked = const Duration(hours: 2, minutes: 15)}) => Task(
  id: 't1',
  number: '0001',
  description: 'Design review',
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: [
    TimeEntry(
      start: DateTime(2026, 6, 8, 9).toUtc(),
      stop: DateTime(2026, 6, 8, 9).add(worked).toUtc(),
    ),
  ],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

class _FakeRepo implements TaskRepository {
  _FakeRepo(this.controller);
  final StreamController<List<Task>> controller;

  @override
  Stream<List<Task>> watchAllActive({
    required String companyId,
    states = const {},
  }) => controller.stream;

  /// Every task a flush tried to save. The save then fails, which the view
  /// model reports and survives.
  final saved = <Task>[];

  @override
  Future<SaveResult<Task>> save({
    required String companyId,
    required Task task,
  }) async {
    saved.add(task);
    throw UnimplementedError();
  }

  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  group('hoursMinutesText', () {
    test('writes hours and zero-padded minutes', () {
      expect(hoursMinutesText(90 * 60), '1:30');
      expect(hoursMinutesText(2 * 3600 + 5 * 60), '2:05');
    });

    test('rounds to the nearest minute', () {
      expect(hoursMinutesText(89), '0:01');
      expect(hoursMinutesText(29), '0:00');
      expect(hoursMinutesText(3599), '1:00');
    });

    test('does not wrap at a day', () {
      expect(hoursMinutesText(41 * 3600 + 30 * 60), '41:30');
    });
  });

  // The company's own formatter keeps up to five places, as the editable
  // cells must (a cell retyped as it reads saves the time it had).
  final formatter = Formatter(
    settings: const CompanyFormatSettings(
      currencyId: '1',
      countryId: '840',
      dateFormatId: '',
      useCommaAsDecimalPlace: false,
      showCurrencyCode: false,
      enableMilitaryTime: false,
      locale: '',
    ),
    currencies: const {},
    countries: const {},
    dateFormats: const {},
  );

  group('weeklyHoursText', () {
    test('is empty for nothing logged, in both formats', () {
      expect(weeklyHoursText(0, null), '');
      expect(weeklyHoursText(0, null, hoursMinutes: true), '');
    });

    test('is decimal hours unless asked for H:MM', () {
      expect(weeklyHoursText(8100, null), '2.25');
      expect(weeklyHoursText(8100, null, hoursMinutes: true), '2:15');
    });
  });

  testWidgets('the Total row switch reformats every cell and total', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = StreamController<List<Task>>();
    addTearDown(controller.close);
    final vm = TaskWeeklyViewModel(
      repo: _FakeRepo(controller),
      companyId: 'co',
      firstDayOfWeek: 1,
      focus: Date(2026, 6, 10),
    );
    addTearDown(vm.dispose);
    controller.add([_task()]);

    var hoursMinutes = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: ChangeNotifierProvider<TaskWeeklyViewModel>.value(
            value: vm,
            child: StatefulBuilder(
              builder: (context, setState) => WeeklyGrid(
                hoursMinutes: hoursMinutes,
                onHoursMinutesChanged: (v) => setState(() => hoursMinutes = v),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The Monday cell, the task's week total, Monday's total and the grand
    // total.
    expect(find.text('2.25'), findsNWidgets(4));
    expect(find.text('2:15'), findsNothing);

    await tester.tap(find.text('1:30'));
    await tester.pump();

    expect(hoursMinutes, isTrue);
    expect(find.text('2:15'), findsNWidgets(4));
    expect(find.text('2.25'), findsNothing);

    await tester.tap(find.text('1.5'));
    await tester.pump();

    expect(hoursMinutes, isFalse);
    expect(find.text('2.25'), findsNWidgets(4));
  });

  // The phone's header read "2.15361 Hours": a figure nobody edits keeps
  // two places, as the reports do; the cell, which is edited, keeps five.
  test('a read-only total is rounded to two places, a cell is not', () {
    const seconds = 7753; // 2.153611… hours
    expect(weeklyHoursText(seconds, formatter), '2.15361');
    expect(weeklyTotalHoursText(seconds, formatter), '2.15');
    expect(weeklyTotalHoursText(seconds, null), '2.15');
    expect(weeklyTotalHoursText(0, formatter), '');
    expect(
      weeklyTotalHoursText(seconds, formatter, hoursMinutes: true),
      '2:09',
    );
  });

  Future<(TaskWeeklyViewModel, _FakeRepo)> pumpGrid(
    WidgetTester tester,
    List<Task> tasks,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = StreamController<List<Task>>();
    addTearDown(controller.close);
    final repo = _FakeRepo(controller);
    final vm = TaskWeeklyViewModel(
      repo: repo,
      companyId: 'co',
      firstDayOfWeek: 1,
      focus: Date(2026, 6, 10),
    );
    addTearDown(vm.dispose);
    controller.add(tasks);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: ChangeNotifierProvider<TaskWeeklyViewModel>.value(
            value: vm,
            child: WeeklyGrid(formatter: formatter),
          ),
        ),
      ),
    );
    await tester.pump();
    return (vm, repo);
  }

  String cellText(WidgetTester tester, String taskId) {
    final cell = find.byKey(ValueKey('$taskId|2026-06-08'));
    final field = find.descendant(of: cell, matching: find.byType(TextField));
    return tester.widget<TextField>(field).controller!.text;
  }

  Finder cellField(String taskId) => find.descendant(
    of: find.byKey(ValueKey('$taskId|2026-06-08')),
    matching: find.byType(EditableText),
  );

  // On desktop a cell read "1.4036" beside its row's "1.4" (the user guide's
  // shots, 2026-12-18): at rest a cell reads as its total does, and it holds
  // every place only while it is being edited.
  testWidgets('a cell reads rounded at rest and holds every place while '
      'focused', (tester) async {
    final (vm, repo) = await pumpGrid(tester, [
      _task(worked: const Duration(seconds: 7753)),
    ]);
    final monday = Date(2026, 6, 8);

    // The Monday cell, the task's week total, Monday's total and the grand
    // total.
    expect(cellText(tester, 't1'), '2.15');
    expect(find.text('2.15'), findsNWidgets(4));
    expect(find.text('2.15361'), findsNothing);

    // Focus (a click) shows every place.
    await tester.tap(cellField('t1'));
    await tester.pump();
    expect(cellText(tester, 't1'), '2.15361');

    // Leaving it untouched, by Enter, writes nothing and reads rounded again.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(cellText(tester, 't1'), '2.15');
    expect(vm.hasPending('t1', monday), isFalse);
    expect(vm.secondsFor('t1', monday), 7753);

    // Or by leaving it any other way (Tab, a click elsewhere).
    await tester.tap(cellField('t1'));
    await tester.pump();
    expect(cellText(tester, 't1'), '2.15361');
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    expect(cellText(tester, 't1'), '2.15');
    expect(vm.hasPending('t1', monday), isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(repo.saved, isEmpty);
  });

  testWidgets('Tab from a focused cell leaves it rounded, and writes '
      'nothing', (tester) async {
    final (vm, repo) = await pumpGrid(tester, [
      _task(worked: const Duration(seconds: 7753)),
    ]);
    final monday = Date(2026, 6, 8);
    await tester.tap(cellField('t1'));
    await tester.pump();
    expect(cellText(tester, 't1'), '2.15361');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      tester.widget<EditableText>(cellField('t1')).focusNode.hasFocus,
      isFalse,
    );
    expect(cellText(tester, 't1'), '2.15');
    expect(vm.hasPending('t1', monday), isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(repo.saved, isEmpty);
  });

  testWidgets('a typed value is saved as typed, and reads rounded once the '
      'cell is left', (tester) async {
    final (vm, repo) = await pumpGrid(tester, [
      _task(worked: const Duration(seconds: 7753)),
    ]);
    final monday = Date(2026, 6, 8);
    await tester.tap(cellField('t1'));
    await tester.pump();
    // 1.4025 h is 5,049 s exactly; it reads "1.4" at rest.
    await tester.enterText(cellField('t1'), '1.4025');
    await tester.pump();
    expect(cellText(tester, 't1'), '1.4025');
    expect(vm.secondsFor('t1', monday), 5049);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(cellText(tester, 't1'), '1.4');
    // The edit still holds every place it was typed with.
    expect(vm.secondsFor('t1', monday), 5049);
    // Back in, the cell holds every place again.
    await tester.tap(cellField('t1'));
    await tester.pump();
    expect(cellText(tester, 't1'), '1.4025');
    // What is saved is what was typed, to the second.
    await tester.pump(const Duration(seconds: 3));
    expect(repo.saved, hasLength(1));
    final log = repo.saved.single.timeLog;
    expect(log, hasLength(1));
    expect(log.single.stop!.difference(log.single.start!).inSeconds, 5049);
  });

  testWidgets('no switch is drawn without a handler', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = StreamController<List<Task>>();
    addTearDown(controller.close);
    final vm = TaskWeeklyViewModel(
      repo: _FakeRepo(controller),
      companyId: 'co',
      focus: Date(2026, 6, 10),
    );
    addTearDown(vm.dispose);
    controller.add([_task()]);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: ChangeNotifierProvider<TaskWeeklyViewModel>.value(
            value: vm,
            child: const WeeklyGrid(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(HoursFormatSwitch), findsNothing);
  });
}
