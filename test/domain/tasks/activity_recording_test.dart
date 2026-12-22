import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/domain/tasks/activity_recording.dart';

/// Automatic timesheets' recorder, its pure Dart half
/// (docs/automatic-timesheets.md § The Mac recorder).
void main() {
  String tr(String key, [Map<String, String>? params]) =>
      params == null ? key : '$key ${params.values.first}';

  Map<String, Object?> strings(RecordingStatus s) =>
      menuBarRecording(s, tr: tr, military: false)!['strings']!
          as Map<String, Object?>;

  test('the menu bar says nothing of recording while it is off', () {
    expect(
      menuBarRecording(RecordingStatus.off, tr: tr, military: false),
      isNull,
    );
  });

  test('the menu bar status line for each state', () {
    final since = DateTime(2027, 3, 16, 8, 2);
    expect(
      strings(RecordingStatus(RecordingMode.recording, since: since))['status'],
      'recording_on_this_mac · recording_since 8:02 AM',
    );
    expect(
      strings(const RecordingStatus(RecordingMode.titlesOff))['status'],
      'recording_apps_only',
    );
    expect(
      strings(
        RecordingStatus(
          RecordingMode.paused,
          pausedUntil: DateTime(2027, 3, 16, 15, 40),
        ),
      )['status'],
      'recording_paused_until 3:40 PM',
    );
    expect(
      strings(
        RecordingStatus(
          RecordingMode.paused,
          pausedUntil: DateTime(2027, 3, 17),
        ),
      )['status'],
      'recording_paused_until_tomorrow',
    );
  });

  test('paused for review it says so, and Resume is Review', () {
    const s = RecordingStatus(RecordingMode.paused, forReview: true);
    expect(strings(s)['status'], 'paused · recording_review_to_resume');
    expect(strings(s)['resume'], 'review');
    expect(menuBarRecording(s, tr: tr, military: false)!['review'], isTrue);
  });

  test('Review today says how much is left, not under the lock, nor where a '
      'day is to be reviewed already', () {
    Object? row(RecordingStatus s, Duration today, {bool locked = false}) =>
        (menuBarRecording(
              s,
              tr: tr,
              military: false,
              today: today,
              locked: locked,
            )!['strings']!
            as Map)['reviewToday'];
    const on = RecordingStatus(RecordingMode.recording);
    const left = Duration(hours: 3, minutes: 20);
    expect(row(on, left), 'review_today · 3h 20m');
    expect(row(on, left, locked: true), 'review_today');
    expect(row(on, Duration.zero), isNull);
    expect(
      row(const RecordingStatus(RecordingMode.paused, forReview: true), left),
      isNull,
    );
  });

  group('the pause for review', () {
    final days = [for (var i = 1; i <= 7; i++) Date(2027, 3, i)];

    test('begins at seven work days, whatever pause there was', () {
      String after(String stored, int count) => pausedUntilAfter(
        stored,
        workDays: days.take(count).toList(),
        recorded: days.toSet(),
      );
      expect(after('', 6), '');
      expect(after('1700000000000', 6), '1700000000000');
      for (final stored in ['', '1700000000000']) {
        expect(isReviewPause(stored), isFalse);
        expect(isReviewPause(after(stored, 7)), isTrue);
      }
    });

    test('ends once one of them is dealt with, not when one is deleted', () {
      final stored = pausedUntilAfter(
        '',
        workDays: days,
        recorded: days.toSet(),
      );
      final six = days.skip(1).toList();
      expect(
        pausedUntilAfter(stored, workDays: days, recorded: days.toSet()),
        stored,
      );
      expect(
        pausedUntilAfter(stored, workDays: six, recorded: six.toSet()),
        stored,
      );
      expect(
        pausedUntilAfter(stored, workDays: const [], recorded: const {}),
        stored,
      );
      expect(
        pausedUntilAfter(stored, workDays: six, recorded: days.toSet()),
        '',
      );
    });
  });

  test('a pause the user chose goes on after the one for review', () {
    final days = [for (var i = 1; i <= 7; i++) Date(2027, 3, i)];
    final both = pausedUntilAfter(
      '1700000000000',
      workDays: days,
      recorded: days.toSet(),
    );
    expect(
      pausedUntilAfter(
        both,
        workDays: days.skip(1).toList(),
        recorded: days.toSet(),
      ),
      '1700000000000',
    );
  });

  test('what is under a pause for review', () {
    expect(chosenPause('review:1700:2027-03-01'), '1700');
    expect(chosenPause('review::2027-03-01'), '');
    expect(chosenPause('1700'), '1700');
  });

  test('a malformed or empty span is no record', () {
    expect(recordFromSpan(null), isNull);
    expect(recordFromSpan({'appId': 'a', 'start': 5, 'end': 5}), isNull);
    expect(recordFromSpan({'appId': 'a', 'start': '1', 'end': 9}), isNull);
    final r = recordFromSpan({
      'appId': 'com.figma.Desktop',
      'start': 0,
      'end': 60000,
      'title': '  ',
      'gaps': [
        {'s': -5000, 'e': 10000, 'k': 'idle'},
        'junk',
      ],
    })!;
    expect(r.appName, 'com.figma.Desktop', reason: 'no name: the id');
    expect(r.title, isNull);
    expect(r.gaps.single.start.millisecondsSinceEpoch, 0, reason: 'clipped');
  });

  test('a browser title is dropped, and only a browser title', () {
    Map<String, Object?> span(String app) => {
      'appId': app,
      'start': 0,
      'end': 60000,
      'title': 'Statement',
    };
    expect(recordFromSpan(span('com.microsoft.edgemac.Beta'))!.title, isNull);
    expect(recordFromSpan(span('com.apple.Safari.WebApp.X'))!.title, isNull);
    expect(recordFromSpan(span('com.apple.Numbers'))!.title, 'Statement');
  });
}
