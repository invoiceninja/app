import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

/// No app name, window title or meeting in a crash report or a log
/// (docs/automatic-timesheets.md § Nothing recorded reaches a log or a crash
/// report).
void main() {
  /// The feature's files, by what they import or are called, so a new one is
  /// read too.
  List<File> files() {
    final named = RegExp(
      r'timesheet|activity_record|/drafts_|other_company_drafts|handled_time|'
      r'meetings_source|device_meetings|device_calendar|/meetings/|'
      r'recording_sidebar|recording_pause',
    );
    final uses = RegExp(
      r'domain/tasks/(auto_timesheets|timesheet_\w+|activity_recording|'
      r"handled_time)\.dart'",
    );
    return [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('.g.dart') &&
            !f.path.endsWith('.freezed.dart'))
          if (named.hasMatch(f.path) || uses.hasMatch(f.readAsStringSync())) f,
    ];
  }

  /// They log other things too, and of the feature hold only whether it is on
  /// and how much time is left.
  const shared = {
    'lib/app/services.dart',
    'lib/main.dart',
    'lib/app/menu_bar/menu_bar_timer.dart',
  };

  /// The few other lines, word for word, each looked at: counts, states, a
  /// company's id, a database error without its values (`dbErrorText`), and
  /// errors of the shared files, the device's search and the timer reminders.
  /// By file, as the disposer holds the record and what was learned too.
  const lookedAt = {
    'lib/data/repositories/local_data_disposer.dart': [
      r"'wipeAll: keeping preferences aside failed', dbErrorText(e), st,",
      r"'wipeAll: removing shared files failed', e, st",
      r"'wipeCompany: removing what it kept outside failed', e, st",
      r"'Deleted everything recorded for automatic timesheets: $n rows'",
      r"'Deleted what automatic timesheets recorded of an app: $n rows'",
      r"'Wiping local data (${reason.name})' "
          r"'${companyId == null ? '' : ' for company $companyId'}; ' "
          r"'unsynced outbox rows going with it: ' "
          r"'${byState.isEmpty ? 'none' : byState}',",
      r"'Wiping local data (${reason.name}); counting failed: "
          r"${dbErrorText(e)}',",
    ],
    'lib/ui/features/tasks/widgets/reminder_host.dart': [
      r"'Reminders not rescheduled: $e'",
    ],
  };

  test('what it logs is a plain line and an error\'s type, nothing else', () {
    final scanned = files();
    expect(scanned.length, greaterThan(35), reason: 'the scan is broken');
    final call = RegExp(
      r'\b\w*[lL]og(?:ger)?\.(?:finest|finer|fine|config|info|warning|severe|'
      r'shout|log)\(([\s\S]*?)\);\n',
    );
    // However one is written; each has to be read by [call].
    final start = RegExp(
      r'(?:\b\w*[lL]og(?:ger)?|\bLogger\([^)]*\))\s*(?:\?\.|\.\.?)\s*'
      r'(?:finest|finer|fine|config|info|warning|severe|shout|log)\b',
    );
    final other = RegExp(
      r'\bprint\(|debugPrint\(|\bSentry\b|addBreadcrumb|DebugCaptureStore|'
      r'developer\.log\(|FlutterError\.report',
    );
    // Numbers, names the code gives, and the calendar channel's error code.
    final said = RegExp(
      r'\$\{(?:e\.runtimeType|e\.code|records\.length)\}|\$(?:what|method)\b',
    );
    final plain = RegExp(r"^(?:'[^'$]*'\s*)+(?:,\s*null\s*,\s*st\s*)?,?$");
    final space = RegExp(r'\s+');
    final offenders = <String>[];
    var calls = 0;
    for (final f in scanned) {
      if (shared.contains(f.path)) continue;
      final allowed = [...?lookedAt[f.path]];
      final source = f.readAsStringSync().replaceAllMapped(
        RegExp(r'\bdebugPrint\((.*)\);\n'),
        (m) => allowed.remove(m.group(1)) ? '' : m.group(0)!,
      );
      if (other.hasMatch(source)) offenders.add('${f.path}: not a log');
      final read = call.allMatches(source);
      if (read.length != start.allMatches(source).length) {
        offenders.add('${f.path}: a log this test cannot read');
      }
      for (final m in read) {
        calls++;
        final args = m.group(1)!.trim();
        if (allowed.remove(args.replaceAll(space, ' '))) continue;
        if (!plain.hasMatch(args.replaceAll(said, ''))) {
          offenders.add('${f.path}: $args');
        }
      }
      // One that is gone would let a new line like it through unread.
      offenders.addAll([for (final a in allowed) '${f.path}: gone: $a']);
    }
    expect(calls, greaterThan(15), reason: 'the scan found no logging');
    expect(offenders, isEmpty);
  });

  test('the Mac\'s recorder logs nothing', () {
    final files = [
      for (final f in Directory('macos/Runner').listSync())
        if (f is File && f.path.contains('NinjaActivity')) f,
    ];
    expect(files, hasLength(greaterThanOrEqualTo(2)));
    for (final f in files) {
      expect(
        f.readAsStringSync(),
        isNot(matches(RegExp(r'NSLog|os_log|Logger\(|\bprint\('))),
        reason: f.path,
      );
    }
  });

  test('a write that fails says nothing of what it was to write', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final prefs = DevicePrefsStore(db);
    await prefs.load();
    final said = <String>[];
    final logs = Logger.root.onRecord.listen(
      (r) => said.add('${r.message} ${r.error}'),
    );
    addTearDown(logs.cancel);
    Future<void> refuse(String what) => db.customStatement(
      'CREATE TRIGGER refuse_${what.hashCode} BEFORE $what '
      "BEGIN SELECT RAISE(FAIL, 'full'); END",
    );
    await db.activityRecordsDao.insertAll([
      ActivityRecord(
        appId: 'com.secret.App',
        appName: 'Secret App',
        start: DateTime.utc(2026, 3, 16, 12),
        end: DateTime.utc(2026, 3, 16, 13),
      ),
    ]);
    await refuse('INSERT ON activity_records');
    await refuse('DELETE ON activity_records');
    await refuse('INSERT ON device_prefs');
    // As the database has it: what follows is worth testing.
    await expectLater(
      db.devicePrefsDao.put('any', 'Secret', now: 0),
      throwsA(predicate((e) => '$e'.contains('Secret'))),
    );
    Object? error;
    try {
      await db.activityRecordsDao.insertAll([
        ActivityRecord(
          appId: 'com.secret.App',
          appName: 'Secret App',
          title: 'Secret title',
          start: DateTime.utc(2026, 3, 17, 12),
          end: DateTime.utc(2026, 3, 17, 13),
          event: const ActivityEvent(key: 'device:x@1', title: 'Secret call'),
        ),
      ]);
    } catch (e) {
      error = e;
    }
    expect(error, isNotNull);
    expect('$error', isNot(contains('ecret')));
    expect('$error', contains('full'), reason: 'why is still said');
    await expectLater(
      db.activityRecordsDao.deleteAllOfApp('com.secret.App'),
      throwsA(predicate((e) => !'$e'.contains('ecret'))),
    );
    for (final key in [
      DevicePrefKeys.autoTimesheetsLearning,
      DevicePrefKeys.autoTimesheetsExcludedApps,
      DevicePrefKeys.autoTimesheetsHandled,
      DevicePrefKeys.autoTimesheetsLoggedHere,
      DevicePrefKeys.deviceMeetingsRecord,
      // What is kept for a user who comes back holds all of the above.
      DevicePrefKeys.accountPrefsKept,
    ]) {
      said.clear();
      await prefs.write(key, 'Secret');
      expect(said, hasLength(1), reason: key.name);
      expect(said.single, isNot(contains('Secret')), reason: key.name);
    }
  });
}
