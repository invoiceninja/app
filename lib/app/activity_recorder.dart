import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:logging/logging.dart';

import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/domain/tasks/recording_platform.dart';

final _log = Logger('ActivityRecorder');

/// Automatic timesheets' recorder (docs/automatic-timesheets.md § The Mac
/// recorder): runs the runner's recorder while tracking is on, and stores
/// what it hands over through `ActivityRecordsDao`, every record unclaimed
/// (company `''`). Its value is what the recording indicator shows, in the
/// menu bar and the sidebar.
///
/// It records only when all hold: the build ships the feature
/// ([kAutoTimesheetsShipped]), the platform has a recorder, someone is
/// signed in, the consent record is there ([AutoTimesheetsConsent], written
/// only by the consent screen's Turn on) and tracking is on (a device
/// preference, off by default). A pause stops the runner's recorder, so
/// nothing is recorded while paused, and anything it hands over after a stop
/// is dropped. An excluded app is never looked at by the runner and never
/// stored here.
class ActivityRecorder extends ChangeNotifier
    implements ValueListenable<RecordingStatus> {
  ActivityRecorder({
    required this.bridge,
    required this.write,
    required this.tracking,
    required this.consent,
    this.titlesWanted,
    this.excludedApps,
    this.prune,
    this.prefsRead,
    required this.pausedUntil,
    required this.setPausedUntil,
    this.review,
    required this.session,
    required this.owner,
    required this.supported,
    this.shipped = kAutoTimesheetsShipped,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ActivityRecorderBridge bridge;
  final Future<void> Function(List<ActivityRecord> records) write;

  /// Tracking on or off (`DevicePrefKeys.autoTimesheetsRecording`).
  final ValueListenable<bool> tracking;

  /// The consent record (`DevicePrefKeys.autoTimesheetsConsent`): without a
  /// current one nothing records, whatever [tracking] says.
  final ValueListenable<String> consent;

  /// Whether window titles are read (`DevicePrefKeys.autoTimesheetsTitles`);
  /// null reads them.
  final ValueListenable<bool>? titlesWanted;

  /// The apps never recorded (`DevicePrefKeys.autoTimesheetsExcludedApps`);
  /// null is the defaults.
  final ValueListenable<String>? excludedApps;

  /// Deletes what retention says is due (`ActivityRecordsDao.prune`): run at
  /// attach, at each start and every few hours, recording or not, since a
  /// record outlives turning it off.
  final Future<void> Function()? prune;

  /// Whether the stored preferences have been read; null is yes.
  final bool Function()? prefsRead;

  /// When the pause ends, ms since the epoch, or blank
  /// (`DevicePrefKeys.autoTimesheetsPausedUntil`).
  final ValueListenable<String> pausedUntil;
  final Future<void> Function(String value) setPausedUntil;

  /// Opens the day to review first, where recording is paused for review
  /// (`TimesheetsBacklog.review`). True only when none is left.
  final Future<bool> Function()? review;

  /// The signed-in session; null when signed out.
  final ValueListenable<Object?> session;

  /// The signed-in user: a quit's span is kept for them alone.
  final String Function() owner;

  /// Whether this platform has a recorder ([autoTimesheetsPlatformSupported]).
  final bool supported;
  final bool shipped;
  final DateTime Function() _now;

  RecordingStatus _status = RecordingStatus.off;
  bool _attached = false;
  bool _disposed = false;
  bool _running = false;

  /// Which run of recording is on; a span handed over in an earlier one is
  /// dropped.
  int _run = 0;
  bool? _titles;
  DateTime? _since;
  Timer? _resumeTimer;
  Timer? _pruneTimer;
  AppLifecycleListener? _lifecycle;
  Future<void> _queue = Future.value();

  /// What the runner was last started with: a change while it records starts
  /// it again with the new settings.
  String? _config;

  List<String> get _excluded => [
    for (final a in decodeExcludedApps(excludedApps?.value)) a.id,
  ];

  bool get _titles0 => titlesWanted?.value ?? true;

  List<Listenable> get _inputs => [
    tracking,
    consent,
    pausedUntil,
    session,
    ?titlesWanted,
    ?excludedApps,
  ];

  @override
  RecordingStatus get value => _status;

  void attach() {
    if (_attached) return;
    _attached = true;
    bridge.listen(_onSpans);
    for (final l in _inputs) {
      l.addListener(_sync);
    }
    if (shipped && supported && prune != null) {
      _prune();
      _pruneTimer = Timer.periodic(const Duration(hours: 6), (_) => _prune());
    }
    if (shipped && supported && defaultTargetPlatform == TargetPlatform.linux) {
      _lifecycle = AppLifecycleListener(
        onExitRequested: () async {
          // The quit goes ahead: at worst its last ten minutes are lost.
          await stopForQuit().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
          return AppExitResponse.exit;
        },
      );
    }
    _sync();
  }

  /// The app is quitting on Linux, whose runner keeps nothing for the next
  /// launch (there is no per-user encryption to do it with, as the Mac and
  /// Windows have): the open span is stored now.
  Future<void> stopForQuit() => _queue = _queue
      .then((_) => _stop(store: true))
      .catchError((Object e, StackTrace st) {
        _log.warning(
          'recorder stop for a quit failed: ${e.runtimeType}',
          null,
          st,
        );
      });

  void _prune() {
    final run = prune;
    if (run == null || _disposed) return;
    run().catchError((Object e, StackTrace st) {
      _log.warning(
        'pruning the activity record failed: ${e.runtimeType}',
        null,
        st,
      );
    });
  }

  bool get _wanted =>
      shipped &&
      supported &&
      AutoTimesheetsConsent.given(consent.value) &&
      tracking.value &&
      session.value != null &&
      !_disposed;

  DateTime? get _pauseEnd {
    final ms = int.tryParse(pausedUntil.value);
    if (ms == null) return null;
    final until = DateTime.fromMillisecondsSinceEpoch(ms);
    return until.isAfter(_now()) ? until : null;
  }

  /// Pauses recording; it resumes on its own when [pause] ends.
  Future<void> pause(RecordingPause pause) async {
    if (!_status.isOn) return;
    await setPausedUntil(pause.until(_now()).millisecondsSinceEpoch.toString());
    await _sync();
  }

  /// Paused for review, it opens the day to review instead: that is what lifts
  /// the pause.
  Future<void> resume() async {
    final forReview = isReviewPause(pausedUntil.value);
    if (forReview && !(await review?.call() ?? true)) return;
    // One the user chose goes on under it: the button said Review.
    await setPausedUntil(forReview ? chosenPause(pausedUntil.value) : '');
    await _sync();
  }

  /// A wipe of the local data is about to take the activity table: stop,
  /// storing nothing, even what the runner hands over late.
  Future<void> stopForWipe() => _queue = _queue
      .then((_) async {
        await _stop(store: false);
        if (shipped && supported) await bridge.discardPending();
      })
      .catchError((Object e, StackTrace st) {
        _log.warning(
          'recorder stop for a wipe failed: ${e.runtimeType}',
          null,
          st,
        );
      });

  /// "Delete everything recorded" is about to run: the span open now holds
  /// what is being deleted, so it is dropped, and recording (if on) starts
  /// afresh.
  Future<void> forgetOpenSpan() => _queue = _queue
      .then((_) async {
        await _stop(store: false);
        if (shipped && supported) await bridge.discardPending();
        await _syncNow();
      })
      .catchError((Object e, StackTrace st) {
        _log.warning(
          'recorder restart for a delete failed: ${e.runtimeType}',
          null,
          st,
        );
      });

  /// Settles the runner's recorder with the inputs, one change at a time.
  Future<void> _sync() => _queue = _queue.then((_) => _syncNow()).catchError((
    Object e,
    StackTrace st,
  ) {
    _log.warning('recorder sync failed: ${e.runtimeType}', null, st);
  });

  Future<void> _syncNow() async {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    if (!_wanted) {
      // A sign-out drops the open span, and the one a quit kept: its data
      // may be wiped under it, and the next user is not its owner. One a quit
      // kept goes whenever recording is off, or no retention would reach it.
      // (A stop here already forgets it on the runner.)
      final signedOut = session.value == null;
      final wasRunning = _running;
      await _stop(store: !signedOut);
      // Before the preferences are read, off may only mean "not read yet".
      if (shipped &&
          supported &&
          (signedOut || (!wasRunning && (prefsRead?.call() ?? true)))) {
        await bridge.discardPending();
      }
      _set(RecordingStatus.off);
      return;
    }
    if (isReviewPause(pausedUntil.value)) {
      await _stop(store: true);
      _set(const RecordingStatus(RecordingMode.paused, forReview: true));
      return;
    }
    final until = _pauseEnd;
    if (until != null) {
      await _stop(store: true);
      _resumeTimer = Timer(until.difference(_now()), _sync);
      _set(RecordingStatus(RecordingMode.paused, pausedUntil: until));
      return;
    }
    final titles = _titles0;
    final excluded = _excluded;
    final config = '$titles|${excluded.join(',')}';
    if (!_running) {
      _running = true;
      _run++;
      _since = _now();
      _config = config;
      // What a quit was in the middle of, recorded for this user.
      final List<Object?> kept;
      try {
        kept = await bridge.start(
          titles: titles,
          excluded: excluded,
          owner: owner(),
        );
      } catch (_) {
        // Not recording, and it must not say so; the next change tries again.
        _running = false;
        _set(RecordingStatus.off);
        rethrow;
      }
      await _store(kept);
      _titles = titles ? await bridge.titlesReadable() : false;
      _prune();
    } else if (config != _config) {
      // Recording: the runner only takes the new settings.
      _config = config;
      await bridge.start(titles: titles, excluded: excluded, owner: owner());
      _titles = titles ? await bridge.titlesReadable() : false;
    }
    _set(
      RecordingStatus(
        _titles == false ? RecordingMode.titlesOff : RecordingMode.recording,
        since: _since,
      ),
    );
  }

  Future<void> _stop({required bool store}) async {
    if (!_running) return;
    // Stopped before the runner answers: a span in flight is dropped.
    _running = false;
    _run++;
    final stoppedAt = _now();
    final open = await bridge.stop();
    if (store) await _store(open, notAfter: stoppedAt);
  }

  void _onSpans(List<Object?> spans, bool? titles) {
    if (!_running) return;
    // Stored in turn with the stops, and only if this run is still on when
    // its turn comes: a sign-out or a wipe queued ahead of it wins.
    final run = _run;
    _queue = _queue.then((_) async {
      if (_running && run == _run) await _store(spans);
    });
    if (titles != null && titles != _titles && _titles0) {
      _titles = titles;
      _set(
        RecordingStatus(
          titles ? RecordingMode.recording : RecordingMode.titlesOff,
          since: _since,
        ),
      );
    }
  }

  Future<void> _store(List<Object?> spans, {DateTime? notAfter}) async {
    final excluded = _excluded;
    final records = [
      for (final s in spans)
        if (recordFromSpan(
              s,
              device: recorderDevice,
              notAfter: notAfter?.toUtc(),
            )
            case final r?
            when worthStoring(r) && !isExcludedApp(r.appId, excluded))
          r,
    ];
    if (records.isEmpty) return;
    try {
      await write(records);
    } catch (e, st) {
      // The type only: a database error's text can carry the row, a window
      // title included, and the logs outlive the record.
      _log.warning(
        'storing ${records.length} activity records failed: ${e.runtimeType}',
        null,
        st,
      );
    }
  }

  void _set(RecordingStatus status) {
    if (status == _status || _disposed) return;
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _resumeTimer?.cancel();
    _pruneTimer?.cancel();
    _lifecycle?.dispose();
    for (final l in _inputs) {
      l.removeListener(_sync);
    }
    super.dispose();
  }
}
