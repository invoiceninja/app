import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

import '../ui/features/shell/_shell_test_helpers.dart';

/// Automatic timesheets' retention (docs/automatic-timesheets.md § Recording
/// starts only after consent): nothing is deleted on a choice that could not
/// be read.
void main() {
  test('retention waits for the preferences: a user who keeps 90 days loses '
      'nothing to a launch that has not read them', () async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme')],
    );
    addTearDown(fixture.dispose);
    final services = fixture.services;
    await fixture.db.devicePrefsDao.put(
      DevicePrefKeys.autoTimesheetsRetentionDays.name,
      '90',
      now: 0,
    );
    final now = DateTime.now().toUtc();
    final start = DateTime.utc(now.year, now.month, now.day - 60, 12);
    await fixture.db.activityRecordsDao.insertAll([
      ActivityRecord(
        appId: 'com.figma.Desktop',
        appName: 'Figma',
        title: 'Doc',
        start: start,
        end: start.add(const Duration(minutes: 30)),
        gaps: const [],
      ),
    ]);
    Future<int> left() async =>
        (await fixture.db.activityRecordsDao.recordedApps()).length;

    expect(services.devicePrefs.loadSucceeded, isFalse);
    await services.pruneRecordedActivity();
    expect(await left(), 1, reason: 'not read yet');

    await services.devicePrefs.load();
    await services.pruneRecordedActivity();
    expect(await left(), 1, reason: '60 days old, 90 kept');

    await services.autoTimesheetsRetentionDays.set('30');
    await services.pruneRecordedActivity();
    expect(await left(), 0);
  });
}
