import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/domain/tasks/recording_platform.dart';

/// Automatic timesheets off the Mac (docs/automatic-timesheets.md § The
/// Windows recorder).
void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Map<String, Object?> read(String file) =>
      (jsonDecode(File('assets/i18n/$file').readAsStringSync()) as Map).cast();
  final en = {...read('_app_pending.json'), ...read('en.json')};
  final names = RegExp(r'\bMac\b|macOS|menu bar|System Settings|Dock');

  test('it can record on a Mac; Windows waits for its own switch', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(autoTimesheetsPlatformSupported, isTrue);
    expect(titlesNeedPermission, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(kAutoTimesheetsOnWindows, isFalse);
    expect(autoTimesheetsPlatformSupported, isFalse);
    expect(titlesNeedPermission, isFalse);
    for (final p in [
      TargetPlatform.linux,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      debugDefaultTargetPlatformOverride = p;
      expect(autoTimesheetsPlatformSupported, isFalse, reason: '$p');
    }
  });

  test('a PC is told nothing of a Mac', () {
    for (final MapEntry(:key, value: pc) in kPcRecordingKeys.entries) {
      expect(en[key], isNotNull, reason: key);
      expect(en[pc], isNotNull, reason: pc);
      expect(en[pc], isNot(matches(names)), reason: pc);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(recordingKey(key), pc);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      expect(recordingKey(key), key);
    }
    // Any other string comes back as it is.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(recordingKey('recording'), 'recording');
  });

  test('every string of the feature that names the Mac has one for a PC', () {
    // Shown only where macOS has to be asked for titles, and the menu bar's
    // own setting.
    const macOnly = {
      'auto_timesheets_open_system_settings',
      'auto_timesheets_titles_blocked_help',
    };
    final files = [
      ...Directory(
        'lib/ui/features/tasks/auto_timesheets',
      ).listSync().whereType<File>(),
      File('lib/ui/features/settings/widgets/auto_timesheets_section.dart'),
      File('lib/ui/features/shell/widgets/recording_sidebar_row.dart'),
      File('lib/domain/menu_bar/menu_bar_state.dart'),
    ];
    final bare = <String>{};
    for (final f in files) {
      final source = f.readAsStringSync();
      for (final m in RegExp(
        r"(recordingKey\(\s*)?'((?:auto_timesheets|recording|drafts)_[a-z_]+)'",
      ).allMatches(source)) {
        final text = en[m[2]];
        if (m[1] == null &&
            text is String &&
            names.hasMatch(text) &&
            !macOnly.contains(m[2])) {
          bare.add('${f.path}: ${m[2]}');
        }
      }
    }
    expect(bare, isEmpty);
  });

  test('a Windows browser is one: its title is dropped here too', () {
    for (final id in ['chrome.exe', 'MSEDGE.EXE', 'firefox.exe']) {
      expect(isBrowserApp(id), isTrue, reason: id);
      expect(
        recordFromSpan({
          'appId': id,
          'appName': id,
          'title': 'My bank',
          'start': 0,
          'end': 60000,
        }, device: 'windows')!.title,
        isNull,
      );
    }
    expect(isBrowserApp('winword.exe'), isFalse);
    expect(kBrowserPrograms, everyElement(matches(r'^[a-z0-9]+\.exe$')));
  });

  test('the password managers excluded are this platform\'s', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(decodeExcludedApps(''), kDefaultExcludedPrograms);
    expect(
      isExcludedApp('1Password.exe', [
        for (final a in decodeExcludedApps(null)) a.id,
      ]),
      isTrue,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(decodeExcludedApps(''), kDefaultExcludedApps);
  });
}
