import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import 'package:admin/app/hang_watchdog.dart';

/// The largest minidump sent with a hang report. Under the Sentry SDK's own
/// 20 MiB attachment limit (it drops a larger one silently) and far under the
/// self-hosted Relay's 100 MB; a dump of every thread's stack is typically
/// 1–4 MB. A larger one is left out and the event still goes, tagged
/// `hang_dump: too_large`.
const kMaxHangDumpBytes = 10 * 1024 * 1024;

/// A report that cannot be sent (no opt-in, no DSN) is deleted after this.
const kHangReportMaxAge = Duration(days: 30);

/// Where the runner writes hang reports, and the id that marks this
/// launch's own (see `LaunchId()` in hang_watchdog.cpp).
class HangReportLocation {
  const HangReportLocation(this.directory, this.launchId);

  final Directory directory;
  final String launchId;
}

/// Asks the runner for [HangReportLocation]; null off Windows or on a runner
/// without the watchdog.
Future<HangReportLocation?> readHangReportLocation({
  HangChannelInvoke? invoke,
}) async {
  try {
    final reply = await (invoke ?? _invoke)('reportsDirectory');
    if (reply is! Map) return null;
    final directory = reply['directory'];
    final launchId = reply['launchId'];
    if (directory is! String || directory.isEmpty) return null;
    return HangReportLocation(
      Directory(directory),
      launchId is String ? launchId : '',
    );
  } on MissingPluginException {
    return null;
  }
}

Future<Object?> _invoke(String method, [Object? arguments]) =>
    kHangWatchdogChannel.invokeMethod<Object?>(method, arguments);

/// One hang report as an event — what `captureAppHang` is handed.
class HangReportEvent {
  const HangReportEvent({
    required this.message,
    required this.fatal,
    required this.timestamp,
    required this.tags,
    required this.details,
    required this.fingerprint,
    this.minidump,
    this.minidumpFileName,
    this.isCrash = false,
  });

  /// A crash, not a freeze: its dump holds the crashing thread's context.
  final bool isCrash;
  final String message;
  final bool fatal;
  final DateTime? timestamp;
  final Map<String, String> tags;
  final Map<String, Object?> details;
  final List<String> fingerprint;
  final Uint8List? minidump;
  final String? minidumpFileName;
}

/// Sends one event; true once the server has it.
typedef HangReportSend = Future<bool> Function(HangReportEvent event);

/// Builds the event for a [sidecar]. [dumpStatus] says what became of its
/// minidump: `attached`, `too_large`, `missing`, `none`, or
/// `failed_<code>` when the runner could not write one.
HangReportEvent hangReportEvent(
  Map<String, Object?> sidecar, {
  required String dumpStatus,
  Uint8List? minidump,
  String? minidumpFileName,
}) {
  final kind = sidecar['kind'] is String ? sidecar['kind']! as String : '?';
  if (kind == 'crash') {
    return _crashReportEvent(
      sidecar,
      dumpStatus: dumpStatus,
      minidump: minidump,
      minidumpFileName: minidumpFileName,
    );
  }
  final recovered = sidecar['recovered'] == true;
  String yesNo(Object? v) => v == true ? 'yes' : 'no';
  final tags = <String, String>{
    'hang_kind': kind,
    'hang_recovered': yesNo(recovered),
    'hang_dump': dumpStatus,
    if (sidecar['appVersion'] case final String version when version.isNotEmpty)
      'hang_app_version': version,
    if (sidecar['messageLoopHung'] is bool)
      'message_loop_hung': yesNo(sidecar['messageLoopHung']),
    if (sidecar['windowMaximized'] is bool)
      'window_maximized': yesNo(sidecar['windowMaximized']),
    if (sidecar['monitorCount'] case final num count)
      'monitor_count': '${count.toInt()}',
    if (_primaryGpu(sidecar['gpus']) case final String gpu) 'gpu': gpu,
  };
  return HangReportEvent(
    message: 'App hang (Windows)',
    // One the user ended by closing the app is the worst kind.
    fatal: !recovered,
    timestamp: sidecar['detectedAt'] is String
        ? DateTime.tryParse(sidecar['detectedAt']! as String)
        : null,
    tags: tags,
    details: sidecar,
    fingerprint: ['windows-app-hang', kind],
    minidump: minidump,
    minidumpFileName: minidumpFileName,
  );
}

/// A crash the runner wrote down as it happened (`crash-*.json`, the crash
/// filter in hang_watchdog.cpp): filed under its exception code and the
/// module it was in, which is what tells one crash from another.
HangReportEvent _crashReportEvent(
  Map<String, Object?> sidecar, {
  required String dumpStatus,
  Uint8List? minidump,
  String? minidumpFileName,
}) {
  String text(String key) =>
      sidecar[key] is String && (sidecar[key]! as String).isNotEmpty
      ? sidecar[key]! as String
      : '?';
  final code = text('exceptionCode');
  final module = text('module');
  final tags = <String, String>{
    'crash_code': code,
    'crash_module': module,
    'crash_dump': dumpStatus,
    if (sidecar['access'] case final String access) 'crash_access': access,
    if (sidecar['nearNull'] is bool)
      'crash_near_null': sidecar['nearNull'] == true ? 'yes' : 'no',
    if (sidecar['appVersion'] case final String version when version.isNotEmpty)
      'crash_app_version': version,
    if (_primaryGpu(sidecar['gpus']) case final String gpu) 'gpu': gpu,
  };
  return HangReportEvent(
    message: 'App crash (Windows): $code in $module',
    fatal: true,
    timestamp: sidecar['detectedAt'] is String
        ? DateTime.tryParse(sidecar['detectedAt']! as String)
        : null,
    tags: tags,
    details: sidecar,
    fingerprint: ['windows-crash', code, module],
    minidump: minidump,
    minidumpFileName: minidumpFileName,
    isCrash: true,
  );
}

