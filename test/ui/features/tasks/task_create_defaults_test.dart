// A new task starts with the settings cascade's `default_task_description`
// (Settings → Task Settings, overridable per group and client). The server
// stores the setting and nothing else, so the app fills it on the create form.

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/ui/features/tasks/task_create_defaults.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';

class _UnusedTasksApi implements TasksApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The cascade's answer per client (`null` = the company layer alone). With
/// [hold] set, each `resolved()` waits for the test to [answer] it.
class _Settings extends SettingsRepository {
  _Settings(AppDatabase db) : super(db: db);

  final descriptions = <String?, Object?>{};
  bool ready = false;
  bool hold = false;
  final pending = <({String? clientId, Completer<Map<String, dynamic>> c})>[];

  Map<String, dynamic> _layer(String? clientId) => {
    'default_task_description': descriptions.containsKey(clientId)
        ? descriptions[clientId]
        : descriptions[null],
  };

  void answer(String? clientId) {
    final i = pending.indexWhere((p) => p.clientId == clientId);
    pending.removeAt(i).c.complete(_layer(clientId));
  }

  @override
  Future<Map<String, dynamic>> resolved({
    required String companyId,
    String? clientId,
  }) {
    if (!hold) return Future.value(_layer(clientId));
    final c = Completer<Map<String, dynamic>>();
    pending.add((clientId: clientId, c: c));
    return c.future;
  }

  @override
  Map<String, dynamic>? resolvedIfReady({
    required String companyId,
    String? clientId,
  }) => ready ? _layer(clientId) : null;
}

void main() {
  late AppDatabase db;
  late _Settings settings;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    settings = _Settings(db)..descriptions[null] = 'Steps taken:';
  });
  tearDown(() async => db.close());

  TaskEditViewModel open({Task? existing, Task? staged}) {
    final vm = TaskEditViewModel(
      repo: TaskRepository(db: db, api: _UnusedTasksApi()),
      companyId: 'co',
      now: DateTime.now,
      existing: existing,
      cloneFrom: staged,
    );
    addTearDown(vm.dispose);
    if (existing == null) {
      seedTaskCreateDefaults(settings: settings, companyId: 'co', vm: vm);
    }
    return vm;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  group('defaultTaskDescriptionSetting', () {
    test('reads the value leniently, absent as no default', () {
      expect(defaultTaskDescriptionSetting(const {}), '');
      expect(
        defaultTaskDescriptionSetting(const {'default_task_description': null}),
        '',
      );
      expect(
        defaultTaskDescriptionSetting(const {'default_task_description': 'x'}),
        'x',
      );
      expect(
        defaultTaskDescriptionSetting(const {'default_task_description': 12}),
        '12',
      );
    });
  });

  test(
    'a new task starts with the company default, and is not dirty',
    () async {
      final vm = open();
      await settle();
      expect(vm.draft.description, 'Steps taken:');
      expect(
        vm.isDirty,
        isFalse,
        reason: 'the default is not the user\'s edit',
      );
    },
  );

  test('a warm cascade seeds the first frame, before Drift answers', () {
    settings.ready = true;
    final vm = open();
    expect(vm.draft.description, 'Steps taken:');
  });

  test('no default leaves the description blank', () async {
    settings.descriptions.clear();
    final vm = open();
    await settle();
    expect(vm.draft.description, '');
    expect(vm.isDirty, isFalse);
  });

  test('a picked client\'s default replaces the company\'s, and clearing the '
      'client goes back to it', () async {
    settings.descriptions['c1'] = 'Site visit notes:';
    final vm = open();
    await settle();
    vm.setClientId('c1');
    await settle();
    expect(vm.draft.description, 'Site visit notes:');
    vm.setClientId('');
    await settle();
    expect(vm.draft.description, 'Steps taken:');
  });

  test(
    'a task staged for a client starts with that client\'s default',
    () async {
      settings.descriptions['c1'] = 'Site visit notes:';
      final vm = open(staged: emptyTask().copyWith(clientId: 'c1'));
      await settle();
      expect(vm.draft.description, 'Site visit notes:');
    },
  );

  test('what the user typed is never replaced', () async {
    settings.descriptions['c1'] = 'Site visit notes:';
    final vm = open();
    await settle();
    vm.setDescription('Fix the boiler');
    expect(vm.isDirty, isTrue);
    vm.setClientId('c1');
    await settle();
    expect(vm.draft.description, 'Fix the boiler');
  });

  test('a default the user cleared stays cleared', () async {
    settings.descriptions['c1'] = 'Site visit notes:';
    final vm = open();
    await settle();
    vm.setDescription('');
    vm.setClientId('c1');
    await settle();
    expect(vm.draft.description, '');
  });

  test('a draft that arrives with its own description keeps it', () async {
    final vm = open(staged: emptyTask().copyWith(description: 'From a line'));
    await settle();
    expect(vm.draft.description, 'From a line');
  });

  test('an edit form is never seeded', () async {
    final vm = open(existing: emptyTask().copyWith(id: 't1'));
    await settle();
    expect(vm.draft.description, '');
    expect(vm.canSeedDescription, isFalse);
  });

  test(
    'a late answer for a client the user moved away from is dropped',
    () async {
      settings
        ..descriptions['c1'] = 'Client one'
        ..descriptions['c2'] = 'Client two'
        ..hold = true;
      final vm = open();
      settings.answer(null);
      await settle();
      vm.setClientId('c1');
      vm.setClientId('c2');
      settings.answer('c2');
      await settle();
      settings.answer('c1');
      await settle();
      expect(vm.draft.description, 'Client two');
    },
  );

  test(
    'a discard goes back to the company default, not the client\'s',
    () async {
      settings.descriptions['c1'] = 'Site visit notes:';
      final vm = open();
      await settle();
      vm.setClientId('c1');
      await settle();
      vm.resetToEmpty();
      expect(vm.draft.clientId, '');
      expect(vm.draft.description, 'Steps taken:');
      expect(vm.isDirty, isFalse);
    },
  );
}
