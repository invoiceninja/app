import 'package:flutter_test/flutter_test.dart';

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
