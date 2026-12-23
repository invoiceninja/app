import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/timesheets_backlog.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

/// The past days nobody reviewed (docs/automatic-timesheets.md § Recording
/// pauses when seven work days wait for review).
void main() {
  const today = Date(2027, 3, 16);
  late AppDatabase db;
  late ValueNotifier<String> pausedUntil;
  late ValueNotifier<int> changes;
  late ValueNotifier<int> session;
  late int retention;
  late DateTime? clock;
  late String user;
  late bool recording;
  late Date day;
  late List<TimeSpan> dealtWith;
  late List<TimeSpan> elsewhere;
  late List<bool> asked;
  late TimesheetsBacklog backlog;
  Completer<void>? reading;
  Future<void> Function()? onFetch;

  DateTime at(Date d, int h, [int m = 0]) =>
      DateTime(d.year, d.month, d.day, h, m);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    pausedUntil = ValueNotifier('');
    changes = ValueNotifier(0);
    session = ValueNotifier(0);
    retention = 30;
    clock = null;
    user = 'u1';
    recording = true;
    day = today;
    dealtWith = [];
    elsewhere = [];
    asked = [];
    reading = null;
    onFetch = null;
    backlog = TimesheetsBacklog(
      records: db.activityRecordsDao,
      user: () => user,
      recording: () => recording,
      pausedUntil: pausedUntil,
      setPausedUntil: (v) async => pausedUntil.value = v,
      retentionDays: () => retention,
      dealtWith: (since, {required fetch}) async {
        asked.add(fetch);
        await reading?.future;
        if (fetch) await onFetch?.call();
        return [...dealtWith, if (fetch) ...elsewhere];
      },
      session: session,
      changes: changes,
      now: () => clock ?? at(day, 12),
    );
  });

  tearDown(() async {
    backlog.dispose();
    await db.close();
  });

  /// An hour of work on each of the [count] days before today.
  Future<void> work(int count, {int from = 1}) =>
      db.activityRecordsDao.insertAll([
        for (var i = from; i < from + count; i++)
          ActivityRecord(
            appId: 'a',
            appName: 'A',
            start: at(today.addDays(-i), 9).toUtc(),
            end: at(today.addDays(-i), 10).toUtc(),
          ),
      ]);

  Future<void> reviewed(Date d) => db.activityRecordsDao.markReviewed(
    companyId: 'co',
    day: d,
    at: at(d, 18).toUtc(),
  );

  bool paused() => isReviewPause(pausedUntil.value);

  test('seven work days pause it, and reviewing one lifts that', () async {
    await work(6);
    await work(1, from: 0);
    await backlog.check();
    expect(paused(), isFalse);
    await work(1, from: 7);
    await backlog.check();
    expect(paused(), isTrue);

    final shown = <Date>[];
    expect(await backlog.review(), isFalse, reason: 'nobody can show it');
    backlog.onReview = shown.add;
    expect(await backlog.review(), isFalse);
    expect(shown, [today.addDays(-7)]);
    await reviewed(today.addDays(-3));
    await backlog.check();
    expect(pausedUntil.value, isEmpty);
  });

  test('a day logged by hand is not one to review, and one logged elsewhere '
      'is asked for before it pauses', () async {
    await work(8);
    final d = today.addDays(-1);
    dealtWith = [(start: at(d, 9), end: at(d, 10))];
    elsewhere = [(start: at(d.addDays(-1), 9), end: at(d.addDays(-1), 9, 45))];
    await backlog.check();
    expect(asked, [false, true]);
    expect(paused(), isFalse);
    elsewhere = [];
    await backlog.check();
    expect(paused(), isTrue);
    // Paused already, it asks the server no more.
    asked.clear();
    await backlog.check();
    expect(asked, [false]);
  });

  test('a day only deleted lifts nothing; with none left there is none to '
      'open', () async {
    await work(7);
    await backlog.check();
    final shown = <Date>[];
    backlog.onReview = shown.add;
    day = today.addDays(40);
    await db.activityRecordsDao.prune(today: day, companyIds: {'co'});
    await backlog.check();
    expect(paused(), isTrue);
    expect(await backlog.review(), isTrue);
    expect(shown, isEmpty);
  });

  test('a day due for deletion lifts nothing before it is deleted', () async {
    await work(7);
    await backlog.check();
    day = today.addDays(retention - 6);
    await backlog.check();
    expect(await db.activityRecordsDao.recordedDays(), hasLength(7));
    expect(paused(), isTrue);
  });

  test('off, signed out or another user by the time it is read, it pauses '
      'nothing', () async {
    await work(7);
    recording = false;
    await backlog.check();
    expect(pausedUntil.value, isEmpty);
    recording = true;
    final held = reading = Completer<void>();
    final checking = backlog.check();
    await pumpEventQueue();
    user = 'u2';
    held.complete();
    await checking;
    expect(pausedUntil.value, isEmpty);
    user = '';
    asked.clear();
    await backlog.check();
    expect(asked, isEmpty);
  });

  test('while it cannot be worked out, nothing is said to be left to '
      'nobody', () async {
    await work(7);
    await backlog.check();
    reading = Completer<void>()..completeError(StateError('disk'));
    reading!.future.ignore();
    expect(await backlog.review(), isFalse);
    expect(paused(), isTrue);
  });

  test('kept a week it never comes, though the oldest day still waits to be '
      'deleted', () async {
    retention = 7;
    await work(7);
    await backlog.check();
    expect(pausedUntil.value, isEmpty);
    expect(asked, [false], reason: 'a day is about to go');
  });

  test('all deleted while it asks the server, it pauses nothing', () async {
    await work(7);
    final held = Completer<void>();
    onFetch = () => held.future;
    final checking = backlog.check();
    // The record has been read by the time the server is asked.
    while (!asked.contains(true)) {
      await pumpEventQueue();
    }
    await db.activityRecordsDao.deleteAllActivity();
    held.complete();
    await checking;
    expect(pausedUntil.value, isEmpty);
  });

  test('the tasks are not read where the record alone says nothing', () async {
    await work(6);
    await backlog.check();
    expect(asked, isEmpty);
  });

  testWidgets('looks again on a new day and each hour, not at a refresh of '
      'the session', (tester) async {
    clock = at(today, 23, 50);
    var looks = 0;
    final spy = TimesheetsBacklog(
      records: db.activityRecordsDao,
      user: () {
        looks++;
        return '';
      },
      recording: () => true,
      pausedUntil: pausedUntil,
      setPausedUntil: (_) async {},
      retentionDays: () => 30,
      dealtWith: (_, {required fetch}) async => const [],
      session: session,
      changes: changes,
      now: () => clock!,
    )..attach();
    addTearDown(spy.dispose);
    Future<int> after(DateTime to) async {
      looks = 0;
      clock = to;
      await tester.pump(const Duration(minutes: 5));
      return looks;
    }

    await tester.pump();
    // Once for what today has left, and again for the days before it.
    expect(await after(at(today, 23, 55)), 1);
    expect(await after(at(today.addDays(1), 0, 1)), 2);
    expect(await after(at(today.addDays(1), 0, 30)), 1);
    expect(await after(at(today.addDays(1), 1, 2)), 2);
    looks = 0;
    session.value++;
    await tester.pump(const Duration(seconds: 2));
    expect(looks, 1, reason: 'asked who it is, no more');
  });

  test('what today has left, for the menu bar, and showing it', () async {
    await work(1, from: 0);
    await backlog.check();
    expect(backlog.today.value, const Duration(hours: 1));
    final shown = <Date>[];
    backlog
      ..reviewToday()
      ..onReview = shown.add
      ..reviewToday();
    expect(shown, [today]);
    dealtWith = [(start: at(today, 9), end: at(today, 9, 30))];
    await backlog.check();
    expect(backlog.today.value, const Duration(minutes: 30));
    dealtWith = [(start: at(today, 9), end: at(today, 9, 57))];
    await backlog.check();
    expect(backlog.today.value, Duration.zero, reason: 'too little');
    dealtWith = [];
    await backlog.check();
    expect(backlog.today.value, isNot(Duration.zero));
    // A minute past midnight it still tells of the day it was read on.
    clock = at(today.addDays(1), 0, 1);
    backlog.reviewToday();
    expect(shown, [today, today]);
    clock = null;
    recording = false;
    await backlog.check();
    expect(backlog.today.value, Duration.zero);
  });

  test("what today has left is never one user's shown to the next, who signed "
      'in while it was read', () async {
    await work(1, from: 0);
    final held = reading = Completer<void>();
    final checking = backlog.check();
    await pumpEventQueue();
    expect(asked, [false]);
    user = 'u2';
    held.complete();
    await checking;
    expect(backlog.today.value, Duration.zero);
  });

  test('names the days deleted within three days', () async {
    await work(1, from: 27);
    await work(1, from: 26);
    var told = 0;
    backlog.addListener(() => told++);
    await backlog.check();
    expect(backlog.going.map((d) => d.day), [today.addDays(-27)]);
    expect(backlog.deletedOn(today.addDays(-27)), today.addDays(3));
    await backlog.check();
    expect(told, 1);
    await reviewed(today.addDays(-27));
    await backlog.check();
    expect(backlog.going, isEmpty);
    expect(told, 2);
  });

  test('a review, and a change asked for while it reads, are looked at '
      'again', () async {
    await work(7);
    backlog.attach();
    await backlog.check();
    expect(paused(), isTrue);
    await reviewed(today.addDays(-2));
    for (var i = 0; i < 100 && paused(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(paused(), isFalse);

    // Seven again, one of them logged by hand.
    await work(1, from: 8);
    final d = today.addDays(-8);
    dealtWith = [(start: at(d, 9), end: at(d, 10))];
    final held = reading = Completer<void>();
    asked.clear();
    final first = backlog.check();
    // The record has been read by the time the tasks are asked for.
    while (asked.isEmpty) {
      await pumpEventQueue();
    }
    await work(1, from: 9);
    final second = backlog.check();
    held.complete();
    await Future.wait([first, second]);
    expect(paused(), isTrue);
  });
}
