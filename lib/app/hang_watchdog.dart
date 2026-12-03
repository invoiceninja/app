import 'dart:async';
import 'dart:ui' show AppLifecycleState, FramePhase;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

/// The Windows freeze watchdog's channel; its native half is
/// `windows/runner/hang_watchdog.cpp` (docs/windows-hang-reports.md).
const kHangWatchdogChannel = MethodChannel('invoice_ninja/hang_watchdog');

/// How often Dart tells the runner it is alive. The runner declares a hang
/// after 12 s of awake, on-screen time without one.
const kHangHeartbeatInterval = Duration(seconds: 1);

/// A frame built this long ago with nothing rasterized since is "pending" —
/// the raster thread may be stuck while the UI isolate (and so the heartbeat)
/// carries on.
const kFramePendingAfter = Duration(seconds: 3);

/// The environment variable that turns the watchdog on in a debug build, and
/// writes reports with no crash-reporting opt-in (for trying it on a Windows
/// machine; docs/windows-hang-reports.md).
const kHangWatchdogEnvVar = 'IN_HANG_WATCHDOG';

/// Calls a method on the watchdog channel. A seam for tests.
typedef HangChannelInvoke =
    Future<Object?> Function(String method, [Object? arguments]);

Future<Object?> _invokeChannel(String method, [Object? arguments]) =>
    kHangWatchdogChannel.invokeMethod<Object?>(method, arguments);

/// Whether the watchdog runs: Windows only, and not in a debug build — a
/// paused breakpoint would read as a hang — unless [kHangWatchdogEnvVar] is
/// `1`.
bool hangWatchdogEnabled({
  required bool isWeb,
  required TargetPlatform platform,
  required bool debugMode,
  required Map<String, String> environment,
}) {
  if (isWeb || platform != TargetPlatform.windows) return false;
  return !debugMode || hangWatchdogForced(environment);
}

/// Whether [kHangWatchdogEnvVar] asks for the watchdog regardless of build
/// mode and opt-in.
bool hangWatchdogForced(Map<String, String> environment) =>
    environment[kHangWatchdogEnvVar] == '1';

/// Tracks whether a frame the UI isolate built has failed to reach the
/// screen: the half of a freeze the heartbeat cannot see, since a stuck
/// raster thread leaves Dart's timers running.
///
/// Frames are matched by their engine vsync timestamp — the
/// `currentSystemFrameTimeStamp` a frame is built for, and the `vsyncStart`
/// its `FrameTiming` reports once rasterized — so a late timing batch for
/// earlier frames can never clear a frame that is stuck behind them. A frame
/// the engine discarded (a resize, a hidden window) never gets a timing; the
/// next one that does clears it, and [takeProbe] makes sure one is asked for.
class FrameStallTracker {
  FrameStallTracker({
    required Duration Function() clock,
    this.pendingAfter = kFramePendingAfter,
  }) : _clock = clock;

  final Duration Function() _clock;
  final Duration pendingAfter;

  /// Frames built and not yet known to be rasterized: (vsync stamp, built
  /// at), oldest first.
  final _unrasterized = <(Duration, Duration)>[];
  Duration? _lastProbe;

  /// A cap on [_unrasterized]: past it, the oldest entry is what matters.
  static const _maxTracked = 120;

  /// A frame was built for the vsync at [vsyncStamp].
  void frameBuilt(Duration vsyncStamp) {
    if (_unrasterized.length >= _maxTracked) _unrasterized.removeAt(1);
    _unrasterized.add((vsyncStamp, _clock()));
  }

  /// Frames up to the one built for [latestVsyncStamp] reached the screen.
  /// A millisecond of slack absorbs rounding between the two clocks' reports
  /// (frames are never that close together).
  void framesRasterized(Duration latestVsyncStamp) {
    final limit = latestVsyncStamp + const Duration(milliseconds: 1);
    _unrasterized.removeWhere((f) => f.$1 <= limit);
    if (_unrasterized.isEmpty) _lastProbe = null;
  }

