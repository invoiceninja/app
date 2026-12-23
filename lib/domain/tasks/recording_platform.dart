import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

/// Where automatic timesheets can record, and how it is worded there
/// (docs/automatic-timesheets.md § The Windows recorder).

/// Whether this platform's recorder can run in this build. Windows and Linux
/// each have their own switch, so the Mac ships without them.
bool get autoTimesheetsPlatformSupported =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS => true,
      TargetPlatform.windows => kAutoTimesheetsOnWindows,
      TargetPlatform.linux =>
        kAutoTimesheetsOnLinux && linuxShowsWindows(Platform.environment),
      _ => false,
    };

/// Whether a Linux session with this [environment] lets the app see which
/// window is in front: X11 does; on Wayland no app sees another's. Not in a
/// Snap or a Flatpak either, where the installed browsers can't be told, and
/// with them which titles are a page. The runner checks the same.
@visibleForTesting
bool linuxShowsWindows(Map<String, String> environment) =>
    (environment['WAYLAND_DISPLAY'] ?? '').isEmpty &&
    environment['XDG_SESSION_TYPE'] != 'wayland' &&
    !environment.containsKey('SNAP') &&
    !environment.containsKey('FLATPAK_ID');

/// Whether the words are those for a PC: no menu bar, no System Settings, no
/// "this Mac".
bool get _onPc => switch (defaultTargetPlatform) {
  TargetPlatform.windows || TargetPlatform.linux => true,
  _ => false,
};

/// Whether the system has to be asked before window titles can be read. Only
/// macOS: elsewhere the user's own switch is the whole of it.
bool get titlesNeedPermission => !_onPc;

/// The browsers the runner is told of (`recorderStart`), by this platform's
/// ids. The Mac's has the same list of its own.
List<String> get platformBrowsers =>
    defaultTargetPlatform == TargetPlatform.linux
    ? kBrowserClasses
    : kBrowserPrograms;

/// The recorder a record says it came from (`ActivityRecord.device`).
String get recorderDevice => switch (defaultTargetPlatform) {
  TargetPlatform.windows => 'windows',
  TargetPlatform.linux => 'linux',
  _ => 'mac',
};

/// The strings that name the Mac, its menu bar or its settings, each with the
/// one a PC shows instead.
const kPcRecordingKeys = <String, String>{
  'recording_on_this_mac': 'recording_on_this_computer',
  'auto_timesheets_discovery_body': 'auto_timesheets_discovery_body_pc',
  'auto_timesheets_stays_on_mac': 'auto_timesheets_stays_on_pc',
  'auto_timesheets_note_away_help': 'auto_timesheets_note_away_help_pc',
  'auto_timesheets_stays_title': 'auto_timesheets_stays_title_pc',
  'auto_timesheets_see_body': 'auto_timesheets_see_body_pc',
  'auto_timesheets_permissions_title': 'auto_timesheets_permissions_title_pc',
  'auto_timesheets_window_titles_help': 'auto_timesheets_window_titles_help_pc',
  'auto_timesheets_off_help': 'auto_timesheets_off_help_pc',
  'auto_timesheets_on_help': 'auto_timesheets_on_help_pc',
  'auto_timesheets_since_help': 'auto_timesheets_since_help_pc',
  'auto_timesheets_shown_help': 'auto_timesheets_shown_help_pc',
  'auto_timesheets_titles_on_help': 'auto_timesheets_titles_on_help_pc',
  'auto_timesheets_delete_everything_help':
      'auto_timesheets_delete_everything_help_pc',
  'auto_timesheets_delete_confirm': 'auto_timesheets_delete_confirm_pc',
};

/// [key], or on a PC the string that stands in for it.
String recordingKey(String key) => _onPc ? kPcRecordingKeys[key] ?? key : key;
