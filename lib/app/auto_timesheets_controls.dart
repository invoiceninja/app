import 'package:logging/logging.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:admin/app/activity_recorder.dart';
import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/db/database_opener.dart';
import 'package:admin/data/db/salvage.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/domain/tasks/recording_platform.dart';

final _log = Logger('AutoTimesheetsControls');

/// Automatic timesheets' consent and privacy controls (design 1a–1d, 4a, 4b;
/// docs/automatic-timesheets.md § Recording starts only after consent): what
/// the consent screen, the Day view's card and Device Settings → Time
/// Tracking do, in one place. Every write goes to its owner: the preferences,
/// the recorder, and `LocalDataDisposer` for anything deleted.
class AutoTimesheetsControls {
  AutoTimesheetsControls({
    required this.consent,
    required this.tracking,
    required this.pausedUntil,
    required this.titles,
    required this.excludedApps,
    required this.retentionDays,
    required this.discoveryHidden,
    required this.learning,
    required this.handled,
    required this.reminder,
    required this.notifications,
    required this.recorder,
    required this.bridge,
    required this.disposer,
    required this.dao,
    required this.prune,
    required this.supported,
    this.severalCompanies,
    this.oldCopies = listRetainedStores,
    this.shipped = kAutoTimesheetsShipped,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Whether a day has to be reviewed in more than one company before its
  /// record goes.
  final bool Function()? severalCompanies;

  /// The old copies of the database a reset kept on this device.
  final Future<List<RetainedStore>> Function() oldCopies;

  final DevicePref<String> consent;
  final DevicePref<bool> tracking;
  final DevicePref<String> pausedUntil;
  final DevicePref<bool> titles;
  final DevicePref<String> excludedApps;
  final DevicePref<String> retentionDays;
  final DevicePref<String> discoveryHidden;
  final DevicePref<String> learning;

  /// The time already dealt with, which goes with the record.
  final DevicePref<String> handled;

  /// The evening reminder's time (`reviewReminderOf`), blank while off.
  final DevicePref<String> reminder;
  final LocalNotifications notifications;
  final ActivityRecorder recorder;
  final ActivityRecorderBridge bridge;
  final LocalDataDisposer Function() disposer;
  final ActivityRecordsDao dao;
  final Future<void> Function() prune;

  /// Whether this platform has a recorder ([autoTimesheetsPlatformSupported]).
  final bool supported;
  final bool shipped;
  final DateTime Function() _now;

  /// Whether anything of the feature shows on this device.
  bool get available => shipped && supported;

  bool get consented => AutoTimesheetsConsent.given(consent.value);

  /// The Day view's "Draft your timesheet automatically" card: offered until
  /// the user turns it on, says Not now (for a while) or closes it.
  bool get offerDiscovery =>
      available &&
      !consented &&
      !discoveryCardHidden(discoveryHidden.value, _now());

  Future<void> dismissDiscovery() => discoveryHidden.set(kDiscoveryDismissed);

  Future<void> snoozeDiscovery() => discoveryHidden.set(
    _now().toUtc().add(kDiscoverySnooze).millisecondsSinceEpoch.toString(),
  );

  /// The consent screen's Turn on, and nothing else: the consent record
  /// first, then tracking, so the recorder never sees tracking without it.
  Future<void> consentAndTurnOn() async {
    await consent.set(
      AutoTimesheetsConsent(
        version: kAutoTimesheetsConsentVersion,
        at: _now().toUtc(),
      ).encode(),
    );
    await pausedUntil.set('');
    await tracking.set(true);
  }

  /// The settings switch: on only over a consent already given (else the
  /// consent screen is shown first), off at once.
  Future<void> setTracking(bool on) async {
    if (on && !consented) return;
    if (!on) await pausedUntil.set('');
    await tracking.set(on);
  }

  /// Window titles are the user's own choice, off until they make it, however
  /// macOS's permission stands: an earlier user of this Mac may have given it.
  Future<void> setTitles(bool on) => titles.set(on);

  /// Whether window titles can be read now: on the Mac, whether macOS allows
  /// it (Screen Recording), or null when it can't say. Nothing else asks.
  Future<bool?> titlesReadable() async {
    if (!titlesNeedPermission) return true;
    try {
      return await bridge.titlesReadable();
    } catch (_) {
      return null;
    }
  }

  /// A press on "Open System Settings…": the user wants titles, so macOS is
  /// asked (it asks only once), and while they can't be read the pane where
  /// it is allowed opens. True when titles can be read now.
  Future<bool> askForTitles() async {
    await titles.set(true);
    if (!titlesNeedPermission) return true;
    var granted = false;
    try {
      granted = await bridge.requestScreenRecording();
    } catch (_) {}
    if (granted) return true;
    try {
      await launchUrl(
        Uri.parse(
          'x-apple.systempreferences:'
          'com.apple.preference.security?Privacy_ScreenCapture',
        ),
      );
    } catch (_) {
      // Nowhere better to send them: the row says what is off.
    }
    return false;
  }

  List<ExcludedApp> get excluded => decodeExcludedApps(excludedApps.value);

  /// Never record [app] again, and forget what was recorded of it.
  Future<void> exclude(ExcludedApp app) async {
    final list = excluded;
    if (list.contains(app)) return;
    await excludedApps.set(encodeExcludedApps([...list, app]));
    await disposer().forgetRecordedApp(app.id, learning: learning);
  }

  /// Record [app] again.
  Future<void> include(ExcludedApp app) => excludedApps.set(
    encodeExcludedApps([
      for (final a in excluded)
        if (a != app) a,
    ]),
  );

  /// The apps Add app offers: recorded ones not yet excluded, then those open
  /// now (so an app can be excluded before anything of it is recorded), then
  /// the password managers the user took off the list.
  Future<List<ExcludedApp>> appsToExclude() async {
    final out = <ExcludedApp>[];
    final taken = excluded.toSet();
    void offer(String id, String name) {
      final app = ExcludedApp(id, name);
      if (!isExcludedApp(id, [for (final t in taken) t.id]) &&
          !out.contains(app)) {
        out.add(app);
      }
    }

    for (final a in await dao.recordedApps()) {
      offer(a.id, a.name);
    }
    for (final a in await _runningApps()) {
      if (a case {
        'id': final String id,
        'name': final String name,
      } when id.isNotEmpty) {
        offer(id, name);
      }
    }
    for (final d in defaultExcludedApps) {
      if (!taken.contains(d) && !out.any((a) => isExcludedApp(a.id, [d.id]))) {
        out.add(d);
      }
    }
    return out;
  }

  Future<List<Object?>> _runningApps() async {
    try {
      return await bridge.runningApps();
    } catch (_) {
      return const [];
    }
  }

  int get retention => retentionDaysOf(retentionDays.value);

  Future<void> setRetention(int days) async {
    await retentionDays.set('$days');
    await prune();
  }

  /// "Delete everything recorded": the span open now is dropped (it holds
  /// what is being deleted), then every record and review and the learned
  /// choices go through `LocalDataDisposer`. The user's rules stay.
  Future<int> deleteEverything() async {
    await recorder.forgetOpenSpan();
    final n = await disposer().forgetRecordedActivity(learning: learning);
    await handled.set('');
    if (isReviewPause(pausedUntil.value)) {
      await pausedUntil.set(chosenPause(pausedUntil.value));
    }
    return n;
  }

  /// Whether an old copy of the database is still on this device. It may hold
  /// what [deleteEverything] deleted from the live one, and is never deleted
  /// with it: it can hold unsynced work, so only the user deletes it (Device
  /// Settings → Data).
  Future<bool> oldCopyKept() async {
    try {
      return (await oldCopies()).isNotEmpty;
    } catch (e) {
      // Device Settings lists none either then.
      _log.warning('Listing the old copies failed: ${e.runtimeType}');
      return false;
    }
  }
}
