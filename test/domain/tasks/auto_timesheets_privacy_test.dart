import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';

/// Automatic timesheets' consent record and privacy choices
/// (docs/automatic-timesheets.md § Recording starts only after consent).
void main() {
  test('the consent record round-trips; blank, junk and an older version '
      'are no consent', () {
    final at = DateTime.utc(2027, 3, 16, 12);
    final raw = AutoTimesheetsConsent(
      version: kAutoTimesheetsConsentVersion,
      at: at,
    ).encode();
    expect(AutoTimesheetsConsent.decode(raw)!.at, at);
    expect(AutoTimesheetsConsent.given(raw), isTrue);
    for (final no in ['', 'junk', '{"v":"1"}', '[]']) {
      expect(AutoTimesheetsConsent.given(no), isFalse, reason: no);
    }
    expect(
      AutoTimesheetsConsent.given(
        AutoTimesheetsConsent(
          version: kAutoTimesheetsConsentVersion - 1,
          at: at,
        ).encode(),
      ),
      isFalse,
    );
  });

  test('the excluded apps: blank is the password managers; an edited list '
      'is kept, an empty one too', () {
    expect(decodeExcludedApps(''), kDefaultExcludedApps);
    expect(decodeExcludedApps('junk'), kDefaultExcludedApps);
    expect(decodeExcludedApps('[]'), isEmpty);
    final list = decodeExcludedApps(
      encodeExcludedApps(const [
        ExcludedApp('com.apple.MobileSMS', 'Messages'),
        ExcludedApp('COM.APPLE.MOBILESMS', 'dup'),
      ]),
    );
    expect(list.single.name, 'Messages');
  });

  test('an exclusion covers its id and every id under it, any case, and the '
      'marker always', () {
    const ids = ['com.apple.MobileSMS'];
    expect(isExcludedApp('com.apple.MobileSMS', ids), isTrue);
    expect(isExcludedApp('COM.apple.mobilesms.helper', ids), isTrue);
    expect(isExcludedApp('com.apple.MobileSMSX', ids), isFalse);
    expect(isExcludedApp(kExcludedAppMarker, const []), isTrue);
    expect(isExcludedApp('com.figma.Desktop', const ['']), isFalse);
  });

  test('retention is one of the choices, else the default', () {
    expect(retentionDaysOf(''), kActivityRetentionDefault);
    expect(retentionDaysOf('7'), 7);
    expect(retentionDaysOf('8'), kActivityRetentionDefault);
  });

  test('the Day view card: × for good, Not now for a while', () {
    final now = DateTime.utc(2027, 3, 16, 12);
    expect(discoveryCardHidden('', now), isFalse);
    expect(discoveryCardHidden(kDiscoveryDismissed, now), isTrue);
    final until = now.add(kDiscoverySnooze).millisecondsSinceEpoch.toString();
    expect(discoveryCardHidden(until, now), isTrue);
    expect(discoveryCardHidden(until, now.add(kDiscoverySnooze)), isFalse);
  });
}
