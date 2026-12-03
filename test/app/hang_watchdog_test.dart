import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/hang_watchdog.dart';

/// A timer the test fires by hand.
class _FakeTimer implements Timer {
  _FakeTimer(this.callback);

  final void Function(Timer) callback;
  bool cancelled = false;

  void fire() => callback(this);

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;
}

void main() {
  group('hangWatchdogEnabled', () {
    bool enabled({
      bool isWeb = false,
      TargetPlatform platform = TargetPlatform.windows,
      bool debugMode = false,
      Map<String, String> environment = const {},
    }) => hangWatchdogEnabled(
      isWeb: isWeb,
      platform: platform,
      debugMode: debugMode,
      environment: environment,
    );

    test('runs in a Windows release build', () {
      expect(enabled(), isTrue);
    });

    test('never off Windows, nor on the web in a Windows browser', () {
      expect(enabled(platform: TargetPlatform.macOS), isFalse);
      expect(enabled(platform: TargetPlatform.linux), isFalse);
      expect(enabled(isWeb: true), isFalse);
      expect(
        enabled(
          platform: TargetPlatform.macOS,
          environment: {'IN_HANG_WATCHDOG': '1'},
        ),
        isFalse,
      );
    });

    test('a debug build runs it only when IN_HANG_WATCHDOG=1', () {
      expect(enabled(debugMode: true), isFalse);
      expect(
        enabled(debugMode: true, environment: {'IN_HANG_WATCHDOG': '0'}),
        isFalse,
      );
      expect(
        enabled(debugMode: true, environment: {'IN_HANG_WATCHDOG': '1'}),
        isTrue,
      );
    });
  });

  group('FrameStallTracker', () {
    late Duration now;
    late FrameStallTracker frames;

    setUp(() {
      now = Duration.zero;
      frames = FrameStallTracker(clock: () => now);
    });

    Duration vsync(int ms) => Duration(milliseconds: ms);

    test('nothing built is nothing pending', () {
      now = const Duration(minutes: 5);
      expect(frames.framePending, isFalse);
      expect(frames.takeProbe(), isFalse);
    });

    test('a frame is pending only once older than pendingAfter', () {
      frames.frameBuilt(vsync(100));
      now = kFramePendingAfter - const Duration(milliseconds: 1);
      expect(frames.framePending, isFalse);
      now = kFramePendingAfter;
      expect(frames.framePending, isTrue);
    });

    test('its own timing clears it, within a millisecond of slack', () {
      frames.frameBuilt(const Duration(microseconds: 100500));
      frames.framesRasterized(const Duration(microseconds: 100000));
      now = const Duration(seconds: 10);
      expect(frames.framePending, isFalse);
    });

    test(
      'a late timing batch for earlier frames does not clear a later one',
      () {
        frames.frameBuilt(vsync(100));
        frames.frameBuilt(vsync(116));
        frames.frameBuilt(vsync(132));
        // The batch covers frames up to 116 — the one built for 132 is stuck.
        frames.framesRasterized(vsync(116));
        now = const Duration(seconds: 10);
        expect(frames.framePending, isTrue);
      },
    );

    test('pending counts from the oldest frame still waiting', () {
      frames.frameBuilt(vsync(100));
      now = const Duration(seconds: 2);
      frames.frameBuilt(vsync(2100));
      now = const Duration(seconds: 3);
      expect(frames.framePending, isTrue);
    });

    test('a discarded frame is cleared by the next one that rasterizes', () {
      frames.frameBuilt(vsync(100)); // never gets a timing
      now = const Duration(seconds: 4);
      expect(frames.framePending, isTrue);
      frames.frameBuilt(vsync(4000));
      frames.framesRasterized(vsync(4000));
      expect(frames.framePending, isFalse);
    });

    test('probes at most once per pendingAfter while pending', () {
      frames.frameBuilt(vsync(100));
      now = const Duration(seconds: 3);
      expect(frames.takeProbe(), isTrue);
      now = const Duration(seconds: 4);
      expect(frames.takeProbe(), isFalse);
      now = const Duration(seconds: 6);
      expect(frames.takeProbe(), isTrue);
    });

    test('probing starts over once the frames clear', () {
      frames.frameBuilt(vsync(100));
      now = const Duration(seconds: 3);
      expect(frames.takeProbe(), isTrue);
      frames.framesRasterized(vsync(3000));
      frames.frameBuilt(vsync(3100));
      now = const Duration(seconds: 6, milliseconds: 100);
      expect(frames.takeProbe(), isTrue);
    });

    test('a long stall keeps its oldest frame when the list is capped', () {
      for (var i = 0; i < 500; i++) {
        frames.frameBuilt(vsync(100 + i * 16));
      }
      now = const Duration(seconds: 3);
      expect(frames.framePending, isTrue);
    });
  });

  group('HangWatchdog', () {
    late List<(String, Object?)> calls;
    late Object? Function(String) reply;
    late _FakeTimer? timer;
    late Duration? interval;
    var reportable = false;
    var readyCount = 0;

    HangWatchdog build({FrameStallTracker? frames, void Function()? force}) {
      return HangWatchdog(
        reportable: () => reportable,
        onReportReady: () => readyCount++,
        frames: frames,
        forceFrame: force,
        invoke: (method, [arguments]) async {
          calls.add((method, arguments));
          final r = reply(method);
          if (r is Exception) throw r;
          return r;
        },
        periodic: (d, cb) {
          interval = d;
          return timer = _FakeTimer(cb);
        },
      );
    }

    setUp(() {
      calls = [];
      reply = (_) => false;
      timer = null;
      interval = null;
      reportable = false;
      readyCount = 0;
    });

    test('pings at once and then every second', () async {
      final watchdog = build()..start();
      await pumpEventQueue();
      expect(interval, kHangHeartbeatInterval);
      expect(calls, hasLength(1));
      timer!.fire();
      await pumpEventQueue();
      timer!.fire();
      await pumpEventQueue();
      expect(calls.map((c) => c.$1), ['ping', 'ping', 'ping']);
      expect(watchdog.isRunning, isTrue);
    });

    test('start twice keeps one timer; stop cancels it', () async {
      final watchdog = build()..start();
      final first = timer;
      watchdog.start();
      expect(timer, same(first));
      watchdog.stop();
      expect(first!.cancelled, isTrue);
      expect(watchdog.isRunning, isFalse);
    });

    test('carries the opt-in and the pending-frame flag', () async {
      final frames = FrameStallTracker(clock: () => const Duration(seconds: 5));
      reportable = true;
      final watchdog = build(frames: frames);
      await watchdog.beat();
      expect(calls.single.$2, {'report': true, 'framePending': false});

      var now = Duration.zero;
      final ageing = FrameStallTracker(clock: () => now)
        ..frameBuilt(Duration.zero);
      now = const Duration(seconds: 4);
      reportable = false;
      calls.clear();
      await build(frames: ageing).beat();
      expect(calls.single.$2, {'report': false, 'framePending': true});
    });

    test('forces a frame when the tracker asks for a probe', () async {
      var now = Duration.zero;
      final frames = FrameStallTracker(clock: () => now)
        ..frameBuilt(Duration.zero);
      var forced = 0;
      final watchdog = build(frames: frames, force: () => forced++);
      await watchdog.beat();
      expect(forced, 0);
      now = const Duration(seconds: 3);
      await watchdog.beat();
      await watchdog.beat();
      expect(forced, 1);
    });

    test('a true reply hands over a recovered report', () async {
      reply = (_) => true;
      final watchdog = build();
      await watchdog.beat();
      expect(readyCount, 1);
      reply = (_) => false;
      await watchdog.beat();
      expect(readyCount, 1);
    });

    test(
      'does not stack pings behind one the runner has not answered',
      () async {
        final pending = Completer<Object?>();
        var sent = 0;
        final watchdog = HangWatchdog(
          reportable: () => false,
          onReportReady: () {},
          invoke: (method, [arguments]) {
            sent++;
            return pending.future;
          },
          periodic: (d, cb) => timer = _FakeTimer(cb),
        );
        unawaited(watchdog.beat());
        unawaited(watchdog.beat());
        unawaited(watchdog.beat());
        expect(sent, 1);
        pending.complete(false);
        await pumpEventQueue();
        await watchdog.beat();
        expect(sent, 2);
      },
    );

    test('stops on a runner without the channel', () async {
      reply = (_) => MissingPluginException();
      final watchdog = build()..start();
      await pumpEventQueue();
      expect(watchdog.isRunning, isFalse);
      expect(timer!.cancelled, isTrue);
    });

    test('keeps going after any other failure', () async {
      reply = (_) => PlatformException(code: 'boom');
      final watchdog = build()..start();
      await pumpEventQueue();
      expect(watchdog.isRunning, isTrue);
      reply = (_) => false;
      timer!.fire();
      await pumpEventQueue();
      expect(calls, hasLength(2));
    });
  });

  test('simulateUiFreeze blocks for the whole duration', () {
    final watch = Stopwatch()..start();
    simulateUiFreeze(const Duration(milliseconds: 50));
    expect(
      watch.elapsed,
      greaterThanOrEqualTo(const Duration(milliseconds: 50)),
    );
  });
}
