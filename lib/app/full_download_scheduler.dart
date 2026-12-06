import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/resync_controller.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';

final _log = Logger('FullDownload');

/// "Keep all data on this device" (Device Settings → Data,
/// [DevicePrefKeys.keepAllData]): the app loads records page by page as they
/// are opened, so on a large account a search or a list can only show what
/// this device has been sent until the server answers. Admin-portal
/// downloaded everything at sign-in, and a beta user with 5,000 clients and
/// 10,000 invoices felt the difference (2026-12-05). With this on, the
/// active company is kept downloaded in full, so search, lists and records
/// read a complete local copy (docs/sync.md § Keeping all data on the device).
///
/// The download is the ordinary Sync pass ([ResyncController]) — the same
/// page-by-page sweep the Sync button runs, with its progress on that button
/// — started on its own when:
///
/// * the setting is turned on;
/// * a company becomes active (sign-in, launch, a switch), a little after the
///   launch's own fetches have gone out;
/// * an hour has passed while the app is open;
///
/// and the company has not finished a clean pass on this device for
/// [maxAge]. Between passes the `/refresh` delta keeps the tables current.
/// Any clean pass counts, the Sync button's included ([_recordCompletion]).
class FullDownloadScheduler {
  FullDownloadScheduler({
    required DevicePrefsStore prefs,
    required this.resync,
    required this.activeCompanyId,
    DateTime Function()? now,
    this.startDelay = const Duration(seconds: 10),
    this.checkEvery = const Duration(hours: 1),
  }) : _prefs = prefs,
       _now = now ?? DateTime.now,
       enabled = DevicePref<bool>(
         prefs,
         DevicePrefKeys.keepAllData,
         fallback: false,
       ) {
    enabled.addListener(_onEnabledChanged);
    resync.lastCompletion.addListener(_recordCompletion);
  }

  final DevicePrefsStore _prefs;
  final ResyncController resync;

  /// The company signed in now, or null.
  final String? Function() activeCompanyId;
  final DateTime Function() _now;
  final Duration startDelay;
  final Duration checkEvery;

  /// The setting itself, for Device Settings.
  final DevicePref<bool> enabled;

  /// How old a company's last full download may get before another runs.
  static const Duration maxAge = Duration(hours: 24);

  Timer? _startTimer;
  Timer? _hourly;
  bool _disposed = false;

  /// Set by [stop] (a sign-out), cleared by the next [companyActivated].
  bool _stopped = false;

  /// A company became active: check it once the launch's own work has gone
  /// out, and keep checking hourly while the app is open.
  ///
  /// Starts no timer while the setting is off, so an app (or a test) that
  /// never turns it on has none pending.
  void companyActivated(String companyId) {
    _stopped = false;
    _startTimer?.cancel();
    if (!enabled.value) return;
    _startAfterDelay(companyId);
    _startHourly();
  }

  /// [maybeDownload] in [startDelay], and again while another pass is still
  /// running — the last company's, stopping at its next page. Returning early
  /// there left the new company to the hourly check.
  void _startAfterDelay(String companyId) {
    _startTimer = Timer(startDelay, () {
      if (resync.isRunning && activeCompanyId() == companyId) {
        _startAfterDelay(companyId);
        return;
      }
      unawaited(maybeDownload(companyId));
    });
  }

  void _startHourly() {
    _hourly ??= Timer.periodic(checkEvery, (_) {
      final active = activeCompanyId();
      if (active != null) unawaited(maybeDownload(active));
    });
  }

  void _onEnabledChanged() {
    if (!enabled.value) {
      _startTimer?.cancel();
      _hourly?.cancel();
      _hourly = null;
      return;
    }
    _startHourly();
    final active = activeCompanyId();
    if (active != null) unawaited(maybeDownload(active));
  }

  /// Starts a full download of [companyId] when the setting is on, nothing is
  /// already running, [companyId] is still the active company, and its last
  /// clean pass is older than [maxAge]. Silent: a failure is logged, and the
  /// next check tries again. Returns whether a pass was started.
  @visibleForTesting
  Future<bool> maybeDownload(String companyId) async {
    if (_disposed || _stopped || !enabled.value) return false;
    if (activeCompanyId() != companyId || resync.isRunning) return false;
    final last = downloadedAt(companyId);
    if (last != null && _now().difference(last) < maxAge) return false;
    _log.info('Downloading all data for the active company');
    final result = await resync.run(companyId);
    if (!result.isClean) {
      _log.warning(
        'A full download did not finish cleanly: '
        '${result.error ?? result.failedEntities.join(', ')}',
      );
    }
    return true;
  }

  /// When [companyId] last finished a clean full pass on this device.
  DateTime? downloadedAt(String companyId) {
    final ms = _stamps()[companyId];
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Map<String, int> _stamps() {
    final raw = _prefs.read(DevicePrefKeys.fullDownloadAt);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.value is int) '${e.key}': e.value as int,
      };
    } on FormatException {
      return {};
    }
  }

  void _recordCompletion() {
    final done = resync.lastCompletion.value;
    if (done == null || !done.result.isClean) return;
    final stamps = _stamps()..[done.companyId] = _now().millisecondsSinceEpoch;
    unawaited(_prefs.write(DevicePrefKeys.fullDownloadAt, jsonEncode(stamps)));
  }

  /// A sign-out has begun: nothing scheduled may start a pass until a
  /// company is activated again ([companyActivated]).
  void stop() {
    _stopped = true;
    _startTimer?.cancel();
    _hourly?.cancel();
    _hourly = null;
  }

  void dispose() {
    _disposed = true;
    _startTimer?.cancel();
    _hourly?.cancel();
    enabled.removeListener(_onEnabledChanged);
    resync.lastCompletion.removeListener(_recordCompletion);
    enabled.dispose();
  }
}