/// The first hardware adapter's name — Windows lists the one driving the
/// primary display first.
String? _primaryGpu(Object? gpus) {
  if (gpus is! List) return null;
  for (final gpu in gpus) {
    if (gpu is Map && gpu['software'] != true && gpu['name'] is String) {
      return gpu['name'] as String;
    }
  }
  return null;
}

/// Sends the hang reports the runner left on disk (docs/windows-hang-reports.md):
/// at launch for an earlier run's, and again when a hang in this run ends.
///
/// Each `hang-*.json` sidecar becomes one event, with its `.dmp` attached up
/// to [maxDumpBytes]; both files are deleted once the server has it. Nothing
/// is read while [canSend] is false (no opt-in or no DSN) — the files wait,
/// pruned by the runner to five and here after [maxAge]. A report this
/// launch's hang is still writing is left alone.
class HangReportUploader {
  HangReportUploader({
    required this.locate,
    required this.send,
    required this.canSend,
    DateTime Function()? now,
    this.maxDumpBytes = kMaxHangDumpBytes,
    this.maxAge = kHangReportMaxAge,
  }) : _now = now ?? DateTime.now;

  final Future<HangReportLocation?> Function() locate;
  final HangReportSend send;
  final bool Function() canSend;
  final int maxDumpBytes;
  final Duration maxAge;
  final DateTime Function() _now;

  Future<int>? _running;
  bool _again = false;

  static final _log = Logger('HangReportUploader');

  /// Sends what is pending; resolves to how many were sent. A call while one
  /// is running makes that one look again when it finishes, so a report that
  /// lands mid-pass is not missed.
  Future<int> uploadPending() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final pass = _drain().whenComplete(() => _running = null);
    _running = pass;
    return pass;
  }

  Future<int> _drain() async {
    var sent = 0;
    do {
      _again = false;
      sent += await _uploadOnce();
    } while (_again);
    return sent;
  }

  Future<int> _uploadOnce() async {
    final location = await locate();
    if (location == null) return 0;
    final dir = location.directory;
    if (!await dir.exists()) return 0;
    final sidecars = <File>[
      await for (final entity in dir.list())
        if (entity is File &&
            (p.basename(entity.path).startsWith('hang-') ||
                p.basename(entity.path).startsWith('crash-')) &&
            entity.path.endsWith('.json'))
          entity,
    ]..sort((a, b) => a.path.compareTo(b.path));

    final sendable = canSend();
    var sent = 0;
    for (final sidecar in sidecars) {
      try {
        final data = await _read(sidecar);
        if (data == null) {
          // Written atomically by the runner, so unreadable means corrupt.
          await _delete([sidecar]);
          continue;
        }
        // This launch's hang, still open: the runner rewrites it until then.
        // (A crash report is always an earlier, dead process's.)
        if (data['kind'] != 'crash' &&
            data['launchId'] == location.launchId &&
            data['recovered'] != true) {
          continue;
        }
        final dump = _dumpFile(dir, data['dump']);
        if (!sendable) {
          final age = _now().difference(await sidecar.lastModified());
          if (age > maxAge) await _delete([sidecar, ?dump]);
          continue;
        }
        final (bytes, status) = await _readDump(dump, data['dumpError']);
        final accepted = await send(
          hangReportEvent(
            data,
            dumpStatus: status,
            minidump: bytes,
            minidumpFileName: bytes == null ? null : p.basename(dump!.path),
          ),
        );
        // Not taken (offline, dropped, the SDK not running): later reports
        // would fare no better. They wait for the next launch.
        if (!accepted) break;
        await _delete([sidecar, ?dump]);
        sent++;
      } catch (e, st) {
        _log.warning('Hang report ${p.basename(sidecar.path)} failed', e, st);
      }
    }
    return sent;
  }

  Future<Map<String, Object?>?> _read(File sidecar) async {
    try {
      final decoded = jsonDecode(await sidecar.readAsString());
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    }
  }

  /// The sidecar's dump, which must be a bare file name in [dir] — never a
  /// path that could reach outside it.
  File? _dumpFile(Directory dir, Object? name) {
    if (name is! String || name.isEmpty) return null;
    if (name != p.basename(name) || name.contains(r'\')) return null;
    return File(p.join(dir.path, name));
  }

  Future<(Uint8List?, String)> _readDump(File? dump, Object? error) async {
    if (dump == null) {
      return (
        null,
        error is String && error.isNotEmpty ? 'failed_$error' : 'none',
      );
    }
    if (!await dump.exists()) return (null, 'missing');
    if (await dump.length() > maxDumpBytes) return (null, 'too_large');
    return (await dump.readAsBytes(), 'attached');
  }

  Future<void> _delete(List<File> files) async {
    for (final file in files) {
      try {
        if (await file.exists()) await file.delete();
      } on FileSystemException catch (e) {
        _log.warning('Could not delete ${p.basename(file.path)}', e);
      }
    }
  }
}
