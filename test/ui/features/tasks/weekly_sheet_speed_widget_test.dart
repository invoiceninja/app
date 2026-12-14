import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/ui/features/tasks/view_models/task_weekly_view_model.dart';
import 'package:admin/ui/features/tasks/widgets/weekly/weekly_grid.dart';
import 'package:admin/ui/features/tasks/widgets/weekly/weekly_sheet_actions.dart';

import '../../../_localization_helper.dart';

/// The weekly sheet's speed-ups as drawn: Add row under the rows, the "This
/// device" marker, the empty week's offers, and Rows and hours confirming
/// before it writes.
final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

Task _t(String id, String description, {List<TimeEntry> log = const []}) =>
    Task(
      id: id,
      number: id,
      description: description,
      rate: Decimal.zero,
      invoiceId: '',
      clientId: '',
      projectId: '',
      statusId: 's1',
      statusOrder: 0,
      assignedUserId: '',
      timeLog: log,
      customValue1: '',
      customValue2: '',
      customValue3: '',
      customValue4: '',
      updatedAt: _epoch,
      createdAt: _epoch,
      archivedAt: null,
      isDeleted: false,
    );

TimeEntry _e(int day, int hour, int hours) => TimeEntry(
  start: DateTime(2026, 6, day, hour).toUtc(),
  stop: DateTime(2026, 6, day, hour + hours).toUtc(),
);

class _FakeRepo implements TaskRepository {
  _FakeRepo(this.controller);
  final StreamController<List<Task>> controller;
  final saved = <Task>[];

  @override
  Stream<List<Task>> watchAllActive({
    required String companyId,
    states = const {},
  }) => controller.stream;

  @override
  Future<SaveResult<Task>> save({
    required String companyId,
    required Task task,
  }) async {
    saved.add(task);
    return SaveResult(entity: task, outboxRowId: 0);
  }

  @override
  Future<String> resolveId(String maybeTempId) async => maybeTempId;

  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// A store whose writes wait until [release]: a disk that takes its time.
class _SlowPrefs extends DevicePrefsStore {
  _SlowPrefs() : super(null);
  final _gate = Completer<void>();
  void release() => _gate.complete();

  @override
  Future<void> write<T extends Object>(PrefKey<T> key, T? value) async {
    await _gate.future;
    return super.write(key, value);
  }
}

void main() {
  Future<(TaskWeeklyViewModel, _FakeRepo)> pump(
    WidgetTester tester,
    List<Task> tasks, {
    Size size = const Size(1400, 900),
    Future<void> Function(TaskWeeklyViewModel vm)? before,
    DevicePrefsStore? prefs,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = StreamController<List<Task>>();
    addTearDown(controller.close);
    final repo = _FakeRepo(controller);
    final vm = TaskWeeklyViewModel(
      repo: repo,
      prefs: prefs ?? DevicePrefsStore(null),
      companyId: 'co',
      firstDayOfWeek: 1,
      focus: Date(2026, 6, 10),
      now: () => DateTime(2026, 6, 10, 20),
    );
    addTearDown(vm.dispose);
    await before?.call(vm);
    controller.add(tasks);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: ChangeNotifierProvider<TaskWeeklyViewModel>.value(
            value: vm,
            child: const Column(
              children: [
                WeeklyHeaderMenus(formatter: null, hoursMinutes: true),
                Expanded(child: WeeklyGrid(hoursMinutes: true)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return (vm, repo);
  }

  testWidgets('Add row sits under the rows; a row without time says it is '
      'kept on this device', (tester) async {
    final (vm, _) = await pump(tester, [
      _t('a', 'Design', log: [_e(8, 9, 1)]),
      _t('b', 'Support'),
    ]);
    expect(find.byKey(const Key('weekly_add_row')), findsOneWidget);
    expect(find.text('This device'), findsNothing);

    await vm.addRows(['b']);
    await tester.pump();
    expect(find.text('Support'), findsOneWidget);
    expect(find.byKey(const ValueKey('weekly_device_row_b')), findsOneWidget);
  });

  testWidgets('an empty week offers last week, and Rows and hours confirms '
      'before writing', (tester) async {
    final (_, repo) = await pump(tester, [
      _t('a', 'Design', log: [_e(1, 9, 2)]),
    ]);
    expect(find.text('Nothing logged this week'), findsOneWidget);
    expect(find.text('Last week: 2:00 hours on 1 task'), findsOneWidget);

    await tester.tap(find.byKey(const Key('weekly_copy_menu')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('weekly_copy_hours')).first);
    await tester.pumpAndSettle();

    expect(
      find.text('Copy 2:00 hours from last week to 1 task?'),
      findsOneWidget,
    );
    expect(repo.saved, isEmpty);
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(repo.saved.single.timeLog, hasLength(2));
  });

  testWidgets('a row says what is left of its estimate, and when it is over', (
    tester,
  ) async {
    await pump(tester, [
      _t(
        'a',
        'Design',
        log: [_e(8, 9, 1)],
      ).copyWith(estimatedSeconds: 3600 * 3),
      _t(
        'b',
        'Support',
        log: [_e(8, 9, 3)],
      ).copyWith(estimatedSeconds: 3600 * 2),
      _t('c', 'Admin', log: [_e(8, 9, 1)]),
    ]);
    expect(find.text('2h left'), findsOneWidget);
    expect(find.text('1h over'), findsOneWidget);
    expect(find.byKey(const ValueKey('weekly_budget_c')), findsNothing);
  });

  testWidgets('on a phone the empty week\'s Copy last week and Templates '
      'wrap rather than overflow', (tester) async {
    await pump(
      tester,
      [
        _t('a', 'Design', log: [_e(1, 9, 2)]),
      ],
      size: const Size(360, 800),
      before: (vm) => vm.saveTemplate('Retainers', ['a']),
    );
    expect(find.byKey(const Key('weekly_templates_menu')), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a double click on Save template saves one template', (
    tester,
  ) async {
    final prefs = _SlowPrefs();
    final (vm, _) = await pump(tester, [
      _t('a', 'Design', log: [_e(8, 9, 1)]),
    ], prefs: prefs);
    unawaited(
      showSaveWeeklyTemplateDialog(tester.element(find.byType(WeeklyGrid)), vm),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('weekly_template_name')),
      'Retainers',
    );
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.tap(save);
    await tester.tap(save, warnIfMissed: false);
    prefs.release();
    await tester.pumpAndSettle();
    expect(vm.templates, hasLength(1));
  });
}
