// `pauseWhileOffstage` over a real Drift watch: a paused watch runs no query
// on a write, and on resume runs one — only if a write landed meanwhile.
// docs/offstage-watches.md.

import 'dart:async';

import 'package:drift/drift.dart'
    show ApplyInterceptor, DatabaseConnection, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/utils/combine_latest.dart';
import 'package:admin/utils/pause_while_offstage.dart';

class _Selects extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runSelect(statement, args);
  }
}

class _Counted extends ValueNotifier<bool> {
  _Counted(super.value);
  int listeners = 0;

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners--;
    super.removeListener(listener);
  }
}

Future<void> _turns() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late AppDatabase db;
  late _Selects selects;

  setUp(() {
    selects = _Selects();
    db = AppDatabase(
      DatabaseConnection(NativeDatabase.memory().interceptWith(selects)),
    );
  });
  tearDown(() => db.close());

  var clock = 0;
  Future<void> write(String route) =>
      db.navStateDao.saveRoute(route: route, now: ++clock);

  test('offstage: a write runs no query and emits nothing; shown again: one '
      'query, one emission', () async {
    final onStage = ValueNotifier(true);
    final seen = <String?>[];
    final sub = pauseWhileOffstage(
      db.navStateDao.watchCurrent().map((r) => r?.currentRoute),
      onStage,
    ).listen(seen.add);
    await write('/a');
    await _turns();
    expect(seen.last, '/a');

    onStage.value = false;
    final before = selects.count;
    final emitted = seen.length;
    await write('/b');
    await write('/c');
    await _turns();
    expect(selects.count, before, reason: 'a paused watch re-ran its query');
    expect(seen.length, emitted);

    onStage.value = true;
    await _turns();
    expect(selects.count, before + 1, reason: 'one catch-up query');
    expect(seen.sublist(emitted), ['/c'], reason: 'only the latest row');
    await sub.cancel();
  });

  test('shown again with nothing written: no query, no emission', () async {
    final onStage = ValueNotifier(true);
    final seen = <String?>[];
    final sub = pauseWhileOffstage(
      db.navStateDao.watchCurrent().map((r) => r?.currentRoute),
      onStage,
    ).listen(seen.add);
    await write('/a');
    await _turns();
    onStage.value = false;
    await _turns();
    final before = selects.count;
    final emitted = seen.length;
    onStage.value = true;
    await _turns();
    expect(selects.count, before);
    expect(seen.length, emitted);
    await sub.cancel();
  });

  test('listened to while offstage: nothing runs until it is shown', () async {
    await write('/a');
    final onStage = ValueNotifier(false);
    final before = selects.count;
    final seen = <String?>[];
    final sub = pauseWhileOffstage(
      db.navStateDao.watchCurrent().map((r) => r?.currentRoute),
      onStage,
    ).listen(seen.add);
    await _turns();
    expect(selects.count, before);
    expect(seen, isEmpty);
    onStage.value = true;
    await _turns();
    expect(seen, ['/a']);
    await sub.cancel();
  });

  test('combineLatest2 forwards the pause to both sources', () async {
    final onStage = ValueNotifier(true);
    final seen = <String>[];
    final route = db.navStateDao.watchCurrent().map((r) => r?.currentRoute);
    final sub = pauseWhileOffstage(
      combineLatest2(route, route, (a, b) => '$a|$b'),
      onStage,
    ).listen(seen.add);
    await write('/a');
    await _turns();
    onStage.value = false;
    final before = selects.count;
    await write('/b');
    await _turns();
    expect(selects.count, before);
    onStage.value = true;
    await _turns();
    expect(seen.last, '/b|/b');
    await sub.cancel();
  });

  test('a cancel stops listening to the switch', () async {
    final onStage = _Counted(true);
    final sub = pauseWhileOffstage(
      Stream<int>.periodic(const Duration(milliseconds: 1), (i) => i),
      onStage,
    ).listen((_) {});
    await sub.cancel();
    // A listener left behind would be called on a disposed notifier.
    expect(onStage.listeners, 0);
  });
}
