import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/timesheets_reminder.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';

/// A session: a refresh tells of a change that is none.
class _Session extends ChangeNotifier {
  bool signedIn = true;
  void set(bool on) {
    signedIn = on;
    notifyListeners();
  }

  void refresh() => notifyListeners();
}

void main() {
  late DevicePref<String> at;
  late DevicePref<String> shown;
  late _Session session;
  late DateTime clock;
  late Duration left;
  late List<Date> asked;
  late List<(Date, String)> rung;
  late int withdrawn;
  late bool allowed;
  Completer<void>? reading;

  TimesheetsReminder build() => TimesheetsReminder(
    at: at,
    shown: shown,
    active: () => session.signedIn,
    changes: session,
    leftOn: (day) async {
      asked.add(day);
      await reading?.future;
      return (day: day, time: left, companyId: 'co', goes: false);
    },
    show: (left) async {
      if (allowed) rung.add((left.day, left.companyId));
      return allowed;
    },
    withdraw: () async => withdrawn++,
    now: () => clock,
  );

  setUp(() {
    final prefs = DevicePrefsStore(null);
    at = DevicePref(prefs, DevicePrefKeys.autoTimesheetsReminder, fallback: '');
    shown = DevicePref(
      prefs,
      DevicePrefKeys.autoTimesheetsReminded,
      fallback: '',
    );
    session = _Session();
    clock = DateTime(2027, 3, 16, 9);
    left = const Duration(hours: 2);
    asked = [];
    rung = [];
    withdrawn = 0;
    allowed = true;
    reading = null;
  });

  const day = Date(2027, 3, 16);

  /// Runs [body] over a reminder at 5:30 PM, attached at 9 AM.
  void at530(
    String description,
    Future<void> Function(
      WidgetTester tester,
      TimesheetsReminder reminder,
      Future<void> Function(DateTime to) goTo,
    )
    body,
  ) => testWidgets(description, (tester) async {
    await at.set('1050');
    final reminder = build()..attach();
    // The clock moves, then the minute's look comes round.
    await body(tester, reminder, (to) async {
      clock = to;
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
    });
    reminder.dispose();
  });

  at530('shows once at its time, on a day with time left', (
    tester,
    reminder,
    goTo,
  ) async {
    await goTo(DateTime(2027, 3, 16, 17, 29));
    expect(asked, isEmpty);
    await goTo(DateTime(2027, 3, 16, 17, 30));
    expect(rung, [(day, 'co')]);
    expect(shown.value, '2027-03-16');
    await goTo(DateTime(2027, 3, 16, 17, 40));
    expect((asked.length, rung.length), (1, 1));
    // Another start of the app, the clock set back.
    reminder.dispose();
    clock = DateTime(2027, 3, 16, 9);
    final again = build()..attach();
    await goTo(DateTime(2027, 3, 16, 17, 30));
    expect(rung, hasLength(1));
    await goTo(DateTime(2027, 3, 17, 17, 30));
    expect(rung, hasLength(2));
    again.dispose();
  });

  at530('says nothing of a day with under a quarter hour left, and looks '
      'again the next', (tester, reminder, goTo) async {
    left = const Duration(minutes: 14);
    await goTo(DateTime(2027, 3, 16, 17, 30));
    await goTo(DateTime(2027, 3, 16, 17, 31));
    expect(asked, [day]);
    expect(rung, isEmpty);
    expect(shown.value, isEmpty);
    left = const Duration(minutes: 15);
    await goTo(DateTime(2027, 3, 17, 17, 31));
    expect(rung, hasLength(1));
  });

  at530('after a sleep it shows on waking the same day, though a refresh '
      'comes first, and never the day after', (tester, reminder, goTo) async {
    clock = DateTime(2027, 3, 16, 21, 5);
    session.refresh();
    await goTo(clock);
    expect(rung, [(day, 'co')]);
    await goTo(DateTime(2027, 3, 18, 8));
    expect(rung, hasLength(1));
    await goTo(DateTime(2027, 3, 18, 17, 30));
    expect(rung, hasLength(2));
  });

  testWidgets('nothing for a time already past at the start, or when it is '
      'turned on', (tester) async {
    clock = DateTime(2027, 3, 16, 20);
    await at.set('1050');
    final reminder = build()..attach();
    await tester.pump(const Duration(minutes: 1));
    expect(asked, isEmpty);
    await at.set('1100');
    await tester.pump(const Duration(minutes: 1));
    expect(asked, isEmpty);
    await at.set('1230');
    clock = DateTime(2027, 3, 16, 20, 30);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(rung, hasLength(1));
    reminder.dispose();
  });

  at530('off or signed out it looks for nothing, and a sign-out takes a '
      'shown one away', (tester, reminder, goTo) async {
    expect(reminder.waiting, isTrue);
    session.refresh();
    expect(withdrawn, 0);
    session.set(false);
    expect((reminder.waiting, withdrawn), (false, 1));
    session.set(true);
    expect(reminder.waiting, isTrue);
    await at.set('');
    expect(reminder.waiting, isFalse);
    await goTo(DateTime(2027, 3, 16, 17, 30));
    expect(asked, isEmpty);
  });

  at530('signed out while the day is read, it shows nothing; a refresh then '
      'stops nothing', (tester, reminder, goTo) async {
    var held = reading = Completer<void>();
    await goTo(DateTime(2027, 3, 16, 17, 30));
    session.refresh();
    held.complete();
    await tester.pump();
    expect(rung, hasLength(1));

    held = reading = Completer<void>();
    await goTo(DateTime(2027, 3, 17, 17, 30));
    // Still reading: not asked twice.
    await goTo(DateTime(2027, 3, 17, 17, 31));
    expect(asked, hasLength(2));
    session.set(false);
    held.complete();
    await tester.pump();
    expect(rung, hasLength(1));
  });

  at530('one that could not be shown is not counted as shown', (
    tester,
    reminder,
    goTo,
  ) async {
    allowed = false;
    await goTo(DateTime(2027, 3, 16, 17, 30));
    expect(shown.value, isEmpty);
    await goTo(DateTime(2027, 3, 16, 17, 31));
    expect(asked, hasLength(1));
  });
}
