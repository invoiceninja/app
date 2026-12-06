import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/full_download_scheduler.dart';
import 'package:admin/app/resync_controller.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';

/// "Keep all data on this device": the active company is kept downloaded in
/// full by the ordinary Sync pass (docs/sync.md § Keeping all data on the
/// device). A beta user with 5,000 clients found search slower than in the
/// old app, which downloaded everything at sign-in.
void main() {
  late DevicePrefsStore prefs;
  late ResyncController resync;
  late List<String> runs;
  late DateTime now;
  String? active;

  FullDownloadScheduler make() => FullDownloadScheduler(
    prefs: prefs,
    resync: resync,
    activeCompanyId: () => active,
    now: () => now,
    startDelay: Duration.zero,
  );

  setUp(() {
    prefs = DevicePrefsStore(null);
    runs = [];
    now = DateTime(2026, 12, 5, 12);
    active = 'co1';
    resync = ResyncController(
      runner: ({required companyId, onProgress, isCancelled}) async {
        runs.add(companyId);
        return const <String>[];
      },
    );
  });

  test('off by default: nothing downloads on its own', () async {
    final scheduler = make();
    expect(scheduler.enabled.value, isFalse);
    expect(await scheduler.maybeDownload('co1'), isFalse);
    expect(runs, isEmpty);
    scheduler.dispose();
  });

  test(
    'turning it on downloads the active company at once, and stamps it',
    () async {
      final scheduler = make();
      await scheduler.enabled.set(true);
      await pumpEventQueue();
      expect(runs, ['co1']);
      expect(scheduler.downloadedAt('co1'), now);
      scheduler.dispose();
    },
  );

  test('a company downloaded within a day is not downloaded again', () async {
    final scheduler = make();
    await scheduler.enabled.set(true);
    await pumpEventQueue();
    runs.clear();

    now = now.add(const Duration(hours: 23));
    expect(await scheduler.maybeDownload('co1'), isFalse);

    now = now.add(const Duration(hours: 2));
    expect(await scheduler.maybeDownload('co1'), isTrue);
    expect(runs, ['co1']);
    scheduler.dispose();
  });

  test('a Sync button pass counts as a download too', () async {
    final scheduler = make();
    await resync.run('co1');
    expect(scheduler.downloadedAt('co1'), now);
    scheduler.dispose();
  });

  test(
    'a pass that failed is not counted, so the next check tries again',
    () async {
      resync = ResyncController(
        runner: ({required companyId, onProgress, isCancelled}) async {
          runs.add(companyId);
          return const ['invoice'];
        },
      );
      final scheduler = make();
      await resync.run('co1');
      expect(scheduler.downloadedAt('co1'), isNull);
      scheduler.dispose();
    },
  );

  test('only the company still active is downloaded', () async {
    final scheduler = make();
    active = 'co2';
    await scheduler.enabled.set(true);
    await pumpEventQueue();
    expect(await scheduler.maybeDownload('co1'), isFalse);
    expect(runs, isNot(contains('co1')));
    scheduler.dispose();
  });

  test('a company activated with the setting on is checked; with it off, no '
      'timer is left pending', () async {
    final scheduler = make();
    scheduler.companyActivated('co1');
    await pumpEventQueue();
    expect(runs, isEmpty);

    await scheduler.enabled.set(true);
    await pumpEventQueue();
    runs.clear();
    await prefs.write(DevicePrefKeys.fullDownloadAt, jsonEncode({'co1': 0}));
    scheduler.companyActivated('co1');
    await pumpEventQueue();
    expect(runs, ['co1']);
    scheduler.dispose();
  });

  test('a company switched to while the last one is still downloading gets '
      'its turn when that stops', () async {
    final stuck = Completer<List<String>>();
    resync = ResyncController(
      runner: ({required companyId, onProgress, isCancelled}) {
        runs.add(companyId);
        return companyId == 'co1' ? stuck.future : Future.value(const []);
      },
    );
    final scheduler = make();
    await scheduler.enabled.set(true);
    await pumpEventQueue();
    expect(runs, ['co1']);

    active = 'co2';
    scheduler.companyActivated('co2');
    await pumpEventQueue();
    expect(runs, ['co1'], reason: 'one pass at a time');

    stuck.complete(const []);
    await pumpEventQueue();
    expect(runs, ['co1', 'co2']);
    scheduler.dispose();
  });

  test('a sign-out stops it until a company is activated again', () async {
    final scheduler = make();
    await scheduler.enabled.set(true);
    await pumpEventQueue();
    runs.clear();
    await prefs.write(DevicePrefKeys.fullDownloadAt, jsonEncode({'co1': 0}));

    scheduler.stop();
    expect(await scheduler.maybeDownload('co1'), isFalse);
    expect(runs, isEmpty);

    scheduler.companyActivated('co1');
    await pumpEventQueue();
    expect(runs, ['co1']);
    scheduler.dispose();
  });
}
