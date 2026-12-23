import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' show Fake;

import 'package:admin/app/activity_recorder.dart';
import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/salvage.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/data/services/local_notifications.dart';

/// A runner that answers and records what it was asked.
class FakeActivityBridge implements ActivityRecorderBridge {
  final calls = <String>[];
  bool? titles = false;
  bool grants = false;
  List<Object?> running = const [];

  @override
  Future<List<Object?>> start({
    required bool titles,
    required List<String> excluded,
    required String owner,
  }) async {
    calls.add('start');
    return const [];
  }

  @override
  Future<void> discardPending() async => calls.add('discard');

  @override
  Future<List<Object?>> stop() async {
    calls.add('stop');
    return const [];
  }

  @override
  Future<bool?> titlesReadable() async => titles;

  @override
  Future<List<Object?>> runningApps() async => running;

  @override
  Future<bool> requestScreenRecording() async {
    calls.add('request');
    return grants;
  }

  @override
  void listen(void Function(List<Object?> spans, bool? titles) onSpans) {}
}

/// `LocalDataDisposer`, noting what it was asked to forget.
class SpyDisposer extends LocalDataDisposer {
  SpyDisposer(super.db);

  final calls = <String>[];

  /// The store refuses the delete.
  bool fails = false;

  @override
  Future<int> forgetRecordedActivity({DevicePref<String>? learning}) {
    calls.add('forgetRecordedActivity');
    if (fails) throw StateError('disk I/O error');
    return super.forgetRecordedActivity(learning: learning);
  }

  @override
  Future<int> forgetRecordedApp(String appId, {DevicePref<String>? learning}) {
    calls.add('forgetRecordedApp $appId');
    return super.forgetRecordedApp(appId, learning: learning);
  }
}

/// The system's notifications: [allowed] is what the user answers its prompt,
/// or has set.
class FakeNotifications extends Fake implements LocalNotifications {
  bool started = false;
  bool allowed = false;
  bool answer = true;
  int prompts = 0;

  @override
  Future<void> start({
    required String channelName,
    required String channelDescription,
    required Map<String, List<LocalNotificationAction>> categories,
  }) async => started = true;

  @override
  Future<bool> permitted() async => started && allowed;

  @override
  Future<bool> requestPermission() async {
    prompts++;
    return allowed = answer;
  }
}

/// Automatic timesheets' controls over an in-memory store and a fake runner.
class AutoTimesheetsFixture {
  AutoTimesheetsFixture._(this.db, this.prefs, this.bridge, this.disposer);

  static AutoTimesheetsFixture create() {
    final db = AppDatabase(NativeDatabase.memory());
    return AutoTimesheetsFixture._(
      db,
      DevicePrefsStore(null),
      FakeActivityBridge(),
      SpyDisposer(db),
    );
  }

  final AppDatabase db;
  final DevicePrefsStore prefs;
  final FakeActivityBridge bridge;
  final SpyDisposer disposer;
  final session = ValueNotifier<Object?>('signed in');

  DevicePref<T> _pref<T extends Object>(PrefKey<T> key, T fallback) =>
      DevicePref<T>(prefs, key, fallback: fallback);

  late final consent = _pref(DevicePrefKeys.autoTimesheetsConsent, '');
  late final tracking = _pref(DevicePrefKeys.autoTimesheetsRecording, false);
  late final pausedUntil = _pref(DevicePrefKeys.autoTimesheetsPausedUntil, '');
  late final titles = _pref(DevicePrefKeys.autoTimesheetsTitles, false);
  late final excluded = _pref(DevicePrefKeys.autoTimesheetsExcludedApps, '');
  late final retention = _pref(DevicePrefKeys.autoTimesheetsRetentionDays, '');
  late final hidden = _pref(DevicePrefKeys.autoTimesheetsDiscoveryHidden, '');
  late final handled = _pref(DevicePrefKeys.autoTimesheetsHandled, '');
  late final learning = _pref(DevicePrefKeys.autoTimesheetsLearning, '');
  late final reminder = _pref(DevicePrefKeys.autoTimesheetsReminder, '');
  final notifications = FakeNotifications();

  late final recorder = ActivityRecorder(
    bridge: bridge,
    write: db.activityRecordsDao.insertAll,
    tracking: tracking,
    consent: consent,
    titlesWanted: titles,
    excludedApps: excluded,
    pausedUntil: pausedUntil,
    setPausedUntil: pausedUntil.set,
    session: session,
    owner: () => 'u1',
    supported: true,
    shipped: true,
  );

  var pruned = 0;
  bool several = false;

  /// The old copies of the database kept on this device.
  List<RetainedStore> copies = const [];

  late final controls = AutoTimesheetsControls(
    consent: consent,
    tracking: tracking,
    pausedUntil: pausedUntil,
    titles: titles,
    excludedApps: excluded,
    retentionDays: retention,
    discoveryHidden: hidden,
    learning: learning,
    handled: handled,
    reminder: reminder,
    notifications: notifications,
    recorder: recorder,
    bridge: bridge,
    disposer: () => disposer,
    dao: db.activityRecordsDao,
    prune: () async => pruned++,
    supported: true,
    severalCompanies: () => several,
    oldCopies: () async => copies,
    shipped: true,
  );

  Future<void> dispose() async {
    recorder.dispose();
    await db.close();
  }
}
