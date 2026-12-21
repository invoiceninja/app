import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

final _log = Logger('ActivityRecorder');

/// Automatic timesheets' recorder (docs/automatic-timesheets.md § The Mac
/// recorder): runs the runner's recorder while tracking is on, and stores
/// what it hands over through `ActivityRecordsDao`, every record unclaimed
/// (company `''`). Its value is what the recording indicator shows, in the
/// menu bar and the sidebar.
///
/// It records only when all hold: the build ships the feature
/// ([kAutoTimesheetsShipped]), the platform has a recorder, someone is
/// signed in, and tracking is on (a device preference, off by default). A
/// pause stops the runner's recorder, so nothing is recorded while paused,
/// and anything it hands over after a stop is dropped.
class ActivityRecorder extends ChangeNotifier
    implements ValueListenable<RecordingStatus> {
  ActivityRecorder({
    required this.bridge,
    required this.write,
    required this.tracking,
    required this.pausedUntil,
    required this.setPausedUntil,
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

  /// When the pause ends, ms since the epoch, or blank
  /// (`DevicePrefKeys.autoTimesheetsPausedUntil`).
  final ValueListenable<String> pausedUntil;
  final Future<void> Function(String value) setPausedUntil;

  /// The signed-in session; null when signed out.
  final ValueListenable<Object?> session;

  /// The signed-in user: a quit's span is kept for them alone.
  final String Function() owner;

  /// Whether this platform has a recorder (the Mac, for now).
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
  Future<void> _queue = Future.value();

  @override
  RecordingStatus get value => _status;

  void attach() {
    if (_attached) return;
    _attached = true;
    bridge.listen(_onSpans);
    for (final l in [tracking, pausedUntil, session]) {
      l.addListener(_sync);
    }
    _sync();
  }

  bool get _wanted =>
      shipped &&
      supported &&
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

  Future<void> resume() async {
    await setPausedUntil('');
    await _sync();
  }

  /// A wipe of the local data is about to take the activity table: stop,
  /// storing nothing, even what the runner hands over late.
  Future<void> stopForWipe() => _queue = _queue
      .then((_) async {
        await _stop(store: false);
        await bridge.discardPending();
      })
      .catchError((Object e, StackTrace st) {
        _log.warning('recorder stop for a wipe failed', e, st);
      });

  /// Settles the runner's recorder with the inputs, one change at a time.
  Future<void> _sync() => _queue = _queue.then((_) => _syncNow()).catchError((
    Object e,
    StackTrace st,
  ) {
    _log.warning('recorder sync failed', e, st);
  });

  Future<void> _syncNow() async {
    _resumeTimer?.cancel();
    _resumeTimer = null;
    if (!_wanted) {
      // A sign-out drops the open span, and the one a quit kept: its data
      // may be wiped under it, and the next user is not its owner.
      final signedOut = session.value == null;
      await _stop(store: !signedOut);
      if (signedOut) await bridge.discardPending();
      _set(RecordingStatus.off);
      return;
    }
    final until = _pauseEnd;
    if (until != null) {
      await _stop(store: true);
      _resumeTimer = Timer(until.difference(_now()), _sync);
      _set(RecordingStatus(RecordingMode.paused, pausedUntil: until));
      return;
    }
    if (!_running) {
      _running = true;
      _run++;
      _since = _now();
      // What a quit was in the middle of, recorded for this user.
      await _store(await bridge.start(titles: true, owner: owner()));
      _titles = await bridge.titlesReadable();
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
    if (titles != null && titles != _titles) {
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
    final records = [
      for (final s in spans)
        if (recordFromSpan(s, notAfter: notAfter?.toUtc()) case final r?
            when worthStoring(r))
          r,
    ];
    if (records.isEmpty) return;
    try {
      await write(records);
    } catch (e, st) {
      _log.warning('storing ${records.length} activity records failed', e, st);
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
    for (final l in [tracking, pausedUntil, session]) {
      l.removeListener(_sync);
    }
    super.dispose();
  }
}