  /// Whether the oldest unrasterized frame is older than [pendingAfter].
  bool get framePending =>
      _unrasterized.isNotEmpty &&
      _clock() - _unrasterized.first.$2 >= pendingAfter;

  /// Whether to force a frame now: while a frame is pending, at most once per
  /// [pendingAfter]. A raster thread that is alive answers it with a timing,
  /// which clears the pending frame; a stuck one cannot.
  bool takeProbe() {
    if (!framePending) return false;
    final now = _clock();
    final last = _lastProbe;
    if (last != null && now - last < pendingAfter) return false;
    _lastProbe = now;
    return true;
  }
}

/// The Dart half of the Windows freeze watchdog (docs/windows-hang-reports.md).
///
/// Pings the runner every [interval] with whether a report may be written
/// ([reportable] — the crash-reporting opt-in) and whether a frame is stuck
/// short of the screen ([frames]). The runner answers `true` once a hang it
/// recorded in this process has ended, and [onReportReady] then sends it.
class HangWatchdog {
  HangWatchdog({
    required this.reportable,
    required this.onReportReady,
    HangChannelInvoke? invoke,
    this.frames,
    this.forceFrame,
    this.interval = kHangHeartbeatInterval,
    Timer Function(Duration, void Function(Timer))? periodic,
  }) : _invoke = invoke ?? _invokeChannel,
       _periodic = periodic ?? Timer.periodic;

  final bool Function() reportable;
  final void Function() onReportReady;
  final FrameStallTracker? frames;

  /// Asks for a frame (`scheduleForcedFrame`) when [frames] wants a probe.
  final void Function()? forceFrame;
  final Duration interval;

  final HangChannelInvoke _invoke;
  final Timer Function(Duration, void Function(Timer)) _periodic;
  Timer? _timer;
  bool _awaitingReply = false;

  static final _log = Logger('HangWatchdog');

  bool get isRunning => _timer != null;

  void start() {
    if (_timer != null) return;
    _timer = _periodic(interval, (_) => unawaited(beat()));
    unawaited(beat());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// One heartbeat. Public for tests; the timer calls it.
  @visibleForTesting
  Future<void> beat() async {
    // A ping the runner has not answered (its thread is stuck) is not
    // stacked up behind — the silence is the signal.
    if (_awaitingReply) return;
    final frames = this.frames;
    if (frames != null && frames.takeProbe()) forceFrame?.call();
    _awaitingReply = true;
    try {
      final ready = await _invoke('ping', <String, Object?>{
        'report': reportable(),
        'framePending': frames?.framePending ?? false,
      });
      if (ready == true) onReportReady();
    } on MissingPluginException {
      // A runner without the watchdog.
      stop();
    } catch (e, st) {
      _log.warning('Hang watchdog ping failed', e, st);
    } finally {
      _awaitingReply = false;
    }
  }

  /// Feeds [frames] from [binding]: each frame built, and each timing batch.
  /// A forced frame is asked for only while the window is visible —
  /// a hidden one's frames are never rasterized, so a probe there would only
  /// repeat.
  static void attachFrames(SchedulerBinding binding, FrameStallTracker frames) {
    binding.addPersistentFrameCallback(
      (_) => frames.frameBuilt(binding.currentSystemFrameTimeStamp),
    );
    binding.addTimingsCallback((timings) {
      if (timings.isEmpty) return;
      var latest = 0;
      for (final t in timings) {
        final vsync = t.timestampInMicroseconds(FramePhase.vsyncStart);
        if (vsync > latest) latest = vsync;
      }
      frames.framesRasterized(Duration(microseconds: latest));
    });
  }

  /// Forces a frame on [binding] unless the app is hidden or paused.
  static void forceFrameWhenVisible(SchedulerBinding binding) {
    final state = binding.lifecycleState;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      return;
    }
    binding.scheduleForcedFrame();
  }
}

/// Blocks the UI isolate for [duration] — the Debug Panel's "Simulate a
/// freeze", so the watchdog can be seen working on a real machine.
void simulateUiFreeze(Duration duration) {
  final watch = Stopwatch()..start();
  while (watch.elapsed < duration) {
    // Spin: the point is that nothing else runs.
  }
}
