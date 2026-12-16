import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A reminder's buttons on the Store's Windows build reach the app only
/// through the toast activator the MSIX registers, which Windows looks up by
/// the CLSID the notifications plugin registers itself under
/// (docs/tracking-reminders.md). Two copies of one GUID: held equal here.
void main() {
  test('the MSIX toast activator is the notifications plugin\'s CLSID', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final source = File(
      'lib/data/services/local_notifications.dart',
    ).readAsStringSync();
    final clsid = RegExp(
      r'toast_activator:\s*\n\s*clsid:\s*"([0-9a-f-]{36})"',
    ).firstMatch(pubspec)?.group(1);
    final guid = RegExp(
      r"guid:\s*'([0-9a-f-]{36})'",
    ).firstMatch(source)?.group(1);
    expect(clsid, isNotNull, reason: 'msix_config has no toast_activator');
    expect(
      guid,
      isNotNull,
      reason: 'WindowsInitializationSettings has no guid',
    );
    expect(clsid, guid);
    expect(
      RegExp(r'msix_config:[\s\S]*toast_activator:').hasMatch(pubspec),
      isTrue,
      reason: 'the activator belongs to msix_config',
    );
  });
}
