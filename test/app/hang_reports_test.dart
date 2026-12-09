import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:admin/app/hang_reports.dart';

// The FOSS twin is not the package this app resolves, so its stub is reached
// by path; it imports nothing but dart: libraries.
// ignore: avoid_relative_lib_imports
import '../../packages/store_services_foss/lib/src/crash_reporting.dart'
    as foss;

void main() {
  late Directory dir;
  late List<HangReportEvent> sent;
  late bool accept;
  late bool canSend;

  const launchId = '4242-133000000000000000';

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hang_reports_test');
    sent = [];
    accept = true;
    canSend = true;
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  HangReportUploader uploader({DateTime Function()? now, int? maxDumpBytes}) =>
      HangReportUploader(
        locate: () async => HangReportLocation(dir, launchId),
        send: (event) async {
          sent.add(event);
          return accept;
        },
        canSend: () => canSend,
        now: now,
        maxDumpBytes: maxDumpBytes ?? kMaxHangDumpBytes,
      );

  Map<String, Object?> sidecar({
    String kind = 'ui',
    bool recovered = true,
    String launch = '1111-1',
    Object? dump,
    String? dumpError,
  }) => {
    'schema': 1,
    'kind': kind,
    'detectedAt': '2026-12-01T11:30:00.000Z',
    'appVersion': '5.1.38+1',
    'launchId': launch,
    'messageLoopHung': true,
    'windowMaximized': false,
    'monitorCount': 2,
    'gpus': [
      {'name': 'Microsoft Basic Render Driver', 'software': true},
      {'name': 'NVIDIA GeForce RTX 3060', 'software': false},
    ],
    'dump': dump,
    'dumpError': ?dumpError,
    'recovered': recovered,
    'durationMs': 15000,
  };

  File write(String stem, Map<String, Object?> data, {List<int>? dump}) {
    if (dump != null) {
      File(p.join(dir.path, '$stem.dmp')).writeAsBytesSync(dump);
    }
    return File(p.join(dir.path, '$stem.json'))
      ..writeAsStringSync(jsonEncode(data));
  }

  List<String> files() =>
      dir.listSync().map((f) => p.basename(f.path)).toList()..sort();

  test(
    'sends each report with its dump, oldest first, then deletes both',
    () async {
      write(
        'hang-20261201-113000-1',
        sidecar(dump: 'hang-20261201-113000-1.dmp'),
        dump: [0x4d, 0x44, 0x4d, 0x50],
      );
      write(
        'hang-20261130-090000-7',
        sidecar(kind: 'raster', recovered: false),
      );

      expect(await uploader().uploadPending(), 2);

      expect(sent.map((e) => e.tags['hang_kind']), ['raster', 'ui']);
      final withDump = sent[1];
      expect(withDump.minidump, [0x4d, 0x44, 0x4d, 0x50]);
      expect(withDump.minidumpFileName, 'hang-20261201-113000-1.dmp');
      expect(withDump.tags['hang_dump'], 'attached');
      expect(sent[0].tags['hang_dump'], 'none');
      expect(files(), isEmpty);
    },
  );

  test('the event: message, tags, context, fingerprint, level', () {
    final event = hangReportEvent(
      sidecar(kind: 'raster', recovered: false),
      dumpStatus: 'too_large',
    );
    expect(event.message, 'App hang (Windows)');
    expect(event.fatal, isTrue, reason: 'never recovered');
    expect(event.timestamp, DateTime.utc(2026, 12, 1, 11, 30));
    expect(event.fingerprint, ['windows-app-hang', 'raster']);
    expect(event.tags, {
      'hang_kind': 'raster',
      'hang_recovered': 'no',
      'hang_dump': 'too_large',
      'hang_app_version': '5.1.38+1',
      'message_loop_hung': 'yes',
      'window_maximized': 'no',
      'monitor_count': '2',
      'gpu': 'NVIDIA GeForce RTX 3060',
    });
    expect(event.details['durationMs'], 15000);
    expect(hangReportEvent(sidecar(), dumpStatus: 'none').fatal, isFalse);
  });

  Map<String, Object?> crash({String launch = launchId, Object? dump}) => {
    'schema': 1,
    'kind': 'crash',
    'detectedAt': '2026-12-01T11:30:00.000Z',
    'appVersion': '5.1.43+1',
    'launchId': launch,
    'pid': 4242,
    'threadId': 77,
    'exceptionCode': '0xC0000005',
    'module': 'sqlite3mc.dll',
    'moduleOffset': '0x1A2B',
    'access': 'read',
    'nearNull': true,
    'gpus': [
      {'name': 'Intel(R) UHD Graphics', 'software': false},
    ],
    'dump': dump,
  };

  test('a crash: filed under its code and module, its dump a minidump', () {
    final event = hangReportEvent(
      crash(dump: 'crash-a.dmp'),
      dumpStatus: 'attached',
      minidump: Uint8List.fromList([1]),
      minidumpFileName: 'crash-a.dmp',
    );
    expect(event.isCrash, isTrue);
    expect(event.fatal, isTrue);
    expect(event.message, 'App crash (Windows): 0xC0000005 in sqlite3mc.dll');
    expect(event.fingerprint, ['windows-crash', '0xC0000005', 'sqlite3mc.dll']);
    expect(event.tags, {
      'crash_code': '0xC0000005',
      'crash_module': 'sqlite3mc.dll',
      'crash_dump': 'attached',
      'crash_access': 'read',
      'crash_near_null': 'yes',
      'crash_app_version': '5.1.43+1',
      'gpu': 'Intel(R) UHD Graphics',
    });
    expect(event.details['moduleOffset'], '0x1A2B');
    expect(hangReportEvent(sidecar(), dumpStatus: 'none').isCrash, isFalse);
  });

  test(
    'a crash report is sent and deleted, even one with this launch id',
    () async {
      // Never "this launch's, still open": the process that crashed is gone.
      write(
        'crash-20261201-113000-4242',
        crash(dump: 'crash-20261201-113000-4242.dmp'),
        dump: [0x4d, 0x44, 0x4d, 0x50],
      );
      write('hang-20261201-120000-1', sidecar());
      expect(await uploader().uploadPending(), 2);
      expect(sent.map((e) => e.isCrash), [true, false]);
      expect(sent.first.minidump, [0x4d, 0x44, 0x4d, 0x50]);
      expect(files(), isEmpty);
    },
  );

  test(
    'a crash report waits, like a hang, while nothing may be sent',
    () async {
      canSend = false;
      write('crash-20261201-113000-4242', crash());
      expect(await uploader().uploadPending(), 0);
      expect(files(), ['crash-20261201-113000-4242.json']);
    },
  );

  test('a dump over the cap is left out, and the event still goes', () async {
    write('hang-a', sidecar(dump: 'hang-a.dmp'), dump: List.filled(64, 1));
    expect(await uploader(maxDumpBytes: 32).uploadPending(), 1);
    expect(sent.single.minidump, isNull);
    expect(sent.single.tags['hang_dump'], 'too_large');
    expect(files(), isEmpty);
  });

  test('a dump the runner could not write is named in the tag', () async {
    write('hang-a', sidecar(dumpError: 'timeout'));
    await uploader().uploadPending();
    expect(sent.single.tags['hang_dump'], 'failed_timeout');
  });

  test('a dump named but gone is reported missing', () async {
    write('hang-a', sidecar(dump: 'hang-a.dmp'));
    await uploader().uploadPending();
    expect(sent.single.tags['hang_dump'], 'missing');
  });

  test('a dump name that is a path is never followed', () async {
    final outside = File(p.join(dir.parent.path, 'outside_${dir.hashCode}.dmp'))
      ..writeAsBytesSync([1, 2, 3]);
    addTearDown(() => outside.existsSync() ? outside.deleteSync() : null);
    write('hang-a', sidecar(dump: '../${p.basename(outside.path)}'));
    await uploader().uploadPending();
    expect(sent.single.minidump, isNull);
    expect(sent.single.tags['hang_dump'], 'none');
    expect(outside.existsSync(), isTrue);
  });

  test('a report not accepted stays, and so does every later one', () async {
    write('hang-1', sidecar(dump: 'hang-1.dmp'), dump: [1]);
    write('hang-2', sidecar());
    accept = false;
    expect(await uploader().uploadPending(), 0);
    expect(sent, hasLength(1), reason: 'stops at the first refusal');
    expect(files(), ['hang-1.dmp', 'hang-1.json', 'hang-2.json']);
  });

  test(
    "leaves this launch's open hang alone, sends it once recovered",
    () async {
      write('hang-a', sidecar(launch: launchId, recovered: false));
      expect(await uploader().uploadPending(), 0);
      expect(files(), ['hang-a.json']);

      write('hang-a', sidecar(launch: launchId));
      expect(await uploader().uploadPending(), 1);
      expect(files(), isEmpty);
    },
  );

  test("an earlier launch's unrecovered hang is sent as fatal", () async {
    write('hang-a', sidecar(recovered: false));
    await uploader().uploadPending();
    expect(sent.single.fatal, isTrue);
  });

  test(
    'without the opt-in nothing is read or sent; old reports expire',
    () async {
      canSend = false;
      final old = write('hang-old', sidecar(dump: 'hang-old.dmp'), dump: [1]);
      old.setLastModifiedSync(DateTime(2026, 10, 1));
      write('hang-new', sidecar());
      final now = DateTime(2026, 12, 3);
      expect(await uploader(now: () => now).uploadPending(), 0);
      expect(sent, isEmpty);
      expect(files(), ['hang-new.json']);
    },
  );

  test('a corrupt sidecar is deleted; other files are ignored', () async {
    File(p.join(dir.path, 'hang-bad.json')).writeAsStringSync('{not json');
    File(p.join(dir.path, 'hang-x.json.tmp')).writeAsStringSync('{}');
    File(p.join(dir.path, 'notes.json')).writeAsStringSync('{}');
    write('hang-good', sidecar());
    expect(await uploader().uploadPending(), 1);
    expect(files(), ['hang-x.json.tmp', 'notes.json']);
  });

  test('no directory, no location: nothing to do', () async {
    dir.deleteSync(recursive: true);
    expect(await uploader().uploadPending(), 0);
    final none = HangReportUploader(
      locate: () async => null,
      send: (_) async => true,
      canSend: () => true,
    );
    expect(await none.uploadPending(), 0);
  });

  test('a call during a pass makes it look again', () async {
    write('hang-1', sidecar());
    final gate = Completer<void>();
    var calls = 0;
    final u = HangReportUploader(
      locate: () async => HangReportLocation(dir, launchId),
      send: (event) async {
        calls++;
        if (calls == 1) {
          // A second report lands while the first is being sent.
          write('hang-2', sidecar());
          await gate.future;
        }
        return true;
      },
      canSend: () => true,
    );
    final first = u.uploadPending();
    await pumpEventQueue();
    final second = u.uploadPending();
    gate.complete();
    expect(await first, 2);
    expect(await second, 2);
    expect(files(), isEmpty);
  });

  group('readHangReportLocation', () {
    test('reads the directory and launch id', () async {
      final location = await readHangReportLocation(
        invoke: (method, [args]) async {
          expect(method, 'reportsDirectory');
          return {'directory': dir.path, 'launchId': launchId};
        },
      );
      expect(location!.directory.path, dir.path);
      expect(location.launchId, launchId);
    });

    test('null without a runner, or without a directory', () async {
      expect(
        await readHangReportLocation(
          invoke: (method, [args]) async => throw MissingPluginException(),
        ),
        isNull,
      );
      expect(
        await readHangReportLocation(invoke: (method, [args]) async => null),
        isNull,
      );
    });
  });

  test('the FOSS twin never sends, so the report is kept', () async {
    expect(
      await foss.captureAppHang(
        message: 'App hang (Windows)',
        fatal: false,
        timestamp: null,
        tags: const {},
        details: const {},
        fingerprint: const [],
      ),
      isFalse,
    );
  });
}
