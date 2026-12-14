import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/ui/features/tasks/view_models/task_weekly_view_model.dart';

/// The weekly sheet's speed-ups on the view model: rows added without time,
/// Copy last week and templates.
final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

/// Wednesday evening of the week of Monday 2026-06-08.
final _now = DateTime(2026, 6, 10, 20);

Task _t(String id, {List<TimeEntry> log = const [], String invoiceId = ''}) =>
    Task(
      id: id,
      number: id,
      description: id,
      rate: Decimal.zero,
      invoiceId: invoiceId,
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
  final List<Task> savedTasks = [];
  final Map<String, String> remaps = {};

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
    savedTasks.add(task);
    return SaveResult(entity: task, outboxRowId: 0);
  }

  @override
  Future<String> resolveId(String maybeTempId) async =>
      remaps[maybeTempId] ?? maybeTempId;

  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError();
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  late StreamController<List<Task>> ctrl;
  late _FakeRepo repo;
  late DevicePrefsStore prefs;

  TaskWeeklyViewModel build() => TaskWeeklyViewModel(
    repo: repo,
    prefs: prefs,
    companyId: 'co',
    firstDayOfWeek: 1,
    focus: Date(2026, 6, 10),
    now: () => _now,
    flushDelay: const Duration(milliseconds: 20),
  );

  setUp(() {
    ctrl = StreamController<List<Task>>.broadcast();
    repo = _FakeRepo(ctrl);
    prefs = DevicePrefsStore(null);
  });
  tearDown(() => ctrl.close());

  test('a row added without time shows after the worked rows, marked as '
      'kept on this device, and is remembered for that week only', () async {
    final vm = build();
    ctrl.add([
      _t('worked', log: [_e(8, 9, 1)]),
      _t('empty'),
    ]);
    await _tick();
    expect(vm.rows.map((t) => t.id), ['worked']);

    await vm.addRow(_t('empty'));
    expect(vm.rows.map((t) => t.id), ['worked', 'empty']);
    expect(vm.isDeviceOnlyRow('empty'), isTrue);
    expect(vm.isDeviceOnlyRow('worked'), isFalse);
    expect(prefs.read(DevicePrefKeys.weeklyAddedRows), contains('empty'));

    // A second view model on the same store reads it back.
    final again = build();
    ctrl.add([
      _t('worked', log: [_e(8, 9, 1)]),
      _t('empty'),
    ]);
    await _tick();
    expect(again.rows.map((t) => t.id), ['worked', 'empty']);

    vm.nextWeek();
    expect(vm.rows, isEmpty);
    again.dispose();
    vm.dispose();
  });

  test('an invoiced task added as a row does not show', () async {
    final vm = build();
    ctrl.add([_t('billed', invoiceId: 'inv')]);
    await _tick();
    await vm.addRows(['billed']);
    expect(vm.rows, isEmpty);
    vm.dispose();
  });

  test(
    'copy with hours saves each task once and keeps last week\'s times',
    () async {
      final vm = build();
      ctrl.add([
        _t('a', log: [_e(1, 9, 2), _e(3, 14, 1)]),
        _t('b', log: [_e(2, 10, 1)]),
      ]);
      await _tick();
      final plan = vm.planCopy(withHours: true);
      expect(plan.copiedTotal, const Duration(hours: 4));
      final failed = await vm.applyCopy(plan);
      expect(failed, 0);
      expect(repo.savedTasks.map((t) => t.id), ['a', 'b']);
      final a = repo.savedTasks.first.timeLog;
      expect(a.map((e) => e.start!.toLocal().day), [1, 3, 8, 10]);
      expect(a[3].start!.toLocal().hour, 14);
      vm.dispose();
    },
  );

  test('copy rows only writes nothing and adds the rows', () async {
    final vm = build();
    ctrl.add([
      _t('a', log: [_e(1, 9, 2)]),
    ]);
    await _tick();
    await vm.applyCopy(vm.planCopy(withHours: false));
    expect(repo.savedTasks, isEmpty);
    expect(vm.rows.map((t) => t.id), ['a']);
    expect(vm.isDeviceOnlyRow('a'), isTrue);
    vm.dispose();
  });

  test('a task changed since the plan was made is not overwritten', () async {
    final vm = build();
    ctrl.add([
      _t('a', log: [_e(1, 9, 2)]),
    ]);
    await _tick();
    final plan = vm.planCopy(withHours: true);
    ctrl.add([
      // A change synced in from elsewhere: another entry on this task.
      _t('a', log: [_e(1, 9, 2), _e(8, 13, 1)]),
    ]);
    await _tick();
    expect(await vm.applyCopy(plan), 1);
    expect(repo.savedTasks, isEmpty);
    vm.dispose();
  });

  test('templates: saved, applied as rows skipping those on the sheet, '
      'renamed and deleted', () async {
    final vm = build();
    ctrl.add([
      _t('a', log: [_e(8, 9, 1)]),
      _t('b'),
      _t('c'),
    ]);
    await _tick();
    await vm.saveTemplate('  Retainers ', ['a', 'b', 'c']);
    expect(vm.templates.single.name, 'Retainers');

    expect(await vm.applyTemplate(vm.templates.single), 2);
    expect(vm.rows.map((t) => t.id), ['a', 'b', 'c']);
    expect(await vm.applyTemplate(vm.templates.single), 0);

    await vm.renameTemplate(vm.templates.single.id, 'Monthly');
    expect(vm.templates.single.name, 'Monthly');
    await vm.deleteTemplate(vm.templates.single.id);
    expect(vm.templates, isEmpty);
    expect(prefs.read(DevicePrefKeys.weeklyTemplates), '[]');
    vm.dispose();
  });

  test('a row and a template naming an offline-created task follow it to '
      'its real id', () async {
    final vm = build();
    ctrl.add([_t('tmp_1')]);
    await _tick();
    await vm.addRows(['tmp_1']);
    await vm.saveTemplate('T', ['tmp_1']);

    repo.remaps['tmp_1'] = 'real';
    ctrl.add([_t('real')]);
    await _tick();
    await _tick();
    expect(vm.rows.map((t) => t.id), ['real']);
    expect(vm.templates.single.taskIds, ['real']);
    vm.dispose();
  });

  test(
    'a copy never writes over a cell typed while the dialog was open',
    () async {
      final vm = build();
      ctrl.add([
        _t('a', log: [_e(1, 9, 2)]),
      ]);
      await _tick();
      final plan = vm.planCopy(withHours: true);
      // Typed into this Monday after the plan was made; saved by the debounce.
      vm.editCell('a', vm.weekDays.first, duration: '5');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final typed = repo.savedTasks.length;
      expect(await vm.applyCopy(plan), 1);
      expect(repo.savedTasks.length, typed);
      vm.dispose();
    },
  );

  test('templates are listed for their own company', () async {
    final vm = build();
    ctrl.add([_t('a')]);
    await _tick();
    await vm.saveTemplate('Mine', ['a']);
    final other = TaskWeeklyViewModel(
      repo: repo,
      prefs: prefs,
      companyId: 'other',
      focus: Date(2026, 6, 10),
      now: () => _now,
    );
    expect(vm.templates.single.name, 'Mine');
    expect(other.templates, isEmpty);
    other.dispose();
    vm.dispose();
  });
}
