import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:logging/logging.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/app/hang_reports.dart';
import 'package:admin/app/hang_watchdog.dart';

/// How long after it starts the watchdog looks for an earlier run's reports —
/// past the launch's own fetches, which matter more.
const _kFirstUploadDelay = Duration(seconds: 10);

/// The longest one upload pass may take before it is abandoned (it carries
/// on in the background; nothing waits for it).
const _kUploadBudget = Duration(minutes: 2);

final _log = Logger('HangReporting');

/// Starts the Windows freeze watchdog and the sending of its reports
/// (docs/windows-hang-reports.md). A no-op off Windows and in a debug build
/// (unless `IN_HANG_WATCHDOG=1`). Called once, after the first frame; never
/// throws and never waits on anything.
///
/// [sentryActive] is whether crash reporting runs at all (a release build
/// with a DSN); [reportErrors] is the signed-in account's opt-in. Both must
/// hold for a report to be written or sent — `IN_HANG_WATCHDOG=1` writes one
/// regardless, so it can be read on the machine.
void startHangReporting({
  required bool sentryActive,
  required bool Function() reportErrors,
}) {
  try {
    final environment = kIsWeb
        ? const <String, String>{}
        : Platform.environment;
    if (!hangWatchdogEnabled(
      isWeb: kIsWeb,
      platform: defaultTargetPlatform,
      debugMode: kDebugMode,
      environment: environment,
    )) {
      return;
    }
    final forced = hangWatchdogForced(environment);
    bool canSend() => sentryActive && reportErrors();

    final uploader = HangReportUploader(
      locate: readHangReportLocation,
      send: _sendToCrashReporting,
      canSend: canSend,
    );
    void upload() => unawaited(
      uploader.uploadPending().timeout(_kUploadBudget).then<void>(
        (sent) {
          if (sent > 0) _log.info('Sent $sent hang report(s)');
        },
        onError: (Object e, StackTrace st) =>
            _log.warning('Hang report upload failed', e, st),
      ),
    );

    final binding = SchedulerBinding.instance;
    final clock = Stopwatch()..start();
    final frames = FrameStallTracker(clock: () => clock.elapsed);
    HangWatchdog.attachFrames(binding, frames);
    HangWatchdog(
      reportable: () => forced || canSend(),
      onReportReady: upload,
      frames: frames,
      forceFrame: () => HangWatchdog.forceFrameWhenVisible(binding),
    ).start();
    Timer(_kFirstUploadDelay, upload);
  } catch (e, st) {
    _log.warning('Hang watchdog failed to start', e, st);
  }
}

Future<bool> _sendToCrashReporting(HangReportEvent event) => captureAppHang(
  message: event.message,
  fatal: event.fatal,
  timestamp: event.timestamp,
  tags: event.tags,
  details: event.details,
  fingerprint: event.fingerprint,
  minidump: event.minidump,
  minidumpFileName: event.minidumpFileName,
  contextName: event.isCrash ? 'app_crash' : 'app_hang',
  minidumpIsCrash: event.isCrash,
);
